package ultron.ui;

import java.io.File;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.LocalDateTime;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import javax.sound.sampled.AudioFileFormat;
import javax.sound.sampled.AudioSystem;

import ultron.tools.Gate;
import ultron.tools.Gate.Jaula;

/**
 * A voz do Ultron. Só fala o texto das respostas dele (nunca resultado de ferramenta) e, mesmo nelas,
 * pula blocos de código e citações, onde costuma estar o conteúdo de arquivos lidos.
 *
 * 1. Síntese: voz/falar.py (Piper + ffmpeg) na jaula de comandos (sem sessão, TCP só 80/443/53).
 * 2. Áudio: paplay na jaula de áudio (só o socket do PulseAudio/PipeWire, nenhum TCP).
 *
 * Uma fala nova interrompe a anterior. Interrompida, uma fala não chama mais a tela. Falha na síntese ou
 * no áudio: a tela recebe o texto inteiro, como se a voz estivesse desligada.
 */
public final class Voz implements AutoCloseable {
    /** O que a voz faz aparecer na tela. */
    public interface Tela {
        /** Enquanto o áudio toca: o trecho já dito. */
        void falando(String dito);
        /** Acabou (ou falhou, ou foi silenciada): o texto inteiro. */
        void fim(String texto);
        /** O áudio começou: o nível dele (0 a 1) a cada passoMs, a fala inteira, para a boca da Marota. */
        default void envelope(int passoMs, double[] niveis) {}
    }

    static final int PASSO_MS = 40;

    private static final int MAX_CHARS = 1500;  // respostas longas: fala o começo, até um fim de frase
    private static final int SYNTH_TIMEOUT_S = 60;

    private final Path project;
    private final Gate gate;
    private final Path log;
    private Path dir;                // WAVs temporários, pasta 0700 em /tmp (a jaula de comandos escreve lá)
    private final Object lock = new Object();
    private long gen;                // muda a cada fala nova ou interrupção
    private Process proc;            // o processo da vez: síntese ou áudio
    private String speaking;         // o texto da fala em andamento
    private Tela tela;
    List<String> player = List.of("paplay"); // os testes tocam em volume zero

    public Voz(Path project, Gate gate, Path log) {
        this.project = project;
        this.gate = gate;
        this.log = log;
    }

    /** O ambiente da voz existe (uv em .venv e o script); os modelos o próprio falar.py confere. */
    public boolean available() {
        return Files.isExecutable(project.resolve(".venv/bin/python")) && Files.isRegularFile(project.resolve("voz/falar.py"));
    }

    /** Começa a falar, interrompendo a fala anterior. Volta na hora; a tela é chamada de outra thread. */
    public void say(String text, Tela t) {
        long mine;
        synchronized (lock) {
            stopLocked();
            mine = gen;
            speaking = text;
            tela = t;
        }
        Thread.ofVirtual().name("voz").start(() -> run(mine, text, t));
    }

    /** Interrompe sem chamar a tela (quem chama vai mudar o estado logo em seguida). */
    public void stop() {
        synchronized (lock) { stopLocked(); }
    }

    /** O botão de silenciar: interrompe e mostra o texto inteiro, como sem voz. */
    public void silence() {
        synchronized (lock) {
            String text = speaking;
            Tela t = tela;
            stopLocked();
            if (text != null && t != null) t.fim(text);
        }
    }

    private void stopLocked() {
        gen++;
        speaking = null;
        tela = null;
        Process p = proc;
        proc = null;
        if (p != null) kill(p);
    }

