package ultron.ui;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.ByteBuffer;
import java.nio.channels.Channels;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.HexFormat;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.tools.Proposal;

/**
 * A ponte com a interface (Quickshell, interface/shell.qml): um socket Unix em $XDG_RUNTIME_DIR/ultron/, pasta 0700 e
 * socket 0600, JSON uma mensagem por linha.
 *
 * Quem pode aprovar:
 * - A sandbox das ferramentas monta um XDG_RUNTIME_DIR vazio e o Landlock nega conexão a sockets fora
 *   das pastas liberadas: nada que o Ultron execute alcança este socket.
 * - Mesmo conectado, um cliente só vale depois de mandar o token desta sessão. O token vai só no
 *   ambiente da interface (nunca em argumentos ou arquivos); as sandboxes têm PIDs isolados e não veem
 *   o /proc dele. Só um cliente autenticado por vez; os outros não recebem nada.
 * - Resposta vale só para o pedido aberto (id). Sem resposta no prazo, painel fechado ou erro: negado.
 * - Voz ligada/desligada: quem guarda a escolha é o Java; ao conectar, a interface recebe o estado.
 *
 * Sem interface, tudo aqui vira no-op e o terminal segue sozinho.
 */
public class Mente implements AutoCloseable {
    /** Estados que a interface sabe desenhar. */
    public enum Modo { REPOUSO, PENSANDO, FALANDO, PEDINDO }

    /** Como um pedido terminou no painel. */
    public enum Decisao {
        PERMITIDO("permitido"), NEGADO("negado"), TEMPO("negado: ninguém respondeu a tempo"),
        FECHOU("negado: o painel fechou");
        public final String texto;
        Decisao(String texto) { this.texto = texto; }
    }

    private static final int MAX_LINE = 160;

    /** Uma mente sem tela: para quando não há Wayland, Quickshell ou XDG_RUNTIME_DIR. */
    public static Mente off() { return new Mente(); }

    private final Path socket;
    private final ServerSocketChannel server;
    private final String token;
    private volatile SocketChannel trusted;   // o único cliente autenticado
    private volatile String last;
    private volatile String lastData;
    private final AtomicLong ids = new AtomicLong();
    private volatile long openId = -1;
    private volatile CompletableFuture<Decisao> open;
    private volatile boolean voice;                     // desligada por padrão
    private volatile Consumer<Boolean> onVoice = v -> {};
    private Process ui;

    private Mente() {
        socket = null;
        server = null;
        token = null;
    }

    Mente(Path socket, ServerSocketChannel server, String token) {
        this.socket = socket;
        this.server = server;
        this.token = token;
        Thread.ofVirtual().name("mente-accept").start(this::acceptLoop);
    }

    /** Abre o socket e lança a interface. Qualquer falha devolve off(): o terminal não depende disso. */
    public static Mente start(Path project) {
        String runtime = System.getenv("XDG_RUNTIME_DIR");
        if (runtime == null || System.getenv("WAYLAND_DISPLAY") == null || "0".equals(System.getenv("ULTRON_OVERLAY"))) {
            return off();
        }
        try {
            Mente m = listen(Path.of(runtime, "ultron"));
            m.launch(project.resolve("interface"), m.socket.resolveSibling("interface.log"));
            return m;
        } catch (Exception e) {
            System.err.println("[interface desligada: " + e.getMessage() + "]");
            return off();
        }
    }

    /** Só o servidor, sem lançar a interface (testes). */
    static Mente listen(Path dir) throws IOException {
        Files.createDirectories(dir);
        Files.setPosixFilePermissions(dir, PosixFilePermissions.fromString("rwx------"));
        Path sock = dir.resolve("mente.sock");
        Files.deleteIfExists(sock);
        ServerSocketChannel server = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
        server.bind(UnixDomainSocketAddress.of(sock));
        Files.setPosixFilePermissions(sock, PosixFilePermissions.fromString("rw-------"));
        byte[] raw = new byte[32];
        new SecureRandom().nextBytes(raw);
        return new Mente(sock, server, HexFormat.of().formatHex(raw));
    }

