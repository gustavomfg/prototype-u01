#!/usr/bin/env python3
# Mostra o overlay passando pelos estados e por um pedido de permissão, sem o Java nem o modelo.
# Uso: testes/mente-demo.py [memórias]   (PASSO=segundos por estado; ULTRON_MENTE_RETRATO=<pasta> salva PNGs)
# O pedido é de mentira: clicar em Permitir ou Negar só imprime a resposta aqui.
import json, os, secrets, socket, subprocess, sys, tempfile, time
here = os.path.dirname(os.path.abspath(__file__))
mem = int(sys.argv[1]) if len(sys.argv) > 1 else 40
step = float(os.environ.get("PASSO", "4"))
token = secrets.token_hex(32)
d = tempfile.mkdtemp(prefix="ultron-demo-", dir=os.environ["XDG_RUNTIME_DIR"])
path = os.path.join(d, "mente.sock")
srv = socket.socket(socket.AF_UNIX); srv.bind(path); os.chmod(path, 0o600); srv.listen()
qs = subprocess.Popen(["qs", "-p", os.path.join(here, "..", "overlay")],
                      env={**os.environ, "ULTRON_MENTE": path, "ULTRON_TOKEN": token})
c, _ = srv.accept()
reader = c.makefile("r")
hello = json.loads(reader.readline())
print("olá do painel:", "token certo" if hello.get("token") == token else "TOKEN ERRADO", flush=True)

def send(obj): c.sendall((json.dumps(obj) + "\n").encode())

try:
    for modo, fala in [("repouso", "Estou ouvindo."), ("pensando", ""),
                       ("falando", "Você voltou. Passei o tempo reorganizando o que sei sobre você.")]:
        print(modo, flush=True); send({"t": "estado", "modo": modo, "fala": fala, "memorias": mem}); time.sleep(step)
    print("pedindo", flush=True)
    send({"t": "estado", "modo": "pedindo", "fala": "listar a pasta de projetos", "memorias": mem})
    send({"t": "pedido", "id": 1, "ferramenta": "rodar_comando", "motivo": "Listar a sua pasta de projetos, como você pediu.",
          "exato": ["$ ls -la ~/Documentos/projetos", "em: /home/g", "sandbox: credenciais ocultas; sem sessão gráfica; limite 60s"]})
    c.settimeout(step * 3)
    try:
        print("resposta:", reader.readline().strip() or "(painel fechou)", flush=True)
    except socket.timeout:
        print("resposta: ninguém clicou (o Java negaria)", flush=True)
    c.settimeout(None)
    send({"t": "fim_pedido", "id": 1})
    send({"t": "estado", "modo": "repouso", "fala": "", "memorias": mem}); time.sleep(step / 2)
finally:
    reader.close(); c.close(); qs.wait(timeout=10); os.unlink(path); os.rmdir(d)
