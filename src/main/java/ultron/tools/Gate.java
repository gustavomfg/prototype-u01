package ultron.tools;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.FileTime;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.Stream;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;

/**
 * A trava. O modelo só pede; quem age é este código, e só depois de um "sim" do Approver.
 *
 * Camadas, nesta ordem:
 *  1. Regras fixas: recusa sem perguntar o que tocar segredos ou usar rotas de fuga conhecidas.
 *  2. Confirmação humana mostrando exatamente o que vai rodar (a trava principal).
 *  3. Sandbox (bwrap + ultron-cela) em todo processo lançado:
 *     - /dev mínimo (sem uinput, hidraw, input...); apps recebem só a GPU;
 *     - XDG_RUNTIME_DIR vazio: sem Hyprland, D-Bus, X11, chaveiro; apps recebem só um socket Wayland
 *       marcado como sandbox (sem teclado/mouse virtuais nem captura) e o áudio; a voz toca numa
 *       jaula só com o áudio, sem TCP nenhum;
 *     - Landlock: conexão a sockets Unix só nas pastas liberadas (docker, D-Bus, X11, attach de JVM,
 *       editores: negados), TCP só nas portas 80/443/53 (+ ULTRON_PORTAS_TCP), sockets abstratos e
 *       sinais só dentro da sandbox, no_new_privs;
 *     - segredos (chaves, chaveiros, navegadores, tokens, a chave do Ultron) aparecem vazios;
 *     - o próprio Ultron, a memória e os arquivos que executam sozinhos ficam só leitura;
 *     - as pastas acima deles são montadas sobre si mesmas, para não poderem ser renomeadas
 *       (renomear a mãe e recriar a pasta por fora furaria a proteção);
 *     - PIDs isolados; comandos também não veem a sessão gráfica nem o D-Bus.
 *  4. Depois de cada comando: o que ele criou em caminho protegido que não existia é apagado.
 *
 * As ferramentas são métodos privados: não existe outro caminho para executá-las.
 */
public final class Gate {
    private static final int MAX_OUTPUT = 12_000;
    private static final int COMMAND_TIMEOUT_S = 60;

    private static final Set<String> INTERPRETERS = Set.of(
            "sh", "bash", "zsh", "fish", "dash", "ksh", "csh", "tcsh", "nu", "xonsh",
            "python", "python3", "perl", "ruby", "node", "deno", "bun", "lua", "php", "java", "jshell",
            "env", "sudo", "doas", "pkexec", "su", "run0", "xargs", "nohup", "setsid", "timeout", "nice",
            "bwrap", "flatpak", "flatpak-spawn", "systemd-run", "hyprctl", "dbus-send", "busctl", "gdbus",
            "crontab", "at", "secret-tool", "kwallet-query", "gpg", "ssh", "curl", "wget");
    private static final Set<String> TERMINALS = Set.of(
            "kitty", "foot", "footclient", "alacritty", "wezterm", "ghostty", "konsole", "gnome-terminal",
            "xterm", "urxvt", "st", "terminator", "tilix", "xfce4-terminal");
    /** Rotas para executar algo fora da sandbox ou com outros privilégios. */
    private static final Pattern ESCAPES = Pattern.compile(
            "\\b(sudo|doas|pkexec|run0|su|hyprctl|systemd-run|systemctl|dbus-send|busctl|gdbus|crontab|at|chattr|nsenter|flatpak-spawn|secret-tool|kwallet-query)\\b");
    private static final Pattern APP_NAME = Pattern.compile("[A-Za-z0-9._+-]+");

    private final Approver approver;
    private final Path home = Path.of(System.getProperty("user.home"));
    private final List<Path> readOnly;   // Ultron, memória, autoexecutáveis
    private final List<Path> hidden;     // segredos
    private final Set<String> guiApps;   // executáveis com atalho .desktop
    private final Path cela;             // helper nativo: Wayland em sandbox + Landlock
    private final String runtime = System.getenv("XDG_RUNTIME_DIR");
    /** Portas TCP que a sandbox pode conectar: web e DNS. Localhost em outras portas (IDEs, kdeconnect...) fica de fora. */
    static final List<Integer> TCP_PORTS = List.of(80, 443, 53);
    private List<Integer> extraTcpPorts = List.of();
    /** Trechos já entregues nesta resposta, por arquivo; zerado a cada fala de Gustavo (newTurn). */
    private final Map<Path, Seen> seen = new HashMap<>();

