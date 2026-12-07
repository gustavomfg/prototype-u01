package ultron;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.llm.OpenRouter.Reply;
import ultron.llm.OpenRouter.ToolCall;
import ultron.memory.Digest;
import ultron.memory.Memory;
import ultron.mind.Context;
import ultron.mind.Reflection;
import ultron.ui.Entradas;
import ultron.ui.Mente;
import ultron.ui.PanelApprover;
import ultron.ui.Registro;
import ultron.ui.Voz;
import ultron.ui.Mente.Modo;
import ultron.tools.Approver;
import ultron.tools.Gate;
import ultron.tools.TerminalApprover;

/**
 * Conversa pela janela (interface/shell.qml) ou pelo terminal, com memória persistente e ferramentas sob
 * trava. As duas entradas caem na mesma fila (Entradas) e passam pelo mesmo turno; o terminal é a reserva.
 */
public final class Main {
    // Paleta do design "Mente": osso sobre vinho; âmbar reservado para alertas/permissões.
    private static final String BONE = "\u001b[38;2;233;220;201m";
    private static final String DIM = "\u001b[38;2;140;120;110m";
    private static final String AMBER = "\u001b[38;2;255;176;32m";
    private static final String RESET = "\u001b[0m";

    private static final int MAX_TURNS = 40;      // mensagens da conversa atual mantidas no contexto
    private static final int MAX_TOOL_ROUNDS = 6; // ações encadeadas por fala de Gustavo
    private static final String COMMANDS = "/sair /memoria /lembrar /esquecer <n> /refletir /reflexoes [n] "
            + "/reverter <n> /limpar /modelo <id>";

    // A tela (interface) e de onde ela tira os dados. Sem interface, show() e showData() não fazem nada.
    private static Mente mente = Mente.off();
    private static Memory memoryForFace;
    private static OpenRouter llmForFace;
    private static Voz voz;
    private static volatile java.util.Map<Gate.Jaula, Boolean> jails; // teste das jaulas ao iniciar
    private static volatile boolean windowGone;   // a janela não subiu ou caiu
    private static StringBuilder said;            // saída do comando em curso, para ir inteira ao chat

    /** A resposta vai ser falada: voz ligada no botão, interface conectada e o ambiente da voz instalado. */
    private static boolean aloud() {
        return voz != null && mente.voiceOn() && voz.available();
    }

    /** Fala (ou só mostra) a resposta. Só o texto dele chega aqui; resultado de ferramenta nunca. */
    private static void answer(String reply) {
        if (reply.isBlank() || !aloud()) { show(Modo.REPOUSO, reply); return; }
        voz.say(reply, new Voz.Tela() {
            public void falando(String dito) { show(Modo.FALANDO, dito); }
            public void fim(String texto) { show(Modo.REPOUSO, texto); }
            public void envelope(int passoMs, double[] niveis) { mente.voiceEnvelope(passoMs, niveis); }
        });
    }

    /** Atualiza o registro da janela com os números do banco agora. */
    private static void showData() {
        if (!mente.on() || memoryForFace == null) return;
        try {
            mente.data(Registro.build(memoryForFace, llmForFace.model(), jails));
        } catch (Exception ignored) {}
    }

    /** Guarda a decisão de uma permissão (para o registro do dia) e atualiza a tela. */
    private static void decided(String tool, String outcome) {
        try { if (memoryForFace != null) memoryForFace.recordDecision(tool, outcome); } catch (Exception ignored) {}
        showData();
    }

    private static void show(Modo modo, String line) {
        int n = 0;
        try { if (memoryForFace != null) n = memoryForFace.count(); } catch (Exception ignored) {}
        mente.state(modo, line, n);
    }

