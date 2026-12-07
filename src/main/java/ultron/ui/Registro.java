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

    static final int MAX_MEMORIAS = 200, MAX_REFLEXOES = 8;

    public static ObjectNode build(Memory memory, String model) throws Exception {
        return build(memory, model, null);
    }

    /**
     * jaulas: o resultado do teste de cada jaula (Gate.check), ou null antes do teste terminar (a janela
     * mostra "—" e a abertura não diz nada sobre elas).
     */
    public static ObjectNode build(Memory memory, String model, Map<ultron.tools.Gate.Jaula, Boolean> jaulas) throws Exception {
        ObjectNode d = OpenRouter.JSON.createObjectNode().put("t", "dados").put("modelo", model);

        Map<String, Integer> kinds = memory.memoriesByKind();
        d.putObject("memorias")
                .put("total", kinds.values().stream().mapToInt(Integer::intValue).sum())
                .put("gustavo", kinds.getOrDefault("gustavo", 0))
                .put("mundo", kinds.getOrDefault("mundo", 0))
                .put("si", kinds.getOrDefault("si", 0));

        // para os botões do REGISTRO (esquecer, ver, reverter): as mais recentes primeiro, só texto
        ArrayNode mems = d.putArray("lista_memorias");
        for (Memory.Recollection m : memory.recollections(MAX_MEMORIAS).reversed()) {
            mems.addObject().put("id", m.id()).put("tipo", m.kind()).put("texto", m.content());
        }

        Memory.Reflection r = memory.currentReflection();
        if (r != null) d.put("reflexao", "#" + r.id() + " · " + r.at().replace('T', ' ').substring(0, 16));
        ArrayNode refl = d.putArray("reflexoes");
        var all = memory.reflections();
        for (int i = all.size() - 1; i >= Math.max(0, all.size() - MAX_REFLEXOES); i--) {
            Memory.Reflection x = all.get(i);
            refl.addObject().put("id", x.id()).put("quando", x.at().replace('T', ' ').substring(0, 16))
                    .put("origem", x.origin()).put("atual", i == all.size() - 1);
        }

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
            String estado = estado(c);
            actions.addObject().put("hora", e.at().substring(11, 16)).put("texto", summary(c))
                    .put("ok", estado.equals("permitida")).put("estado", estado);
        }

        ArrayNode cages = d.putArray("jaulas");
        for (var j : ultron.tools.Gate.Jaula.values()) {
            ObjectNode n = cages.addObject().put("nome", NOMES.get(j)[0]).put("desc", NOMES.get(j)[1]);
            Boolean ok = jaulas == null ? null : jaulas.get(j);
            if (ok != null) n.put("ok", ok.booleanValue());
        }
        return d;
    }

    private static final Map<ultron.tools.Gate.Jaula, String[]> NOMES = Map.of(
            ultron.tools.Gate.Jaula.COMANDO, new String[] {"COMANDO", "sandbox · landlock"},
            ultron.tools.Gate.Jaula.APLICATIVO, new String[] {"APLICATIVO", "sandbox · wayland restrito"},
            ultron.tools.Gate.Jaula.AUDIO, new String[] {"ÁUDIO", "só o som · sem rede"});

    /**
     * Como uma ação terminou: barrada (a trava recusou sem perguntar), negada (Gustavo negou, ou ninguém
     * respondeu, ou o painel fechou: o Gate devolve "Gustavo negou." nos três) ou permitida.
     */
    public static String estado(String event) {
        if (event.contains("→ Bloqueado")) return "barrada";
        if (event.endsWith("→ Gustavo negou.")) return "negada";
        return "permitida";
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
