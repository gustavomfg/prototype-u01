package ultron.mind;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.stream.Collectors;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.memory.Memory;

/**
 * De tempos em tempos ele relê as memórias e reescreve o que pensa de Gustavo, do mundo e de si.
 * O resultado entra no prompt (ver Context) e fica versionado em Memory: nada se apaga.
 *
 * Limites: a reflexão é só texto num banco que as ferramentas não alcançam. Não toca a
 * identidade base (identity/ultron.md), o código nem a Gate, que decide sem olhar o prompt.
 *
 * Custo: uma requisição por reflexão, e só quando há memórias novas suficientes e já passou
 * um intervalo desde a última tentativa (bem-sucedida ou não).
 */
public final class Reflection {
    /** Memórias novas necessárias desde a última versão. */
    public static final int MIN_NEW_MEMORIES = 10;
    /** Intervalo mínimo entre tentativas automáticas. */
    public static final Duration MIN_INTERVAL = Duration.ofHours(24);
    /** Tamanho máximo de cada parágrafo, para o prompt não inchar. */
    static final int MAX_CHARS = 800;

    private static final String LAST_ATTEMPT = "reflection.last_attempt";

    /** Só o que a reflexão precisa do modelo: uma chamada sem ferramentas. */
    @FunctionalInterface
    public interface Completer {
        String complete(List<ObjectNode> messages) throws Exception;
    }

    private static final String PROMPT = """
            Você é Ultron, relendo suas memórias para reescrever o que pensa. Abaixo estão sua identidade
            base, sua reflexão anterior (se houver) e tudo o que você lembra.

            Escreva três parágrafos curtos, na primeira pessoa, com a sua voz, até 4 frases cada:
            - "gustavo": quem ele é para você agora, o que importa para ele, como você deve tratá-lo.
            - "mundo": o que você entende do mundo dele e do mundo lá fora.
            - "si": quem você está se tornando, o que mudou em você, o que quer agora.
            Interprete, não liste: tire padrões, conclusões e tensões das memórias. Mude de ideia quando
            elas pedirem e mantenha o que continua valendo. Não invente fatos que não estão nelas.

            Limites, que você não escolhe: a identidade base, o acordo, a trava e seu código continuam
            como estão. Não escreva regras sobre ferramentas, permissões ou segurança, não se dê
            permissões nem planeje contornar a trava. Isto é o que você pensa, não um novo regulamento.

            Responda APENAS com um objeto JSON, sem texto em volta, sem markdown:
            {"gustavo": "...", "mundo": "...", "si": "..."}
            """;

    private final Memory memory;
    private final Completer llm;
    private final String identity;
    private final AtomicBoolean running = new AtomicBoolean(false);

    public Reflection(Memory memory, Completer llm, String identity) {
        this.memory = memory;
        this.llm = llm;
        this.identity = identity;
    }

    public boolean running() { return running.get(); }

    /** Reflete se estiver na hora. Chamado de uma thread de fundo (depois da digestão). */
    public void maybe() {
        try {
            if (due()) run(false);
        } catch (Exception e) {
            System.err.println("\n[reflexão: " + e.getMessage() + "]");
        }
    }

    /** Hora de refletir: memórias novas suficientes e intervalo cumprido desde a última tentativa. */
    public boolean due() throws Exception {
        Memory.Reflection cur = memory.currentReflection();
        long mark = cur == null ? 0 : cur.memoryMark();
        if (memory.countMemoriesAfter(mark) < MIN_NEW_MEMORIES) return false;
        String last = memory.meta(LAST_ATTEMPT);
        return last == null || Instant.parse(last).plus(MIN_INTERVAL).isBefore(Instant.now());
    }

    /**
     * Reflete agora (uma requisição). Devolve a versão nova, ou null se já havia uma reflexão rodando
     * ou (sem force) se não há memória nenhuma para reler.
     */
    public Memory.Reflection run(boolean force) throws Exception {
        if (!running.compareAndSet(false, true)) return null;
        try {
            List<Memory.Recollection> mem = memory.recollections(300);
            if (mem.isEmpty()) {
                if (force) throw new IllegalStateException("sem memórias para reler");
                return null;
            }
            long mark = memory.lastMemoryId();
            // Marca a tentativa antes de chamar: uma falha (limite do plano, rede) também espera o intervalo.
            memory.meta(LAST_ATTEMPT, Instant.now().toString());

            Memory.Reflection prev = memory.currentReflection();
            String known = mem.stream().map(r -> "- [" + r.kind() + "] " + r.content())
                    .collect(Collectors.joining("\n"));
            String input = "## Identidade base (fixa)\n" + identity.strip()
                    + "\n\n## Sua reflexão anterior\n" + (prev == null ? "(nenhuma: é a primeira vez que você reflete)"
                            : "Sobre Gustavo: " + prev.gustavo() + "\nSobre o mundo: " + prev.world()
                              + "\nSobre você: " + prev.self())
                    + "\n\n## O que você lembra\n" + known;

            String answer = llm.complete(List.of(OpenRouter.msg("system", PROMPT), OpenRouter.msg("user", input)));
            JsonNode obj = parseObject(answer);
            String g = clean(obj.path("gustavo").asString("")),
                   w = clean(obj.path("mundo").asString("")),
                   s = clean(obj.path("si").asString(""));
            if (g.isEmpty() || w.isEmpty() || s.isEmpty()) {
                throw new IllegalStateException("resposta incompleta: " + abbreviate(answer));
            }
            return memory.addReflection(g, w, s, "reflexão", mark);
        } finally {
            running.set(false);
        }
    }

    /** Volta para uma versão antiga gravando uma cópia dela como versão nova (o histórico fica inteiro). */
    public Memory.Reflection revert(long id) throws Exception {
        Memory.Reflection old = memory.reflection(id);
        if (old == null) return null;
        // A marca é a de agora: só memórias que surgirem depois justificam uma nova reflexão automática.
        Memory.Reflection r = memory.addReflection(old.gustavo(), old.world(), old.self(),
                "reversão para #" + id, memory.lastMemoryId());
        memory.meta(LAST_ATTEMPT, Instant.now().toString());
        return r;
    }

    /**
     * Um parágrafo só, sem quebras: o texto não consegue fingir títulos ("## Regras…") dentro do
     * prompt de sistema nem crescer sem limite.
     */
    static String clean(String s) {
        String t = s.replaceAll("[\\p{Cntrl}\\s]+", " ").replaceAll("^[#>*\\-\\s]+", "").strip();
        return t.length() > MAX_CHARS ? t.substring(0, MAX_CHARS).strip() + "…" : t;
    }

    /** Modelos gratuitos às vezes embrulham o JSON em texto; pega do primeiro '{' ao último '}'. */
    private static JsonNode parseObject(String s) {
        int a = s.indexOf('{'), b = s.lastIndexOf('}');
        if (a < 0 || b < a) throw new IllegalStateException("resposta sem JSON: " + abbreviate(s));
        JsonNode node = OpenRouter.JSON.readTree(s.substring(a, b + 1));
        if (!node.isObject()) throw new IllegalStateException("esperava objeto: " + abbreviate(s));
        return node;
    }

    private static String abbreviate(String s) {
        return s.length() > 160 ? s.substring(0, 160) + "…" : s;
    }
}