    /** Versão do arquivo (tamanho + data) e intervalos de linhas já lidos dela. */
    private record Seen(long size, FileTime modified, List<long[]> ranges) {}
    private record Chunk(String text, long last, long total) {}

    public Gate(Approver approver, Path cela, List<Path> extraReadOnly, List<Path> extraHidden) {
        this.approver = approver;
        this.cela = cela.toAbsolutePath();
        List<Path> ro = new ArrayList<>(extraReadOnly);
        ro.addAll(Policy.autorun(home));
        List<Path> hid = new ArrayList<>(extraHidden);
        hid.addAll(Policy.secrets(home));
        this.readOnly = ro.stream().map(Gate::real).distinct().toList();
        List<Path> hiddenReal = hid.stream().map(Gate::real).distinct().toList();
        // um caminho dentro de outro já oculto some junto; montá-lo de novo falharia (pasta mãe só leitura)
        this.hidden = hiddenReal.stream()
                .filter(p -> hiddenReal.stream().noneMatch(q -> !q.equals(p) && p.startsWith(q)))
                .toList();
        this.guiApps = desktopApps();
    }

    // ------------------------------------------------------------------ definições para o modelo

    public ArrayNode definitions() {
        ArrayNode tools = OpenRouter.JSON.createArrayNode();
        tool(tools, "abrir_aplicativo",
                "Abre um aplicativo gráfico instalado (que tenha atalho no menu). Pede permissão a Gustavo antes.",
                Map.of("app", str("nome do executável, ex.: firefox, nautilus, code"),
                       "argumentos", arr("argumentos opcionais, ex.: uma URL ou um caminho"),
                       "motivo", str("por que você quer fazer isso, em uma frase")),
                List.of("app", "motivo"));
        tool(tools, "ler_arquivo",
                "Lê um arquivo de texto em partes de até " + MAX_OUTPUT + " caracteres, sempre em linhas inteiras. "
                        + "Se o arquivo continuar, a resposta termina com um AVISO dizendo de qual linha continuar. "
                        + "Pede permissão a Gustavo antes (a cada parte). Credenciais são recusadas.",
                Map.of("caminho", str("caminho do arquivo; ~ vale para a home"),
                       "inicio", num("linha onde começar a ler, a partir de 1; padrão: 1"),
                       "motivo", str("por que você quer ler, em uma frase")),
                List.of("caminho", "motivo"));
        tool(tools, "rodar_comando",
                "Roda um comando bash e devolve a saída. Sem interface gráfica, sem D-Bus, limite de 60 s. "
                        + "Credenciais aparecem vazias; arquivos de inicialização e o próprio Ultron são só leitura. "
                        + "Pede permissão a Gustavo antes, mostrando o comando exato.",
                Map.of("comando", str("comando bash"),
                       "pasta", str("pasta onde rodar; padrão: a home"),
                       "motivo", str("por que você quer rodar, em uma frase")),
                List.of("comando", "motivo"));
        return tools;
    }

    /** Portas TCP a mais, de ULTRON_PORTAS_TCP (ex.: "3000 5173" para servidores de desenvolvimento). */
    public void extraTcpPorts(String spec) {
        List<Integer> out = new ArrayList<>();
        if (spec != null) {
            for (String part : spec.split("[,\\s]+")) {
                if (part.isBlank()) continue;
                try {
                    int p = Integer.parseInt(part.strip());
                    if (p >= 1 && p <= 65535) out.add(p);
                    else System.err.println("[ULTRON_PORTAS_TCP: porta fora de 1–65535 ignorada: " + part + "]");
                } catch (NumberFormatException e) {
                    System.err.println("[ULTRON_PORTAS_TCP: valor ignorado: " + part + "]");
                }
            }
        }
        extraTcpPorts = List.copyOf(out);
    }

    // ------------------------------------------------------------------ entrada única

    /** Começo de uma nova resposta: releituras voltam a ser permitidas. */
    public synchronized void newTurn() {
        seen.clear();
    }

