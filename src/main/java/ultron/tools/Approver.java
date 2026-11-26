package ultron.tools;

/** Quem decide. Hoje, o terminal; na etapa 5, os botões Permitir/Negar da sobreposição. */
public interface Approver {
    boolean approve(Proposal proposal);
}
