package ultron.memory;

import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Pattern;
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

            Nunca guarde:
            - Pedidos de ação, aprovações, negativas ou bloqueios da trava (abrir programas, ler arquivos,
              rodar comandos). Gustavo testa a trava; aprovar ou negar não revela gosto nem hábito.
              Errado: "Gustavo sempre recusa o Firefox". Certo: não guardar nada.
            - O acordo, a trava, as regras e a personalidade de Ultron: isso já está escrito em outro lugar.
              Para "si", só conclusões novas que surgiram desta conversa.
            - Generalizações a partir de um episódio ("sempre", "nunca", "costuma") sem que Gustavo diga isso.

            Cada memória: uma frase curta, autocontida, em português do Brasil correto, escrita do ponto
            de vista de Ultron ("Gustavo trabalha com...", "Eu percebi que...").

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
            // Eventos de ferramenta (pedido + resultado da trava) não entram: só ensinavam
            // falsas preferências. O que Gustavo pediu já está nas falas dele.
            String transcript = pending.stream()
                    .filter(m -> !m.role().equals("event"))
                    .map(m -> (m.role().equals("user") ? "Gustavo: " : "Ultron: ") + m.content())
                    .collect(Collectors.joining("\n"));

            if (transcript.isBlank()) { memory.markDigested(pending.getLast().id()); return 0; }

            String answer = llm.complete(List.of(
                    OpenRouter.msg("system", PROMPT),
                    OpenRouter.msg("user", "## Já lembrado\n" + (known.isEmpty() ? "(nada ainda)" : known)
                            + "\n\n## Conversa nova\n" + transcript)), "memória");

            int added = 0;
            for (JsonNode item : parseArray(answer)) {
                String kind = item.path("tipo").asString("gustavo").strip().toLowerCase();
                String text = item.path("texto").asString("").strip();
                if (text.isEmpty() || aboutPermissions(text)) continue;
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

    private static final Pattern PERMISSIONS = Pattern.compile(
            "permiss|permit|autoriz|\\btrava\\b|\\bnega(r|ou|tiva|ção)|\\bnegou\\b|recus|bloque|\\bacordo\\b|confirma(ção|r)",
            Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);

    /**
     * Memória sobre permissões ou sobre o acordo com a trava. Rede de segurança caso o modelo ignore o
     * prompt; também esconde da reflexão as memórias assim gravadas antes deste filtro.
     */
    public static boolean aboutPermissions(String text) {
        return PERMISSIONS.matcher(text).find();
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