    public static void main(String[] args) throws Exception {
        Config cfg = Config.load();
        String key = cfg.get("OPENROUTER_API_KEY", null);
        if (key == null) {
            System.err.println(AMBER + "Sem OPENROUTER_API_KEY." + RESET);
            System.err.println("Defina no ambiente ou em " + Config.ENV_FILE + ":");
            System.err.println("  OPENROUTER_API_KEY=sk-or-...");
            System.exit(1);
        }

        Path project = projectRoot();
        String identity = Files.readString(project.resolve(cfg.get("ULTRON_IDENTITY", "identity/ultron.md")));
        OpenRouter llm = new OpenRouter(key, cfg.get("ULTRON_MODEL", "anthropic/claude-sonnet-5.5"));
        Path dbPath = Path.of(cfg.get("ULTRON_DB", Config.DATA.resolve("ultron.db").toString()));

        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        // Terminal e janela numa fila só. Só esta fila lê o terminal; a resposta de um pedido no terminal
        // sai dela também (terminalAnswer), e mensagem da janela nunca chega lá.
        Entradas entradas = new Entradas(in, () -> mente.ready() || (mente.on() && !windowGone));
        entradas.warner(why -> System.out.println(RESET + "\n" + AMBER + "[" + why
                + ": a conversa segue aqui no terminal]" + RESET));
        entradas.onQueued(e -> mente.chat("voce", e.texto())); // aparece no chat já, mesmo se for esperar na fila
        // Áreas que nenhuma ferramenta altera: o próprio código (inclui a trava e o script), a memória, a chave.
        Approver terminal = new TerminalApprover(entradas::terminalAnswer);
        // Com o painel aberto, decidem os botões dele; sem painel, o terminal.
        Approver approver = p -> {
            show(Modo.PEDINDO, p.why());
            try {
                boolean ok = new PanelApprover(mente, terminal).approve(p);
                decided(p.tool(), ok ? "permitido" : "negado");
                if (ok) mente.passage(); // o único momento em que ele atravessa
                return ok;
            } finally {
                show(Modo.PENSANDO, "");
            }
        };
        Gate gate = new Gate(approver, project.resolve("target/native/ultron-cela"),
                List.of(project, Config.DATA, dbPath.toAbsolutePath().getParent()),
                List.of(Config.HOME));
        gate.extraTcpPorts(cfg.get("ULTRON_PORTAS_TCP", ""));
        ArrayNode toolDefs = gate.definitions();

        try (Memory memory = new Memory(dbPath); Mente face = Mente.start(project);
             Voz speech = new Voz(project, gate, Config.DATA.resolve("voz.log"))) {
            mente = face;
            // só o cliente autenticado chega aqui (a Mente confere); vira fala na fila, nunca resposta de pedido
            face.messages(entradas::fromWindow);
            face.drops(() -> { windowGone = true; entradas.windowLost("a janela caiu"); });
            if (face.on()) {
                Thread.ofVirtual().start(() -> {
                    try { Thread.sleep(10_000); } catch (InterruptedException e) { return; }
                    if (!face.everReady()) { windowGone = true; entradas.windowLost("a janela não abriu"); }
                });
            }
            memoryForFace = memory;
            llmForFace = llm;
            voz = speech;
            // a voz começa desligada; depois vale a última escolha feita no botão
            mente.voice("1".equals(memory.meta("voz")), on -> {
                try { memory.meta("voz", on ? "1" : "0"); } catch (Exception ignored) {}
                if (!on) speech.silence();
            });
            llm.counter(purpose -> { memory.countRequest(purpose); showData(); }); // requisições ao modelo
            show(Modo.REPOUSO, "");
            showData();
            // as jaulas sobem? (um `true` em cada; o painel CONTENÇÃO só diz ATIVA depois disto)
            Thread.ofVirtual().start(() -> {
                var m = new java.util.EnumMap<Gate.Jaula, Boolean>(Gate.Jaula.class);
                for (Gate.Jaula j : Gate.Jaula.values()) m.put(j, gate.check(j));
                jails = m;
                if (m.containsValue(false)) System.out.println(AMBER + "[jaula fora do ar: " + m + "]" + RESET);
                showData();
            });
            Context context = new Context(identity, memory);
            Digest digest = new Digest(memory, llm);
            Reflection reflection = new Reflection(memory, msgs -> llm.complete(msgs, "reflexão"), identity);
            // Sobras de sessões encerradas à força; depois, reflete se estiver na hora.
            digest.maybeInBackground(true, reflection::maybe);

            List<ObjectNode> history = new ArrayList<>();
            seedChat(memory);

            Memory.Reflection view = memory.currentReflection();
            System.out.println(DIM + "ultron · " + llm.model() + " · " + memory.count() + " memórias · "
                    + (view == null ? "sem reflexão" : "reflexão #" + view.id()) + " · " + COMMANDS + RESET);
            System.out.println();

            while (true) {
                boolean prompted = entradas.idle();
                if (prompted) {
                    System.out.print(DIM + "› " + RESET);
                    System.out.flush();
                }
                Entradas.Entrada in1 = entradas.next();
                if (in1 == null) break;                    // nem terminal nem janela
                String line = in1.texto();
                if (in1.origem() == Entradas.Origem.JANELA) { // o terminal fica com o registro inteiro
                    System.out.println((prompted ? "" : DIM + "› " + RESET) + line + DIM + "  · janela" + RESET);
                }
                if (line.equals("/sair")) break;

                if (line.startsWith("/")) {
                    said = new StringBuilder();
                    try {
                        command(line, llm, memory, digest, reflection, history);
                    } finally {
                        if (!said.isEmpty()) mente.chat("sistema", said.toString().stripTrailing());
                        said = null;
                        showData(); // memórias, reflexões e modelo podem ter mudado (os botões do REGISTRO)
                    }
                    continue;
                }

                speech.stop(); // Gustavo falou: a fala anterior para
                gate.newTurn(); // releituras de arquivo voltam a valer
                int mark = history.size();
                history.add(OpenRouter.msg("user", line));
                memory.addMessage("user", line);
                try {
                    String reply = respond(llm, context, gate, toolDefs, memory, history);
                    memory.addMessage("assistant", reply);
                    showData();
                    answer(reply);
                } catch (Exception e) {
                    while (history.size() > mark + 1) history.removeLast(); // descarta a rodada quebrada
                    System.out.print(RESET + AMBER + "\n[falha: " + e.getMessage() + "]");
                    mente.chat("sistema", "falha: " + e.getMessage());
                    show(Modo.REPOUSO, "");
                }
                System.out.println(RESET + "\n");
                trim(history);
                digest.maybeInBackground(false, reflection::maybe);
            }

            speech.stop();
            System.out.println(DIM + "guardando o que importa…" + RESET);
            int added = digestNow(digest);
            System.out.println(DIM + (added > 0 ? "+" + added + " memórias. " : "") + "…" + RESET);
        }
    }

