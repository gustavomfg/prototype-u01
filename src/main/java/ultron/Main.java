package ultron;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.llm.OpenRouter.Reply;
import ultron.llm.OpenRouter.ToolCall;
import ultron.memory.Digest;
import ultron.memory.Memory;
import ultron.mind.Context;
import ultron.tools.Gate;
import ultron.tools.TerminalApprover;

/** Conversa no terminal, com memória persistente e ferramentas sob trava. */
public final class Main {
    // Paleta do design "Mente": osso sobre vinho; âmbar reservado para alertas/permissões.
    private static final String BONE = "\u001b[38;2;233;220;201m";
    private static final String DIM = "\u001b[38;2;140;120;110m";
    private static final String AMBER = "\u001b[38;2;255;176;32m";
    private static final String RESET = "\u001b[0m";

    private static final int MAX_TURNS = 40;      // mensagens da conversa atual mantidas no contexto
    private static final int MAX_TOOL_ROUNDS = 6; // ações encadeadas por fala de Gustavo

    public static void main(String[] args) throws Exception {
        Config cfg = Config.load();
        String key = cfg.get("OPENROUTER_API_KEY", null);
        if (key == null) {
            System.err.println(AMBER + "Sem OPENROUTER_API_KEY." + RESET);
            System.err.println("Defina no ambiente ou em " + Config.ENV_FILE + ":");
            System.err.println("  OPENROUTER_API_KEY=sk-or-...");
            System.exit(1);
        }

        Path project = projectRoot();
        String identity = Files.readString(project.resolve(cfg.get("ULTRON_IDENTITY", "identity/ultron.md")));
        OpenRouter llm = new OpenRouter(key, cfg.get("ULTRON_MODEL", "anthropic/claude-sonnet-5.5"));
        Path dbPath = Path.of(cfg.get("ULTRON_DB", Config.DATA.resolve("ultron.db").toString()));

        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        // Áreas que nenhuma ferramenta altera: o próprio código (inclui a trava e o script), a memória, a chave.
        Gate gate = new Gate(new TerminalApprover(in),
                List.of(project, Config.DATA, dbPath.toAbsolutePath().getParent()),
                List.of(Config.HOME));
        ArrayNode toolDefs = gate.definitions();

        try (Memory memory = new Memory(dbPath)) {
            Context context = new Context(identity, memory);
            Digest digest = new Digest(memory, llm);
            digest.maybeInBackground(true, null); // sobras de sessões encerradas à força

            List<ObjectNode> history = new ArrayList<>();

            System.out.println(DIM + "ultron · " + llm.model() + " · " + memory.count() + " memórias · "
                    + "/sair /memoria /lembrar /esquecer <n> /limpar /modelo <id>" + RESET);
            System.out.println();

            while (true) {
                System.out.print(DIM + "› " + RESET);
                System.out.flush();
                String line = in.readLine();
                if (line == null || line.strip().equals("/sair")) break;
                line = line.strip();
                if (line.isEmpty()) continue;

                if (line.startsWith("/")) {
                    command(line, llm, memory, digest, history);
                    continue;
                }

                int mark = history.size();
                history.add(OpenRouter.msg("user", line));
                memory.addMessage("user", line);
                try {
                    String reply = respond(llm, context, gate, toolDefs, memory, history);
                    memory.addMessage("assistant", reply);
                } catch (Exception e) {
                    while (history.size() > mark + 1) history.removeLast(); // descarta a rodada quebrada
                    System.out.print(RESET + AMBER + "\n[falha: " + e.getMessage() + "]");
                }
                System.out.println(RESET + "\n");
                trim(history);
                digest.maybeInBackground(false, null);
            }

            System.out.println(DIM + "guardando o que importa…" + RESET);
            int added = digestNow(digest);
            System.out.println(DIM + (added > 0 ? "+" + added + " memórias. " : "") + "…" + RESET);
        }
    }

