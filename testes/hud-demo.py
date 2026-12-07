#!/usr/bin/env python3
"""Fotos e filme do HUD (interface/Hud.qml) com o componente de verdade, sem o Java e sem o modelo.

    testes/hud-demo.py <pasta> [--tema ambar|vermelho|ambos] [--gifs]
    testes/hud-demo.py --cpu [segundos] [--tema ...]   CPU do qs com o HUD aberto e parado em repouso

Para cada tema, em <pasta>/<tema>/: hud-<estado>.png, hud.mp4 (o roteiro inteiro, ~31 s), abertura.mp4 e,
com --gifs, um GIF por estado. Com os dois temas, <pasta>/comparar-<estado>.png põe os dois lado a lado.
Fora da tela, em tempo simulado e na GPU (OpenGL). Precisa de qs e ffmpeg.
"""
import json, os, shutil, subprocess, sys, tempfile, time

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INTERFACE = os.path.join(RAIZ, "interface")
FPS = 20
# trechos do roteiro do palco (segundos) e as fotos
TRECHOS = {"abertura": (0.0, 3.3), "repouso": (3.3, 6.0), "pensando": (6.0, 9.5), "falando": (9.5, 14.0),
           "pedindo": (14.0, 18.5), "permitido": (18.5, 21.5), "negado": (27.5, 31.4)}
FOTOS = {"abertura-digitando": 1.0, "abertura": 2.0, "repouso": 5.0, "pensando": 8.0, "falando": 12.6,
         "pedindo-armando": 14.4, "pedindo": 17.0, "permitido": 19.0, "negado": 28.4}
COMPARAR = ["abertura", "repouso", "pedindo", "permitido", "negado"]


def palco(base, tema):
    p = tempfile.mkdtemp(prefix="hud-palco-", dir=base)
    shutil.copy(os.path.join(RAIZ, "testes", "hud-palco", "shell.qml"), p)
    shutil.copy(os.path.join(INTERFACE, "Hud.qml"), p)
    cfg = json.load(open(os.path.join(INTERFACE, "hud.json")))
    if tema: cfg["tema"] = tema
    json.dump(cfg, open(os.path.join(p, "hud.json"), "w"), ensure_ascii=False, indent=2)
    shutil.copytree(os.path.join(INTERFACE, "fonts"), os.path.join(p, "fonts"))
    shutil.copytree(os.path.join(INTERFACE, "shaders"), os.path.join(p, "shaders"))
    return p


def cpu(segundos, tema):
    tmp = tempfile.mkdtemp(prefix="hud-")
    p = subprocess.Popen(["qs", "-p", palco(tmp, tema)], env=dict(os.environ, HUD_MODO="parado"),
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


def filmar(pasta, tema, gifs):
    os.makedirs(pasta, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="hud-")
    quadros = os.path.join(tmp, "quadros"); os.makedirs(quadros)
    # fora da tela, mas na GPU (OpenGL): sem isso o Qt cai no desenho por software e os shaders não aparecem
    env = dict(os.environ, HUD_MODO="filme", HUD_QUADROS=quadros, QT_QPA_PLATFORM="offscreen",
               QT_QUICK_BACKEND="rhi", QSG_RHI_BACKEND="opengl")
    with open(os.path.join(pasta, "qs.log"), "w") as log:
        p = subprocess.Popen(["qs", "-p", palco(tmp, tema)], env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            p.wait(timeout=900)
        except subprocess.TimeoutExpired:
            p.terminate(); p.wait()
    n = len([f for f in os.listdir(quadros) if f.endswith(".png")])
    print(f"{tema}: {n} quadros", flush=True)
    q = lambda i: os.path.join(quadros, f"q{i:05d}.png")
    for nome, s in FOTOS.items():
        shutil.copy(q(min(n - 1, round(s * FPS))), os.path.join(pasta, f"hud-{nome}.png"))
    padrao = os.path.join(quadros, "q%05d.png")
    mp4 = ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "16"]
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", str(FPS), "-i", padrao, *mp4,
                    os.path.join(pasta, "hud.mp4")], check=True)
    ini, fim = TRECHOS["abertura"]
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", str(FPS), "-i", padrao,
                    "-frames:v", str(round((fim - ini) * FPS)), *mp4, os.path.join(pasta, "abertura.mp4")], check=True)
    if gifs:
        for nome, (ini, fim) in TRECHOS.items():
            k0, k1 = round(ini * FPS), min(n, round(fim * FPS))
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", str(FPS), "-start_number", str(k0),
                            "-i", padrao, "-frames:v", str(k1 - k0), "-vf",
                            "fps=12,scale=720:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=sierra2_4a",
                            os.path.join(pasta, f"{nome}.gif")], check=True)
    shutil.rmtree(tmp)


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__); return 2
    tema = a[a.index("--tema") + 1] if "--tema" in a else "ambos"
    temas = ["ambar", "vermelho"] if tema == "ambos" else [tema]
    if a[0] == "--cpu":
        s = float(a[1]) if len(a) > 1 and a[1].replace(".", "").isdigit() else 20
        for t in temas:
            print(f"CPU do qs, HUD {t} aberto em repouso ({s:.0f} s): {cpu(s, t):.1f}%", flush=True)
        return 0
    pasta = os.path.abspath(a[0])
    for t in temas:
        filmar(os.path.join(pasta, t), t, "--gifs" in a)
    if len(temas) == 2:
        from PIL import Image
        for nome in COMPARAR:
            x, y = (Image.open(os.path.join(pasta, t, f"hud-{nome}.png")).convert("RGB") for t in temas)
            lado = Image.new("RGB", (x.width + y.width + 16, x.height), "#000000")
            lado.paste(x, (0, 0)); lado.paste(y, (x.width + 16, 0))
            lado.save(os.path.join(pasta, f"comparar-{nome}.png"))
    print("pronto em", pasta)
    return 0


if __name__ == "__main__":
    sys.exit(main())