    private void launch(Path config, Path log) {
        try {
            ProcessBuilder pb = new ProcessBuilder("qs", "-p", config.toString())
                    .redirectErrorStream(true)
                    .redirectOutput(ProcessBuilder.Redirect.to(log.toFile()));
            pb.environment().put("ULTRON_MENTE", socket.toString());
            pb.environment().put("ULTRON_TOKEN", token); // só no ambiente do filho
            ui = pb.start();
        } catch (IOException e) {
            System.err.println("[interface não abriu (qs no PATH?): " + e.getMessage() + "]");
        }
    }

    // ------------------------------------------------------------------ conexões

    private void acceptLoop() {
        while (server.isOpen()) {
            try {
                SocketChannel c = server.accept();
                Thread.ofVirtual().name("mente-cliente").start(() -> serve(c));
            } catch (IOException e) {
                if (!server.isOpen()) return;
            }
        }
    }

    private void serve(SocketChannel c) {
        try (c; BufferedReader in = new BufferedReader(new InputStreamReader(Channels.newInputStream(c), StandardCharsets.UTF_8))) {
            String line;
            while ((line = in.readLine()) != null) {
                if (line.length() > 4096) break; // ninguém legítimo manda isso
                JsonNode m;
                try { m = OpenRouter.JSON.readTree(line); } catch (Exception e) { continue; }
                String t = m.path("t").asString("");
                if (t.equals("ola")) {
                    synchronized (this) {
                        if (trusted != null || !sameToken(m.path("token").asString(""))) break; // derruba quem errar
                        trusted = c;
                    }
                    send(c, voiceMessage());
                    if (lastData != null) send(c, lastData);
                    if (last != null) send(c, last);
                } else if (t.equals("voz") && c == trusted) {
                    JsonNode on = m.path("ligada"); // só booleanos; o resto é ignorado
                    if (on.isBoolean() && on.booleanValue() != voice) {
                        voice = on.booleanValue();
                        try { onVoice.accept(voice); } catch (Exception ignored) {}
                    }
                } else if (t.equals("resposta") && c == trusted) {
                    CompletableFuture<Decisao> f = open;
                    if (f != null && m.path("id").asLong(-2) == openId) {
                        JsonNode allow = m.path("permitir"); // só o booleano true aprova
                        f.complete(allow.isBoolean() && allow.booleanValue() ? Decisao.PERMITIDO : Decisao.NEGADO);
                    }
                }
            }
        } catch (IOException ignored) {
        } finally {
            if (trusted == c) {
                trusted = null;
                CompletableFuture<Decisao> f = open;
                if (f != null) f.complete(Decisao.FECHOU);
            }
        }
    }

    private boolean sameToken(String given) {
        return MessageDigest.isEqual(given.getBytes(StandardCharsets.UTF_8), token.getBytes(StandardCharsets.UTF_8));
    }

    /** Há interface (socket aberto), autenticada ou não. */
    public boolean on() { return server != null; }

    /** Há um painel autenticado para decidir. */
    public boolean ready() { return trusted != null; }

    /** A voz: estado inicial (a escolha lembrada) e quem ouve quando o botão muda. */
    public void voice(boolean on, Consumer<Boolean> listener) {
        voice = on;
        onVoice = listener;
        SocketChannel c = trusted;
        if (c != null) send(c, voiceMessage());
    }

    /** A voz está ligada e há interface (o único lugar com o botão de silenciar). */
    public boolean voiceOn() { return voice && trusted != null; }

    private String voiceMessage() {
        return OpenRouter.JSON.createObjectNode().put("t", "voz").put("ligada", voice).toString();
    }

    // ------------------------------------------------------------------ saída

    /** Atualiza o que a mente mostra. line pode ser longo: vai só o fim, que é o que está sendo dito agora. */
    public void state(Modo modo, String line, int memories) {
        if (server == null) return;
        ObjectNode n = OpenRouter.JSON.createObjectNode()
                .put("t", "estado")
                .put("modo", modo.name().toLowerCase())
                .put("fala", tail(line == null ? "" : line))
                .put("memorias", memories);
        last = n.toString();
        SocketChannel c = trusted;
        if (c != null) send(c, last);
    }

