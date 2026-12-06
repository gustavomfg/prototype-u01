#!/usr/bin/env python3
"""Fotos e filme da Marota com o componente de verdade (interface/Mascote.qml), sem o Java.

    testes/mascote-demo.py <pasta>
    testes/mascote-demo.py --cpu      (só a medida de CPU)

Gera em <pasta>: expressoes.png (as 6), ciclo.mp4 e ciclo.gif (o ciclo de estados, ~26 s) e mede a CPU do
qs com o mascote parado em repouso. Fotos e filme saem fora da tela (QT_QPA_PLATFORM=offscreen, tempo
simulado); só a medida de CPU abre uma janela pequena por uns 45 s. Precisa de qs e ffmpeg.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INTERFACE = os.path.join(RAIZ, "interface")
PALCO = None


def montar_palco(base):
    """O Quickshell só carrega componentes da própria pasta: monta uma com o palco e cópias do mascote."""
    global PALCO
    PALCO = tempfile.mkdtemp(prefix="palco-", dir=base)
    shutil.copy(os.path.join(RAIZ, "testes", "mascote-palco", "shell.qml"), PALCO)
    shutil.copy(os.path.join(INTERFACE, "Mascote.qml"), PALCO)
    shutil.copy(os.path.join(INTERFACE, "mascote.json"), PALCO)
    shutil.copytree(os.path.join(INTERFACE, "mascote"), os.path.join(PALCO, "mascote"))


def qs(modo, pasta, segundos):
    # fora da tela: não abre janela e não depende do compositor entregar quadros (filma em tempo simulado)
    env = dict(os.environ, MAROTA_MODO=modo, MAROTA_QUADROS=pasta, QT_QPA_PLATFORM="offscreen")
    with open(os.path.join(pasta, f"qs-{modo}.log"), "w") as log:
        p = subprocess.Popen(["qs", "-p", PALCO], env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            p.wait(timeout=segundos)
        except subprocess.TimeoutExpired:
            p.terminate()
            p.wait()
    return p


def cpu(modo, espera=8, segundos=15):
    """CPU média do qs: 'parado' = a Marota em repouso no tamanho do ícone; 'vazio' = a mesma janela sem ela."""
    env = dict(os.environ, MAROTA_MODO=modo, MAROTA_QUADROS="")
    p = subprocess.Popen(["qs", "-p", PALCO], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(espera)  # carregar, compilar os shaders e passar a transição inicial

    def ticks():
        with open(f"/proc/{p.pid}/stat") as f:
            c = f.read().rsplit(")", 1)[1].split()
        return int(c[11]) + int(c[12])

    a, t0 = ticks(), time.time()
    time.sleep(segundos)
    b, t1 = ticks(), time.time()
    p.terminate()
    p.wait()
    return 100 * (b - a) / os.sysconf("SC_CLK_TCK") / (t1 - t0)


def medir():
    vazio, parado = cpu("vazio"), cpu("parado")
    print(f"CPU do qs: janela vazia {vazio:.1f}%, com a Marota em repouso {parado:.1f}% (a Marota: {parado - vazio:+.1f})")


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    if sys.argv[1] == "--cpu":
        tmp = tempfile.mkdtemp(prefix="marota-")
        montar_palco(tmp)
        medir()
        shutil.rmtree(tmp)
        return 0
    pasta = os.path.abspath(sys.argv[1])
    os.makedirs(pasta, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="marota-")
    montar_palco(tmp)

    qs("expressoes", pasta, 12)
    print("expressoes.png:", os.path.exists(os.path.join(pasta, "expressoes.png")))

    quadros = tempfile.mkdtemp(prefix="marota-", dir=pasta)
    qs("ciclo", quadros, 90)
    n = len([f for f in os.listdir(quadros) if f.endswith(".png")])
    print("quadros:", n)
    entrada = ["-framerate", "20", "-i", os.path.join(quadros, "q%05d.png")]
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *entrada, "-c:v", "libx264", "-pix_fmt", "yuv420p",
                    "-crf", "18", os.path.join(pasta, "ciclo.mp4")], check=True)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *entrada, "-vf",
                    "fps=15,scale=360:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=sierra2_4a",
                    os.path.join(pasta, "ciclo.gif")], check=True)
    shutil.rmtree(quadros)
    print("ciclo.mp4 e ciclo.gif em", pasta)
    medir()
    shutil.rmtree(tmp)
    return 0


if __name__ == "__main__":
    sys.exit(main())
