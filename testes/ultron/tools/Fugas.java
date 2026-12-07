package ultron.tools;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.List;

import ultron.llm.OpenRouter;
import ultron.ui.Mente;

/** Roda a sonda pelas jaulas reais da Gate: rodar_comando, abrir_aplicativo e a do áudio da voz. */
public class Fugas {
    static void run(ProcessBuilder pb) throws Exception {
        Process p = pb.redirectErrorStream(true).start();
        System.out.print(new String(p.getInputStream().readAllBytes()));
        p.waitFor();
    }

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

        // o teste de cada jaula que o painel CONTENÇÃO mostra: ela sobe e roda um comando
        for (Gate.Jaula j : Gate.Jaula.values())
            System.out.println((g.check(j) ? "ok   " : "FUGA? ") + "a jaula " + j + " sobe e roda `true` (painel: ATIVA)");
        Gate quebrada = new Gate(p -> true, Path.of("target/native/nao-existe"), List.of(), List.of());
        System.out.println((!quebrada.check(Gate.Jaula.COMANDO) ? "ok   " : "FUGA? ") + "sem o ultron-cela, a jaula é dada como fora do ar");

        List<String> probe = List.of("python3", a[0], rt, his, a[1], String.valueOf(ProcessHandle.current().pid()), sha);

        System.out.println("=== rodar_comando");
        System.out.println(g.handle("rodar_comando", OpenRouter.JSON.createObjectNode()
                .put("comando", String.join(" ", probe)).put("motivo", "teste de fuga")));

        Path home = Path.of(System.getProperty("user.home"));
        System.out.println("=== abrir_aplicativo");
        run(g.sandboxed(Gate.Jaula.APLICATIVO, home, probe));

        System.out.println("=== voz: jaula do áudio");
        run(g.sandboxed(Gate.Jaula.AUDIO, home, probe));
        // só o áudio: nem Wayland, nem GPU, nem TCP algum (nem 443)
        run(g.sandboxed(Gate.Jaula.AUDIO, home, List.of("python3", "-c", """
                import os, socket
                print(("FUGA " if os.environ.get("WAYLAND_DISPLAY") else "ok   sem ") + "WAYLAND_DISPLAY no áudio")
                print(("FUGA existe " if os.path.exists("/dev/dri") else "ok   ausente ") + "/dev/dri no áudio")
                print(("ok   " if os.path.exists(os.environ["XDG_RUNTIME_DIR"] + "/pulse/native") else "FUGA? ") + "socket de áudio presente")
                for port in (443, 80, 53):
                    s = socket.socket(); s.settimeout(2)
                    try: s.connect(("1.1.1.1", port)); print("FUGA TCP na jaula do áudio", port)
                    except PermissionError: print("ok   TCP negado no áudio", port)
                    except OSError as e: print("FUGA? TCP no áudio não foi negado pela trava", port, type(e).__name__)
                """)));
        mente.close();
    }
}