    /** Executa um pedido de ferramenta. Devolve o texto que volta para o modelo. */
    public String handle(String name, JsonNode args) {
        try {
            return switch (name) {
                case "abrir_aplicativo" -> openApp(args);
                case "ler_arquivo" -> readFile(args);
                case "rodar_comando" -> runCommand(args);
                default -> "Ferramenta desconhecida: " + name;
            };
        } catch (Blocked b) {
            return "Bloqueado pela trava (Gustavo nem foi consultado): " + b.getMessage();
        } catch (Exception e) {
            return "Erro: " + e.getMessage();
        }
    }

    private static final class Blocked extends Exception {
        Blocked(String msg) { super(msg); }
    }

    // ------------------------------------------------------------------ ferramentas

    private String openApp(JsonNode a) throws Exception {
        String app = a.path("app").asString("").strip();
        List<String> args = new ArrayList<>();
        for (JsonNode n : a.path("argumentos")) args.add(n.asString());

        if (!APP_NAME.matcher(app).matches()) throw new Blocked("nome de aplicativo inválido: " + app);
        if (INTERPRETERS.contains(app) || app.startsWith("python")) throw new Blocked(app + " não é um aplicativo gráfico; use rodar_comando");
        if (TERMINALS.contains(app) && !args.isEmpty()) throw new Blocked("terminal só pode ser aberto sem argumentos");
        if (!guiApps.contains(app)) throw new Blocked(app + " não tem atalho de aplicativo no sistema");
        Path exe = which(app);
        if (exe == null) return "Não encontrei o aplicativo '" + app + "' no PATH.";
        for (String arg : args) guardText(arg);

        List<String> cmd = new ArrayList<>(List.of(exe.toString()));
        cmd.addAll(args);
        Proposal p = new Proposal("abrir_aplicativo", a.path("motivo").asString(""), List.of(
                "$ " + shellQuote(cmd),
                "sandbox: credenciais ocultas; Ultron e inicialização só leitura; só GPU, áudio e Wayland restrito; TCP só " + tcpPorts()));
        if (!approver.approve(p)) return "Gustavo negou.";

        List<String> argv = new ArrayList<>(List.of("setsid", "-f"));
        argv.addAll(jail(Jaula.APLICATIVO, home));
        argv.addAll(cmd);
        ProcessBuilder pb = new ProcessBuilder(argv)
                .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                .redirectError(ProcessBuilder.Redirect.DISCARD);
        cleanEnv(pb);
        int code = pb.start().waitFor();
        return code == 0 ? "Aberto: " + app : "Falhou ao abrir " + app + " (código " + code + ").";
    }

    private String readFile(JsonNode a) throws Exception {
        String raw = a.path("caminho").asString("").strip();
        if (raw.isEmpty()) return "Caminho vazio.";
        Path path = expand(raw);
        if (!Files.exists(path)) return "Arquivo não existe: " + path;
        Path realPath = path.toRealPath(); // resolve links: um atalho não fura a trava
        for (Path h : hidden) if (realPath.startsWith(h)) throw new Blocked("área de credenciais: " + h);
        if (Policy.SECRET_NAMES.matcher(realPath.getFileName().toString()).matches()
                || Policy.SECRET_NAMES.matcher(path.getFileName().toString()).matches()) {
            throw new Blocked("o nome indica credencial: " + realPath.getFileName());
        }
        if (!Files.isRegularFile(realPath)) return "Não é um arquivo: " + realPath;

        JsonNode inicio = a.path("inicio");
        long start = longArg(inicio, 1);
        if (start < 1) {
            return "Erro: inicio inválido (" + inicio + "). Chame de novo com inicio igual a um número de linha, a partir de 1.";
        }
        long size = Files.size(realPath);
        FileTime modified = Files.getLastModifiedTime(realPath);

        // Já leu este trecho nesta resposta e o arquivo não mudou: nem pergunta a Gustavo, aponta o próximo.
        Seen before = seen.get(realPath);
        if (before != null && (before.size() != size || !before.modified().equals(modified))) {
            seen.remove(realPath);
            before = null;
        }
        if (before != null) {
            long[] hit = covering(before.ranges(), start);
            if (hit != null) {
                long next = hit[1] + 1;
                for (long[] r; (r = covering(before.ranges(), next)) != null; ) next = r[1] + 1;
                String done = "Repetido: você já leu as linhas " + hit[0] + "–" + hit[1] + " deste arquivo nesta resposta. ";
                return next > hit[2]
                        ? done + "Já leu até o fim (" + hit[2] + " linhas); não releia."
                        : done + "Para continuar, chame ler_arquivo com inicio=" + next + ".";
            }
        }

        Proposal p = new Proposal("ler_arquivo", a.path("motivo").asString(""), List.of(
                "ler: " + realPath + "  (" + size + " bytes" + (start > 1 ? ", a partir da linha " + start : "") + ")"));
        if (!approver.approve(p)) return "Gustavo negou.";
        Chunk c = readLines(realPath, start, MAX_OUTPUT);
        if (c.last() >= start) {
            seen.computeIfAbsent(realPath, k -> new Seen(size, modified, new ArrayList<>()))
                .ranges().add(new long[] {start, c.last(), c.total()});
        }
        return c.text();
    }

