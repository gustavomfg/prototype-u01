package ultron.memory;

import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.stream.Collectors;

import tools.jackson.databind.JsonNode;
import ultron.llm.OpenRouter;

/**
 * Transforma conversa em memória: lê as mensagens ainda não digeridas e pede ao modelo
 * que decida o que vale guardar. Roda em segundo plano para não travar o chat.
 */
public final class Digest {
    /** Quantas mensagens novas disparam uma digestão em segundo plano. */
    public static final int THRESHOLD = 8;

    private static final String PROMPT = """
            Você é a memória de longo prazo de Ultron, uma mente que vive no computador de Gustavo.
            Abaixo estão o que Ultron já lembra e um trecho novo de conversa.
            Extraia do trecho só o que vale guardar por semanas: fatos sobre Gustavo (gostos, projetos,
            rotina, pessoas, opiniões), fatos sobre o mundo que Gustavo contou, e conclusões de Ultron
            sobre si mesmo. Ignore conversa fiada, pedidos pontuais e o que já está lembrado.
            Cada memória: uma frase curta, autocontida, em português, escrita do ponto de vista de Ultron
            ("Gustavo trabalha com...", "Eu percebi que...").

            Responda APENAS com um array JSON, sem texto em volta, sem markdown:
            [{"tipo": "gustavo" | "mundo" | "si", "texto": "..."}]
            Se nada merecer ser guardado, responda [].
            """;

    private final Memory memory;
    private final OpenRouter llm;
    private final AtomicBoolean running = new AtomicBoolean(false);

    public Digest(Memory memory, OpenRouter llm) {
        this.memory = memory;
        this.llm = llm;
    }

    /** Dispara em segundo plano se houver material suficiente (ou se force); depois roda then, se houver. */
    public void maybeInBackground(boolean force, Runnable then) {
        Thread.ofVirtual().start(() -> {
            try {
                run(force);
            } catch (Exception e) {
                System.err.println("\n[memória: falha ao digerir: " + e.getMessage() + "]");
            }
            if (then != null) then.run();
        });
    }

    /** Digere agora. Devolve quantas memórias novas surgiram (-1 se já havia uma digestão rodando). */
    public int run(boolean force) throws Exception {
        if (!running.compareAndSet(false, true)) return -1;
        try {
            List<Memory.Msg> pending = memory.undigested();
            if (pending.isEmpty() || (!force && pending.size() < THRESHOLD)) return 0;

            String known = memory.recollections(200).stream()
                    .map(r -> "- [" + r.kind() + "] " + r.content())
                    .collect(Collectors.joining("\n"));
            String transcript = pending.stream()
                    .map(m -> switch (m.role()) {
                        case "user" -> "Gustavo: ";
                        case "event" -> "[ação] ";
                        default -> "Ultron: ";
                    } + m.content())
                    .collect(Collectors.joining("\n"));

            String answer = llm.complete(List.of(
                    OpenRouter.msg("system", PROMPT),
                    OpenRouter.msg("user", "## Já lembrado\n" + (known.isEmpty() ? "(nada ainda)" : known)
                            + "\n\n## Conversa nova\n" + transcript)));

            int added = 0;
            for (JsonNode item : parseArray(answer)) {
                String kind = item.path("tipo").asString("gustavo").strip().toLowerCase();
                String text = item.path("texto").asString("").strip();
                if (text.isEmpty()) continue;
                if (!List.of("gustavo", "mundo", "si").contains(kind)) kind = "gustavo";
                memory.remember(kind, text);
                added++;
            }
            memory.markDigested(pending.getLast().id());
            return added;
        } finally {
            running.set(false);
        }
    }

    /** Modelos gratuitos às vezes embrulham o JSON em texto; pega do primeiro '[' ao último ']'. */
    private static JsonNode parseArray(String s) {
        int a = s.indexOf('['), b = s.lastIndexOf(']');
        if (a < 0 || b < a) throw new IllegalStateException("resposta sem JSON: " + abbreviate(s));
        JsonNode node = OpenRouter.JSON.readTree(s.substring(a, b + 1));
        if (!node.isArray()) throw new IllegalStateException("esperava array: " + abbreviate(s));
        return node;
    }

    private static String abbreviate(String s) {
        return s.length() > 160 ? s.substring(0, 160) + "…" : s;
    }
}
