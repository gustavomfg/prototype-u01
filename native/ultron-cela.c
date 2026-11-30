// ultron-cela: as duas metades da sandbox que o Java (bwrap) não consegue fazer sozinho.
//
//   ultron-cela wayland <socket> -- <comando...>
//     Fora do bwrap. Cria um socket Wayland marcado como sandbox (wp_security_context_v1): os clientes
//     que entram por ele não veem teclado/mouse virtuais, input-method, captura de tela nem layer-shell.
//     O contexto vive enquanto o comando viver; depois o socket é apagado.
//
//   ultron-cela trancar [--socket-ok <pasta>]... [--tcp-ok <porta>]... -- <comando...>
//     Dentro do bwrap (Landlock proíbe mount, então tem de vir depois dele). Aplica Landlock:
//     - conexão a sockets Unix por caminho só dentro das pastas liberadas (docker, D-Bus, Hyprland,
//       X11, attach de JVM, editores: tudo negado);
//     - conexão TCP só nas portas liberadas (as do localhost, como IDEs e kdeconnect, ficam de fora);
//     - sockets abstratos e sinais só dentro da própria sandbox;
//     - no_new_privs: setuid não eleva privilégio.
//     Falha fechada: se o kernel não suportar, não executa o comando.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/landlock.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#include <wayland-client.h>
#include "security-context-v1-client-protocol.h"

static void die(const char *msg) {
    fprintf(stderr, "ultron-cela: %s%s%s\n", msg, errno ? ": " : "", errno ? strerror(errno) : "");
    exit(126);
}

// ------------------------------------------------------------------ wayland

static struct wp_security_context_manager_v1 *manager;

static void global(void *d, struct wl_registry *r, uint32_t name, const char *iface, uint32_t v) {
    (void) d; (void) v;
    if (strcmp(iface, wp_security_context_manager_v1_interface.name) == 0)
        manager = wl_registry_bind(r, name, &wp_security_context_manager_v1_interface, 1);
}
static void global_remove(void *d, struct wl_registry *r, uint32_t n) { (void) d; (void) r; (void) n; }
static const struct wl_registry_listener listener = { global, global_remove };

static int wayland(const char *path, char **cmd) {
    struct wl_display *dpy = wl_display_connect(NULL);
    if (!dpy) { errno = 0; die("sem conexão Wayland"); }
    struct wl_registry *reg = wl_display_get_registry(dpy);
    wl_registry_add_listener(reg, &listener, NULL);
    wl_display_roundtrip(dpy);
    if (!manager) { errno = 0; die("o compositor não oferece wp_security_context_v1"); }

    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    if (strlen(path) >= sizeof addr.sun_path) { errno = 0; die("caminho de socket longo demais"); }
    strcpy(addr.sun_path, path);
    unlink(path);
    int lfd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (lfd < 0 || bind(lfd, (struct sockaddr *) &addr, sizeof addr) < 0 || listen(lfd, 16) < 0) die("socket");
    int pipefd[2];
    if (pipe2(pipefd, O_CLOEXEC) < 0) die("pipe");

    struct wp_security_context_v1 *ctx = wp_security_context_manager_v1_create_listener(manager, lfd, pipefd[0]);
    wp_security_context_v1_set_sandbox_engine(ctx, "ultron");
    wp_security_context_v1_set_app_id(ctx, "ultron.app");
    wp_security_context_v1_commit(ctx);
    wp_security_context_v1_destroy(ctx);
    if (wl_display_roundtrip(dpy) < 0) { errno = 0; die("o compositor recusou o contexto"); }
    close(lfd);
    close(pipefd[0]);
    wl_display_disconnect(dpy); // a conexão privilegiada não chega ao comando

    pid_t child = fork();
    if (child < 0) die("fork");
    if (child == 0) {
        fcntl(pipefd[1], F_SETFD, 0); // herdado: o contexto acaba quando o último processo sair
        execvp(cmd[0], cmd);
        die("exec");
    }
    close(pipefd[1]);
    int status = 0;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
    unlink(path);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

// ------------------------------------------------------------------ landlock

#ifndef LANDLOCK_ACCESS_FS_RESOLVE_UNIX
#error "headers do kernel sem LANDLOCK_ACCESS_FS_RESOLVE_UNIX (Landlock ABI 9+)"
#endif

static int lock(char **allowed, int n, unsigned short *ports, int np, char **cmd) {
    long abi = syscall(SYS_landlock_create_ruleset, NULL, 0, LANDLOCK_CREATE_RULESET_VERSION);
    if (abi < 9) { errno = 0; die("kernel sem Landlock ABI 9 (conexão a sockets por caminho)"); }

    struct landlock_ruleset_attr attr = {
        .handled_access_fs = LANDLOCK_ACCESS_FS_RESOLVE_UNIX,
        .handled_access_net = LANDLOCK_ACCESS_NET_CONNECT_TCP,
        .scoped = LANDLOCK_SCOPE_ABSTRACT_UNIX_SOCKET | LANDLOCK_SCOPE_SIGNAL,
    };
    int rs = syscall(SYS_landlock_create_ruleset, &attr, sizeof attr, 0);
    if (rs < 0) die("landlock_create_ruleset");
    for (int i = 0; i < n; i++) {
        int fd = open(allowed[i], O_PATH | O_CLOEXEC | O_DIRECTORY);
        if (fd < 0) continue; // pasta ausente: nada a liberar
        struct landlock_path_beneath_attr pb = { .allowed_access = LANDLOCK_ACCESS_FS_RESOLVE_UNIX, .parent_fd = fd };
        if (syscall(SYS_landlock_add_rule, rs, LANDLOCK_RULE_PATH_BENEATH, &pb, 0) < 0) die("landlock_add_rule");
        close(fd);
    }
    for (int i = 0; i < np; i++) {
        struct landlock_net_port_attr np_attr = { .allowed_access = LANDLOCK_ACCESS_NET_CONNECT_TCP, .port = ports[i] };
        if (syscall(SYS_landlock_add_rule, rs, LANDLOCK_RULE_NET_PORT, &np_attr, 0) < 0) die("landlock_add_rule (porta)");
    }
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) < 0) die("no_new_privs");
    if (syscall(SYS_landlock_restrict_self, rs, 0) < 0) die("landlock_restrict_self");
    close(rs);
    execvp(cmd[0], cmd);
    die("exec");
    return 127;
}

int main(int argc, char **argv) {
    if (argc >= 5 && strcmp(argv[1], "wayland") == 0 && strcmp(argv[3], "--") == 0) return wayland(argv[2], argv + 4);
    if (argc >= 4 && strcmp(argv[1], "trancar") == 0) {
        char *allowed[64]; int n = 0, i = 2;
        unsigned short ports[64]; int np = 0;
        for (; i + 1 < argc; i += 2) {
            if (strcmp(argv[i], "--socket-ok") == 0 && n < 64) allowed[n++] = argv[i + 1];
            else if (strcmp(argv[i], "--tcp-ok") == 0 && np < 64) {
                char *end; long p = strtol(argv[i + 1], &end, 10);
                if (*end || p < 1 || p > 65535) { errno = 0; die("porta TCP inválida"); }
                ports[np++] = (unsigned short) p;
            } else break;
        }
        if (i < argc && strcmp(argv[i], "--") == 0 && i + 1 < argc) return lock(allowed, n, ports, np, argv + i + 1);
    }
    fprintf(stderr, "uso: ultron-cela wayland <socket> -- <cmd...>\n"
                    "     ultron-cela trancar [--socket-ok <pasta>]... [--tcp-ok <porta>]... -- <cmd...>\n");
    return 2;
}
