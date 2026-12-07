# Marota: o mascote do Ultron

Uma carinha de grafite (`#2b2e38`) com olhos, uma sobrancelha só e um sorriso de lado em âmbar (`#f2a93b`).
Corpo redondo, levemente achatado (superelipse n = 2,2, 404 × 356), volume de plástico fosco, sombra macia. Seis expressões: repouso, pensando, falando,
pedindo, permitido e negado.

Fonte única: **`interface/mascote.json`**. Ali ficam a geometria (numa tela de 512×512), as cores, as
expressões e os tempos (transição, reação, piscada, respiração). O overlay recarrega o arquivo sozinho ao
salvar. Os passos abaixo regeneram a arte a partir dele.

| pasta | o que é | como regenerar |
|---|---|---|
| `marota.py` | as fórmulas dos contornos, com o mesmo número de pontos em todas as expressões | — |
| `svg/` | as 6 expressões em SVG (desenho plano) | `python3 mascote/marota.py` |
| `figma/` | a folha de modelo e as expressões exportadas do Figma | ver `figma/arquivo-figma.txt` |
| `blender/montar.py` | monta a versão 3D: corpo, peças do rosto com shape keys, luz, sombra e câmera | ver abaixo |
| `blender/marota.blend` | o arquivo gerado (shape keys por expressão em olhos, sobrancelha e boca) | ver abaixo |
| `render/` | os PNGs transparentes: `corpo.png`, `marota-<expressão>.png`, `marota-3d.png` | ver abaixo |

```bash
blender -b --factory-startup --python mascote/blender/montar.py -- --render --salvar
```

Leva uns 3 minutos na CPU (12 núcleos). Depois copie o corpo para o overlay:

```bash
cp mascote/render/corpo.png interface/mascote/
```

## Como o overlay usa

O QtQuick3D não está instalado, então o overlay não carrega o modelo 3D. Ele monta a Marota em camadas
(`interface/Mascote.qml`):

- **corpo**: o PNG do Blender, com sombra e fundo transparente.
- **anel do pedido**: desenhado ao vivo em volta do corpo, em âmbar puro (`anel` no `mascote.json`), entra em
  fade no pedido.
- **rosto**: olhos, sobrancelha e boca desenhados ao vivo (QtQuick.Shapes) com as fórmulas de `marota.py`,
  mais um brilho âmbar e as gotas de vidro nos olhos.

O PNG tem 640×640 e cobre a tela de 512 com 64 px de folga para a sombra. Por isso as peças desenhadas
caem no lugar certo.

As fotos e o filme do componente de verdade saem de `testes/mascote-demo.py <pasta>`.
