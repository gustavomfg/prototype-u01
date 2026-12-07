#!/usr/bin/env python3
"""A geometria da Marota: contornos com número fixo de pontos, iguais em todas as expressões.

Usado por:
- este script (python3 mascote/marota.py) → mascote/svg/<expressão>.svg e mascote/svg/folha.svg;
- o Blender (mascote/blender/montar.py), que monta as malhas e as shape keys com os mesmos pontos;
- o overlay (interface/Mascote.qml) repete as mesmas fórmulas em JavaScript.

Só biblioteca padrão. Coordenadas numa tela de 512×512, y para baixo.
"""
import json
import math
import os
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
N_OLHO = 40      # pontos do contorno de cada olho
N_LINHA = 28     # pontos ao longo da boca e da sobrancelha
N_PONTA = 8      # pontos em cada ponta arredondada


def carregar(caminho=os.path.join(os.path.dirname(AQUI), "interface", "mascote.json")):
    with open(caminho, encoding="utf-8") as f:
        return json.load(f)


def superelipse(cx, cy, a, b, n, pontos):
    """Contorno de |x/a|^n + |y/b|^n = 1 (squircle), começando à direita, sentido horário na tela."""
    out = []
    for i in range(pontos):
        t = 2 * math.pi * i / pontos
        c, s = math.cos(t), math.sin(t)
        out.append((cx + a * math.copysign(abs(c) ** (2 / n), c), cy + b * math.copysign(abs(s) ** (2 / n), s)))
    return out


def corpo(m, pontos=96):
    c = m["corpo"]
    return superelipse(c["cx"], c["cy"], c["largura"] / 2, c["altura"] / 2, c["expoente"], pontos)


def anel(m, pontos=96):
    """O anel âmbar do pedido: a linha do meio, a 'folga' da borda do corpo."""
    c, a = m["corpo"], m["anel"]
    d = a["folga"] + a["espessura"] / 2
    return superelipse(c["cx"], c["cy"], c["largura"] / 2 + d, c["altura"] / 2 + d, c["expoente"], pontos)


def olhos(m, e, piscar=(1.0, 1.0)):
    """Os dois olhos: squircles; 'abertura' achata, 'escala' aumenta, 'olhar' desloca os dois."""
    o, n = m["olhos"], m["traco"]["olho_expoente"]
    out = []
    for lado, p in zip((-1, 1), piscar):
        w = o["largura"] * e["escala"] / 2
        h = max(3.0, o["altura"] * e["escala"] * e["abertura"] * p / 2)
        cx = 256 + lado * o["dx"] + e["olhar"][0]
        cy = o["y"] + e["olhar"][1] + (o["altura"] * e["escala"] / 2 - h) * 0.35  # fecha mais por cima
        out.append(superelipse(cx, cy, w, h, n, N_OLHO))
    return out


def fita(centro_cima, centro_baixo, espessura):
    """Contorno fechado de uma fita entre duas linhas, com pontas redondas (mesmo número de pontos sempre)."""
    r = espessura / 2
    cima = [(x, y - r) for x, y in centro_cima]
    baixo = [(x, y + r) for x, y in centro_baixo]

    def ponta(p, q, lado):  # semicírculo de p (em cima) a q (em baixo), para fora (lado = +1 direita, -1 esquerda)
        cx, cy = (p[0] + q[0]) / 2, (p[1] + q[1]) / 2
        rr = max(r, abs(q[1] - p[1]) / 2)
        pts = []
        for k in range(1, N_PONTA + 1):
            a = -math.pi / 2 + math.pi * k / (N_PONTA + 1)
            pts.append((cx + lado * rr * math.cos(a), cy + rr * math.sin(a)))
        return pts

    return cima + ponta(cima[-1], baixo[-1], +1) + list(reversed(baixo)) + ponta(cima[0], baixo[0], -1)[::-1]


def boca(m, e, nivel=0.0):
    """A boca: curva de cima com sorriso, inclinação e onda; a de baixo desce com a abertura (+ nível da voz)."""
    b, bm = e["boca"], m["boca"]
    w = b["largura"]
    abre = min(1.0, b["abertura"] + nivel)
    cima, baixo = [], []
    r = b.get("redondo", 0.0)
    for i in range(N_LINHA):
        t = i / (N_LINHA - 1)
        u = -math.cos(math.pi * t)     # pontos mais densos nas pontas: o "o" fecha redondo, sem quina
        perfil = (1 - r) * (1 - u * u) + r * math.sqrt(max(0.0, 1 - u * u))   # parábola → semicírculo
        x = bm["x"] + b["dx"] + u * w / 2
        y = bm["y"] + b["inclinacao"] * u * w + b["curva"] * perfil * w * 0.5 \
            + b["onda"] * w * math.sin(2 * math.pi * 2 * t)
        cima.append((x, y))
        baixo.append((x, y + abre * bm["profundidade"] * perfil))
    # no "o" (redondo = 1) a fita perde a espessura: as duas curvas já fecham o círculo, e as pontas da fita
    # fariam calombos dos lados
    return fita(cima, baixo, m["traco"]["boca_espessura"] * (1 - r))


