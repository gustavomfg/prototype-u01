// A Mente na tela: um painel no canto, desenhado a partir da direção "C · Mente".
// Instância própria do Quickshell (qs -p overlay): não toca na configuração do noctalia.
// Recebe o estado do Java por um socket Unix (ULTRON_MENTE); sem ele, fecha sozinho.
// Pedidos de permissão: só o mouse decide (sem teclado), os botões só armam depois de 0,8 s, e
// fechar o painel ou não responder conta como negado do lado do Java.
//
// Desempenho: o Canvas do QML desenha na CPU. A árvore (centenas de curvas) é pintada uma vez,
// em osso e em âmbar, e o balanço é uma transformação na GPU; por quadro, só os impulsos.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    property string mode: "repouso"      // repouso | pensando | falando | pedindo
    property string line: ""
    property int memories: -1
    property bool linked: false
    property real clock: 0               // tempo da mente: corre mais rápido pensando
    property var request: null           // pedido aberto: { id, ferramenta, motivo, exato[] }
    property bool armed: false
    readonly property bool asking: request !== null

    readonly property color bone: "#e9dcc9"
    readonly property color ink: "#0d070c"
    readonly property color amber: "#ffb020"
    readonly property var speeds: ({ repouso: 0.25, pensando: 1.4, falando: 0.8, pedindo: 0.35 })
    readonly property var pulseEvery: ({ repouso: 11, pensando: 2, falando: 4, pedindo: 5 })

    FontLoader { id: archivo; source: Qt.resolvedUrl("fonts/Archivo.ttf") }

    Socket {
        id: link
        path: Quickshell.env("ULTRON_MENTE") ?? ""
        connected: path !== ""
        parser: SplitParser { onRead: data => root.receive(data) }
        onConnectionStateChanged: {
            if (connected) {
                root.linked = true;
                // o token chega só pelo ambiente deste processo; sem ele, o Java ignora tudo
                link.write(JSON.stringify({ t: "ola", token: Quickshell.env("ULTRON_TOKEN") ?? "" }) + "\n");
                link.flush();
            } else if (root.linked) Qt.quit(); // o Ultron saiu: a mente apaga junto
        }
    }

    Timer { id: arm; interval: 800; onTriggered: root.armed = true }

    function answer(allow) {
        if (!root.asking || !root.armed) return;
        link.write(JSON.stringify({ t: "resposta", id: root.request.id, permitir: allow }) + "\n");
        link.flush();
        root.request = null;
        root.armed = false;
    }

    // Nunca conectou (lançado à mão, Java fechado): não fica um painel órfão na tela.
    Timer { interval: 5000; running: true; onTriggered: if (!root.linked) Qt.quit() }

    function receive(data) {
        let m;
        try { m = JSON.parse(data); } catch (e) { return; }
        if (m.t === "pedido") {
            root.armed = false;
            root.request = { id: m.id, ferramenta: m.ferramenta, motivo: m.motivo, exato: m.exato ?? [] };
            arm.restart();
            if (root.portraits !== "") portrait.restart();
            return;
        }
        if (m.t === "fim_pedido") {
            if (root.request && root.request.id === m.id) { root.request = null; root.armed = false; }
            return;
        }
        if (m.t !== "estado") return;
        root.mode = m.modo;
        root.line = m.fala;
        if (root.memories !== m.memorias) { root.memories = m.memorias; tree.build(); }
        if (root.portraits !== "") portrait.restart();
    }

    // Só para testes (testes/mente-demo.py): salva a imagem do painel a cada estado nesta pasta.
    readonly property string portraits: Quickshell.env("ULTRON_MENTE_RETRATO") ?? ""
    Timer {
        id: portrait
        interval: 1200
        onTriggered: {
            const name = root.portraits + "/" + root.mode + ".png";
            face.grabToImage(r => r.saveToFile(name));
        }
    }

    // A árvore em coordenadas locais (centro em 0,0), com cada caminho até a ponta já amostrado.
    QtObject {
        id: tree
        property var nodes: []
        property var tips: []     // para cada ponta: lista de pontos [x, y] da raiz até ela
        property int version: 0

        // Mesmo crescimento da referência: troncos e profundidade sobem com as memórias.
        // Limite em 100 para caber no painel e não pesar.
        function build() {
            const mem = Math.max(0, Math.min(100, root.memories));
            let seed = 7;
            const rnd = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
            const ns = [{ x: 0, y: 0, p: -1, d: 0, bend: 0 }];
            const ends = [];
            const grow = (p, angle, len, depth) => {
                const o = ns[p];
                const i = ns.push({ x: o.x + Math.cos(angle) * len, y: o.y + Math.sin(angle) * len,
                                    p: p, d: o.d + 1, bend: (rnd() - 0.5) * len * 0.7 }) - 1;
                rnd(); // mantém a sequência da referência (fase do balanço por nó)
                if (depth <= 0) { ends.push(i); return; }
                const kids = rnd() < 0.22 ? 1 : 2;
                for (let k = 0; k < kids; k++) {
                    const turn = kids === 1 ? (rnd() - 0.5) * 0.9 : (k ? 1 : -1) * (0.22 + rnd() * 0.55);
                    grow(i, angle + turn, len * (0.74 + rnd() * 0.16), depth - 1);
                }
            };
            const trunks = 5 + Math.round(mem / 20);
            const depth = 4 + Math.round(mem / 50);
            for (let t = 0; t < trunks; t++) grow(0, (t / trunks) * 6.283 + rnd() * 0.6, 62 + rnd() * 34, depth);
            nodes = ns;
            tips = ends.map(e => {
                const chain = [];
                for (let i = e; i > 0; i = ns[i].p) chain.unshift(i);
                const pts = [];
                for (const i of chain) {
                    const c = control(ns, i);
                    const a = ns[ns[i].p], b = ns[i];
                    for (let s = 0; s < 6; s++) {
                        const f = s / 6, q = 1 - f;
                        pts.push([q * q * a.x + 2 * q * f * c.x + f * f * b.x, q * q * a.y + 2 * q * f * c.y + f * f * b.y]);
                    }
                }
                return pts;
            });
            version++;
        }

        function control(ns, i) {
            const a = ns[ns[i].p], b = ns[i];
            const dx = b.x - a.x, dy = b.y - a.y, l = Math.hypot(dx, dy) || 1;
            return { x: (a.x + b.x) / 2 - (dy / l) * b.bend, y: (a.y + b.y) / 2 + (dx / l) * b.bend };
        }
    }

    // Relógio da mente: 30 quadros por segundo, 10 em repouso (o monitor pode pedir 144 e isso custa CPU).
    Timer {
        interval: root.mode === "repouso" ? 100 : 33
        repeat: true
        running: true
        property real last: Date.now()
        onTriggered: {
            const now = Date.now();
            root.clock += Math.min(0.1, (now - last) / 1000) * (root.speeds[root.mode] ?? 0.25);
            last = now;
            pulses.requestPaint();
        }
    }

    PanelWindow {
        id: panel
        anchors { right: true; bottom: true }
        margins { right: 24; bottom: 24 }
        implicitWidth: 420
        implicitHeight: 520
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        // com um pedido aberto, acima até de tela cheia; apps da sandbox nem têm layer-shell
        WlrLayershell.layer: root.asking ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.namespace: "ultron-mente"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        // só o cartão do pedido recebe cliques; fora dele, o que está embaixo continua usável
        mask: root.asking ? askMask : noMask
        Region { id: noMask }
        Region { id: askMask; item: askCard }

        Item {
            id: face
            anchors.fill: parent

            Rectangle {
                anchors.fill: parent
                radius: 20
                color: root.ink
                opacity: 0.94
                border.width: 1
                border.color: root.mode === "pedindo" ? Qt.rgba(1, 0.69, 0.13, 0.5) : "#2a1a22"
                Behavior on border.color { ColorAnimation { duration: 300 } }
            }

            // A mente: tudo aqui dentro balança junto, ao redor do núcleo.
            Item {
                id: brain
                anchors.fill: parent
                readonly property real cx: width / 2
                readonly property real cy: height * 0.42
                readonly property real k: Math.min(width / 880, height / 760)
                readonly property real talk: root.mode === "falando"
                    ? Math.sin(root.clock * 11) * 0.012 + Math.sin(root.clock * 6.6) * 0.012 : 0

                transform: [
                    Scale {
                        origin.x: brain.cx; origin.y: brain.cy
                        xScale: 1 + Math.sin(root.clock * 1.3) * 0.015 + brain.talk
                        yScale: 1 + Math.cos(root.clock * 1.1) * 0.015 + brain.talk
                    },
                    Rotation { origin.x: brain.cx; origin.y: brain.cy; angle: Math.sin(root.clock * 0.9) * 1.2 }
                ]

                // A árvore, pintada só quando muda (memórias ou tamanho).
                component Filaments: Canvas {
                    property string rgb
                    anchors.fill: parent
                    renderStrategy: Canvas.Threaded
                    property int version: tree.version
                    onVersionChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const g = getContext("2d");
                        g.reset();
                        const ns = tree.nodes, k = brain.k, cx = brain.cx, cy = brain.cy;
                        const X = x => cx + x * k * 1.3, Y = y => cy + y * k * 0.86;
                        g.lineCap = "round";
                        for (let i = 1; i < ns.length; i++) {
                            const n = ns[i], a = ns[n.p], c = tree.control(ns, i);
                            g.strokeStyle = "rgba(" + rgb + "," + Math.max(0.12, 0.62 - n.d * 0.075) + ")";
                            g.lineWidth = Math.max(0.5, (6 - n.d) * 0.75) * k;
                            g.beginPath();
                            g.moveTo(X(a.x), Y(a.y));
                            g.quadraticCurveTo(X(c.x), Y(c.y), X(n.x), Y(n.y));
                            g.stroke();
                        }
                    }
                }
                Filaments { rgb: "233,220,201"; opacity: root.mode === "pedindo" ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 350 } } }
                Filaments { rgb: "255,176,32"; opacity: root.mode === "pedindo" ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 350 } } }

                // Impulsos correndo pelos filamentos: raros em repouso, muitos pensando.
                Canvas {
                    id: pulses
                    anchors.fill: parent
                    renderStrategy: Canvas.Threaded
                    onPaint: {
                        const g = getContext("2d");
                        g.reset();
                        const ts = tree.tips, k = brain.k, cx = brain.cx, cy = brain.cy, t = root.clock;
                        const mode = root.mode, every = root.pulseEvery[mode] ?? 11;
                        const rgb = mode === "pedindo" ? "255,176,32" : "233,220,201";
                        const r = 2.4 * k + 0.4;
                        for (let j = 0; j < ts.length; j += every) {
                            const pts = ts[j];
                            const phase = (t * 0.6 + j * 0.137) % 1;
                            const u = mode === "pensando" && j % 4 === 0 ? 1 - phase : phase;
                            const p = pts[Math.min(pts.length - 1, Math.floor(u * pts.length))];
                            const x = cx + p[0] * k * 1.3, y = cy + p[1] * k * 0.86;
                            // brilho barato: dois círculos translúcidos em vez de shadowBlur
                            g.fillStyle = "rgba(" + rgb + ",0.12)";
                            g.beginPath(); g.arc(x, y, r * 3.2, 0, 6.283); g.fill();
                            g.fillStyle = "rgb(" + rgb + ")";
                            g.beginPath(); g.arc(x, y, r, 0, 6.283); g.fill();
                        }
                    }
                }

                // O núcleo.
                Rectangle {
                    readonly property real r: (10 + Math.sin(root.clock * 3) * 2) * brain.k * 2.4
                    x: brain.cx - r; y: brain.cy - r; width: r * 2; height: r * 2; radius: r
                    color: Qt.rgba(1, 1, 1, 0)
                    gradient: null
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width; height: parent.height; radius: width / 2
                        color: root.mode === "pedindo" ? root.amber : root.bone
                        opacity: 0.18
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width / 2.4; height: width; radius: width / 2
                        color: root.mode === "pedindo" ? root.amber : root.bone
                        Behavior on color { ColorAnimation { duration: 350 } }
                    }
                }
            }

            Text {
                anchors { left: parent.left; top: parent.top; margins: 20 }
                text: "ULTRON"
                color: "#f1e8da"
                font.family: archivo.name
                font.pixelSize: 12
                font.weight: Font.ExtraBold
                font.letterSpacing: 5
                font.variableAxes: { "wdth": 125 }
            }

            Text {
                anchors { right: parent.right; top: parent.top; margins: 20 }
                text: ({ repouso: "em repouso", pensando: "pensando", falando: "falando",
                         pedindo: "aguardando sua permissão" })[root.mode] ?? root.mode
                color: root.mode === "pedindo" ? root.amber : "#b8a9a6"
                font.family: archivo.name
                font.pixelSize: 12
            }

            Text {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 22 }
                text: root.line !== "" ? root.line : (root.mode === "pensando" ? "…" : "")
                color: "#f1e8da"
                visible: !root.asking
                opacity: root.mode === "repouso" ? 0.55 : 1
                Behavior on opacity { NumberAnimation { duration: 400 } }
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                maximumLineCount: 4
                elide: Text.ElideLeft
                font.family: archivo.name
                font.pixelSize: 17
                font.weight: Font.Light
                lineHeight: 1.25
                style: Text.Outline
                styleColor: root.ink
            }

            // O pedido: motivo, o comando ou caminho completo, e os dois botões.
            Rectangle {
                id: askCard
                visible: root.asking
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 }
                height: askColumn.implicitHeight + 28
                radius: 14
                color: "#160b12"
                border.width: 1
                border.color: Qt.rgba(1, 0.69, 0.13, 0.35)

                Column {
                    id: askColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                    spacing: 10

                    Text {
                        width: parent.width
                        text: root.asking && root.request.motivo !== "" ? root.request.motivo : "Quero usar " + (root.request?.ferramenta ?? "") + "."
                        color: "#f1e8da"
                        wrapMode: Text.WordWrap
                        font.family: archivo.name
                        font.pixelSize: 15
                    }

                    // tudo o que vai ser feito, sem cortar: rola se for longo
                    Rectangle {
                        width: parent.width
                        height: Math.min(exact.implicitHeight + 16, 150)
                        radius: 8
                        color: "#1d1016"
                        Flickable {
                            anchors.fill: parent
                            anchors.margins: 8
                            contentHeight: exact.implicitHeight
                            clip: true
                            interactive: contentHeight > height
                            Text {
                                id: exact
                                width: parent.width
                                text: root.asking ? root.request.exato.join("\n") : ""
                                color: "#f1e8da"
                                wrapMode: Text.WrapAnywhere
                                font.family: "monospace"
                                font.pixelSize: 12
                                textFormat: Text.PlainText
                            }
                        }
                    }

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 12
                        opacity: root.armed ? 1 : 0.4
                        Behavior on opacity { NumberAnimation { duration: 200 } }

                        component Choice: Rectangle {
                            id: choice
                            property string label
                            property bool primary
                            signal chosen()
                            width: 132; height: 44; radius: 22
                            color: primary ? root.amber : root.ink
                            border.width: primary ? 0 : 1
                            border.color: "#7a6468"
                            Text {
                                anchors.centerIn: parent
                                text: choice.label
                                color: choice.primary ? root.ink : "#f1e8da"
                                font.family: archivo.name
                                font.pixelSize: 15
                                font.weight: choice.primary ? Font.ExtraBold : Font.Normal
                            }
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton
                                enabled: root.armed
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: choice.opacity = 0.85
                                onExited: choice.opacity = 1
                                onClicked: choice.chosen()
                            }
                        }

                        Choice { label: "Permitir"; primary: true; onChosen: root.answer(true) }
                        Choice { label: "Negar"; primary: false; onChosen: root.answer(false) }
                    }
                }
            }
        }
    }
}
