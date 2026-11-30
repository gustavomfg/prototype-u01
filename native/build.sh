#!/usr/bin/env bash
# Compila o helper ultron-cela em target/ (precisa de gcc, wayland-scanner e wayland-protocols).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=target/native; mkdir -p "$OUT"
XML=$(pkg-config --variable=pkgdatadir wayland-protocols)/staging/security-context/security-context-v1.xml
wayland-scanner client-header "$XML" "$OUT/security-context-v1-client-protocol.h"
wayland-scanner private-code "$XML" "$OUT/security-context-v1-protocol.c"
gcc -O2 -Wall -Wextra -I"$OUT" native/ultron-cela.c "$OUT/security-context-v1-protocol.c" \
    $(pkg-config --cflags --libs wayland-client) -o "$OUT/ultron-cela"
