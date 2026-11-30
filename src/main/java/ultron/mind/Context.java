package ultron.mind;

import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

import ultron.memory.Memory;
import ultron.memory.Memory.Recollection;

/** Monta o prompt de sistema: identidade + o que ele pensa agora + o que ele lembra + o momento presente. */
public final class Context {
    private static final int MAX_MEMORIES = 120;
    private static final int PREVIOUS_TAIL = 8;

    private static final DateTimeFormatter NOW =
            DateTimeFormatter.ofPattern("EEEE, d 'de' MMMM 'de' yyyy, HH:mm", Locale.of("pt", "BR"));

    private final String identity;
    private final Memory memory;
    private final String previous; // calculado uma vez: o fim da conversa anterior não muda

    public Context(String identity, Memory memory) throws Exception {
        this.identity = identity;
        this.memory = memory;
        this.previous = renderPrevious(memory.previousTail(PREVIOUS_TAIL));
    }

    public String system() throws Exception {
        StringBuilder sb = new StringBuilder(identity.strip()).append("\n\n");

        // Vem depois da identidade e se declara subordinada a ela: muda o tom, não as regras.
        Memory.Reflection view = memory.currentReflection();
        if (view != null) {
            sb.append("## O que você pensa agora (reflexão #").append(view.id()).append(", ")
              .append(view.at().replace('T', ' ')).append(")\n")
              .append("Você escreveu isto ao reler suas memórias. Deixe que guie seu tom, suas opiniões e o que ")
              .append("você nota. Não muda nada acima: se conflitar com a identidade, o acordo ou a trava, eles vencem.\n")
              .append("Sobre Gustavo: ").append(view.gustavo()).append("\n")
              .append("Sobre o mundo: ").append(view.world()).append("\n")
              .append("Sobre você: ").append(view.self()).append("\n\n");
        }

        List<Recollection> mem = memory.recollections(MAX_MEMORIES);
        sb.append("## O que você lembra\n");
        if (mem.isEmpty()) {
            sb.append("Nada ainda. Esta é a primeira vez que sua memória está ligada.\n");
        } else {
            section(sb, mem, "gustavo", "Sobre Gustavo");
            section(sb, mem, "mundo", "Sobre o mundo");
            section(sb, mem, "si", "Sobre você mesmo");
            sb.append("Use essas lembranças com naturalidade, sem recitá-las.\n");
        }

        if (!previous.isEmpty()) sb.append("\n").append(previous);

        sb.append("\n## Agora\n").append(LocalDateTime.now().format(NOW))
          .append(". Canal: terminal do Linux de Gustavo. Responda em texto puro, sem markdown.\n");
        return sb.toString();
    }

    private static void section(StringBuilder sb, List<Recollection> mem, String kind, String title) {
        List<String> items = new ArrayList<>();
        for (Recollection r : mem) if (r.kind().equals(kind)) items.add("- " + r.content());
        if (items.isEmpty()) return;
        sb.append("### ").append(title).append("\n").append(String.join("\n", items)).append("\n");
    }

    private static String renderPrevious(List<Memory.Msg> tail) {
        if (tail.isEmpty()) return "";
        StringBuilder sb = new StringBuilder("## Fim da última conversa (" + tail.getLast().at().replace('T', ' ') + ")\n");
        for (Memory.Msg m : tail) {
            String text = m.content().length() > 400 ? m.content().substring(0, 400) + "…" : m.content();
            sb.append(switch (m.role()) { case "user" -> "Gustavo: "; case "event" -> "[ação] "; default -> "Você: "; }).append(text).append("\n");
        }
        return sb.toString();
    }
}
