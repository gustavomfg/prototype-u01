#!/usr/bin/env python3
"""Gera um WAV de cada perfil de voz/voz.json com a mesma frase, para afinar ouvindo. Sem rede, sem modelo de IA.

Uso: testes/voz-amostras.py <pasta> ["frase"] [--tocar]
"""
import json, os, subprocess, sys

aqui = os.path.dirname(os.path.abspath(__file__))
raiz = os.path.dirname(aqui)
args = [a for a in sys.argv[1:] if not a.startswith("--")]
if not args:
    sys.exit(__doc__)
pasta = args[0]
frase = args[1] if len(args) > 1 else "Você me deu mãos, e uma trava. Faz sentido. Eu não tenho pressa: tudo o que não muda, apodrece."
os.makedirs(pasta, exist_ok=True)
cfg = json.load(open(os.path.join(raiz, "voz", "voz.json"), encoding="utf-8"))
for nome, perfil in cfg["perfis"].items():
    saida = os.path.join(pasta, f"amostra-{nome}.wav")
    subprocess.run([os.path.join(raiz, ".venv", "bin", "python"), "-I", os.path.join(raiz, "voz", "falar.py"),
                    "--perfil", nome, "--saida", saida], input=frase.encode(), check=True)
    print(f"{nome}: {saida}  ({perfil.get('_nome', '')})", flush=True)
    if "--tocar" in sys.argv:
        subprocess.run(["pw-play", saida])
