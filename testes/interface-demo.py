#!/usr/bin/env python3
"""Demonstração da interface (interface/shell.qml) sem o Java e sem o modelo, para testes.

Fala o mesmo protocolo do Java (ui/Mente): ola com token, estado, dados, pedido, fim_pedido, passagem.

Os dados do registro vêm do banco real, aberto só para leitura. O pedido de permissão é de mentira:
clicar em Permitir ou Negar só imprime a resposta aqui.

Uso: testes/interface-demo.py [--janela] [--retratos <pasta>] [--filme <pasta>]   (PASSO=segundos por estado)
Com --filme, a interface salva quadros a cada 100 ms e no fim sai um GIF por estado na mesma pasta.
"""
import json, os, secrets, socket, sqlite3, subprocess, sys, tempfile, time
from datetime import date

here = os.path.dirname(os.path.abspath(__file__))
args = sys.argv[1:]
window = "--janela" in args
shots = args[args.index("--retratos") + 1] if "--retratos" in args else ""
movie = args[args.index("--filme") + 1] if "--filme" in args else ""
step = float(os.environ.get("PASSO", "4"))
db = os.environ.get("ULTRON_DB", os.path.expanduser("~/.local/share/ultron/ultron.db"))


def real_data():
    """O que o Java vai mandar depois, lido do mesmo banco."""
    d = {"t": "dados", "demo": True, "modelo": os.environ.get("ULTRON_MODEL", "(não lido na demonstração)")}
    if not os.path.exists(db):
        return d
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    kinds = dict(con.execute("select kind, count(*) from memories group by kind").fetchall())
    d["memorias"] = {"total": sum(kinds.values()), "gustavo": kinds.get("gustavo", 0),
                     "mundo": kinds.get("mundo", 0), "si": kinds.get("si", 0)}
    try:
        r = con.execute("select id, at from reflections order by id desc limit 1").fetchone()
        if r: d["reflexao"] = f"#{r[0]} · {r[1].replace('T', ' ')[:16]}"
    except sqlite3.OperationalError:
        pass
    today = date.today().isoformat() + "%"
    d["hoje"] = {"falas": con.execute("select count(*) from messages where role='user' and at like ?", (today,)).fetchone()[0]}
    events = con.execute("select at, content from messages where role='event' order by id desc").fetchall()
    def ok(c): return not (c.endswith("→ Gustavo negou.") or "→ Bloqueado" in c)
    todays = [c for a, c in events if a.startswith(today[:-1])]
    try:  # as mesmas decisões que o Java grava (ui/Registro), quando o banco já tem a tabela
        dec = dict(con.execute("select outcome, count(*) from decisions where at like ? group by outcome", (today,)).fetchall())
        d["hoje"]["permitidas"] = dec.get("permitido", 0)
        d["hoje"]["negadas"] = dec.get("negado", 0) + dec.get("barrado", 0)
    except sqlite3.OperationalError:  # banco antigo: estima pelos eventos de ferramenta
        d["hoje"]["permitidas"] = sum(1 for c in todays if ok(c))
        d["hoje"]["negadas"] = len(todays) - d["hoje"]["permitidas"]
    d["hoje"]["permissoes"] = d["hoje"]["permitidas"] + d["hoje"]["negadas"]
    try:  # contadas pelo próprio programa a cada envio ao OpenRouter
        req = dict(con.execute("select purpose, n from requests where day = ?", (date.today().isoformat(),)).fetchall())
    except sqlite3.OperationalError:
        req = {}  # banco ainda sem a tabela: o Ultron novo ainda não rodou
    d["requisicoes"] = {"total": sum(req.values()), **req}
    def short(c):
        tool, _, rest = c.partition(" ")
        try:
            a = json.loads(rest.rsplit(" → ", 1)[0])
            arg = a.get("comando") or a.get("caminho") or a.get("app") or ""
        except Exception:
            arg = ""
        return f"{tool} {arg}".strip()
    d["acoes"] = [{"hora": a[11:16], "texto": short(c), "ok": ok(c)} for a, c in events[:6]]
    d["memorias_total"] = d["memorias"]["total"]
    return d


