package ultron.ui;

import java.time.Duration;

import ultron.tools.Approver;
import ultron.tools.Proposal;

/**
 * Decide pelos botões do painel quando ele está aberto e autenticado; senão, pelo terminal.
 * O terminal mostra o mesmo pedido e o resultado, para ficar registrado onde Gustavo digita.
 */
public final class PanelApprover implements Approver {
    private static final String AMBER = "\u001b[38;2;255;176;32m";
    private static final String BOLD = "\u001b[1m";
    private static final String RESET = "\u001b[0m";
    public static final Duration TIMEOUT = Duration.ofSeconds(60);

    private final Mente mente;
    private final Approver terminal;

    public PanelApprover(Mente mente, Approver terminal) {
        this.mente = mente;
        this.terminal = terminal;
    }

    @Override
    public boolean approve(Proposal p) {
        if (!mente.ready()) return terminal.approve(p);
        System.out.println(RESET + "\n" + AMBER + "┌─ pedido de permissão · " + p.tool());
        if (!p.why().isBlank()) System.out.println("│ motivo: " + p.why());
        for (String line : p.exact()) System.out.println("│ " + BOLD + line + RESET + AMBER);
        System.out.println("└─ decida no painel: Permitir ou Negar (" + TIMEOUT.toSeconds() + " s; sem resposta, nega)" + RESET);
        Mente.Decisao d = mente.ask(p, TIMEOUT);
        System.out.println(AMBER + "  " + d.texto + RESET);
        return d == Mente.Decisao.PERMITIDO;
    }
}