    /** Uma fala de Gustavo pode virar várias idas e vindas: o modelo pede ação, a trava decide, ele continua. */
    private static String respond(OpenRouter llm, Context context, Gate gate, ArrayNode toolDefs,
                                  Memory memory, List<ObjectNode> history) throws Exception {
        StringBuilder said = new StringBuilder();
        for (int round = 0; round <= MAX_TOOL_ROUNDS; round++) {
            List<ObjectNode> convo = new ArrayList<>();
            convo.add(OpenRouter.msg("system", context.system()));
            convo.addAll(history);

            boolean toolsAllowed = round < MAX_TOOL_ROUNDS;
            show(Modo.PENSANDO, "");
            StringBuilder spoken = new StringBuilder();
            boolean aloud = aloud(); // com voz, "falando" só enquanto o áudio toca
            long[] bubble = {0};     // a fala no chat nasce no primeiro pedaço
            System.out.print(BONE);
            Reply reply;
            try {
                reply = llm.stream(convo, toolsAllowed ? toolDefs : null, piece -> {
                    System.out.print(piece);
                    System.out.flush();
                    if (bubble[0] == 0) bubble[0] = mente.chatLive("ultron");
                    mente.chunk(bubble[0], piece);
                    spoken.append(piece);
                    if (!aloud) show(Modo.FALANDO, spoken.toString());
                });
            } finally {
                mente.end(bubble[0]);
            }
            System.out.print(RESET);
            history.add(reply.asMessage());
            if (!reply.content().isBlank()) said.append(said.isEmpty() ? "" : "\n").append(reply.content());
            if (reply.toolCalls().isEmpty()) return said.toString();

            for (ToolCall call : reply.toolCalls()) {
                JsonNode callArgs;
                try {
                    callArgs = OpenRouter.JSON.readTree(call.arguments());
                } catch (Exception e) {
                    history.add(OpenRouter.toolResult(call.id(), "Argumentos inválidos (JSON quebrado)."));
                    continue;
                }
                String result = gate.handle(call.name(), callArgs);
                history.add(OpenRouter.toolResult(call.id(), result));
                memory.addMessage("event", call.name() + " " + callArgs + " → " + firstLine(result));
                mente.chat("evento", call.name() + " → " + firstLine(result));
                if (result.startsWith("Bloqueado")) decided(call.name(), "barrado");
                else showData();
                if (result.startsWith("Bloqueado")) System.out.println(AMBER + "\n[" + result + "]" + RESET);
            }
            System.out.println();
        }
        return said.toString();
    }

    /** Corta o histórico pelo começo, sem deixar resposta de ferramenta órfã. */
    private static void trim(List<ObjectNode> history) {
        while (history.size() > MAX_TURNS
                || (!history.isEmpty() && !history.getFirst().path("role").asString().equals("user"))) {
            history.removeFirst();
        }
    }