    /** O registro da janela (só dados reais; ver Registro). */
    public void data(ObjectNode registro) {
        if (server == null) return;
        lastData = registro.toString();
        SocketChannel c = trusted;
        if (c != null) send(c, lastData);
    }

    /** A voz começou a tocar: o nível do áudio da fala inteira, para a boca da Marota acompanhar. */
    public void voiceEnvelope(int passoMs, double[] niveis) {
        SocketChannel c = trusted;
        if (c == null) return;
        ObjectNode n = OpenRouter.JSON.createObjectNode().put("t", "voz_envelope").put("passo_ms", passoMs);
        var a = n.putArray("niveis");
        for (double v : niveis) a.add(v);
        send(c, n.toString());
    }

    /** Um pedido foi permitido (vem logo depois do fim_pedido). */
    public void passage() {
        SocketChannel c = trusted;
        if (c != null) send(c, "{\"t\":\"passagem\"}");
    }

    /**
     * Mostra o pedido com os botões e espera a decisão. Negado se ninguém responder em timeout, se o
     * painel fechar ou se não houver painel (quem chama deve conferir ready() e usar o terminal antes).
     */
    public Decisao ask(Proposal p, Duration timeout) {
        SocketChannel c = trusted;
        if (c == null) return Decisao.FECHOU;
        long id = ids.incrementAndGet();
        CompletableFuture<Decisao> f = new CompletableFuture<>();
        open = f;
        openId = id;
        ObjectNode n = OpenRouter.JSON.createObjectNode().put("t", "pedido").put("id", id)
                .put("ferramenta", p.tool()).put("motivo", p.why());
        p.exact().forEach(n.putArray("exato")::add);
        send(c, n.toString());
        if (trusted != c) f.complete(Decisao.FECHOU); // a escrita falhou
        Decisao d;
        try {
            d = f.get(timeout.toMillis(), TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            d = Decisao.TEMPO;
        } catch (Exception e) {
            d = Decisao.FECHOU;
        } finally {
            openId = -1;
            open = null;
        }
        SocketChannel now = trusted;
        // o fim do pedido já diz como acabou: é por ele que a Marota escolhe entre "permitido" e "negado"
        if (now != null) send(now, OpenRouter.JSON.createObjectNode().put("t", "fim_pedido").put("id", id)
                .put("permitido", d == Decisao.PERMITIDO).toString());
        return d;
    }

    private void send(SocketChannel c, String json) {
        try {
            ByteBuffer buf = ByteBuffer.wrap((json + "\n").getBytes(StandardCharsets.UTF_8));
            synchronized (c) {
                while (buf.hasRemaining()) c.write(buf);
            }
        } catch (IOException e) {
            try { c.close(); } catch (IOException ignored) {}
            if (trusted == c) {
                trusted = null;
                CompletableFuture<Decisao> f = open;
                if (f != null) f.complete(Decisao.FECHOU);
            }
        }
    }

    /** O fim do texto, cortado num espaço, sem quebras de linha. */
    static String tail(String s) {
        String t = s.replaceAll("\\s+", " ").strip();
        if (t.length() <= MAX_LINE) return t;
        t = t.substring(t.length() - MAX_LINE);
        int sp = t.indexOf(' ');
        return "…" + (sp >= 0 && sp < 40 ? t.substring(sp + 1) : t);
    }

    @Override
    public void close() {
        if (server == null) return;
        CompletableFuture<Decisao> f = open;
        if (f != null) f.complete(Decisao.FECHOU);
        try { server.close(); } catch (IOException ignored) {}
        SocketChannel c = trusted;
        if (c != null) try { c.close(); } catch (IOException ignored) {}
        try { Files.deleteIfExists(socket); } catch (IOException ignored) {}
        if (ui != null) ui.destroy();
    }
}
