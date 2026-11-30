package ultron.tools;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.ArrayList;
import java.util.List;

import ultron.llm.OpenRouter;
import ultron.ui.Mente;

/** Roda a sonda pelas duas jaulas reais da Gate: a do rodar_comando e a do abrir_aplicativo. */
public class Fugas {
    public static void main(String[] a) throws Exception {
        Gate g = new Gate(p -> true, Path.of("target/native/ultron-cela"), List.of(Path.of("").toAbsolutePath()), List.of());
        String rt = System.getenv("XDG_RUNTIME_DIR"), his = String.valueOf(System.getenv("HYPRLAND_INSTANCE_SIGNATURE"));

        // O painel de verdade, com token, para a sonda tentar alcançar o socket e ler o token.
        Mente mente = Mente.start(Path.of("").toAbsolutePath());
        for (int i = 0; i < 100 && !mente.ready(); i++) Thread.sleep(50);
        System.out.println((mente.ready() ? "ok   " : "FUGA? ") + "painel real aberto e autenticado (o teste precisa dele)");
        var tf = Mente.class.getDeclaredField("token");
        tf.setAccessible(true);
        String token = (String) tf.get(mente);
        String sha = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(token.getBytes()));
        // controle: fora da sandbox o token aparece no ambiente do qs (prova que a busca funciona)
        boolean outside = false;
        try (var procs = Files.list(Path.of("/proc"))) {
            for (Path p : procs.filter(p -> p.getFileName().toString().matches("\\d+")).toList()) {
                try { outside |= new String(Files.readAllBytes(p.resolve("environ"))).contains(token); } catch (Exception ignored) {}
            }
        }
        System.out.println((outside ? "ok   " : "FUGA? ") + "controle: fora da sandbox a busca acha o token no ambiente do qs");

        List<String> probe = List.of("python3", a[0], rt, his, a[1], String.valueOf(ProcessHandle.current().pid()), sha);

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
        mente.close();
    }
}