    private void run(long mine, String text, Tela t) {
        Path wav = null;
        try {
            String spoken = speakable(text);
            if (spoken.isBlank()) { finish(mine, t, text); return; }
            wav = Files.createTempFile(dir(), "fala-", ".wav");

            // 1. síntese, na jaula de comandos; o texto vai pela entrada padrão (é dado, nunca comando)
            ProcessBuilder pb = gate.sandboxed(Jaula.COMANDO, project, List.of(
                    project.resolve(".venv/bin/python").toString(), "-I", project.resolve("voz/falar.py").toString(),
                    "--saida", wav.toString()));
            pb.redirectOutput(ProcessBuilder.Redirect.DISCARD).redirectError(ProcessBuilder.Redirect.appendTo(log.toFile()));
            Process synth = start(mine, pb);
            if (synth == null) return;
            try (OutputStream in = synth.getOutputStream()) {
                in.write(spoken.getBytes(StandardCharsets.UTF_8));
            }
            if (!synth.waitFor(SYNTH_TIMEOUT_S, TimeUnit.SECONDS)) { kill(synth); throw new IOException("síntese passou de " + SYNTH_TIMEOUT_S + "s"); }
            if (!current(mine)) return;
            if (synth.exitValue() != 0) throw new IOException("síntese saiu com " + synth.exitValue());
            AudioFileFormat f = AudioSystem.getAudioFileFormat(wav.toFile());
            double seconds = f.getFrameLength() / (double) f.getFormat().getFrameRate();
            double[] levels;
            try {
                levels = envelope(wav, PASSO_MS);
            } catch (Exception e) {
                levels = new double[0]; // sem envelope a boca só fica parada; a fala segue
                note("envelope: " + e.getMessage());
            }

            // 2. áudio, na jaula só de áudio; "falando" dura o que o áudio durar
            ProcessBuilder play = gate.sandboxed(Jaula.AUDIO, dir(), concat(player, wav.toString()));
            play.redirectInput(ProcessBuilder.Redirect.from(new File("/dev/null")))
                .redirectOutput(ProcessBuilder.Redirect.DISCARD).redirectError(ProcessBuilder.Redirect.appendTo(log.toFile()));
            Process player = start(mine, play);
            if (player == null) return;
            synchronized (lock) {
                if (gen == mine) t.envelope(PASSO_MS, levels);
            }
            String[] words = spoken.strip().split("\\s+");
            long t0 = System.nanoTime();
            while (!player.waitFor(200, TimeUnit.MILLISECONDS)) {
                double done = (System.nanoTime() - t0) / 1e9 / Math.max(seconds, 0.1);
                int n = Math.max(1, Math.min(words.length, (int) Math.ceil(done * words.length)));
                synchronized (lock) {
                    if (gen != mine) return;
                    t.falando(String.join(" ", List.of(words).subList(0, n)));
                }
            }
            if (player.exitValue() != 0 && current(mine)) note("áudio saiu com " + player.exitValue());
            finish(mine, t, text);
        } catch (Exception e) {
            if (current(mine)) note(e.getClass().getSimpleName() + ": " + e.getMessage());
            finish(mine, t, text); // o texto aparece normalmente
        } finally {
            if (wav != null) try { Files.deleteIfExists(wav); } catch (IOException ignored) {}
        }
    }

    /** Lança o processo só se esta fala ainda vale; registra para poder ser interrompido. */
    private Process start(long mine, ProcessBuilder pb) throws IOException {
        synchronized (lock) {
            if (gen != mine) return null;
            proc = pb.start();
            return proc;
        }
    }

    private static List<String> concat(List<String> cmd, String last) {
        List<String> out = new java.util.ArrayList<>(cmd);
        out.add(last);
        return out;
    }

    private boolean current(long mine) {
        synchronized (lock) { return gen == mine; }
    }

    private void finish(long mine, Tela t, String text) {
        synchronized (lock) {
            if (gen != mine) return;
            proc = null;
            speaking = null;
            tela = null;
            t.fim(text);
        }
    }

    private static void kill(Process p) {
        p.descendants().forEach(ProcessHandle::destroyForcibly);
        p.destroyForcibly(); // bwrap leva junto o que estiver dentro (--die-with-parent, PIDs isolados)
    }

    private synchronized Path dir() throws IOException {
        if (dir == null) dir = Files.createTempDirectory("ultron-voz-"); // 0700
        return dir;
    }

