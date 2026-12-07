package ultron.ui;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.ByteBuffer;
import java.nio.channels.Channels;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.List;
import java.util.concurrent.CompletableFuture;

import ultron.tools.Proposal;

/** O protocolo do painel sem o Quickshell: quem pode decidir e o que conta como negado. */
public class Painel {
    static int ok = 0;
    static void check(boolean c, String m) {
        if (!c) throw new AssertionError("FALHOU: " + m);
        ok++;
        System.out.println("ok  " + m);
    }

    static Mente mente;
    static Path sock;
    static String token;
    static final Proposal P = new Proposal("rodar_comando", "teste", List.of("$ true"));

    static SocketChannel connect() throws Exception {
        SocketChannel c = SocketChannel.open(StandardProtocolFamily.UNIX);
        c.connect(UnixDomainSocketAddress.of(sock));
        return c;
    }
    static void say(SocketChannel c, String json) throws Exception {
        c.write(ByteBuffer.wrap((json + "\n").getBytes(StandardCharsets.UTF_8)));
    }
    static BufferedReader reader(SocketChannel c) {
        return new BufferedReader(new InputStreamReader(Channels.newInputStream(c), StandardCharsets.UTF_8));
    }
    /** A próxima linha de um tipo (pulando as outras). */
    static String next(BufferedReader in, String tipo) throws Exception {
        String l;
        while ((l = in.readLine()) != null) if (l.contains("\"t\":\"" + tipo + "\"")) return l;
        return "";
    }

    /** Espera o pedido chegar ao cliente e devolve o id dele. */
    static long pedido(BufferedReader in) throws Exception {
        String l;
        while ((l = in.readLine()) != null) if (l.contains("\"pedido\"")) return Long.parseLong(l.replaceAll(".*\"id\":(\\d+).*", "$1"));
        return -1;
    }
    static void waitFor(java.util.function.BooleanSupplier cond) throws Exception {
        for (int i = 0; i < 100 && !cond.getAsBoolean(); i++) Thread.sleep(20);
    }

