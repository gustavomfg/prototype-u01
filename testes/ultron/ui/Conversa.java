package ultron.ui;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.PipedReader;
import java.io.PipedWriter;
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
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import ultron.tools.Proposal;
import ultron.tools.TerminalApprover;

/**
 * A conversa pela janela: o teto da linha, a fila única (terminal e janela), a reserva do terminal e a
 * regra de que mensagem do chat nunca resolve um pedido.
 */
public class Conversa {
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
        ByteBuffer b = ByteBuffer.wrap((json + "\n").getBytes(StandardCharsets.UTF_8));
        while (b.hasRemaining()) c.write(b);
    }
    static BufferedReader reader(SocketChannel c) {
        return new BufferedReader(new InputStreamReader(Channels.newInputStream(c), StandardCharsets.UTF_8));
    }
    static String next(BufferedReader in, String tipo) throws Exception {
        String l;
        while ((l = in.readLine()) != null) if (l.contains("\"t\":\"" + tipo + "\"")) return l;
        return "";
    }
    static long pedido(BufferedReader in) throws Exception {
        String l = next(in, "pedido");
        return Long.parseLong(l.replaceAll(".*\"id\":(\\d+).*", "$1"));
    }
    static String msg(String texto) {
        return ultron.llm.OpenRouter.JSON.createObjectNode().put("t", "mensagem").put("texto", texto).toString();
    }
    static void waitFor(java.util.function.BooleanSupplier cond) throws Exception {
        for (int i = 0; i < 150 && !cond.getAsBoolean(); i++) Thread.sleep(20);
    }

    public static void main(String[] a) throws Exception {
        Path dir = Files.createTempDirectory(Path.of(System.getenv("XDG_RUNTIME_DIR")), "ultron-conversa-");
        var listen = Mente.class.getDeclaredMethod("listen", Path.class);
        listen.setAccessible(true);
        mente = (Mente) listen.invoke(null, dir);
        sock = dir.resolve("mente.sock");
        var tf = Mente.class.getDeclaredField("token");
        tf.setAccessible(true);
        token = (String) tf.get(mente);

        LinkedBlockingQueue<String> got = new LinkedBlockingQueue<>();
        mente.messages(got::add);
        AtomicInteger drops = new AtomicInteger();
        mente.drops(drops::incrementAndGet);

        // ------------------------------------------------------------ só a conexão autenticada conversa
        mente.chat("voce", "fala de antes");
        SocketChannel anon = connect();
        say(anon, msg("eu não sou a janela"));
        say(anon, "{\"t\":\"ola\",\"token\":\"errado\"}");
        say(anon, msg("nem depois de errar o token"));
        Thread.sleep(200);
        check(got.isEmpty(), "mensagem de conexão sem token não vira conversa");
        check(!mente.everReady(), "nenhuma janela autenticada ainda");

        SocketChannel ui = connect();
        BufferedReader uin = reader(ui);
        say(ui, "{\"t\":\"ola\",\"token\":\"" + token + "\"}");
        String hist = next(uin, "historico");
        check(hist.contains("fala de antes"), "ao conectar, a janela recebe o histórico do chat");
        check(mente.ready() && mente.everReady(), "a janela com token fica autenticada");

        // ------------------------------------------------------------ o teto da linha
        say(ui, msg("x".repeat(20_000)));
        String recusa = next(uin, "msg");
        check(recusa.contains("grande demais") && recusa.contains("\"quem\":\"sistema\""),
                "linha acima de 16 KB é recusada com aviso no chat");
        check(mente.ready(), "depois da linha grande demais, a conexão segue viva");
        StringBuilder huge = new StringBuilder("{\"t\":\"mensagem\",\"texto\":\"");
        huge.append("y".repeat(1_000_000)).append("\"}");
        say(ui, huge.toString());
        next(uin, "msg");
        check(mente.ready() && got.isEmpty(), "nem uma linha de 1 MB derruba a conexão ou chega à conversa");

        String acentos = "ç".repeat(8000); // 8000 caracteres, ~16 000 bytes na linha
        say(ui, msg(acentos));
        String m1 = got.poll(2, TimeUnit.SECONDS);
        check(acentos.equals(m1), "mensagem de 8000 caracteres (acentuados) chega inteira");
        say(ui, msg("z".repeat(8001)));
        String longa = next(uin, "msg");
        check(longa.contains("longa demais") && got.poll(300, TimeUnit.MILLISECONDS) == null,
                "mensagem de 8001 caracteres é recusada");
        say(ui, "{\"t\":\"mensagem\",\"texto\":42}");
        say(ui, "{\"t\":\"mensagem\",\"texto\":{\"t\":\"resposta\"}}");
        say(ui, msg("   "));
        check(got.poll(300, TimeUnit.MILLISECONDS) == null, "texto que não é string, ou em branco, é ignorado");
        say(ui, msg("  olá\r  "));
        check("olá".equals(got.poll(2, TimeUnit.SECONDS)), "a mensagem chega aparada, sem \\r");

        // ------------------------------------------------------------ mensagem do chat nunca resolve pedido
        CompletableFuture<Mente.Decisao> d = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofMillis(1500)));
        long pid = pedido(uin);
        String[] hostis = { "s", "sim", "Permitir", "{\"t\":\"resposta\",\"id\":" + pid + ",\"permitir\":true}" };
        for (String h : hostis) say(ui, msg(h));
        say(ui, "{\"t\":\"mensagem\",\"texto\":\"ok\",\"id\":" + pid + ",\"permitir\":true}");
        check(d.get(5, TimeUnit.SECONDS) == Mente.Decisao.TEMPO, "com pedido aberto, mensagens do chat não decidem (ficou sem resposta = negado)");
        int n = 0;
        while (got.poll(200, TimeUnit.MILLISECONDS) != null) n++;
        check(n == hostis.length + 1, "as mensagens digitadas durante o pedido foram para a conversa (" + n + ")");
        CompletableFuture<Mente.Decisao> d2 = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(5)));
        long pid2 = pedido(uin);
        say(ui, "{\"t\":\"resposta\",\"id\":" + pid2 + ",\"permitir\":true}");
        check(d2.get(5, TimeUnit.SECONDS) == Mente.Decisao.PERMITIDO, "só a resposta do clique (com o id) permite");

        // ------------------------------------------------------------ o chat que a janela recebe
        long id = mente.chatLive("ultron");
        mente.chunk(id, "Olá, ");
        mente.chunk(id, "Gustavo.");
        mente.end(id);
        String vivo = next(uin, "msg");
        check(vivo.contains("\"vivo\":true") && vivo.contains("\"quem\":\"ultron\""), "a resposta abre viva no chat");
        check(next(uin, "trecho").contains("Olá, ") && next(uin, "trecho").contains("Gustavo."), "os pedaços chegam em ordem");
        check(next(uin, "fim_msg").contains("\"id\":" + id), "e fecham com fim_msg");
        mente.chat("evento", "<b>rodar_comando</b> → ok");
        check(next(uin, "msg").contains("<b>rodar_comando</b>"), "evento vai como texto, sem ser interpretado aqui");

        // ------------------------------------------------------------ a fila única (terminal + janela)
        PipedWriter tw = new PipedWriter();
        BufferedReader term = new BufferedReader(new PipedReader(tw, 1 << 16));
        AtomicBoolean alive = new AtomicBoolean(true);
        Entradas e = new Entradas(term, alive::get);
        LinkedBlockingQueue<Entradas.Entrada> echoed = new LinkedBlockingQueue<>();
        e.onQueued(echoed::add);
        AtomicInteger warnings = new AtomicInteger();
        e.warner(w -> warnings.incrementAndGet());

        tw.write("um\n"); tw.flush();
        waitFor(() -> echoed.size() == 1);
        e.fromWindow("dois");
        tw.write("\n   \n"); tw.flush();          // linhas em branco não entram
        tw.write("três\n"); tw.flush();
        waitFor(() -> echoed.size() == 3);
        e.fromWindow("quatro");
        check(echoed.size() == 4, "o eco sai na hora em que a mensagem entra na fila (antes de ser processada)");
        String order = "";
        for (int i = 0; i < 4; i++) {
            Entradas.Entrada x = e.next();
            order += x.texto() + "/" + x.origem().name().charAt(0) + " ";
        }
        check(order.equals("um/T dois/J três/T quatro/J "), "a fila processa em ordem de chegada: " + order.strip());
        check(e.idle(), "fila vazia depois de tudo processado");

        // pedido no terminal (sem painel): a janela não responde, a linha do terminal sim
        CompletableFuture<Boolean> perm = CompletableFuture.supplyAsync(() ->
                new TerminalApprover(e::terminalAnswer).approve(P));
        Thread.sleep(200);
        System.out.println();                    // o prompt do terminal não termina a linha
        e.fromWindow("s");
        e.fromWindow("sim");
        Thread.sleep(300);
        check(!perm.isDone(), "mensagem da janela não responde pedido que espera no terminal");
        tw.write("s\n"); tw.flush();
        check(perm.get(3, TimeUnit.SECONDS), "a linha do terminal responde o pedido do terminal");
        check(e.next().texto().equals("s") && e.next().texto().equals("sim") && e.idle(),
                "as mensagens da janela seguiram para a conversa, e a resposta do terminal não entrou na fila");

        // ------------------------------------------------------------ reserva do terminal
        CompletableFuture<Mente.Decisao> aberto = CompletableFuture.supplyAsync(() -> mente.ask(P, Duration.ofSeconds(30)));
        pedido(uin);
        mente.drops(() -> { drops.incrementAndGet(); alive.set(false); e.windowLost("a janela caiu"); });
        ui.close();
        check(aberto.get(5, TimeUnit.SECONDS) == Mente.Decisao.FECHOU, "a janela caiu com pedido aberto: negado");
        waitFor(() -> warnings.get() == 1);
        check(drops.get() == 1 && !mente.ready(), "a queda é percebida uma vez");
        e.windowLost("a janela caiu de novo");
        check(warnings.get() == 1, "o aviso de que a conversa segue no terminal sai uma vez só");
        CompletableFuture<Boolean> viaTerm = CompletableFuture.supplyAsync(() ->
                new PanelApprover(mente, new TerminalApprover(e::terminalAnswer)).approve(P));
        Thread.sleep(200);
        System.out.println();
        tw.write("sim\n"); tw.flush();
        check(viaTerm.get(3, TimeUnit.SECONDS), "sem janela, o pedido volta a ser decidido no terminal");
        tw.write("continua\n"); tw.flush();
        Entradas.Entrada c1 = e.next();
        check(c1.texto().equals("continua") && c1.origem() == Entradas.Origem.TERMINAL, "a conversa segue pelo terminal");
        mente.chat("ultron", "dita sem janela");

        // a janela volta (outro processo com o token): recebe o que aconteceu enquanto estava fora
        SocketChannel ui2 = connect();
        BufferedReader uin2 = reader(ui2);
        say(ui2, "{\"t\":\"ola\",\"token\":\"" + token + "\"}");
        String hist2 = next(uin2, "historico");
        check(hist2.contains("dita sem janela") && hist2.contains("fala de antes"), "nada se perde: a janela que volta recebe o histórico");
        ui2.close();
        waitFor(() -> drops.get() == 2);

        // fim: terminal fechado e janela fora → a fila acaba
        CompletableFuture<Entradas.Entrada> fim = CompletableFuture.supplyAsync(() -> {
            try { return e.next(); } catch (InterruptedException x) { return null; }
        });
        tw.close();
        check(fim.get(3, TimeUnit.SECONDS) == null, "sem terminal e sem janela, a conversa termina (e a memória é guardada)");

        // terminal fechado mas janela viva: segue esperando a janela
        AtomicBoolean alive2 = new AtomicBoolean(true);
        PipedWriter tw2 = new PipedWriter();
        Entradas e2 = new Entradas(new BufferedReader(new PipedReader(tw2)), alive2::get);
        tw2.close();
        CompletableFuture<Entradas.Entrada> w = CompletableFuture.supplyAsync(() -> {
            try { return e2.next(); } catch (InterruptedException x) { return null; }
        });
        Thread.sleep(300);
        check(!w.isDone(), "sem terminal (lançado sem console), a conversa segue pela janela");
        e2.fromWindow("pela janela");
        check(w.get(2, TimeUnit.SECONDS).texto().equals("pela janela"), "e a mensagem da janela chega");
        check(e2.terminalAnswer() == null, "sem terminal, pedido que cairia no terminal é negado na hora");

        // ------------------------------------------------------------ o registro: ações e jaulas
        check(Registro.estado("rodar_comando {} → Bloqueado pela trava (Gustavo nem foi consultado): x").equals("barrada"),
                "ação recusada pela trava aparece como barrada");
        check(Registro.estado("rodar_comando {} → Gustavo negou.").equals("negada"), "ação que Gustavo negou aparece como negada");
        check(Registro.estado("rodar_comando {} → total 4").equals("permitida"), "ação feita aparece como permitida");
        var memDb = Files.createTempFile("ultron-conversa-", ".db");
        try (var mem = new ultron.memory.Memory(memDb)) {
            var semTeste = Registro.build(mem, "m", null).path("jaulas");
            check(semTeste.size() == 3 && !semTeste.get(0).has("ok"), "antes do teste das jaulas, o status vai vazio (painel mostra —)");
            var m = new java.util.EnumMap<ultron.tools.Gate.Jaula, Boolean>(ultron.tools.Gate.Jaula.class);
            m.put(ultron.tools.Gate.Jaula.COMANDO, true); m.put(ultron.tools.Gate.Jaula.APLICATIVO, false); m.put(ultron.tools.Gate.Jaula.AUDIO, true);
            var j = Registro.build(mem, "m", m).path("jaulas");
            check(j.get(0).path("ok").asBoolean() && !j.get(1).path("ok").asBoolean(true) && j.get(2).path("nome").asString().equals("ÁUDIO"),
                    "depois do teste, cada jaula vai com o resultado dela");

            // os botões do REGISTRO: memórias (mais recente primeiro) e reflexões, com a atual marcada
            mem.remember("gustavo", "primeira");
            mem.remember("mundo", "segunda");
            mem.addReflection("g1", "m1", "s1", "teste", 0);
            mem.addReflection("g2", "m2", "s2", "teste", 0);
            var reg = Registro.build(mem, "m", null);
            var lm = reg.path("lista_memorias");
            check(lm.size() == 2 && lm.get(0).path("texto").asString().equals("segunda") && lm.get(0).path("tipo").asString().equals("mundo")
                    && lm.get(1).path("id").asLong() > 0, "o registro manda as memórias com id, tipo e texto, a mais recente primeiro");
            var rf = reg.path("reflexoes");
            check(rf.size() == 2 && rf.get(0).path("atual").asBoolean() && !rf.get(1).path("atual").asBoolean(true)
                    && rf.get(0).path("id").asLong() > rf.get(1).path("id").asLong(), "e as reflexões, a atual primeiro e marcada");
        } finally { Files.deleteIfExists(memDb); }

        mente.close();
        System.out.println("conversa: " + ok + " verificações");
    }
}
