#!/usr/bin/env bash
# Compila os shaders da interface (precisa do qsb, do pacote qt6-shadertools).
set -euo pipefail
cd "$(dirname "$0")"
QSB=$(command -v qsb || echo /usr/lib/qt6/bin/qsb)
for f in *.frag *.vert; do
  [[ -e $f ]] || continue
  "$QSB" --glsl "100 es,120,150" --hlsl 50 --msl 12 -o "$f.qsb" "$f"
done
