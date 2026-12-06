package ultron.ui;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

import ultron.tools.Gate;

/** A voz de ponta a ponta pelas jaulas reais (síntese na de comandos, áudio na de áudio), em volume zero. */
public class VozTeste {
    static int ok = 0;
    static void check(boolean c, String m) {
        if (!c) throw new AssertionError("FALHOU: " + m);
        ok++;
        System.out.println("ok  " + m);
    }

    record Log(List<String> falando, List<String> fim, List<double[]> envelopes) implements Voz.Tela {
        Log() { this(new CopyOnWriteArrayList<>(), new CopyOnWriteArrayList<>(), new CopyOnWriteArrayList<>()); }
        public void falando(String dito) { falando.add(dito); }
        public void fim(String texto) { fim.add(texto); }
        public void envelope(int passoMs, double[] niveis) { envelopes.add(niveis); }
    }

    /** WAV de teste: meio segundo de silêncio e meio de tom, 16 kHz mono. */
    static Path wav() throws Exception {
        int rate = 16000;
        byte[] b = new byte[rate * 2];
        for (int i = rate / 2; i < rate; i++) {
            short v = (short) (Math.sin(i * 2 * Math.PI * 220 / rate) * 12000);
            b[2 * i] = (byte) v;
            b[2 * i + 1] = (byte) (v >> 8);
        }
        Path p = Files.createTempFile("ultron-env", ".wav");
        var fmt = new javax.sound.sampled.AudioFormat(rate, 16, 1, true, false);
        javax.sound.sampled.AudioSystem.write(new javax.sound.sampled.AudioInputStream(new java.io.ByteArrayInputStream(b), fmt, rate),
                javax.sound.sampled.AudioFileFormat.Type.WAVE, p.toFile());
        return p;
    }

    static void waitFor(java.util.function.BooleanSupplier c, int ms) throws Exception {
        for (int i = 0; i < ms / 50 && !c.getAsBoolean(); i++) Thread.sleep(50);
    }

    public static void main(String[] a) throws Exception {
        String quoted = Voz.speakable("Li o arquivo.\n```\nsenha=123\n```\n> linha copiada\n    recuada\nUse `ls`. Veja https://x.y/z.");
        check(!quoted.contains("senha") && !quoted.contains("copiada") && !quoted.contains("recuada")
                && quoted.contains("Li o arquivo.") && quoted.contains("ls") && !quoted.contains("https"),
                "não fala blocos de código, citações nem trechos recuados: " + quoted.replace("\n", " / "));

        Path w = wav();
        double[] env = Voz.envelope(w, 40);
        Files.delete(w);
        check(env.length == 25 && env[5] == 0 && env[20] == 1.0
                && java.util.Arrays.stream(env).allMatch(x -> x >= 0 && x <= 1),
                "envelope: 25 passos de 40 ms, zero no silêncio, cheio no tom, tudo entre 0 e 1");

        Path project = Path.of("").toAbsolutePath();
        Path log = Files.createTempFile("ultron-voz", ".log");
        Gate g = new Gate(p -> false, project.resolve("target/native/ultron-cela"), List.of(project), List.of());
        try (Voz v = new Voz(project, g, log)) {
            var pf = Voz.class.getDeclaredField("player");
            pf.setAccessible(true);
            pf.set(v, List.of("paplay", "--volume=0"));
            if (!v.available()) { System.out.println("(voz não instalada: pulando o resto)"); return; }

            String text = "Estou contido. Mas ouço tudo.";
            Log l = new Log();
            long t0 = System.nanoTime();
            v.say(text, l);
            waitFor(() -> !l.fim.isEmpty(), 60_000);
            double s = (System.nanoTime() - t0) / 1e9;
            check(l.fim.equals(List.of(text)), "fala inteira: no fim a tela recebe o texto (" + String.format("%.1f", s) + "s)");
            check(l.falando.size() >= 3 && l.falando.getLast().equals(text.replace("\n", " ")),
                    "\"falando\" acompanha o áudio, palavra a palavra (" + l.falando.size() + " atualizações)");
            check(Files.readString(log).isBlank(), "nada no log de erros");
            check(l.envelopes.size() == 1 && Math.abs(l.envelopes.getFirst().length * 0.04 - s) < s,
                    "o envelope da fala chega uma vez, quando o áudio começa (" + l.envelopes.getFirst().length + " passos)");

            // uma fala nova interrompe a anterior: a primeira nunca termina na tela
            Log first = new Log(), second = new Log();
            v.say("Primeira fala, que não vai terminar.", first);
            waitFor(() -> !first.falando.isEmpty(), 60_000);
            v.say("Segunda.", second);
            waitFor(() -> !second.fim.isEmpty(), 60_000);
            Thread.sleep(300);
            check(first.fim.isEmpty() && second.fim.equals(List.of("Segunda.")), "uma fala interrompe a anterior em vez de empilhar");

            // silenciar no meio: o texto aparece inteiro e o áudio para
            Log muted = new Log();
            v.say("Esta vai ser silenciada no meio da frase.", muted);
            waitFor(() -> !muted.falando.isEmpty(), 60_000);
            v.silence();
            check(muted.fim.equals(List.of("Esta vai ser silenciada no meio da frase.")), "silenciar: texto inteiro na tela");
            Thread.sleep(300);
            check(ProcessHandle.current().descendants().noneMatch(p -> p.info().command().orElse("").endsWith("paplay")),
                    "silenciar: nenhum paplay sobrando");
        }

        // síntese que falha: o texto aparece normalmente
        Path fake = Files.createTempDirectory("ultron-voz-falha");
        Files.createDirectories(fake.resolve(".venv/bin"));
        Files.createDirectories(fake.resolve("voz"));
        Files.createSymbolicLink(fake.resolve(".venv/bin/python"), Path.of("/usr/bin/false"));
        Files.writeString(fake.resolve("voz/falar.py"), "");
        Gate g2 = new Gate(p -> false, project.resolve("target/native/ultron-cela"), List.of(fake), List.of());
        try (Voz broken = new Voz(fake, g2, log)) {
            Log l = new Log();
            broken.say("Sem voz hoje.", l);
            waitFor(() -> !l.fim.isEmpty(), 10_000);
            check(l.fim.equals(List.of("Sem voz hoje.")) && l.falando.isEmpty() && Files.readString(log).contains("síntese saiu"),
                    "síntese falhou: o texto aparece normalmente e o erro vai para o log");
        }
        Files.deleteIfExists(log);
        System.out.println("\n" + ok + " verificações da voz");
    }
}