    private static void command(String line, OpenRouter llm, Memory memory, Digest digest, Reflection reflection,
                                List<ObjectNode> history) throws Exception {
        String[] parts = line.split("\\s+", 2);
        String arg = parts.length > 1 ? parts[1].strip() : "";
        switch (parts[0]) {
            case "/limpar" -> {
                history.clear();
                mente.clearChat();
                say("(conversa atual esquecida; memórias intactas)");
            }
            case "/modelo" -> { if (!arg.isEmpty()) llm.model(arg); say("modelo: " + llm.model()); }
            case "/memoria" -> {
                var all = memory.recollections(Integer.MAX_VALUE);
                if (all.isEmpty()) say("(nenhuma memória)");
                for (var r : all) say(String.format("%4d  %-7s %s", r.id(), r.kind(), r.content()));
            }
            case "/lembrar" -> {
                say("digerindo…");
                int n = digestNow(digest);
                say(n > 0 ? "+" + n + " memórias" : "nada novo para guardar");
            }
            case "/esquecer" -> {
                try {
                    say(memory.forget(Long.parseLong(arg)) ? "esquecido." : "não existe.");
                } catch (NumberFormatException e) {
                    say("uso: /esquecer <número>  (veja /memoria)");
                }
            }
            case "/refletir" -> {
                say("relendo memórias…");
                try {
                    Memory.Reflection r = reflection.run(true);
                    if (r == null) { // já havia uma em segundo plano: espera por ela em vez de gastar outra requisição
                        while (reflection.running()) Thread.sleep(200);
                        r = memory.currentReflection();
                    }
                    if (r == null) say("não deu para refletir agora."); else show(r, true);
                } catch (Exception e) {
                    warn("[reflexão: " + e.getMessage() + "]");
                }
            }
            case "/reflexoes" -> {
                if (!arg.isEmpty()) {
                    Long id = number(arg, "uso: /reflexoes [número]");
                    if (id == null) break;
                    Memory.Reflection r = memory.reflection(id);
                    Memory.Reflection cur = memory.currentReflection();
                    if (r == null) say("não existe."); else show(r, cur != null && cur.id() == r.id());
                    break;
                }
                var all = memory.reflections();
                if (all.isEmpty()) { say("(nenhuma reflexão ainda; /refletir para a primeira)"); break; }
                for (var r : all) {
                    say(String.format("%4d  %s  %s%s", r.id(), r.at().replace('T', ' '), r.origin(),
                            r.id() == all.getLast().id() ? "  ← atual" : ""));
                }
                System.out.println();
                show(all.getLast(), true);
            }
            case "/reverter" -> {
                Long id = number(arg, "uso: /reverter <número>  (veja /reflexoes)");
                if (id == null) break;
                Memory.Reflection r = reflection.revert(id);
                if (r == null) say("não existe.");
                else say("de volta ao que pensava em #" + id + " (gravado como #" + r.id() + "; nada foi apagado)");
            }
            default -> say("comandos: " + COMMANDS);
        }
        System.out.println();
    }

    private static void show(Memory.Reflection r, boolean current) {
        say("#" + r.id() + " · " + r.at().replace('T', ' ') + " · " + r.origin() + (current ? " · em vigor" : ""));
        say("Gustavo: " + r.gustavo());
        say("Mundo:   " + r.world());
        say("Eu:      " + r.self());
    }

    private static Long number(String arg, String usage) {
        try {
            return Long.parseLong(arg.replace("#", ""));
        } catch (NumberFormatException e) {
            say(usage);
            return null;
        }
    }

    /** Digere agora, esperando uma digestão em segundo plano terminar se houver. */
    private static int digestNow(Digest digest) {
        try {
            int n;
            while ((n = digest.run(true)) == -1) Thread.sleep(200);
            return n;
        } catch (Exception e) {
            warn("[memória: " + e.getMessage() + "]");
            return 0;
        }
    }

    /** A raiz do projeto: a pasta acima de target/ultron.jar (ou a pasta atual, rodando de outro jeito). */
    private static Path projectRoot() {
        try {
            Path jar = Path.of(Main.class.getProtectionDomain().getCodeSource().getLocation().toURI());
            if (jar.getParent() != null && jar.getParent().getFileName().toString().equals("target")) {
                return jar.getParent().getParent();
            }
        } catch (Exception ignored) {}
        return Path.of("").toAbsolutePath();
    }

    private static String firstLine(String s) {
        int nl = s.indexOf('\n');
        String first = nl < 0 ? s : s.substring(0, nl);
        return first.length() > 200 ? first.substring(0, 200) + "…" : first;
    }

    /** Saída de comando: no terminal e, juntada, no chat da janela (uma fala de sistema por comando). */
    private static void say(String s) {
        System.out.println(DIM + s + RESET);
        if (said != null) said.append(s).append('\n');
    }

    private static void warn(String s) {
        System.out.println(AMBER + s + RESET);
        if (said != null) said.append(s).append('\n');
    }

    /** O fim das conversas anteriores no chat, para a janela não abrir em branco depois de reiniciar. */
    private static void seedChat(Memory memory) {
        if (!mente.on()) return;
        try {
            List<Memory.Msg> tail = memory.previousTail(12);
            for (Memory.Msg m : tail) {
                String quem = switch (m.role()) {
                    case "user" -> "voce";
                    case "assistant" -> "ultron";
                    default -> "evento";
                };
                if (!m.content().isBlank()) mente.chat(quem, m.content());
            }
            if (!tail.isEmpty()) mente.chat("sistema", "— acima, o fim da conversa anterior —");
        } catch (Exception ignored) {}
    }
}
