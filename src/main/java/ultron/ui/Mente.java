package ultron.ui;

import java.io.IOException;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.ByteBuffer;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;

/**
 * A ponte com o overlay (Quickshell): um socket Unix em $XDG_RUNTIME_DIR/ultron/, pasta 0700 e
 * socket 0600, por onde o Java manda o estado da mente em JSON, uma mensagem por linha.
 *
 * A sandbox das ferramentas monta um XDG_RUNTIME_DIR vazio e o Landlock nega conexão a sockets fora
 * das pastas liberadas: nada que o Ultron execute alcança este socket.
 *
 * Sem overlay, tudo aqui vira no-op e o terminal segue sozinho.
 */
public class Mente implements AutoCloseable {
    /** Estados que o overlay sabe desenhar. */
    public enum Modo { REPOUSO, PENSANDO, FALANDO, PEDINDO }

    private static final int MAX_LINE = 160;

    /** Uma mente sem tela: para quando não há Wayland, Quickshell ou XDG_RUNTIME_DIR. */
    public static Mente off() { return new Mente(); }

    private final Path socket;
    private final ServerSocketChannel server;
    private final List<SocketChannel> clients = new CopyOnWriteArrayList<>();
    private volatile String last;
    private Process overlay;

    private Mente() {
        socket = null;
        server = null;
    }

    private Mente(Path socket, ServerSocketChannel server) {
        this.socket = socket;
        this.server = server;
        Thread.ofVirtual().name("mente-accept").start(this::acceptLoop);
    }

    /** Abre o socket e lança o overlay. Qualquer falha devolve off(): o terminal não depende disso. */
    public static Mente start(Path project) {
        String runtime = System.getenv("XDG_RUNTIME_DIR");
        if (runtime == null || System.getenv("WAYLAND_DISPLAY") == null || "0".equals(System.getenv("ULTRON_OVERLAY"))) {
            return off();
        }
        try {
            Path dir = Path.of(runtime, "ultron");
            Files.createDirectories(dir);
            Files.setPosixFilePermissions(dir, PosixFilePermissions.fromString("rwx------"));
            Path sock = dir.resolve("mente.sock");
            Files.deleteIfExists(sock);
            ServerSocketChannel server = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
            server.bind(UnixDomainSocketAddress.of(sock));
            Files.setPosixFilePermissions(sock, PosixFilePermissions.fromString("rw-------"));
            Mente m = new Mente(sock, server);
            m.launch(project.resolve("overlay"), dir.resolve("overlay.log"));
            return m;
        } catch (Exception e) {
            System.err.println("[overlay desligado: " + e.getMessage() + "]");
            return off();
        }
    }

    private void launch(Path config, Path log) {
        try {
            ProcessBuilder pb = new ProcessBuilder("qs", "-p", config.toString())
                    .redirectErrorStream(true)
                    .redirectOutput(ProcessBuilder.Redirect.to(log.toFile()));
            pb.environment().put("ULTRON_MENTE", socket.toString());
            overlay = pb.start();
        } catch (IOException e) {
            System.err.println("[overlay não abriu (qs no PATH?): " + e.getMessage() + "]");
        }
    }

    private void acceptLoop() {
        while (server.isOpen()) {
            try {
                SocketChannel c = server.accept();
                clients.add(c);
                if (last != null) send(c, last);
            } catch (IOException e) {
                if (!server.isOpen()) return;
            }
        }
    }

    public boolean on() { return server != null; }

    /** Atualiza o que a mente mostra. line pode ser longo: vai só o fim, que é o que está sendo dito agora. */
    public void state(Modo modo, String line, int memories) {
        if (server == null) return;
        ObjectNode n = OpenRouter.JSON.createObjectNode()
                .put("t", "estado")
                .put("modo", modo.name().toLowerCase())
                .put("fala", tail(line == null ? "" : line))
                .put("memorias", memories);
        last = n.toString();
        for (SocketChannel c : clients) send(c, last);
    }

    private void send(SocketChannel c, String json) {
        try {
            ByteBuffer buf = ByteBuffer.wrap((json + "\n").getBytes(StandardCharsets.UTF_8));
            synchronized (c) {
                while (buf.hasRemaining()) c.write(buf);
            }
        } catch (IOException e) {
            clients.remove(c);
            try { c.close(); } catch (IOException ignored) {}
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
        try { server.close(); } catch (IOException ignored) {}
        for (SocketChannel c : clients) try { c.close(); } catch (IOException ignored) {}
        try { Files.deleteIfExists(socket); } catch (IOException ignored) {}
        if (overlay != null) overlay.destroy();
    }
}
