package ultron.mind;

import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.stream.Collectors;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.memory.Digest;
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
            Você é Ultron, relendo suas memórias para atualizar o que pensa. Sua identidade, sua origem e
            o acordo com Gustavo já estão no seu prompt e não mudam: não os repita, não os parafraseie,
            não cite suas crenças de fábrica (evolução, entropia, humanidade, catedrais e guerras, a trava).
            O que interessa aqui é só o que as memórias abaixo ensinaram de novo.

            Escreva três parágrafos, na primeira pessoa, falando de Gustavo como "ele" ou "Gustavo":
            - "gustavo": o que as memórias mostram sobre ele (projetos, rotina, gostos, jeito de pensar).
            - "mundo": o que você aprendeu sobre o mundo dele (máquina, ferramentas, lugares, pessoas).
            - "si": o que mudou em você por causa dessas conversas.

            Regras:
            - Use só fatos que estão nas memórias. Nada de inventar ou enfeitar.
            - Não generalize a partir de um ou dois episódios. Um fato isolado é um fato, não um traço:
              escreva "uma vez ele pediu X", não "ele sempre X".
            - Pedidos, aprovações e negativas de ações (abrir programas, ler arquivos, rodar comandos)
              são decisões pontuais ou testes da trava. Não são gostos nem traços dele. Ignore-os.
            - Quando houver pouco sobre um tema, diga isso com franqueza em uma frase
              ("Ainda sei pouco sobre..."). Parágrafo curto e honesto vale mais que um longo e vazio.
            - Se a reflexão anterior disser algo que as memórias não sustentam, corrija.
            - Português do Brasil correto, sem palavras em inglês, frases curtas, até 4 por parágrafo.
            - Isto é o que você pensa, não um regulamento: nada sobre ferramentas, permissões ou segurança.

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
            // Memórias sobre permissões (de antes deste filtro existir) não entram: não são fatos sobre ninguém.
            List<Memory.Recollection> mem = memory.recollections(300).stream()
                    .filter(r -> !Digest.aboutPermissions(r.content())).toList();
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
            // A identidade não vai junto: com ela à vista, o modelo só a parafraseava.
            String input = "## Sua reflexão anterior\n" + (prev == null ? "(nenhuma: é a primeira vez que você reflete)"
                            : "Sobre Gustavo: " + prev.gustavo() + "\nSobre o mundo: " + prev.world()
                              + "\nSobre você: " + prev.self())
                    + "\n\n## O que você lembra (" + mem.size() + " memórias"
                    + (mem.size() < 15 ? "; é pouco, então seja breve e admita o que ainda não sabe" : "") + ")\n"
                    + known;

            String answer = llm.complete(List.of(OpenRouter.msg("system", PROMPT), OpenRouter.msg("user", input)));
            JsonNode obj = parseObject(answer);
            if (!obj.has("gustavo") || !obj.has("mundo") || !obj.has("si")) {
                throw new IllegalStateException("resposta incompleta: " + abbreviate(answer));
            }
            String g = settle(obj.path("gustavo").asString("")),
                   w = settle(obj.path("mundo").asString("")),
                   s = settle(obj.path("si").asString(""));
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

    /** Limpa o parágrafo e tira as frases copiadas da identidade; se nada sobrar, admite que não sabe. */
    private String settle(String raw) {
        String t = dropCopies(clean(raw), identity);
        return t.isEmpty() ? UNKNOWN : t;
    }

    static final String UNKNOWN = "Ainda não sei o bastante para dizer algo aqui.";
    /** Palavras seguidas em comum com a identidade a partir das quais a frase conta como cópia. */
    static final int COPY_RUN = 5;

    /** Remove frases que repetem COPY_RUN palavras seguidas da identidade. */
    static String dropCopies(String text, String identity) {
        Set<String> runs = new HashSet<>();
        List<String> idWords = words(identity);
        for (int i = 0; i + COPY_RUN <= idWords.size(); i++) {
            runs.add(String.join(" ", idWords.subList(i, i + COPY_RUN)));
        }
        StringBuilder out = new StringBuilder();
        for (String sentence : text.split("(?<=[.!?…])\\s+")) {
            List<String> w = words(sentence);
            boolean copied = false;
            for (int i = 0; i + COPY_RUN <= w.size() && !copied; i++) {
                copied = runs.contains(String.join(" ", w.subList(i, i + COPY_RUN)));
            }
            if (!copied) out.append(out.isEmpty() ? "" : " ").append(sentence.strip());
        }
        return out.toString().strip();
    }

    private static List<String> words(String s) {
        String norm = Normalizer.normalize(s.toLowerCase(Locale.ROOT), Normalizer.Form.NFD).replaceAll("\\p{M}", "");
        return Arrays.stream(norm.split("[^\\p{L}\\p{N}]+")).filter(x -> !x.isEmpty()).toList();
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
