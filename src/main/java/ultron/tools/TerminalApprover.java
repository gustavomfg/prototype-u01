package ultron.tools;

import java.io.BufferedReader;

/** Pergunta no terminal. Só "s" ou "sim" permite; qualquer outra coisa nega. */
public final class TerminalApprover implements Approver {
    private static final String AMBER = "\u001b[38;2;255;176;32m";
    private static final String BOLD = "\u001b[1m";
    private static final String RESET = "\u001b[0m";

    /** De onde vem a resposta: a próxima linha do terminal, ou null se ele fechou. */
    public interface Linha { String ler() throws Exception; }

    private final Linha in;

    public TerminalApprover(BufferedReader in) { this.in = in::readLine; }

    /** Com a fila de entradas: a linha vem de quem lê o terminal (ultron.ui.Entradas). */
    public TerminalApprover(Linha in) { this.in = in; }

    @Override
    public boolean approve(Proposal p) {
        System.out.println(RESET + "\n" + AMBER + "┌─ pedido de permissão · " + p.tool());
        if (!p.why().isBlank()) System.out.println("│ motivo: " + p.why());
        for (String line : p.exact()) System.out.println("│ " + BOLD + line + RESET + AMBER);
        System.out.print("└─ permitir? [s/N] " + RESET);
        System.out.flush();
        try {
            String answer = in.ler();
            boolean ok = answer != null && (answer.strip().equalsIgnoreCase("s") || answer.strip().equalsIgnoreCase("sim"));
            System.out.println(AMBER + (ok ? "  permitido" : "  negado") + RESET);
            return ok;
        } catch (Exception e) {
            System.out.println(AMBER + "  negado" + RESET);
            return false;
        }
    }
}
