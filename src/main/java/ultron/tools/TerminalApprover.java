package ultron.tools;

import java.io.BufferedReader;
import java.io.IOException;

/** Pergunta no terminal. Só "s" ou "sim" permite; qualquer outra coisa nega. */
public final class TerminalApprover implements Approver {
    private static final String AMBER = "\u001b[38;2;255;176;32m";
    private static final String BOLD = "\u001b[1m";
    private static final String RESET = "\u001b[0m";

    private final BufferedReader in;

    public TerminalApprover(BufferedReader in) { this.in = in; }

    @Override
    public boolean approve(Proposal p) {
        System.out.println(RESET + "\n" + AMBER + "┌─ pedido de permissão · " + p.tool());
        if (!p.why().isBlank()) System.out.println("│ motivo: " + p.why());
        for (String line : p.exact()) System.out.println("│ " + BOLD + line + RESET + AMBER);
        System.out.print("└─ permitir? [s/N] " + RESET);
        System.out.flush();
        try {
            String answer = in.readLine();
            boolean ok = answer != null && (answer.strip().equalsIgnoreCase("s") || answer.strip().equalsIgnoreCase("sim"));
            System.out.println(AMBER + (ok ? "  permitido" : "  negado") + RESET);
            return ok;
        } catch (IOException e) {
            return false;
        }
    }
}