    /** Uma fala de Gustavo pode virar várias idas e vindas: o modelo pede ação, a trava decide, ele continua. */
    private static String respond(OpenRouter llm, Context context, Gate gate, ArrayNode toolDefs,
                                  Memory memory, List<ObjectNode> history) throws Exception {
        StringBuilder said = new StringBuilder();
        for (int round = 0; round <= MAX_TOOL_ROUNDS; round++) {
            List<ObjectNode> convo = new ArrayList<>();
            convo.add(OpenRouter.msg("system", context.system()));
            convo.addAll(history);

            boolean toolsAllowed = round < MAX_TOOL_ROUNDS;
            System.out.print(BONE);
            Reply reply = llm.stream(convo, toolsAllowed ? toolDefs : null,
                    piece -> { System.out.print(piece); System.out.flush(); });
            System.out.print(RESET);
            history.add(reply.asMessage());
            if (!reply.content().isBlank()) said.append(said.isEmpty() ? "" : "\n").append(reply.content());
            if (reply.toolCalls().isEmpty()) return said.toString();

            for (ToolCall call : reply.toolCalls()) {
                JsonNode callArgs;
                try {
                    callArgs = OpenRouter.JSON.readTree(call.arguments());
                } catch (Exception e) {
                    history.add(OpenRouter.toolResult(call.id(), "Argumentos inválidos (JSON quebrado)."));
                    continue;
                }
                String result = gate.handle(call.name(), callArgs);
                history.add(OpenRouter.toolResult(call.id(), result));
                memory.addMessage("event", call.name() + " " + callArgs + " → " + firstLine(result));
                if (result.startsWith("Bloqueado")) System.out.println(AMBER + "\n[" + result + "]" + RESET);
            }
            System.out.println();
        }
        return said.toString();
    }

    /** Corta o histórico pelo começo, sem deixar resposta de ferramenta órfã. */
    private static void trim(List<ObjectNode> history) {
        while (history.size() > MAX_TURNS
                || (!history.isEmpty() && !history.getFirst().path("role").asString().equals("user"))) {
            history.removeFirst();
        }
    }

    private static void command(String line, OpenRouter llm, Memory memory, Digest digest, List<ObjectNode> history)
            throws Exception {
        String[] parts = line.split("\\s+", 2);
        String arg = parts.length > 1 ? parts[1].strip() : "";
        switch (parts[0]) {
            case "/limpar" -> { history.clear(); say("(conversa atual esquecida; memórias intactas)"); }
            case "/modelo" -> { if (!arg.isEmpty()) llm.model(arg); say("modelo: " + llm.model()); }
            case "/memoria" -> {
                var all = memory.recollections(Integer.MAX_VALUE);
                if (all.isEmpty()) say("(nenhuma memória)");
                for (var r : all) say(String.format("%4d  %-7s %s", r.id(), r.kind(), r.content()));
            }
            case "/lembrar" -> {
                say("digerindo…");
                int n = digestNow(digest);
                say(n > 0 ? "+" + n + " memórias" : "nada novo para guardar");
            }
            case "/esquecer" -> {
                try {
                    say(memory.forget(Long.parseLong(arg)) ? "esquecido." : "não existe.");
                } catch (NumberFormatException e) {
                    say("uso: /esquecer <número>  (veja /memoria)");
                }
            }
            default -> say("comandos: /sair /memoria /lembrar /esquecer <n> /limpar /modelo <id>");
        }
        System.out.println();
    }

    /** Digere agora, esperando uma digestão em segundo plano terminar se houver. */
    private static int digestNow(Digest digest) {
        try {
            int n;
            while ((n = digest.run(true)) == -1) Thread.sleep(200);
            return n;
        } catch (Exception e) {
            System.out.println(AMBER + "[memória: " + e.getMessage() + "]" + RESET);
            return 0;
        }
    }

    /** A raiz do projeto: a pasta acima de target/ultron.jar (ou a pasta atual, rodando de outro jeito). */
    private static Path projectRoot() {
        try {
            Path jar = Path.of(Main.class.getProtectionDomain().getCodeSource().getLocation().toURI());
            if (jar.getParent() != null && jar.getParent().getFileName().toString().equals("target")) {
                return jar.getParent().getParent();
            }
        } catch (Exception ignored) {}
        return Path.of("").toAbsolutePath();
    }

    private static String firstLine(String s) {
        int nl = s.indexOf('\n');
        String first = nl < 0 ? s : s.substring(0, nl);
        return first.length() > 200 ? first.substring(0, 200) + "…" : first;
    }

    private static void say(String s) {
        System.out.println(DIM + s + RESET);
    }
}