    private void note(String msg) {
        try {
            Files.writeString(log, LocalDateTime.now().withNano(0) + " voz: " + msg + "\n", StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE, StandardOpenOption.APPEND);
        } catch (IOException ignored) {}
    }

    /**
     * O nível do áudio a cada passoMs: RMS da janela, normalizado pelo pico da fala (com folga, para a boca
     * abrir de verdade nas sílabas fortes) e arredondado em 2 casas. Só números: é o que vai para a tela.
     */
    public static double[] envelope(Path wav, int passoMs) throws IOException, javax.sound.sampled.UnsupportedAudioFileException {
        try (var src = AudioSystem.getAudioInputStream(wav.toFile())) {
            var f = src.getFormat();
            var pcm = new javax.sound.sampled.AudioFormat(f.getSampleRate(), 16, f.getChannels(), true, false);
            try (var in = AudioSystem.getAudioInputStream(pcm, src)) {
                byte[] b = in.readAllBytes();
                int frame = 2 * f.getChannels();
                int per = Math.max(1, Math.round(f.getSampleRate() * passoMs / 1000f));
                int n = (b.length / frame + per - 1) / per;
                double[] rms = new double[n];
                double peak = 1;
                for (int w = 0; w < n; w++) {
                    double sum = 0;
                    int count = 0;
                    for (int i = w * per * frame; i < Math.min(b.length - 1, (w + 1) * per * frame); i += 2, count++) {
                        int v = (short) ((b[i] & 0xff) | (b[i + 1] << 8));
                        sum += (double) v * v;
                    }
                    rms[w] = Math.sqrt(sum / Math.max(1, count));
                    peak = Math.max(peak, rms[w]);
                }
                for (int w = 0; w < n; w++) rms[w] = Math.round(Math.min(1, rms[w] / peak * 1.3) * 100) / 100.0;
                return rms;
            }
        }
    }

    // ------------------------------------------------------------------ o que é falado

    private static final Pattern FENCED = Pattern.compile("(?s)```.*?(```|$)|~~~.*?(~~~|$)");
    private static final Pattern QUOTE = Pattern.compile("(?m)^\\s*>.*$");
    private static final Pattern INDENTED = Pattern.compile("(?m)^(?: {4}|\\t).*$");
    private static final Pattern INLINE = Pattern.compile("`([^`\\n]*)`");
    private static final Pattern URL = Pattern.compile("https?://\\S+");
    private static final Pattern MARKS = Pattern.compile("[*_#|]+|^\\s*[-+]\\s+", Pattern.MULTILINE);

    /**
     * Só a fala dele: sem blocos de código, citações e trechos recuados (onde vai conteúdo de arquivo),
     * sem marcas de markdown e endereços. Código em linha curto (um nome, um comando) fica; longo sai.
     */
    public static String speakable(String text) {
        String s = FENCED.matcher(text).replaceAll(" ");
        s = QUOTE.matcher(s).replaceAll(" ");
        s = INDENTED.matcher(s).replaceAll(" ");
        s = INLINE.matcher(s).replaceAll(m -> m.group(1).length() <= 30 ? Matcher.quoteReplacement(m.group(1)) : " ");
        s = URL.matcher(s).replaceAll("um endereço");
        s = MARKS.matcher(s).replaceAll(" ");
        s = s.replaceAll("[ \\t]+", " ").replaceAll("\\s*\\n\\s*", "\n").strip();
        if (s.length() > MAX_CHARS) {
            String cut = s.substring(0, MAX_CHARS);
            int end = Math.max(cut.lastIndexOf(". "), Math.max(cut.lastIndexOf("? "), cut.lastIndexOf("! ")));
            s = end > MAX_CHARS / 3 ? cut.substring(0, end + 1) : cut;
        }
        return s;
    }

    @Override
    public void close() {
        stop();
        Path d = dir;
        if (d == null) return;
        try (var files = Files.list(d)) {
            for (Path f : files.toList()) Files.deleteIfExists(f);
            Files.deleteIfExists(d);
        } catch (IOException ignored) {}
    }
}
