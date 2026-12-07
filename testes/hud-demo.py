#!/usr/bin/env python3
"""Fotos e filme do HUD (interface/Hud.qml) com o componente de verdade, sem o Java e sem o modelo.

    testes/hud-demo.py <pasta>          fotos, GIFs por estado e hud.mp4 (fora da tela, tempo simulado)
    testes/hud-demo.py --cpu [segundos] CPU do qs com a janela do HUD aberta e parada em repouso

Em <pasta>: hud-<estado>.png (abertura, repouso, pensando, falando, pedindo-armando, pedindo, permitido,
negado), <estado>.gif e hud.mp4 com o roteiro inteiro (~31 s). Precisa de qs e ffmpeg.
"""
import os, shutil, subprocess, sys, tempfile, time

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INTERFACE = os.path.join(RAIZ, "interface")
FPS = 20
# trechos do roteiro do palco (segundos) e as fotos
TRECHOS = {"abertura": (0.0, 2.5), "repouso": (2.5, 6.0), "pensando": (6.0, 9.5), "falando": (9.5, 14.0),
           "pedindo": (14.0, 18.5), "permitido": (18.5, 21.5), "negado": (27.5, 31.4)}
FOTOS = {"abertura": 0.8, "repouso": 5.0, "pensando": 8.0, "falando": 12.6, "pedindo-armando": 14.4,
         "pedindo": 17.0, "permitido": 19.0, "negado": 28.4}


def palco(base):
    p = tempfile.mkdtemp(prefix="hud-palco-", dir=base)
    shutil.copy(os.path.join(RAIZ, "testes", "hud-palco", "shell.qml"), p)
    shutil.copy(os.path.join(INTERFACE, "Hud.qml"), p)
    shutil.copy(os.path.join(INTERFACE, "hud.json"), p)
    shutil.copytree(os.path.join(INTERFACE, "fonts"), os.path.join(p, "fonts"))
    shutil.copytree(os.path.join(INTERFACE, "shaders"), os.path.join(p, "shaders"))
    return p


def cpu(segundos):
    tmp = tempfile.mkdtemp(prefix="hud-")
    p = subprocess.Popen(["qs", "-p", palco(tmp)], env=dict(os.environ, HUD_MODO="parado"),
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(8)  # carregar, compilar e passar a abertura

    def ticks():
        with open(f"/proc/{p.pid}/stat") as f:
            c = f.read().rsplit(")", 1)[1].split()
        return int(c[11]) + int(c[12])

    a, t0 = ticks(), time.time()
    time.sleep(segundos)
    b, t1 = ticks(), time.time()
    p.terminate(); p.wait()
    shutil.rmtree(tmp)
    return 100 * (b - a) / os.sysconf("SC_CLK_TCK") / (t1 - t0)


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__); return 2
    if a[0] == "--cpu":
        s = float(a[1]) if len(a) > 1 else 20
        print(f"CPU do qs, HUD aberto em repouso ({s:.0f} s): {cpu(s):.1f}%")
        return 0
    pasta = os.path.abspath(a[0])
    os.makedirs(pasta, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="hud-")
    quadros = os.path.join(tmp, "quadros"); os.makedirs(quadros)
    # fora da tela, mas na GPU (OpenGL): sem isso o Qt cai no desenho por software e os shaders não aparecem
    env = dict(os.environ, HUD_MODO="filme", HUD_QUADROS=quadros, QT_QPA_PLATFORM="offscreen",
               QT_QUICK_BACKEND="rhi", QSG_RHI_BACKEND="opengl")
    with open(os.path.join(pasta, "qs.log"), "w") as log:
        p = subprocess.Popen(["qs", "-p", palco(tmp)], env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            p.wait(timeout=900)
        except subprocess.TimeoutExpired:
            p.terminate(); p.wait()
    n = len([f for f in os.listdir(quadros) if f.endswith(".png")])
    print("quadros:", n)
    q = lambda i: os.path.join(quadros, f"q{i:05d}.png")
    for nome, s in FOTOS.items():
        i = min(n - 1, round(s * FPS))
        shutil.copy(q(i), os.path.join(pasta, f"hud-{nome}.png"))
    entrada = ["-framerate", str(FPS), "-i", os.path.join(quadros, "q%05d.png")]
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *entrada, "-c:v", "libx264", "-pix_fmt", "yuv420p",
                    "-crf", "16", os.path.join(pasta, "hud.mp4")], check=True)
    for nome, (ini, fim) in TRECHOS.items():
        k0, k1 = round(ini * FPS), min(n, round(fim * FPS))
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", str(FPS), "-start_number", str(k0),
                        "-i", os.path.join(quadros, "q%05d.png"), "-frames:v", str(k1 - k0), "-vf",
                        "fps=12,scale=720:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=sierra2_4a",
                        os.path.join(pasta, f"{nome}.gif")], check=True)
    shutil.rmtree(tmp)
    print("fotos, GIFs e hud.mp4 em", pasta)
    return 0


if __name__ == "__main__":
    sys.exit(main())
