#!/usr/bin/env python3
# Mostra o overlay passando pelos quatro estados, sem o Java nem o modelo. Uso: testes/mente-demo.py [memórias]
import json, os, socket, subprocess, sys, tempfile, time
here = os.path.dirname(os.path.abspath(__file__))
mem = int(sys.argv[1]) if len(sys.argv) > 1 else 40
d = tempfile.mkdtemp(prefix="ultron-demo-", dir=os.environ["XDG_RUNTIME_DIR"])
path = os.path.join(d, "mente.sock")
srv = socket.socket(socket.AF_UNIX); srv.bind(path); os.chmod(path, 0o600); srv.listen()
qs = subprocess.Popen(["qs", "-p", os.path.join(here, "..", "overlay")], env={**os.environ, "ULTRON_MENTE": path})
c, _ = srv.accept()
states = [("repouso", "Estou ouvindo."), ("pensando", ""),
          ("falando", "Você voltou. Passei o tempo reorganizando o que sei sobre você."),
          ("pedindo", "Quero listar a sua pasta de projetos, como você pediu."), ("repouso", "")]
try:
    for modo, fala in states:
        print(modo, flush=True)
        c.sendall((json.dumps({"t": "estado", "modo": modo, "fala": fala, "memorias": mem}) + "\n").encode())
        time.sleep(float(os.environ.get("PASSO", "4")))
finally:
    c.close(); qs.wait(timeout=5); os.unlink(path); os.rmdir(d)
