package ultron.ui;

import java.util.Map;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;
import ultron.llm.OpenRouter;
import ultron.memory.Memory;

/**
 * O registro que a janela mostra: só dados reais, lidos do banco na hora.
 * Mesmo formato que testes/interface-demo.py manda (lá com "demo": true).
 */
public final class Registro {
    private Registro() {}

    public static ObjectNode build(Memory memory, String model) throws Exception {
        ObjectNode d = OpenRouter.JSON.createObjectNode().put("t", "dados").put("modelo", model);

        Map<String, Integer> kinds = memory.memoriesByKind();
        d.putObject("memorias")
                .put("total", kinds.values().stream().mapToInt(Integer::intValue).sum())
                .put("gustavo", kinds.getOrDefault("gustavo", 0))
                .put("mundo", kinds.getOrDefault("mundo", 0))
                .put("si", kinds.getOrDefault("si", 0));

        Memory.Reflection r = memory.currentReflection();
        if (r != null) d.put("reflexao", "#" + r.id() + " · " + r.at().replace('T', ' ').substring(0, 16));

        Map<String, Integer> dec = memory.decisionsToday();
        int allowed = dec.getOrDefault("permitido", 0);
        int denied = dec.getOrDefault("negado", 0) + dec.getOrDefault("barrado", 0);
        d.putObject("hoje")
                .put("falas", memory.userMessagesToday())
                .put("permissoes", allowed + denied)
                .put("permitidas", allowed)
                .put("negadas", denied);

        Map<String, Integer> req = memory.requestsToday();
        ObjectNode rq = d.putObject("requisicoes").put("total", req.values().stream().mapToInt(Integer::intValue).sum());
        req.forEach(rq::put);

        ArrayNode actions = d.putArray("acoes");
        for (Memory.Msg e : memory.recentEvents(6)) {
            String c = e.content();
            boolean ok = !(c.endsWith("→ Gustavo negou.") || c.contains("→ Bloqueado"));
            actions.addObject().put("hora", e.at().substring(11, 16)).put("texto", summary(c)).put("ok", ok);
        }
        return d;
    }

    /** "rodar_comando {...} → ..." vira "rodar_comando ls -la". */
    static String summary(String event) {
        int sp = event.indexOf(' ');
        if (sp < 0) return event;
        String tool = event.substring(0, sp);
        int arrow = event.lastIndexOf(" → ");
        String json = arrow > sp ? event.substring(sp + 1, arrow) : event.substring(sp + 1);
        try {
            JsonNode a = OpenRouter.JSON.readTree(json);
            for (String k : new String[] {"comando", "caminho", "app"}) {
                if (a.hasNonNull(k)) return tool + " " + a.get(k).asString();
            }
        } catch (Exception ignored) {}
        return tool;
    }
}
