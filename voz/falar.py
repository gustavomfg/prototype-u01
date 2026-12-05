"""A voz do Ultron: texto pela entrada padrão, WAV tratado na saída. Sem rede.

    .venv/bin/python -I voz/falar.py --saida /caminho/fala.wav [--perfil B] [--config voz/voz.json]

1. Sintetiza com Piper (ou Kokoro), frase a frase e oração a oração, com as pausas do perfil.
2. Trata com o ffmpeg do sistema: tom, graves, brilho, ressonância metálica, flanger, reverb curto,
   limitador. Todos os valores vêm de voz/voz.json.

Roda dentro da sandbox do Ultron; não toca áudio (quem toca é outro passo, também na sandbox).
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import wave

AQUI = os.path.dirname(os.path.abspath(__file__))
MODELOS = os.path.join(AQUI, "modelos")


def partes(texto):
    """Divide em (trecho, pausa_depois): 'frase' após . ! ? …, 'virgula' após , ; : —."""
    out = []
    for m in re.finditer(r"[^.!?…,;:—]+[.!?…,;:—]*", texto):
        t = m.group().strip()
        if not t:
            continue
        fim = t[-1]
        out.append((t, "frase" if fim in ".!?…" else ("virgula" if fim in ",;:—" else "frase")))
    return out


def sintetizar_piper(cfg, perfil, texto):
    import numpy as np
    from piper_tts import PiperVoice, SynthesisConfig
    voz = PiperVoice.load(os.path.join(MODELOS, "piper", cfg["voz"] + ".onnx"))
    sc = SynthesisConfig(length_scale=1.0 / perfil["velocidade"])
    taxa = voz.config.sample_rate
    blocos = []
    for trecho, pausa in partes(texto):
        audio = b"".join(c.audio_int16_bytes for c in voz.synthesize(trecho, syn_config=sc))
        blocos.append(np.frombuffer(audio, "<i2"))
        s = perfil["pausa_frase_s"] if pausa == "frase" else perfil["pausa_virgula_s"]
        blocos.append(np.zeros(int(taxa * s), "<i2"))
    return np.concatenate(blocos) if blocos else np.zeros(0, "<i2"), taxa


def sintetizar_kokoro(cfg, perfil, texto):
    import numpy as np
    from kokoro_onnx import Kokoro
    k = Kokoro(os.path.join(MODELOS, "kokoro", "kokoro-v1.0.onnx"), os.path.join(MODELOS, "kokoro", "voices-v1.0.bin"))
    a, taxa = k.create(texto, voice=cfg["voz"], speed=perfil["velocidade"], lang="pt-br",
                       sentence_pause=perfil["pausa_frase_s"], clause_pause=perfil["pausa_virgula_s"])
    return (np.clip(a, -1, 1) * 32767).astype("<i2"), taxa


def filtros(p):
    """A cadeia do ffmpeg, só com números do perfil."""
    f = []
    st = float(p["tom_semitons"])
    if st:
        f.append(f"rubberband=pitch={2 ** (st / 12):.5f}:formant={'shifted' if p['formante'] == 'deslocado' else 'preserved'}")
    if p["graves_db"]:
        f.append(f"bass=g={p['graves_db']}:f=110:w=0.7")
    if p["brilho_db"]:
        f.append(f"treble=g={p['brilho_db']}:f=3800:w=0.7")
    m = p["metal"]
    if m["intensidade"] > 0:  # pente: um eco curtíssimo vira ressonância metálica
        f.append(f"aecho=1:{1 - m['intensidade'] * 0.4:.3f}:{m['atraso_ms']}|{m['atraso_ms'] * 1.5:.2f}"
                 f":{m['intensidade']:.3f}|{m['intensidade'] * 0.6:.3f}")
    fl = p["flanger"]
    if fl["profundidade"] > 0:
        vel = min(10.0, max(0.1, float(fl['velocidade_hz'])))  # limites do ffmpeg
        f.append(f"flanger=delay=0.5:depth={fl['profundidade']}:speed={vel}:regen=0:width=40")
    r = p["reverb"]
    if r["intensidade"] > 0:
        t = r["tamanho_ms"]
        f.append(f"aecho=1:0.9:{t}|{t * 1.7:.0f}|{t * 2.6:.0f}"
                 f":{r['intensidade']:.3f}|{r['intensidade'] * 0.6:.3f}|{r['intensidade'] * 0.35:.3f}")
    f.append(f"volume={p['volume_db']}dB")
    f.append("alimiter=limit=0.89:level=false")
    f.append("aresample=48000")
    return ",".join(f)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--saida", required=True)
    a.add_argument("--perfil")
    a.add_argument("--config", default=os.path.join(AQUI, "voz.json"))
    o = a.parse_args()
    with open(o.config, encoding="utf-8") as fh:
        cfg = json.load(fh)
    perfil = cfg["perfis"][o.perfil or cfg["perfil"]]
    texto = sys.stdin.read().strip()
    if not texto:
        sys.exit("texto vazio")

    pcm, taxa = (sintetizar_piper if cfg["motor"] == "piper" else sintetizar_kokoro)(cfg, perfil, texto)
    with tempfile.TemporaryDirectory(prefix="ultron-voz-") as tmp:
        cru = os.path.join(tmp, "cru.wav")
        with wave.open(cru, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(taxa)
            w.writeframes(pcm.tobytes())
        # um pouco de silêncio no fim para o reverb terminar
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", cru, "-af", "apad=pad_dur=0.4," + filtros(perfil),
                        "-ac", "1", o.saida], check=True)


if __name__ == "__main__":
    main()