    public static void main(String[] a) throws Exception {
        Path dir = Files.createTempDirectory(Path.of(System.getenv("XDG_RUNTIME_DIR")), "ultron-painel-");
        var listen = Mente.class.getDeclaredMethod("listen", Path.class);
        listen.setAccessible(true);
        mente = (Mente) listen.invoke(null, dir);
        sock = dir.resolve("mente.sock");
        var tf = Mente.class.getDeclaredField("token");
        tf.setAccessible(true);
        token = (String) tf.get(mente);

        check(Files.getPosixFilePermissions(dir).toString().equals("[OWNER_READ, OWNER_WRITE, OWNER_EXECUTE]"), "pasta do socket 0700");
        check(Files.getPosixFilePermissions(sock).toString().equals("[OWNER_READ, OWNER_WRITE]"), "socket 0600");
        check(token.matches("[0-9a-f]{64}"), "token de 256 bits");

        check(mente.ask(P, Duration.ofSeconds(1)) == Mente.Decisao.FECHOU, "sem painel: negado na hora");

        SocketChannel anon = connect();
        Thread.sleep(100);
        check(!mente.ready(), "conectar sem token não basta");
        SocketChannel wrong = connect();
        say(wrong, "{\"t\":\"ola\",\"token\":\"" + "0".repeat(64) + "\"}");
        Thread.sleep(100);
        check(!mente.ready() && reader(wrong).readLine() == null, "token errado: conexão derrubada");

        // a voz: a escolha lembrada vai para o painel logo depois do olá
        java.util.List<Boolean> changes = new java.util.concurrent.CopyOnWriteArrayList<>();
        mente.voice(true, changes::add);
        say(anon, "{\"t\":\"voz\",\"ligada\":false}");
        Thread.sleep(100);
        check(changes.isEmpty(), "cliente sem token não liga nem desliga a voz");

        SocketChannel panel = connect();
        say(panel, "{\"t\":\"ola\",\"token\":\"" + token + "\"}");
        waitFor(mente::ready);
        check(mente.ready(), "token certo: painel autenticado");
        BufferedReader in = reader(panel);
        check(in.readLine().equals("{\"t\":\"voz\",\"ligada\":true}"), "depois do olá o painel recebe a voz lembrada");
        check(mente.voiceOn(), "voz ligada com painel conectado");
        say(panel, "{\"t\":\"voz\",\"ligada\":\"nao\"}");
        say(panel, "{\"t\":\"voz\",\"ligada\":false}");
        waitFor(() -> !changes.isEmpty());
        check(changes.equals(java.util.List.of(false)) && !mente.voiceOn(), "o botão do painel desliga a voz (só booleano vale)");
        SocketChannel second = connect();
        say(second, "{\"t\":\"ola\",\"token\":\"" + token + "\"}");
        check(reader(second).readLine() == null, "segundo painel com o mesmo token é recusado");

        // permitido
        var f1 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(5)));
        long id = pedido(in);
        say(panel, "{\"t\":\"resposta\",\"id\":" + id + ",\"permitir\":true}");
        check(f1.get() == Mente.Decisao.PERMITIDO, "Permitir no painel: permitido");
        check(next(in, "fim_pedido").contains("\"permitido\":true"), "o fim do pedido diz que passou (a janela reage com \"permitido\")");
        // negado
        var f2 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(5)));
        id = pedido(in);
        say(panel, "{\"t\":\"resposta\",\"id\":" + id + ",\"permitir\":false}");
        check(f2.get() == Mente.Decisao.NEGADO, "Negar no painel: negado");
        check(next(in, "fim_pedido").contains("\"permitido\":false"), "o fim do pedido diz que foi negado");
        mente.voiceEnvelope(40, new double[] {0, 0.5, 1});
        check(next(in, "voz_envelope").equals("{\"t\":\"voz_envelope\",\"passo_ms\":40,\"niveis\":[0.0,0.5,1.0]}"),
                "o envelope da voz chega como números, nada mais");
        // quem não se autenticou não decide, nem acertando o id
        var f3 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofMillis(800)));
        id = pedido(in);
        say(anon, "{\"t\":\"resposta\",\"id\":" + id + ",\"permitir\":true}");
        say(panel, "{\"t\":\"resposta\",\"id\":" + (id - 1) + ",\"permitir\":true}");
        check(f3.get() == Mente.Decisao.TEMPO, "resposta de cliente sem token ou de pedido antigo é ignorada; sem resposta, nega");
        // resposta atrasada não vale para o próximo pedido
        var f4 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofMillis(800)));
        long id4 = pedido(in);
        say(panel, "{\"t\":\"resposta\",\"id\":" + id + ",\"permitir\":true}");
        check(f4.get() == Mente.Decisao.TEMPO && id4 != id, "resposta atrasada não aprova o pedido seguinte");
        // permitir sem campo booleano
        var f5 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(5)));
        id = pedido(in);
        say(panel, "{\"t\":\"resposta\",\"id\":" + id + ",\"permitir\":\"sim\"}");
        check(f5.get() == Mente.Decisao.NEGADO, "resposta malformada conta como negado");
        // painel fecha no meio do pedido
        var f6 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(5)));
        pedido(in);
        panel.close();
        check(f6.get() == Mente.Decisao.FECHOU, "painel fechou no meio: negado");
        waitFor(() -> !mente.ready());
        check(!mente.ready(), "depois de fechar, ninguém está autenticado");
        mente.voice(true, v -> {});
        check(!mente.voiceOn(), "sem painel não há voz (não haveria como silenciar)");

        anon.close();
        mente.close();
        check(!Files.exists(sock), "socket apagado ao sair");
        Files.deleteIfExists(dir);
        System.out.println("\n" + ok + " verificações do painel");
    }
}
