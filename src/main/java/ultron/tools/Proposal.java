package ultron.tools;

import java.util.List;

/** Exatamente o que será feito, para Gustavo aprovar ou negar. */
public record Proposal(String tool, String why, List<String> exact) {}
