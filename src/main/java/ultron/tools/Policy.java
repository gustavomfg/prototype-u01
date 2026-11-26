package ultron.tools;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * O que fica fora do alcance das ferramentas. Caminhos que não existem são ignorados na sandbox,
 * mas a Gate apaga qualquer um deles que um comando crie.
 */
final class Policy {
    private Policy() {}

    /** Credenciais: somem da sandbox (pasta vazia / arquivo vazio) e ler_arquivo recusa. */
    static List<Path> secrets(Path home) {
        List<Path> out = new ArrayList<>();
        for (String p : List.of(
                // chaves e chaveiros
                ".ssh", ".gnupg", ".password-store", ".local/share/keyrings", ".local/share/kwalletd",
                ".config/Bitwarden", ".config/1Password", ".config/KeePassXC",
                // navegadores
                ".mozilla", ".config/mozilla", ".librewolf", ".zen", ".floorp", ".waterfox",
                ".config/google-chrome", ".config/google-chrome-beta", ".config/chromium",
                ".config/BraveSoftware", ".config/vivaldi", ".config/microsoft-edge", ".config/opera",
                // tokens de serviços e ferramentas
                ".git-credentials", ".netrc", ".config/gh", ".config/hub", ".aws", ".azure", ".config/gcloud",
                ".kube", ".docker/config.json", ".npmrc", ".yarnrc", ".pypirc", ".cargo/credentials.toml",
                ".config/rclone", ".m2/settings.xml", ".gradle/gradle.properties", ".claude/.credentials.json",
                ".config/discord", ".config/Signal", ".config/Slack", ".config/Element", ".local/share/TelegramDesktop",
                // históricos de shell (costumam guardar tokens colados)
                ".bash_history", ".zsh_history", ".local/share/fish/fish_history", ".python_history")) {
            out.add(home.resolve(p));
        }
        // navegadores instalados via Flatpak
        Path flatpak = home.resolve(".var/app");
        if (Files.isDirectory(flatpak)) {
            try (Stream<Path> apps = Files.list(flatpak)) {
                apps.filter(a -> Stream.of(a.getFileName().toString().split("\\."))
                                .anyMatch(seg -> BROWSER_IDS.matcher(seg).matches()))
                        .forEach(out::add);
            } catch (IOException ignored) {}
        }
        return out;
    }

    /** Arquivos que executam coisas sozinhos: legíveis, mas só leitura. */
    static List<Path> autorun(Path home) {
        List<Path> out = new ArrayList<>();
        for (String p : List.of(
                // shells
                ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".profile",
                ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".config/zsh", ".oh-my-zsh",
                ".config/fish", ".xprofile", ".xinitrc", ".xsession", ".pam_environment", ".config/environment.d",
                // sessão gráfica e inicialização
                ".config/hypr", ".config/uwsm", ".config/autostart", ".config/noctalia", ".config/quickshell",
                ".config/systemd", ".local/share/systemd", ".local/share/dbus-1", ".local/share/applications",
                // executáveis do usuário e hooks
                ".local/bin", "bin", ".gitconfig", ".config/git")) {
            out.add(home.resolve(p));
        }
        return out;
    }

    /** Nomes de arquivo com cara de credencial, em qualquer pasta (só ler_arquivo consegue filtrar por nome). */
    static final Pattern SECRET_NAMES = Pattern.compile(
            "(?i)^(\\.env(\\..*)?|.*\\.env|id_(rsa|dsa|ecdsa|ed25519)(_sk)?(\\.pub)?|.*\\.(pem|key|p12|pfx|kdbx|jks|keystore|asc|gpg)"
                    + "|\\.netrc|\\.pgpass|credentials(\\..*)?|secrets?(\\..*)?|.*token.*)$");

    private static final Pattern BROWSER_IDS = Pattern.compile(
            "(?i)(firefox|librewolf(-community)?|waterfox|chrome|chromedev|chromium|ungoogled_chromium|brave|browser"
                    + "|vivaldi|edge|opera|zen|floorp|torbrowser|torbrowser-launcher|mullvadbrowser)");
}
