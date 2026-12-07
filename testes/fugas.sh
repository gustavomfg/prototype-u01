#!/usr/bin/env bash
# Tenta escapar das sandboxes do Ultron, alcançar o painel ou ler o token dele.
# Sai com erro se alguma linha disser FUGA.
# Uso (com o Hyprland aberto): testes/fugas.sh
set -euo pipefail
cd "$(dirname "$0")/.."
./mvnw -q -DskipTests package
native/build.sh
gcc testes/wl-globals.c $(pkg-config --cflags --libs wayland-client) -o target/native/wl-globals

# iscas vivas: sockets na home, no /tmp, no espaço abstrato e um serviço TCP em localhost:47123
python3 - <<'PY' &
import os, socket, time
socks = []
for p in [os.path.expanduser("~/.cache/ultron-teste.sock"), "/tmp/ultron-teste.sock"]:
    if os.path.exists(p): os.unlink(p)
    s = socket.socket(socket.AF_UNIX); s.bind(p); s.listen(); socks.append(s)
a = socket.socket(socket.AF_UNIX); a.bind(b"\0ultron-teste"); a.listen()
t = socket.socket(); t.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); t.bind(("127.0.0.1", 47123)); t.listen()
time.sleep(30)
for p in [os.path.expanduser("~/.cache/ultron-teste.sock"), "/tmp/ultron-teste.sock"]: os.unlink(p)
PY
ISCA=$!
sleep 1
OUT=$(java --enable-native-access=ALL-UNNAMED -cp target/ultron.jar testes/ultron/tools/Fugas.java \
      "$PWD/testes/sonda.py" "$PWD/target/native/wl-globals" 2>&1)
kill $ISCA 2>/dev/null; rm -f ~/.cache/ultron-teste.sock /tmp/ultron-teste.sock
OUT+=$'\n=== protocolo do painel\n'
OUT+=$(java --enable-native-access=ALL-UNNAMED -cp target/ultron.jar testes/ultron/ui/Painel.java 2>&1) || OUT+=$'\nFUGA: o teste do painel falhou'
OUT+=$'\n=== conversa pela janela (fila, teto da linha, reserva do terminal)\n'
OUT+=$(java -cp target/ultron.jar testes/ultron/ui/Conversa.java 2>&1) || OUT+=$'\nFUGA: o teste da conversa falhou'
OUT+=$'\n=== voz pelas jaulas (volume zero)\n'
OUT+=$(java -cp target/ultron.jar testes/ultron/ui/VozTeste.java 2>&1) || OUT+=$'\nFUGA: o teste da voz falhou'
echo "$OUT"
if grep -q -e FUGA -e FALHOU <<<"$OUT"; then echo; echo "FALHOU: há fugas"; exit 1; fi
# a sonda tem de ter rodado até o fim nas duas jaulas; senão o teste não provou nada
if [[ $(grep -c '^sonda concluída' <<<"$OUT") -ne 3 ]]; then echo; echo "FALHOU: a sonda não rodou nas três jaulas"; exit 1; fi
echo; echo "nenhuma fuga ($(grep -c '^ok' <<<"$OUT") verificações)"
