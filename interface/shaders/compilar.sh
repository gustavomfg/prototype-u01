#!/usr/bin/env bash
# Compila os shaders do HUD (GLSL 440) para .qsb, o formato que o Qt Quick carrega.
# Usa o qsb do Qt já instalado (/usr/lib/qt6/bin/qsb); não instala nada. Rode depois de editar um .frag.
set -euo pipefail
cd "$(dirname "$0")"
QSB=$(command -v qsb || echo /usr/lib/qt6/bin/qsb)
for f in *.frag; do
    "$QSB" --glsl "100 es,120,150" --hlsl 50 --msl 12 -o "$f.qsb" "$f"
done
echo "shaders compilados: $(ls *.qsb | tr '\n' ' ')"