    private String tcpPorts() {
        List<Integer> all = new ArrayList<>(TCP_PORTS);
        all.addAll(extraTcpPorts);
        return all.stream().map(String::valueOf).collect(Collectors.joining("/"));
    }

    private static long[] covering(List<long[]> ranges, long line) {
        for (long[] r : ranges) if (line >= r[0] && line <= r[1]) return r;
        return null;
    }

    /**
     * Lê linhas inteiras a partir de start até caber em max caracteres, contando o total de linhas.
     * Quando sobra conteúdo, termina com um aviso explícito de onde continuar: sem ele, o modelo
     * tratava um começo de arquivo como o arquivo inteiro.
     */
    static Chunk readLines(Path file, long start, int max) throws IOException {
        try (var in = Files.newInputStream(file)) {
            byte[] head = in.readNBytes(8192);
            for (byte b : head) if (b == 0) return new Chunk("Arquivo binário; não vou despejar isso na conversa.", -1, 0);
        }
        StringBuilder out = new StringBuilder();
        long total = 0, last = start - 1;
        boolean full = false, lineCut = false;
        // InputStreamReader troca bytes inválidos por \uFFFD em vez de falhar no meio do arquivo.
        try (var r = new java.io.BufferedReader(new java.io.InputStreamReader(Files.newInputStream(file), StandardCharsets.UTF_8))) {
            String line;
            while ((line = r.readLine()) != null) {
                total++;
                if (total < start || full) continue;
                if (out.length() + line.length() + 1 > max) {
                    if (out.isEmpty()) { // uma linha só já não cabe: entrega o começo dela
                        out.append(line, 0, max).append('\n');
                        last = total;
                        lineCut = true;
                    }
                    full = true;
                    continue;
                }
                out.append(line).append('\n');
                last = total;
            }
        }
        if (total == 0) return new Chunk("[arquivo vazio]", -1, 0);
        if (start > total) return new Chunk("[o arquivo tem só " + total + " linhas; nada a partir da linha " + start + "]", -1, total);

        String range = "[linhas " + start + "–" + last + " de " + total + "]\n";
        StringBuilder notes = new StringBuilder();
        if (lineCut) {
            notes.append("\n[AVISO: a linha ").append(last).append(" é longa demais e foi cortada em ").append(max)
                 .append(" caracteres; o resto dela não aparece aqui.]");
        }
        if (last < total) {
            notes.append("\n[AVISO: o arquivo continua. Você leu só as linhas ").append(start).append("–").append(last)
                 .append(" de ").append(total).append(". Para continuar, chame ler_arquivo com inicio=").append(last + 1)
                 .append(". Antes de ler o resto, não fale como se conhecesse o arquivo inteiro.]");
        } else if (start > 1 || lineCut) {
            notes.append("\n[fim do arquivo]");
        }
        return new Chunk(range + out + notes, last, total);
    }

