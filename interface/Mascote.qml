// A Marota: o mascote do Ultron.
//
// O app só mexe nas ENTRADAS: `estado` (repouso | pensando | falando | pedindo), `reacao` (permitido | negado,
// ou "") e `nivel` (o nível da voz, 0 a 1, enquanto fala). Tudo o que se move é decidido aqui dentro: cada
// parâmetro da expressão se aproxima do alvo com a mesma constante (transicao_s), a piscada vem sozinha em
// intervalos sorteados, a reação toca por reacao_s e volta ao estado de fundo, e a respiração nunca para.
//
// Camadas: o corpo vem pronto do Blender (mascote/blender/montar.py → interface/mascote/corpo.png, com
// sombra macia e fundo transparente); o anel âmbar do pedido, olhos, sobrancelha e boca são desenhados aqui,
// com as mesmas fórmulas de mascote/marota.py, sobre uma tela de 512×512 (o PNG cobre 640×640, com 64 px de folga para a sombra).
// Geometria, cores e tempos em mascote.json (recarrega ao salvar).
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io

Item {
    id: m

    // ------------------------------------------------------------ entradas
    property string estado: "repouso"
    property string reacao: ""
    property real nivel: 0
    property bool ativo: true           // falso com a janela escondida: o relógio para
    property real relogio: -1           // só para filmar: tempo em segundos dado de fora (-1 = relógio real)

    implicitWidth: 88
    implicitHeight: 88

    // ------------------------------------------------------------ mascote.json
    property string arquivo: Quickshell.shellPath("mascote.json")
    property var cfg: null
    FileView {
        path: m.arquivo
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try { m.cfg = JSON.parse(text()); m.wake(); }
            catch (e) { console.warn("mascote.json inválido, mantendo o anterior:", e); }
        }
    }
    readonly property var tempos: Object.assign({
        transicao_s: 0.8, reacao_s: 1.8, piscada_s: 0.22, piscar_cada_s: [4.0, 7.5],
        respiracao_s: 5.5, respiracao_amplitude: 0.018, boca_suavizacao_s: 0.07, contorno_ambar_pedindo: 1.0
    }, m.cfg?.tempos ?? {})
    readonly property color ambar: m.cfg?.cores?.ambar ?? "#f2a93b"
    readonly property color ambarClaro: m.cfg?.cores?.ambar_claro ?? "#ffd08a"

    // ------------------------------------------------------------ máquina de estados
    // reação: começa quando `reacao` muda para permitido/negado; um pedido novo a interrompe
    property string playing: ""
    property real playingUntil: 0       // no relógio da Marota
    onReacaoChanged: {
        if (m.reacao === "permitido" || m.reacao === "negado") {
            m.playing = m.reacao;
            m.playingUntil = m.clock + m.tempos.reacao_s;
            m.wake();
        }
    }
    onEstadoChanged: {
        if (m.estado === "pedindo") m.playing = "";
        m.wake();
    }
    onNivelChanged: if (m.estado === "falando") m.wake()
    readonly property string shown: m.playing !== "" ? m.playing : m.estado

    function alvo(nome) {
        const e = m.cfg?.expressoes?.[nome] ?? m.cfg?.expressoes?.repouso;
        if (!e) return null;
        const b = e.boca ?? {}, s = e.sobrancelha ?? {}, o = e.olhar ?? [0, 0], p = e.piscada ?? [1, 1];
        return {
            abertura: Number(e.abertura ?? 1), escala: Number(e.escala ?? 1), olharX: Number(o[0]), olharY: Number(o[1]),
            pisE: Number(p[0]), pisD: Number(p[1]), subida: Number(s.subida ?? 0), angulo: Number(s.angulo ?? 0),
            largura: Number(b.largura ?? 60), curva: Number(b.curva ?? 0), inclinacao: Number(b.inclinacao ?? 0),
            bocaAbre: Number(b.abertura ?? 0), onda: Number(b.onda ?? 0), dx: Number(b.dx ?? 0),
            redondo: Number(b.redondo ?? 0),
            contorno: nome === "pedindo" ? Number(m.tempos.contorno_ambar_pedindo) : 0
        };
    }

    property var cur: null              // a expressão de agora (interpolada)
    property real voz: 0                // nível da voz suavizado
    property real blink: 1              // 1 aberto, ~0 fechado
    property real blinkT: -1            // tempo dentro da piscada (-1 = sem piscada)
    property real nextBlink: 3
    property real clock: 0
    property real breath: 0             // -1..1
    property bool settled: false        // expressão já chegou no alvo
    property var pts: [[], [], [], []]  // olho esquerdo, olho direito, sobrancelha, boca
    property var glints: []             // brilho de vidro nos olhos: [x, y, rx, ry]

    function wake() { m.settled = false; if (m.relogio < 0) beat.last = Date.now(); }

    Timer {
        id: beat
        property real last: Date.now()
        // 30 Hz enquanto algo muda (transição, piscada, fala); 10 Hz parada, só respirando
        readonly property bool calm: m.settled && m.blinkT < 0 && m.shown !== "falando"
        interval: calm ? 100 : 33
        repeat: true
        running: m.visible && m.ativo && m.cfg !== null && m.relogio < 0
        onTriggered: m.step()
    }

    function step() {
        const now = m.relogio >= 0 ? m.relogio * 1000 : Date.now();
        const dt = Math.min(0.1, (now - beat.last) / 1000);
        beat.last = now;
        const t = m.tempos;
        m.clock += dt;
        if (m.playing !== "" && m.clock >= m.playingUntil) { m.playing = ""; m.settled = false; }

        const goal = m.alvo(m.shown);
        if (!goal) return;
        if (m.cur === null) m.cur = goal;
        const k = 1 - Math.exp(-dt * 3 / Math.max(0.1, t.transicao_s));   // ~95% em transicao_s
        const c = Object.assign({}, m.cur);
        let moved = 0;
        for (const key in goal) {
            const d = goal[key] - c[key];
            c[key] += d * k;
            moved = Math.max(moved, Math.abs(d) / (Math.abs(goal[key]) + 1));
        }
        const jaParada = m.settled;
        // chegou: encaixa no alvo e para de mexer em `cur` (nada para redesenhar até o próximo estado)
        if (moved < 0.002) { if (!m.settled) m.cur = goal; }
        else m.cur = c;
        m.settled = moved < 0.002;

        // a boca segue a voz, suavizada (só falando)
        const alvoVoz = m.shown === "falando" ? Math.max(0, Math.min(1, m.nivel)) : 0;
        const vozAntes = m.voz;
        m.voz += (alvoVoz - m.voz) * (1 - Math.exp(-dt / Math.max(0.01, t.boca_suavizacao_s)));
        const piscando = m.blinkT >= 0;

        // piscada: sorteada entre piscar_cada_s[0] e [1]; não pisca no pedido (olhos grandes, atentos)
        if (m.blinkT >= 0) {
            m.blinkT += dt;
            const f = m.blinkT / Math.max(0.05, t.piscada_s);
            m.blink = f >= 1 ? 1 : 1 - 0.94 * Math.sin(Math.PI * f);
            if (f >= 1) m.blinkT = -1;
        } else if (m.clock >= m.nextBlink && m.shown !== "pedindo") {
            m.blinkT = 0;
            const a = t.piscar_cada_s[0], b = t.piscar_cada_s[1];
            m.nextBlink = m.clock + a + Math.random() * (b - a);
        }

        m.breath = Math.sin(m.clock * 2 * Math.PI / Math.max(1, t.respiracao_s));
        // parada, só a respiração muda (um transform): o rosto não é redesenhado
        if (!jaParada || piscando || m.blinkT >= 0 || Math.abs(m.voz - vozAntes) > 0.0005 || m.pts[0].length === 0) m.draw();
    }

    // ------------------------------------------------------------ geometria (igual a mascote/marota.py)
    readonly property int nOlho: 40
    readonly property int nLinha: 28
    readonly property int nPonta: 8

    function superelipse(cx, cy, a, b, n, k) {
        const out = [];
        for (let i = 0; i < k; i++) {
            const th = 2 * Math.PI * i / k, co = Math.cos(th), si = Math.sin(th);
            out.push(Qt.point(cx + a * Math.sign(co) * Math.pow(Math.abs(co), 2 / n),
                              cy + b * Math.sign(si) * Math.pow(Math.abs(si), 2 / n)));
        }
        return out;
    }

    function fita(cima0, baixo0, esp) {
        const r = esp / 2;
        const cima = cima0.map(p => Qt.point(p.x, p.y - r));
        const baixo = baixo0.map(p => Qt.point(p.x, p.y + r));
        function ponta(p, q, lado) {
            const cx = (p.x + q.x) / 2, cy = (p.y + q.y) / 2, rr = Math.max(r, Math.abs(q.y - p.y) / 2), pts = [];
            for (let k = 1; k <= m.nPonta; k++) {
                const a = -Math.PI / 2 + Math.PI * k / (m.nPonta + 1);
                pts.push(Qt.point(cx + lado * rr * Math.cos(a), cy + rr * Math.sin(a)));
            }
            return pts;
        }
        return cima.concat(ponta(cima[cima.length - 1], baixo[baixo.length - 1], 1),
                           baixo.slice().reverse(), ponta(cima[0], baixo[0], -1).reverse());
    }

    // o anel do pedido (fixo: só muda quando o mascote.json muda)
    readonly property var ring: {
        const c = m.cfg?.corpo, a = m.cfg?.anel;
        if (!c || !a) return { pts: [], espessura: 0 };
        const d = a.folga + a.espessura / 2;
        const pts = m.superelipse(c.cx, c.cy, c.largura / 2 + d, c.altura / 2 + d, c.expoente, 96);
        return { pts: pts.concat([pts[0]]), espessura: a.espessura };
    }

    function draw() {
        const g = m.cfg, c = m.cur;
        const o = g.olhos, n = g.traco.olho_expoente;
        const eyes = [], glints = [];
        [[-1, c.pisE], [1, c.pisD]].forEach(([lado, p]) => {
            const w = o.largura * c.escala / 2;
            const h = Math.max(3, o.altura * c.escala * c.abertura * p * m.blink / 2);
            const cx = 256 + lado * o.dx + c.olharX;
            const cy = o.y + c.olharY + (o.altura * c.escala / 2 - h) * 0.35;   // fecha mais por cima
            eyes.push(m.superelipse(cx, cy, w, h, n, m.nOlho));
            if (h * 2 > 18) glints.push([cx - w + 2 * w * 0.32, cy - h + 2 * h * 0.28, 2 * w * 0.13, 2 * h * 0.11]);
        });

        const s = g.sobrancelha, a = c.angulo * Math.PI / 180, brow = [];
        for (let i = 0; i < m.nLinha; i++) {
            const u = 2 * i / (m.nLinha - 1) - 1;
            const x0 = u * s.comprimento / 2, y0 = -s.arco * (1 - u * u);
            brow.push(Qt.point(s.x + x0 * Math.cos(a) - y0 * Math.sin(a), s.y - c.subida + x0 * Math.sin(a) + y0 * Math.cos(a)));
        }

        const bm = g.boca, w = c.largura, abre = Math.min(1, c.bocaAbre + m.voz * 0.6), up = [], low = [];
        for (let i = 0; i < m.nLinha; i++) {
            const t = i / (m.nLinha - 1), u = -Math.cos(Math.PI * t);   // mais denso nas pontas
            const perfil = (1 - c.redondo) * (1 - u * u) + c.redondo * Math.sqrt(Math.max(0, 1 - u * u)); // parábola → semicírculo
            const x = bm.x + c.dx + u * w / 2;
            const y = bm.y + c.inclinacao * u * w + c.curva * perfil * w * 0.5 + c.onda * w * Math.sin(4 * Math.PI * t);
            up.push(Qt.point(x, y));
            low.push(Qt.point(x, y + abre * bm.profundidade * perfil));
        }
        m.pts = [eyes[0], eyes[1], m.fita(brow, brow, g.traco.sobrancelha_espessura), m.fita(up, low, g.traco.boca_espessura * (1 - c.redondo))]   // no "o" a fita some: só o círculo;
        m.glints = glints;
    }

    // ------------------------------------------------------------ desenho
    Item {
        id: art
        width: 512; height: 512
        transformOrigin: Item.TopLeft
        scale: m.width / 512
        visible: m.cur !== null

        Item {
            // respira: estica um pouco para cima, com a base parada
            anchors.fill: parent
            transformOrigin: Item.Bottom
            transform: Scale {
                origin.x: 256; origin.y: 448
                xScale: 1 - m.breath * m.tempos.respiracao_amplitude * 0.5
                yScale: 1 + m.breath * m.tempos.respiracao_amplitude
            }

            Image {
                x: -64; y: -64; width: 640; height: 640
                source: Qt.resolvedUrl("mascote/corpo.png")
                smooth: true; mipmap: true
            }
            // o anel âmbar do pedido: em volta do corpo, âmbar puro, com o mesmo brilho dos traços
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                opacity: m.cur?.contorno ?? 0
                visible: opacity > 0.01
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.rgba(m.ambar.r, m.ambar.g, m.ambar.b, 0.10)
                    strokeWidth: m.ring.espessura + 22
                    PathPolyline { path: m.ring.pts }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.rgba(m.ambar.r, m.ambar.g, m.ambar.b, 0.22)
                    strokeWidth: m.ring.espessura + 8
                    PathPolyline { path: m.ring.pts }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: m.ambar
                    strokeWidth: m.ring.espessura
                    PathPolyline { path: m.ring.pts }
                }
            }

            // o rosto: cada peça com dois contornos largos e translúcidos por baixo, que fazem o brilho âmbar
            // (sem camada nem efeito: barato e igual em qualquer tela)
            Repeater {
                model: 4
                Shape {
                    required property int index
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer   // borda lisa sem MSAA
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Qt.rgba(m.ambar.r, m.ambar.g, m.ambar.b, 0.10)
                        strokeWidth: 22
                        joinStyle: ShapePath.RoundJoin
                        PathPolyline { path: m.pts[index] }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Qt.rgba(m.ambar.r, m.ambar.g, m.ambar.b, 0.20)
                        strokeWidth: 9
                        joinStyle: ShapePath.RoundJoin
                        PathPolyline { path: m.pts[index] }
                    }
                    ShapePath {
                        fillColor: m.ambar
                        strokeColor: "transparent"
                        PathPolyline { path: m.pts[index] }
                    }
                }
            }
            Repeater {
                model: m.glints
                Rectangle {
                    required property var modelData
                    x: modelData[0] - modelData[2]; y: modelData[1] - modelData[3]
                    width: modelData[2] * 2; height: modelData[3] * 2
                    radius: Math.min(width, height) / 2
                    color: m.ambarClaro
                    opacity: 0.85
                }
            }
        }
    }
}