data = real_data()
mem = data.get("memorias_total", 0)
token = secrets.token_hex(32)
tmp = tempfile.mkdtemp(prefix="ultron-demo-", dir=os.environ["XDG_RUNTIME_DIR"])
path = os.path.join(tmp, "mente.sock")
srv = socket.socket(socket.AF_UNIX); srv.bind(path); os.chmod(path, 0o600); srv.listen()
env = {**os.environ, "ULTRON_MENTE": path, "ULTRON_TOKEN": token}
if window: env["ULTRON_MENTE_JANELA"] = "1"
if shots: os.makedirs(shots, exist_ok=True); env["ULTRON_MENTE_RETRATO"] = os.path.abspath(shots)
if movie: os.makedirs(os.path.join(movie, "quadros"), exist_ok=True); env["ULTRON_MENTE_FILME"] = os.path.abspath(os.path.join(movie, "quadros"))
qs = subprocess.Popen(["qs", "-p", os.path.join(here, "..", "interface")], env=env)
c, _ = srv.accept()
reader = c.makefile("r")
hello = json.loads(reader.readline())
print("olá do painel:", "token certo" if hello.get("token") == token else "TOKEN ERRADO", flush=True)


def send(obj): c.sendall((json.dumps(obj) + "\n").encode())
def state(modo, fala=""): print(modo, flush=True); send({"t": "estado", "modo": modo, "fala": fala, "memorias": mem})


try:
    send(data)
    state("repouso"); time.sleep(step)
    state("pensando"); time.sleep(step)
    text = "Li o diretório inteiro. Três projetos parados há meses; um deles ainda compila. Quer que eu diga qual?"
    words = text.split()
    for i in range(1, len(words) + 1):
        state("falando", " ".join(words[:i])) if i in (1, len(words)) else send(
            {"t": "estado", "modo": "falando", "fala": " ".join(words[:i]), "memorias": mem})
        time.sleep(step / len(words) * 1.6)
    state("repouso", text); time.sleep(step)
    state("pedindo", "listar a pasta de projetos")
    send({"t": "pedido", "id": 1, "ferramenta": "rodar_comando",
          "motivo": "Listar a sua pasta de projetos, como você pediu.",
          "exato": ["$ ls -la ~/Documentos/projetos", "em: /home/g",
                    "sandbox: credenciais ocultas; sem sessão gráfica; TCP só 80/443/53; limite 60s"]})
    c.settimeout(step * 2)
    try:
        answer = reader.readline().strip()
        print("resposta:", answer or "(painel fechou)", flush=True)
    except socket.timeout:
        answer = ""
        print("resposta: ninguém clicou (o Java negaria)", flush=True)
    c.settimeout(None)
    send({"t": "fim_pedido", "id": 1})
    if shots or '"permitir": true' in answer:
        send({"t": "passagem"}); state("pensando"); time.sleep(step)
    state("repouso"); time.sleep(step)
finally:
    reader.close(); c.close(); qs.wait(timeout=10); os.unlink(path); os.rmdir(tmp)

if movie:
    # um GIF por estado, com os quadros na ordem em que foram salvos (100 ms cada)
    from PIL import Image
    frames = sorted(os.listdir(os.path.join(movie, "quadros")))
    for name in ["repouso", "pensando", "falando", "pedindo"]:
        mine = [f for f in frames if f.endswith("-" + name + ".png")]
        if not mine:
            continue
        imgs = []
        for f in mine:
            im = Image.open(os.path.join(movie, "quadros", f)).convert("RGBA")
            bg = Image.new("RGBA", im.size, (6, 7, 10, 255)); bg.alpha_composite(im)
            imgs.append(bg.convert("RGB").convert("P", palette=Image.ADAPTIVE, colors=128))
        out = os.path.join(movie, name + ".gif")
        imgs[0].save(out, save_all=True, append_images=imgs[1:], duration=100, loop=0, optimize=True)
        print("gif:", out, len(imgs), "quadros", flush=True)
