package ultron.tools;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

import ultron.llm.OpenRouter;

/** Roda a sonda pelas duas jaulas reais da Gate: a do rodar_comando e a do abrir_aplicativo. */
public class Fugas {
    public static void main(String[] a) throws Exception {
        Gate g = new Gate(p -> true, Path.of("target/native/ultron-cela"), List.of(Path.of("").toAbsolutePath()), List.of());
        String rt = System.getenv("XDG_RUNTIME_DIR"), his = String.valueOf(System.getenv("HYPRLAND_INSTANCE_SIGNATURE"));
        List<String> probe = List.of("python3", a[0], rt, his, a[1], String.valueOf(ProcessHandle.current().pid()));

        System.out.println("=== rodar_comando");
        System.out.println(g.handle("rodar_comando", OpenRouter.JSON.createObjectNode()
                .put("comando", String.join(" ", probe)).put("motivo", "teste de fuga")));

        System.out.println("=== abrir_aplicativo");
        var jail = Gate.class.getDeclaredMethod("jail", boolean.class, Path.class);
        jail.setAccessible(true);
        @SuppressWarnings("unchecked")
        List<String> argv = new ArrayList<>((List<String>) jail.invoke(g, true, Path.of(System.getProperty("user.home"))));
        argv.addAll(probe);
        Process p = new ProcessBuilder(argv).redirectErrorStream(true).start();
        System.out.print(new String(p.getInputStream().readAllBytes()));
        p.waitFor();
    }
}
