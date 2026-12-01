package ultron.llm;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.TreeMap;
import java.util.function.Consumer;
import java.util.stream.Collectors;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/** Cliente da API do OpenRouter (formato OpenAI), com streaming e chamadas de ferramenta. */
public final class OpenRouter {
    public static final JsonMapper JSON = JsonMapper.builder().build();
    private static final URI ENDPOINT = URI.create("https://openrouter.ai/api/v1/chat/completions");

    /** Uma chamada de ferramenta pedida pelo modelo. */
    public record ToolCall(String id, String name, String arguments) {}

    /** O que voltou: texto e, talvez, pedidos de ferramenta. */
    public record Reply(String content, List<ToolCall> toolCalls) {
        /** A mensagem "assistant" correspondente, para devolver ao histórico. */
        public ObjectNode asMessage() {
            ObjectNode m = msg("assistant", content);
            if (!toolCalls.isEmpty()) {
                ArrayNode arr = m.putArray("tool_calls");
                for (ToolCall c : toolCalls) {
                    ObjectNode o = arr.addObject().put("id", c.id()).put("type", "function");
                    o.putObject("function").put("name", c.name()).put("arguments", c.arguments());
                }
            }
            return m;
        }
    }

    public static ObjectNode msg(String role, String content) {
        return JSON.createObjectNode().put("role", role).put("content", content);
    }

    public static ObjectNode toolResult(String toolCallId, String content) {
        return msg("tool", content).put("tool_call_id", toolCallId);
    }

    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(15)).build();
    private final String apiKey;
    private volatile String model;

    public OpenRouter(String apiKey, String model) {
        this.apiKey = apiKey;
        this.model = model;
    }

    /** Quem conta cada requisição enviada (o plano gratuito tem limite diário). */
    @FunctionalInterface
    public interface Counter { void count(String purpose) throws Exception; }
    private volatile Counter counter = purpose -> {};
    public void counter(Counter c) { this.counter = c; }

    private void counted(String purpose) {
        try { counter.count(purpose); } catch (Exception ignored) {} // contar nunca impede a requisição
    }

    public String model() { return model; }
    public void model(String m) { this.model = m; }

    /** Streaming: entrega cada pedaço de texto a onToken; acumula os pedidos de ferramenta. */
    public Reply stream(List<ObjectNode> messages, ArrayNode tools, Consumer<String> onToken) throws Exception {
        counted("conversa");
        HttpResponse<InputStream> res = http.send(request(messages, tools, true), HttpResponse.BodyHandlers.ofInputStream());
        try (BufferedReader in = new BufferedReader(new InputStreamReader(res.body(), StandardCharsets.UTF_8))) {
            if (res.statusCode() != 200) {
                throw new RuntimeException("OpenRouter HTTP " + res.statusCode() + ": "
                        + in.lines().collect(Collectors.joining("\n")));
            }
            StringBuilder text = new StringBuilder();
            // os pedaços de cada chamada chegam espalhados, identificados por "index"
            TreeMap<Integer, String[]> calls = new TreeMap<>(); // index -> {id, name, argumentos}
            String line;
            while ((line = in.readLine()) != null) {
                if (!line.startsWith("data:")) continue; // ignora ": OPENROUTER PROCESSING"
                String data = line.substring(5).trim();
                if (data.equals("[DONE]")) break;
                JsonNode ev = JSON.readTree(data);
                if (ev.has("error")) throw new RuntimeException("OpenRouter: " + ev.path("error").path("message").asString());
                JsonNode delta = ev.path("choices").path(0).path("delta");

                String piece = delta.path("content").asString("");
                if (!piece.isEmpty()) {
                    text.append(piece);
                    onToken.accept(piece);
                }
                for (JsonNode tc : delta.path("tool_calls")) {
                    String[] c = calls.computeIfAbsent(tc.path("index").asInt(calls.size()), k -> new String[]{"", "", ""});
                    if (tc.hasNonNull("id")) c[0] = tc.path("id").asString();
                    JsonNode fn = tc.path("function");
                    if (fn.hasNonNull("name")) c[1] += fn.path("name").asString();
                    if (fn.hasNonNull("arguments")) c[2] += fn.path("arguments").asString();
                }
            }
            List<ToolCall> toolCalls = calls.entrySet().stream()
                    .map(e -> new ToolCall(e.getValue()[0].isEmpty() ? "call_" + e.getKey() : e.getValue()[0],
                            e.getValue()[1], e.getValue()[2].isBlank() ? "{}" : e.getValue()[2]))
                    .toList();
            return new Reply(text.toString(), toolCalls);
        }
    }

    /** Sem streaming nem ferramentas: para trabalho interno (digerir memórias, refletir). */
    public String complete(List<ObjectNode> messages, String purpose) throws Exception {
        counted(purpose);
        HttpResponse<String> res = http.send(request(messages, null, false), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        if (res.statusCode() != 200) throw new RuntimeException("OpenRouter HTTP " + res.statusCode() + ": " + res.body());
        JsonNode body = JSON.readTree(res.body());
        if (body.has("error")) throw new RuntimeException("OpenRouter: " + body.path("error").path("message").asString());
        return body.path("choices").path(0).path("message").path("content").asString("");
    }

    private HttpRequest request(List<ObjectNode> messages, ArrayNode tools, boolean stream) {
        ObjectNode body = JSON.createObjectNode();
        body.put("model", model);
        body.put("stream", stream);
        body.putArray("messages").addAll(messages);
        if (tools != null && !tools.isEmpty()) body.set("tools", tools);

        return HttpRequest.newBuilder(ENDPOINT)
                .header("Authorization", "Bearer " + apiKey)
                .header("Content-Type", "application/json")
                .header("X-Title", "Ultron")
                .timeout(Duration.ofMinutes(3))
                .POST(HttpRequest.BodyPublishers.ofString(JSON.writeValueAsString(body), StandardCharsets.UTF_8))
                .build();
    }
}