def sobrancelha(m, e):
    """Uma sobrancelha só, sobre o olho direito: arco leve, inclinada pelo 'angulo'."""
    s, se = m["sobrancelha"], e["sobrancelha"]
    a = math.radians(se["angulo"])
    linha = []
    for i in range(N_LINHA):
        u = 2 * i / (N_LINHA - 1) - 1
        x0, y0 = u * s["comprimento"] / 2, -s["arco"] * (1 - u * u)
        x = s["x"] + x0 * math.cos(a) - y0 * math.sin(a)
        y = s["y"] - se["subida"] + x0 * math.sin(a) + y0 * math.cos(a)
        linha.append((x, y))
    return fita(linha, linha, m["traco"]["sobrancelha_espessura"])


def tracos(m, nome, nivel=0.0, piscar=None):
    """Olho esquerdo, olho direito, sobrancelha e boca de uma expressão."""
    e = m["expressoes"][nome]
    if piscar is None: piscar = tuple(e.get("piscada", (1.0, 1.0)))
    return olhos(m, e, piscar) + [sobrancelha(m, e), boca(m, e, nivel)]


# ------------------------------------------------------------------ SVG

def caminho(pts):
    return "M" + " L".join(f"{x:.2f},{y:.2f}" for x, y in pts) + " Z"


def reflexos(m, nome):
    """O brilho de vidro de cada olho: uma gota clara no alto, à esquerda."""
    e = m["expressoes"][nome]
    out = []
    for p, olho in zip(e.get("piscada", (1, 1)), olhos(m, e, tuple(e.get("piscada", (1, 1))))):
        xs, ys = [q[0] for q in olho], [q[1] for q in olho]
        w, h = max(xs) - min(xs), max(ys) - min(ys)
        if h > 18:
            out.append((min(xs) + w * 0.32, min(ys) + h * 0.28, w * 0.13, h * 0.11))
    return out


def svg_expressao(m, nome, tamanho=512, pedindo=False):
    cor = m["cores"]
    c = m["corpo"]
    anel_svg = (f'<path d="{caminho(anel(m))}" fill="none" stroke="{cor["ambar"]}" stroke-width="{m["anel"]["espessura"]}" '
                f'filter="url(#luz)"/>') if pedindo else ""
    gotas = "\n    ".join(f'<ellipse cx="{x:.1f}" cy="{y:.1f}" rx="{rx:.1f}" ry="{ry:.1f}"/>' for x, y, rx, ry in reflexos(m, nome))
    feats = "\n    ".join(f'<path d="{caminho(p)}"/>' for p in tracos(m, nome))
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{tamanho}" height="{tamanho}" viewBox="0 0 512 512">
  <defs>
    <radialGradient id="vol" cx="0.38" cy="0.28" r="0.85">
      <stop offset="0" stop-color="{cor["corpo_claro"]}"/>
      <stop offset="0.55" stop-color="{cor["corpo"]}"/>
      <stop offset="1" stop-color="{cor["corpo_escuro"]}"/>
    </radialGradient>
    <linearGradient id="brilho" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.13"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </linearGradient>
    <filter id="sombra" x="-30%" y="-30%" width="160%" height="160%">
      <feGaussianBlur stdDeviation="14"/>
    </filter>
    <filter id="luz" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="5" result="b"/>
      <feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
    </filter>
  </defs>
  <ellipse cx="{c["cx"]}" cy="{c["cy"] + c["altura"] / 2 + 10}" rx="{c["largura"] * 0.4}" ry="16" fill="#000" opacity="0.35" filter="url(#sombra)"/>
  <path d="{caminho(corpo(m))}" fill="url(#vol)" stroke="{cor["corpo_claro"]}" stroke-width="3" stroke-opacity="0.6"/>
  {anel_svg}
  <path d="{caminho(superelipse(c["cx"] - 40, c["cy"] - 118, c["largura"] * 0.24, 28, 2.4, 64))}" fill="url(#brilho)"/>
  <g fill="{cor["ambar"]}" filter="url(#luz)">
    {feats}
  </g>
  <g fill="{cor["ambar_claro"]}" opacity="0.85">
    {gotas}
  </g>
</svg>
'''


def main():
    m = carregar()
    pasta = os.path.join(AQUI, "svg")
    os.makedirs(pasta, exist_ok=True)
    for nome in m["expressoes"]:
        with open(os.path.join(pasta, nome + ".svg"), "w", encoding="utf-8") as f:
            f.write(svg_expressao(m, nome, pedindo=(nome == "pedindo")))
    if "--json" in sys.argv:  # para o Figma: os contornos crus de cada expressão
        print(json.dumps({n: {"corpo": caminho(corpo(m)), "tracos": [caminho(p) for p in tracos(m, n)]}
                          for n in m["expressoes"]}))
    else:
        print("svg em", pasta)


if __name__ == "__main__":
    main()