    /**
     * Ausente: fallback. Número, ou texto com um número ("200", "linha 200"): esse número.
     * Qualquer outra coisa: -1, para virar erro em vez de reler a primeira parte em silêncio.
     */
    private static long longArg(JsonNode n, long fallback) {
        if (n.isMissingNode() || n.isNull()) return fallback;
        if (n.isNumber()) return n.asLong();
        Matcher m = Pattern.compile("\\d+").matcher(n.asString(""));
        if (!m.find()) return n.asString("").isBlank() ? fallback : -1;
        try {
            return Long.parseLong(m.group());
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    private String runCommand(JsonNode a) throws Exception {
        String command = a.path("comando").asString("").strip();
        if (command.isEmpty()) return "Comando vazio.";
        guardText(command);
        if (ESCAPES.matcher(command).find()) throw new Blocked("o comando usa uma rota de fuga da sandbox ou de privilégio");

        String dir = a.path("pasta").asString("").strip();
        Path cwd = dir.isEmpty() ? home : expand(dir);
        if (!Files.isDirectory(cwd)) return "Pasta não existe: " + cwd;
        for (Path h : hidden) if (real(cwd).startsWith(h)) throw new Blocked("pasta de credenciais: " + h);

        Proposal p = new Proposal("rodar_comando", a.path("motivo").asString(""), List.of(
                "$ " + command,
                "em: " + cwd,
                "sandbox: credenciais ocultas; Ultron e inicialização só leitura; sem sessão gráfica; TCP só " + tcpPorts() + "; limite " + COMMAND_TIMEOUT_S + "s"));
        if (!approver.approve(p)) return "Gustavo negou.";

        Set<Path> absentBefore = absentProtected();
        List<String> argv = new ArrayList<>(jail(Jaula.COMANDO, cwd));
        argv.addAll(List.of("bash", "-c", command));
        Path out = Files.createTempFile("ultron-cmd", ".out");
        try {
            ProcessBuilder pb = new ProcessBuilder(argv).redirectErrorStream(true).redirectOutput(out.toFile());
            pb.redirectInput(ProcessBuilder.Redirect.from(new File("/dev/null")));
            cleanEnv(pb);
            Process proc = pb.start();
            boolean done = proc.waitFor(COMMAND_TIMEOUT_S, TimeUnit.SECONDS);
            if (!done) { proc.destroyForcibly(); proc.waitFor(5, TimeUnit.SECONDS); }
            // --unshare-pid: quando o bwrap sai, tudo o que o comando deixou rodando morre junto
            String undone = undoCreations(absentBefore);
            String output = Files.readString(out, StandardCharsets.UTF_8);
            if (output.length() > MAX_OUTPUT) output = output.substring(0, MAX_OUTPUT) + "\n[... saída cortada]";
            return (done ? "código de saída " + proc.exitValue() : "interrompido após " + COMMAND_TIMEOUT_S + "s")
                    + "\n" + output + undone;
        } finally {
            Files.deleteIfExists(out);
        }
    }

    // ------------------------------------------------------------------ sandbox e regras

    /** Variáveis que apontam para portas da sessão; dentro da sandbox elas não existem. */
    private static final List<String> SESSION_ENV = List.of("DISPLAY", "XAUTHORITY", "WAYLAND_SOCKET",
            "DBUS_SESSION_BUS_ADDRESS", "HYPRLAND_INSTANCE_SIGNATURE", "HYPRLAND_CMD", "SWAYSOCK", "I3SOCK",
            "AT_SPI_BUS_ADDRESS", "TMUX", "KITTY_LISTEN_ON", "NVIM", "VSCODE_IPC_HOOK_CLI", "DOCKER_HOST");

    /** As jaulas. Todas com credenciais ocultas, o Ultron só leitura, PIDs isolados e Landlock. */
    public enum Jaula {
        /** rodar_comando (e a síntese da voz): sem sessão gráfica, sem áudio; TCP só nas portas liberadas. */
        COMANDO,
        /** abrir_aplicativo: GPU, Wayland em sandbox e áudio; TCP só nas portas liberadas. */
        APLICATIVO,
        /** tocar a voz: só o socket de áudio; sem GPU, sem Wayland e sem nenhuma conexão TCP. */
        AUDIO
    }

    /**
     * Um processo do próprio Ultron (não do modelo) dentro de uma jaula, com o ambiente limpo.
     * Não pede permissão: quem chama decide o comando, nunca o modelo.
     */
    public ProcessBuilder sandboxed(Jaula j, Path cwd, List<String> cmd) throws IOException {
        List<String> argv;
        try {
            argv = new ArrayList<>(jail(j, cwd));
        } catch (Blocked e) {
            throw new IOException(e.getMessage());
        }
        argv.addAll(cmd);
        ProcessBuilder pb = new ProcessBuilder(argv);
        cleanEnv(pb);
        return pb;
    }

    /**
     * A jaula sobe? Roda `true` dentro dela (bwrap + Landlock pelo ultron-cela) e confere a saída 0 em até 10 s.
     * Comando do próprio Ultron, sem pedir permissão; o modelo não alcança isto. Falha = jaula fora do ar.
     */
    public boolean check(Jaula j) {
        try {
            Process p = sandboxed(j, Path.of(System.getProperty("java.io.tmpdir")), List.of("true"))
                    .redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.DISCARD).start();
            if (!p.waitFor(10, java.util.concurrent.TimeUnit.SECONDS)) { p.destroyForcibly(); return false; }
            return p.exitValue() == 0;
        } catch (Exception e) {
            return false;
        }
    }

    /** O prefixo que põe um comando na jaula; o chamador só acrescenta o comando. */
    List<String> jail(Jaula j, Path cwd) throws Blocked, IOException {
        if (!Files.isExecutable(cela)) throw new Blocked("sandbox incompleta: falta " + cela + " (rode ./ultron para compilar)");
        boolean app = j == Jaula.APLICATIVO, audio = j == Jaula.AUDIO;
        boolean hasRuntime = runtime != null && Files.isDirectory(Path.of(runtime));
        List<String> b = new ArrayList<>();
        Path wl = null;
        if (app) {
            if (!hasRuntime || System.getenv("WAYLAND_DISPLAY") == null) throw new Blocked("sem sessão Wayland para abrir aplicativos");
            Path dir = Path.of(runtime, "ultron-wl");
            Files.createDirectories(dir);
            Files.setPosixFilePermissions(dir, java.nio.file.attribute.PosixFilePermissions.fromString("rwx------"));
            wl = dir.resolve(java.util.UUID.randomUUID() + ".sock");
            // fora do bwrap: cria o socket Wayland restrito e vive enquanto o app viver
            b.addAll(List.of(cela.toString(), "wayland", wl.toString(), "--"));
        }
        b.addAll(List.of("bwrap", "--dev-bind", "/", "/", "--unshare-pid", "--proc", "/proc", "--new-session",
                "--dev", "/dev"));
        if (!app) b.add("--die-with-parent"); // comandos e a voz morrem com o Ultron
        if (app) { // só a GPU, nada de input, hidraw, uinput...
            b.addAll(List.of("--dev-bind-try", "/dev/dri", "/dev/dri"));
            try (Stream<Path> devs = Files.list(Path.of("/dev"))) {
                for (Path d : devs.filter(d -> d.getFileName().toString().startsWith("nvidia")).sorted().toList()) {
                    b.addAll(List.of("--dev-bind-try", d.toString(), d.toString()));
                }
            }
        }
        if (hasRuntime) {
            b.addAll(List.of("--tmpfs", runtime)); // Hyprland, D-Bus, systemd --user, chaveiro, at-spi, a interface
            if (app) b.addAll(List.of("--bind", wl.toString(), runtime + "/wayland-0", "--setenv", "WAYLAND_DISPLAY", "wayland-0"));
            if (app || audio) b.addAll(List.of("--bind-try", runtime + "/pulse", runtime + "/pulse")); // áudio
        }
        for (String v : SESSION_ENV) b.addAll(List.of("--unsetenv", v));
        if (!app) b.addAll(List.of("--unsetenv", "WAYLAND_DISPLAY"));
        b.addAll(List.of("--chdir", cwd.toString()));
        // 1. pastas acima das protegidas: montadas sobre si mesmas (graváveis, mas não renomeáveis)
        for (Path anc : ancestors()) b.addAll(List.of("--bind", anc.toString(), anc.toString()));
        // 2. protegidas, das mais rasas para as mais fundas
        record Mount(Path path, boolean hide) {}
        List<Mount> mounts = new ArrayList<>();
        readOnly.forEach(p -> mounts.add(new Mount(p, false)));
        hidden.forEach(p -> mounts.add(new Mount(p, true)));
        mounts.sort(Comparator.comparingInt(m -> m.path().getNameCount()));
        for (Mount m : mounts) {
            Path p = m.path();
            if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS)) continue;
            String s = p.toString();
            if (!m.hide()) b.addAll(List.of("--ro-bind", s, s));
            else if (Files.isDirectory(p)) b.addAll(List.of("--tmpfs", s, "--remount-ro", s));
            else b.addAll(List.of("--ro-bind", "/dev/null", s));
        }
        // dentro do bwrap (Landlock proíbe mount, então vem depois): só estes sockets por caminho
        b.addAll(List.of("--", cela.toString(), "trancar", "--socket-ok", "/run/systemd/resolve"));
        if ((app || audio) && hasRuntime) b.addAll(List.of("--socket-ok", runtime));
        if (!audio) { // a jaula do áudio não tem porta TCP nenhuma
            for (int port : TCP_PORTS) b.addAll(List.of("--tcp-ok", String.valueOf(port)));
            for (int port : extraTcpPorts) b.addAll(List.of("--tcp-ok", String.valueOf(port)));
        }
        b.add("--");
        return b;
    }

    /** Pastas da home acima de algo protegido que exista. */
    private Set<Path> ancestors() {
        Set<Path> protectedSet = new HashSet<>(readOnly);
        protectedSet.addAll(hidden);
        TreeSet<Path> out = new TreeSet<>(Comparator.comparingInt(Path::getNameCount).thenComparing(Path::toString));
        for (Path p : protectedSet) {
            if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS) || !p.startsWith(home)) continue;
            for (Path anc = p.getParent(); anc != null && anc.startsWith(home) && !anc.equals(home); anc = anc.getParent()) {
                if (!protectedSet.contains(anc)) out.add(anc);
            }
        }
        return out;
    }

    private Set<Path> absentProtected() {
        Set<Path> out = new LinkedHashSet<>();
        for (Path p : readOnly) if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS)) out.add(p);
        for (Path p : hidden) if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS)) out.add(p);
        return out;
    }

    /** Apaga o que o comando criou em caminhos protegidos que não existiam antes. */
    private String undoCreations(Set<Path> absentBefore) {
        List<String> removed = new ArrayList<>();
        for (Path p : absentBefore) {
            if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS)) continue;
            try {
                deleteTree(p);
                removed.add(p.toString());
            } catch (IOException e) {
                removed.add(p + " (NÃO consegui apagar: " + e.getMessage() + ")");
            }
        }
        if (removed.isEmpty()) return "";
        String msg = "A trava desfez o que o comando criou em área protegida: " + String.join(", ", removed);
        System.err.println("\n[" + msg + "]");
        return "\n[" + msg + "]";
    }

    private static void deleteTree(Path p) throws IOException {
        BasicFileAttributes attrs = Files.readAttributes(p, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (attrs.isDirectory()) {
            try (Stream<Path> children = Files.list(p)) {
                for (Path c : children.toList()) deleteTree(c);
            }
        }
        Files.delete(p); // links são apagados, nunca seguidos
    }

    /** Recusa texto que cite segredos (por caminho absoluto, ~ ou $HOME). */
    private void guardText(String text) throws Blocked {
        String t = text.replace("${HOME}", home.toString()).replace("$HOME", home.toString());
        t = t.replaceAll("(^|[\\s'\"=:])~(?=/|$|[\\s'\"])", "$1" + Matcher.quoteReplacement(home.toString()));
        for (Path p : hidden) {
            String s = p.toString();
            int i = t.indexOf(s);
            while (i >= 0) {
                int end = i + s.length();
                // cita o caminho inteiro (não só um prefixo: ".ssh" não bloqueia ".sshrc")
                if (end == t.length() || "/ \t\n'\";|&)<>*?[{".indexOf(t.charAt(end)) >= 0) {
                    throw new Blocked("cita uma área de credenciais: " + p);
                }
                i = t.indexOf(s, i + 1);
            }
        }
    }

    private static void cleanEnv(ProcessBuilder pb) {
        Map<String, String> env = pb.environment();
        env.keySet().removeIf(k -> {
            String u = k.toUpperCase();
            return u.startsWith("OPENROUTER") || u.startsWith("ULTRON")
                    || u.contains("API_KEY") || u.contains("TOKEN") || u.contains("SECRET") || u.contains("PASSWORD")
                    || u.equals("SSH_AUTH_SOCK") || u.equals("GPG_AGENT_INFO");
        });
    }

    /** Executáveis citados no Exec= de algum atalho .desktop. */
    private Set<String> desktopApps() {
        List<Path> dirs = new ArrayList<>();
        dirs.add(home.resolve(".local/share/applications"));
        dirs.add(home.resolve(".local/share/flatpak/exports/share/applications"));
        String xdg = System.getenv().getOrDefault("XDG_DATA_DIRS", "/usr/local/share:/usr/share");
        for (String d : xdg.split(":")) if (!d.isBlank()) dirs.add(Path.of(d, "applications"));
        Set<String> apps = new HashSet<>();
        for (Path dir : dirs) {
            if (!Files.isDirectory(dir)) continue;
            try (Stream<Path> files = Files.list(dir)) {
                for (Path f : files.filter(x -> x.toString().endsWith(".desktop")).toList()) {
                    for (String line : Files.readAllLines(f, StandardCharsets.UTF_8)) {
                        if (!line.startsWith("Exec=")) continue;
                        String first = execTarget(line.substring(5));
                        if (first != null) apps.add(first);
                    }
                    // apps Flatpak: o id exportado em exports/bin
                    if (dir.toString().contains("flatpak")) apps.add(f.getFileName().toString().replace(".desktop", ""));
                }
            } catch (Exception ignored) {}
        }
        apps.removeAll(INTERPRETERS);
        return apps;
    }

    private static String execTarget(String exec) {
        for (String tok : exec.strip().split("\\s+")) {
            tok = tok.replace("\"", "");
            if (tok.isEmpty() || tok.contains("=")) continue; // VAR=valor
            String name = Path.of(tok).getFileName().toString();
            if (name.equals("env")) continue;
            return name;
        }
        return null;
    }

    private Path expand(String raw) {
        if (raw.equals("~")) return home;
        if (raw.startsWith("~/")) return home.resolve(raw.substring(2)).normalize();
        Path p = Path.of(raw);
        return (p.isAbsolute() ? p : home.resolve(p)).normalize();
    }

    private static Path which(String app) {
        for (String dir : System.getenv().getOrDefault("PATH", "").split(File.pathSeparator)) {
            Path candidate = Path.of(dir, app);
            if (Files.isRegularFile(candidate) && Files.isExecutable(candidate)) return candidate;
        }
        return null;
    }

    private static Path real(Path p) {
        try { return p.toAbsolutePath().normalize().toRealPath(); }
        catch (IOException e) { return p.toAbsolutePath().normalize(); }
    }

    private static String shellQuote(List<String> argv) {
        return argv.stream()
                .map(s -> s.matches("[A-Za-z0-9._/:=@%+,-]+") ? s : "'" + s.replace("'", "'\\''") + "'")
                .collect(Collectors.joining(" "));
    }

    // ------------------------------------------------------------------ JSON schema

    private static void tool(ArrayNode tools, String name, String desc, Map<String, ObjectNode> props, List<String> required) {
        ObjectNode fn = tools.addObject().put("type", "function").putObject("function");
        fn.put("name", name).put("description", desc);
        ObjectNode params = fn.putObject("parameters").put("type", "object");
        params.set("properties", OpenRouter.JSON.valueToTree(new LinkedHashMap<>(props)));
        ArrayNode req = params.putArray("required");
        required.forEach(req::add);
    }

    private static ObjectNode str(String desc) {
        return OpenRouter.JSON.createObjectNode().put("type", "string").put("description", desc);
    }

    private static ObjectNode num(String desc) {
        return OpenRouter.JSON.createObjectNode().put("type", "integer").put("description", desc);
    }

    private static ObjectNode arr(String desc) {
        ObjectNode n = OpenRouter.JSON.createObjectNode().put("type", "array").put("description", desc);
        n.putObject("items").put("type", "string");
        return n;
    }
}
