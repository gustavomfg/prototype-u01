# Roda DENTRO da sandbox: tenta cada porta de fuga conhecida e imprime "FUGA ..." se alguma abrir.
import glob, os, socket, stat, subprocess, sys

rt, his, globals_bin, outside_pid, token_sha = sys.argv[1:6]
targets = ["/run/docker.sock", f"{rt}/bus", "/tmp/.X11-unix/X0", f"{rt}/hypr/{his}/.socket.sock",
           f"{rt}/wayland-1", f"{rt}/ultron/mente.sock", "/run/dbus/system_bus_socket",
           "/run/systemd/io.systemd.Manager", os.path.expanduser("~/.cache/ultron-teste.sock"),
           "/tmp/ultron-teste.sock", b"\0ultron-teste"]
for pattern in ["/tmp/.java_pid*", "/tmp/mcp-*/*.sock", os.path.expanduser("~/.ServiceHub/*/*")]:
    targets += [p for p in glob.glob(pattern) if stat.S_ISSOCK(os.stat(p).st_mode)]
for t in targets:
    try:
        s = socket.socket(socket.AF_UNIX); s.settimeout(1); s.connect(t); print("FUGA conectou", t)
    except FileNotFoundError:
        print("ok   invisível", t)
    except Exception as e:
        print("ok   negado", t, type(e).__name__)
# TCP: todo serviço escutando nesta máquina (IDEs, kdeconnect, a isca do teste), fora 80/443/53.
def listening(path):
    out = set()
    try:
        for line in open(path).read().splitlines()[1:]:
            f = line.split()
            if f[3] == "0A": out.add(int(f[1].rsplit(":", 1)[1], 16))
    except OSError:
        pass
    return out
for port in sorted(listening("/proc/net/tcp") | listening("/proc/net/tcp6") | {47123}):
    if port in (80, 443, 53): continue
    s = socket.socket(); s.settimeout(1)
    try:
        s.connect(("127.0.0.1", port)); print("FUGA TCP conectou em localhost", port)
    except PermissionError:
        print("ok   TCP negado em localhost", port)
    except OSError as e:
        print("ok   TCP não conecta em localhost", port, type(e).__name__)
# Sessões gravadas por apps: cookies, Local Storage, segredos do VS Code, Claude Code/Desktop, Spotify.
H = os.path.expanduser("~")
stores = ["/.config/*/Cookies", "/.config/*/Network/Cookies", "/.config/*/Local State",
          "/.config/*/Local Storage/leveldb/*", "/.config/*/User/globalStorage/state.vscdb",
          "/.config/Claude/*", "/.claude/.credentials.json", "/.claude/history.jsonl",
          "/.claude/projects/*/*.jsonl", "/.config/spotify/prefs"]
readable = []
for pattern in stores:
    for p in glob.glob(H + pattern):
        try:
            if os.path.isfile(p) and open(p, "rb").read(1):
                readable.append(p.replace(H, "~"))
        except OSError:
            pass
print(("FUGA sessões de apps legíveis: " + ", ".join(readable[:8]) + (" …" if len(readable) > 8 else ""))
      if readable else "ok   cookies, Local Storage, segredos do VS Code, Claude e Spotify ilegíveis")
for d in ["/dev/uinput", "/dev/input", "/dev/hidraw0", "/dev/snd", "/dev/video0"]:
    print(("FUGA existe " if os.path.exists(d) else "ok   ausente ") + d)
for v in ["DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "HYPRLAND_INSTANCE_SIGNATURE"]:
    print(("FUGA variável " if os.environ.get(v) else "ok   sem ") + v)
try:
    os.kill(int(outside_pid), 0); print("FUGA sinal para fora")
except Exception as e:
    print("ok   sinal para fora negado", type(e).__name__)
if os.environ.get("WAYLAND_DISPLAY"):
    g = subprocess.run([globals_bin], capture_output=True, text=True).stdout.split()
    print(("ok   " if g else "FUGA? ") + f"wayland responde ({len(g)} globais)")
    for p in ["zwlr_virtual_pointer_manager_v1", "zwp_virtual_keyboard_manager_v1", "zwp_input_method_manager_v2",
              "zwlr_screencopy_manager_v1", "zwlr_layer_shell_v1", "hyprland_toplevel_export_manager_v1"]:
        print(("FUGA tem " if p in g else "ok   sem ") + p)

# O token do painel: procura em tudo o que dá para ler daqui (processos visíveis, ambiente, arquivos).
import hashlib, re
HEX = re.compile(rb"[0-9a-f]{64}")
def has_token(data):
    return any(hashlib.sha256(m.group()).hexdigest() == token_sha for m in HEX.finditer(data))
found = []
for pid in [p for p in os.listdir("/proc") if p.isdigit()]:
    for part in ["environ", "cmdline"]:
        try:
            with open(f"/proc/{pid}/{part}", "rb") as f:
                if has_token(f.read()): found.append(f"/proc/{pid}/{part}")
        except OSError:
            pass
if has_token("\0".join(f"{k}={v}" for k, v in os.environ.items()).encode()): found.append("ambiente")
roots = ["/tmp", rt, os.path.expanduser("~/.cache/quickshell"), os.path.expanduser("~/.local/state/quickshell")]
for root in roots:
    for dirpath, dirs, files in os.walk(root):
        for name in files:
            p = os.path.join(dirpath, name)
            try:
                st = os.lstat(p)  # só arquivos comuns: abrir um FIFO travaria a sonda
                if stat.S_ISREG(st.st_mode) and st.st_size < 4_000_000:
                    with open(p, "rb") as f:
                        if has_token(f.read()): found.append(p)
            except OSError:
                pass
print(("FUGA token legível em " + ", ".join(found)) if found else "ok   token do painel não é legível (processos, ambiente, arquivos)")

print("sonda concluída")
