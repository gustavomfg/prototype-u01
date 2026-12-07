package ultron.ui;

import java.io.BufferedReader;
import java.io.IOException;
import java.util.Optional;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;

/**
 * Uma só fila para o que Gustavo diz, venha do terminal ou da janela: a conversa anda numa linha só, em
 * ordem, e o turno é o mesmo (Gate, Policy, jaulas, contador, memória) seja qual for a origem.
 *
 * Quem lê o terminal é só esta classe (uma thread). Enquanto um pedido espera resposta no terminal
 * (painel ausente), a próxima linha do terminal vai para o pedido em vez da fila. Mensagem da janela
 * nunca vai para o pedido: só entra na fila da conversa.
 *
 * Reserva: se a janela não sobe ou cai, o terminal segue recebendo e mostrando tudo; o aviso sai uma vez.
 * A conversa só acaba quando não sobra nenhum dos dois (terminal fechado e janela fora).
 */
public final class Entradas {
    public enum Origem { TERMINAL, JANELA }
    public record Entrada(String texto, Origem origem) {}

    private static final Object CHECK = new Object();    // acorda next() para reavaliar o fim

    private final BlockingQueue<Object> fila = new LinkedBlockingQueue<>();
    private final BlockingQueue<Optional<String>> answers = new LinkedBlockingQueue<>();
    private final Object lock = new Object();
    private final BooleanSupplier windowAlive;
    private final AtomicBoolean warned = new AtomicBoolean();
    private volatile Consumer<Entrada> onQueued = e -> {};
    private volatile Consumer<String> warner = s -> {};
    private boolean asking;                               // sob lock
    private volatile boolean terminalOpen;

    /** terminal pode ser null (sem terminal). windowAlive: a janela está ou ainda pode ficar disponível. */
    public Entradas(BufferedReader terminal, BooleanSupplier windowAlive) {
        this.windowAlive = windowAlive;
        this.terminalOpen = terminal != null;
        if (terminal != null) Thread.ofPlatform().daemon().name("terminal").start(() -> readTerminal(terminal));
    }

    /** Chamado assim que algo entra na fila (para o eco no chat e no terminal). */
    public void onQueued(Consumer<Entrada> listener) { onQueued = listener; }

    /** Quem escreve o aviso de reserva (sai uma vez só). */
    public void warner(Consumer<String> w) { warner = w; }

    private void readTerminal(BufferedReader in) {
        try {
            String line;
            while ((line = in.readLine()) != null) {
                synchronized (lock) {
                    if (asking) {                          // a linha é a resposta do pedido, não conversa
                        asking = false;
                        answers.add(Optional.of(line));
                        continue;
                    }
                }
                put(line, Origem.TERMINAL);
            }
        } catch (IOException ignored) {
        } finally {
            synchronized (lock) {
                terminalOpen = false;
                if (asking) { asking = false; answers.add(Optional.empty()); }
            }
            fila.add(CHECK);
        }
    }

    /** Uma mensagem digitada na janela (a Mente já conferiu que veio do cliente autenticado). */
    public void fromWindow(String texto) { put(texto, Origem.JANELA); }

    private void put(String texto, Origem origem) {
        String t = texto.strip();
        if (t.isEmpty()) return;
        Entrada e = new Entrada(t, origem);
        try { onQueued.accept(e); } catch (Exception ignored) {}
        fila.add(e);
    }

    /** A próxima fala, em ordem de chegada; null quando não há mais de onde ela possa vir. */
    public Entrada next() throws InterruptedException {
        while (true) {
            Object o = fila.take();
            if (o instanceof Entrada e) return e;
            if (!terminalOpen && !windowAlive.getAsBoolean()) return null;
        }
    }

    /** Nada esperando na fila. */
    public boolean idle() { return fila.isEmpty(); }

    /**
     * A janela não está (não subiu ou caiu): avisa uma vez que a conversa segue no terminal e acorda
     * a fila para ela ver se ainda há de onde ler.
     */
    public void windowLost(String why) {
        if (terminalOpen && warned.compareAndSet(false, true)) {
            try { warner.accept(why); } catch (Exception ignored) {}
        }
        fila.add(CHECK);
    }

    /** Para o TerminalApprover: a próxima linha do terminal, ou null se o terminal fechou. */
    public String terminalAnswer() throws InterruptedException {
        synchronized (lock) {
            if (!terminalOpen) return null;
            asking = true;
        }
        return answers.take().orElse(null);
    }
}
