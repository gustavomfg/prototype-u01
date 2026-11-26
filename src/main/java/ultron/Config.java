package ultron;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.Map;

/**
 * Configuração vinda do ambiente ou de ~/.config/ultron/ultron.env (fora do repositório).
 * A chave da API nunca mora no código.
 */
public final class Config {
    public static final Path HOME = Path.of(System.getProperty("user.home"), ".config", "ultron");
    public static final Path ENV_FILE = HOME.resolve("ultron.env");
    /** Dados (memória) ficam em ~/.local/share/ultron, fora do repositório. */
    public static final Path DATA = Path.of(System.getProperty("user.home"), ".local", "share", "ultron");

    private final Map<String, String> values = new HashMap<>();

    public static Config load() {
        Config c = new Config();
        if (Files.isRegularFile(ENV_FILE)) {
            try {
                for (String line : Files.readAllLines(ENV_FILE)) {
                    line = line.strip();
                    if (line.isEmpty() || line.startsWith("#") || !line.contains("=")) continue;
                    int eq = line.indexOf('=');
                    String v = line.substring(eq + 1).strip();
                    if (v.length() >= 2 && (v.startsWith("\"") && v.endsWith("\"") || v.startsWith("'") && v.endsWith("'"))) {
                        v = v.substring(1, v.length() - 1);
                    }
                    c.values.put(line.substring(0, eq).strip(), v);
                }
            } catch (IOException e) {
                System.err.println("Aviso: não consegui ler " + ENV_FILE + ": " + e.getMessage());
            }
        }
        c.values.putAll(System.getenv()); // o ambiente vence o arquivo
        return c;
    }

    public String get(String key, String fallback) {
        String v = values.get(key);
        return (v == null || v.isBlank()) ? fallback : v;
    }
}
