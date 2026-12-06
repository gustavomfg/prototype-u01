// Ultron · A Contenção
//
// Um campo denso de fibras neurais em relevo, com sinais correndo e nós de decisão, preso dentro de
// um lacre. O fluxo pressiona a parede; pensando, a pressão e o brilho sobem. Ao pedir permissão,
// tudo converge para um ponto da parede, que abre em âmbar; só no "Permitir" um feixe atravessa.
//
// Dois modos: o ícone (96×96, num canto, com balão curto) e a janela normal, que abre ao clicar nele.
// O campo é um shader (shaders/campo.frag): a CPU só avança os relógios, 10 vezes por segundo em repouso.
// O ritmo (velocidades por estado, transições, picos, respiração da parede) mora em visual.json.
//
// Segurança (igual ao painel anterior): token só pelo ambiente; só o mouse decide; botões armam depois
// de 0,8 s; o cartão fica numa camada acima de tela cheia e só ele e o ícone recebem cliques; fechar ou
// não responder conta como negado do lado do Java. A janela normal nunca tem os botões.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    // ---------------------------------------------------------------- estado vindo do Java
    property string mode: "repouso"      // repouso | pensando | falando | pedindo
    property string line: ""
    property int memories: 0
    property var data: ({})              // dados reais: modelo, memórias, ações do dia, últimas ações
    property bool linked: false
    property var request: null           // pedido aberto: { id, ferramenta, motivo, exato[] }
    property bool armed: false
    readonly property bool asking: request !== null
    property bool windowOpen: Quickshell.env("ULTRON_MENTE_JANELA") === "1"
    // voz: desligada por padrão; quem fala e lembra a escolha é o Java (TTS local na sandbox); aqui só o botão
    property bool voiceOn: false
    property string notice: ""           // aviso curto no balão (ex.: "voz ligada")

    function setVoice(on) {
        root.voiceOn = on;
        if (root.linked) {
            link.write(JSON.stringify({ t: "voz", ligada: on }) + "\n");
            link.flush();
        }
        root.notice = on ? "voz ligada" : "voz desligada";
        noticeHide.restart();
    }
    Timer { id: noticeHide; interval: 1800; onTriggered: root.notice = "" }

    // ---------------------------------------------------------------- o que o shader recebe
    property real flowT: 0               // relógios: avançam na velocidade do estado, nunca saltam
    property real sigT: 0
    property real waveT: 0
    property real real: 0                // tempo de parede (respiração)
    property real energy: 0              // intensidade final (estado + pico), o que o shader vê
    property real busy: 0
    property real bright: 0.38
    property real breath: 0
    property real speech: 0
    property real ask: 0
    property real pass: 0
    property real peak: 0                // pico de energia de um evento: sobe e desce devagar
    property bool peakRising: false
    // valores atuais (suavizados) de cada parâmetro do estado
    property var cur: ({ fluxo: 0.012, sinais: 0.025, ondas: 0, energia: 0, densidade: 0.03, brilho: 0.38 })
    readonly property real density: Math.min(1, memories / 120)

    readonly property color ink: "#06070a"
    readonly property color bone: "#c7ccc2"
    readonly property color dim: "#7d837c"
    readonly property color amber: "#ffb020"

    FontLoader { id: archivo; source: Qt.resolvedUrl("fonts/Archivo.ttf") }

    // ---------------------------------------------------------------- visual.json (recarrega ao salvar)
    readonly property var defaults: ({
        transicao_s: 0.8,
        estados: {
            repouso:  { fluxo: 0.012, sinais: 0.025, ondas: 0.00, energia: 0.00, densidade: 0.03, brilho: 0.38 },
            pensando: { fluxo: 0.030, sinais: 0.150, ondas: 0.00, energia: 1.00, densidade: 0.80, brilho: 1.00 },
            falando:  { fluxo: 0.025, sinais: 0.100, ondas: 0.18, energia: 0.45, densidade: 0.30, brilho: 0.85 },
            pedindo:  { fluxo: 0.015, sinais: 0.070, ondas: 0.00, energia: 0.35, densidade: 0.25, brilho: 0.80 }
        },
        pico: { subida_s: 0.7, descida_s: 3.5, intensidade: 0.45 },
        parede: { respiracao_s: 8.0, amplitude: 0.30 }
    })
    property var visual: defaults
    FileView {
        id: visualFile
        path: Quickshell.shellPath("visual.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const v = JSON.parse(text());
                // o que faltar ou vier errado fica no padrão
                const est = {};
                for (const k in root.defaults.estados) est[k] = Object.assign({}, root.defaults.estados[k], v.estados?.[k] ?? {});
                root.visual = {
                    transicao_s: Math.max(0.1, Number(v.transicao_s ?? root.defaults.transicao_s)),
                    estados: est,
                    pico: Object.assign({}, root.defaults.pico, v.pico ?? {}),
                    parede: Object.assign({}, root.defaults.parede, v.parede ?? {})
                };
            } catch (e) {
                console.warn("visual.json inválido, usando o padrão:", e);
                root.visual = root.defaults;
            }
        }
    }

    // um evento (pensar, falar, pedir) dispara um pico de energia lento
    function surge() { root.peakRising = true; }
    readonly property string mono: "JetBrains Mono"

    // ---------------------------------------------------------------- ligação com o Java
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
                // a escolha da voz é lembrada pelo Java: ele responde com {"t":"voz"} logo depois do olá
                link.flush();
            } else if (root.linked) Qt.quit(); // o Ultron saiu: a mente apaga junto
        }
    }

    // Nunca conectou (lançado à mão, Java fechado): não fica nada órfão na tela.
    Timer { interval: 5000; running: true; onTriggered: if (!root.linked) Qt.quit() }

    Timer { id: arm; interval: 800; onTriggered: root.armed = true }

    function answer(allow) {
        if (!root.asking || !root.armed) return;
        link.write(JSON.stringify({ t: "resposta", id: root.request.id, permitir: allow }) + "\n");
        link.flush();
        if (allow) root.pass = 1; // o único momento em que ele atravessa
        root.request = null;
        root.armed = false;
    }

    function receive(raw) {
        let m;
        try { m = JSON.parse(raw); } catch (e) { return; }
        if (m.t === "pedido") {
            root.surge();
            root.armed = false;
            root.request = { id: m.id, ferramenta: m.ferramenta, motivo: m.motivo, exato: m.exato ?? [] };
            arm.restart();
            snap.restart();
        } else if (m.t === "fim_pedido") {
            if (root.request && root.request.id === m.id) { root.request = null; root.armed = false; }
        } else if (m.t === "passagem") {
            root.pass = 1; // o Java confirma que um pedido foi permitido (pelo cartão ou pelo terminal)
        } else if (m.t === "voz") {
            root.voiceOn = m.ligada === true; // o estado lembrado; sem aviso no balão
        } else if (m.t === "dados") {
            root.data = m;
        } else if (m.t === "estado") {
            if (m.modo === "falando" || (m.modo === "repouso" && m.fala !== "")) balloonHide.restart();
            if (m.modo !== root.mode && (m.modo === "pensando" || m.modo === "falando")) root.surge();
            root.mode = m.modo;
            root.line = m.fala;
            root.memories = m.memorias;
            if (!snap.running) snap.start();
        }
    }

    // ---------------------------------------------------------------- o relógio
    // Uma única batida move tudo: 10 Hz em repouso, 20 Hz no resto. Cada parâmetro se aproxima do alvo
    // do estado com a mesma constante (transicao_s), inclusive as velocidades, então não há saltos.
    Timer {
        id: beat
        readonly property bool calm: root.mode === "repouso" && root.ask < 0.01 && root.pass < 0.01
                                     && root.peak < 0.01 && root.energy < 0.03
        interval: calm ? 100 : 50   // o movimento é lento: 10 Hz em repouso e 20 Hz no resto bastam
        repeat: true
        running: true
        property real last: Date.now()
        onTriggered: {
            const now = Date.now();
            const dt = Math.min(0.1, (now - last) / 1000);
            last = now;
            const v = root.visual;
            // ~95% do caminho em transicao_s
            const k = 1 - Math.exp(-dt * 3 / v.transicao_s);
            const target = v.estados[root.mode] ?? v.estados.repouso;
            const c = Object.assign({}, root.cur);
            for (const key in target) c[key] += (Number(target[key]) - c[key]) * k;
            root.cur = c;

            // pico: sobe em subida_s, desce em descida_s
            if (root.peakRising) {
                root.peak += (1 - root.peak) * (1 - Math.exp(-dt * 3 / Math.max(0.1, v.pico.subida_s)));
                if (root.peak > 0.95) root.peakRising = false;
            } else {
                root.peak *= Math.exp(-dt * 3 / Math.max(0.1, v.pico.descida_s));
            }

            const boost = root.peak * v.pico.intensidade;
            root.energy = Math.min(1, c.energia + boost);
            root.busy = Math.min(1, c.densidade + boost * 0.4);
            root.bright = Math.min(1, c.brilho + boost * 0.3);
            root.speech += ((root.mode === "falando" ? 1 : 0) - root.speech) * k;
            root.ask += ((root.asking ? 1 : 0) - root.ask) * k;
            root.pass = Math.max(0, root.pass - dt / 1.6);

            root.flowT += dt * c.fluxo;
            root.sigT += dt * c.sinais;
            root.waveT += dt * c.ondas;
            root.real += dt;
            root.breath = Math.sin(root.real * 6.2832 / Math.max(1, v.parede.respiracao_s)) * v.parede.amplitude;
        }
    }

    // ---------------------------------------------------------------- o campo
    component Campo: ShaderEffect {
        property real compact: 0
        property real gateX: 0.7
        property real gateY: -0.7
        readonly property real aspect: width / Math.max(1, height)
        readonly property real pixels: height
        readonly property real flowT: root.flowT
        readonly property real sigT: root.sigT
        readonly property real waveT: root.waveT
        readonly property real energy: root.energy
        readonly property real busy: root.busy
        readonly property real bright: root.bright
        readonly property real breath: root.breath
        readonly property real speech: root.speech
        readonly property real ask: root.ask
        readonly property real pass: root.pass
        readonly property real density: root.density
        fragmentShader: Qt.resolvedUrl("shaders/campo.frag.qsb")
    }

    // ================================================================= modo ícone
    PanelWindow {
        id: corner
        anchors { right: true; bottom: true }
        margins { right: 20; bottom: 20 }
        implicitWidth: 460
        implicitHeight: 460
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        // com um pedido aberto, acima até de tela cheia; apps da sandbox nem têm layer-shell
        WlrLayershell.layer: root.asking ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.namespace: "ultron-mente"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        // só o ícone (e, no pedido, o cartão) recebe cliques; o resto é transparente ao mouse
        mask: root.asking ? askMask : (icon.visible ? iconMask : noMask)
        Region { id: noMask }
        Region { id: iconMask; item: icon }
        Region { id: askMask; item: card; Region { item: icon } }

        Item {
            id: cornerFace
            anchors.fill: parent

            // o balão: curto, some sozinho
            Timer { id: balloonHide; interval: 7000 }
            Rectangle {
                id: balloon
                readonly property string text: {
                    if (root.notice !== "") return root.notice;
                    const t = root.line.replace(/\s+/g, " ").trim();
                    return t.length > 110 ? "…" + t.slice(t.length - 108).replace(/^\S*\s/, "") : t;
                }
                visible: !root.asking && icon.visible && text !== ""
                         && (root.notice !== "" || root.mode === "falando" || balloonHide.running)
                anchors { right: icon.left; bottom: icon.bottom; rightMargin: 10 }
                width: Math.min(340, balloonText.implicitWidth + 28)
                height: balloonText.implicitHeight + 20
                radius: 10
                color: "#0c0e12"
                border.width: 1
                border.color: "#2a2f2b"
                Text {
                    id: balloonText
                    anchors.centerIn: parent
                    width: Math.min(312, implicitWidth)
                    text: balloon.text
                    color: root.bone
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    font.family: archivo.name
                    font.pixelSize: 15
                    lineHeight: 1.2
                }
            }

            // o pedido: motivo, o comando ou caminho completo, Permitir e Negar
            Rectangle {
                id: card
                visible: root.asking
                anchors { right: parent.right; bottom: icon.top; bottomMargin: 10 }
                width: 440
                height: askColumn.implicitHeight + 32
                radius: 12
                color: "#0b0c10"
                border.width: 1
                border.color: Qt.rgba(1, 0.69, 0.13, 0.55)

                Column {
                    id: askColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
                    spacing: 12

                    Text {
                        text: "PEDIDO DE PERMISSÃO · " + (root.request?.ferramenta ?? "")
                        color: root.amber
                        font.family: archivo.name
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        font.letterSpacing: 2
                        font.variableAxes: { "wdth": 112 }
                    }
                    Text {
                        width: parent.width
                        text: root.asking && root.request.motivo !== "" ? root.request.motivo
                              : "Quero usar " + (root.request?.ferramenta ?? "") + "."
                        color: "#e6e8e1"
                        wrapMode: Text.WordWrap
                        font.family: archivo.name
                        font.pixelSize: 15
                        lineHeight: 1.2
                    }
                    // tudo o que vai ser feito, sem cortar: rola se for longo
                    Rectangle {
                        width: parent.width
                        height: Math.min(exact.implicitHeight + 20, 180)
                        radius: 6
                        color: "#121419"
                        Flickable {
                            anchors.fill: parent
                            anchors.margins: 10
                            contentHeight: exact.implicitHeight
                            clip: true
                            interactive: contentHeight > height
                            Text {
                                id: exact
                                width: parent.width
                                text: root.asking ? root.request.exato.join("\n") : ""
                                color: "#e6e8e1"
                                wrapMode: Text.WrapAnywhere
                                textFormat: Text.PlainText
                                font.family: root.mono
                                font.pixelSize: 12
                            }
                        }
                    }
                    Row {
                        spacing: 10
                        opacity: root.armed ? 1 : 0.35

                        component Choice: Rectangle {
                            id: choice
                            property string label
                            property bool primary
                            signal chosen()
                            width: 150; height: 44; radius: 8
                            color: primary ? (hover.containsMouse ? "#ffc04d" : root.amber) : (hover.containsMouse ? "#1a1d22" : "#0b0c10")
                            border.width: primary ? 0 : 1
                            border.color: "#4a4f49"
                            Text {
                                anchors.centerIn: parent
                                text: choice.label
                                color: choice.primary ? root.ink : "#e6e8e1"
                                font.family: archivo.name
                                font.pixelSize: 15
                                font.weight: choice.primary ? Font.ExtraBold : Font.Normal
                            }
                            MouseArea {
                                id: hover
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton
                                enabled: root.armed
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: choice.chosen()
                            }
                        }
                        Choice { label: "Permitir"; primary: true; onChosen: root.answer(true) }
                        Choice { label: "Negar"; primary: false; onChosen: root.answer(false) }
                    }
                }
            }

            // o ícone: o campo em miniatura, num lacre quadrado
            Item {
                id: icon
                // sempre à vista: clicar alterna a janela (no Hyprland a janela não tem botão de fechar)
                width: 96; height: 96
                anchors { right: parent.right; bottom: parent.bottom }
                Rectangle { anchors.fill: parent; radius: 24; color: root.ink; opacity: 0.92 }
                Campo { anchors.fill: parent; compact: 1; gateX: -0.45; gateY: 0.89 }
                // esquerdo: abre e fecha a janela; direito: liga e desliga a voz
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton) root.setVoice(!root.voiceOn);
                        else root.windowOpen = !root.windowOpen;
                    }
                }
                // um traço discreto no canto do ícone quando a voz está ligada
                Rectangle {
                    visible: root.voiceOn
                    width: 6; height: 6; radius: 3
                    anchors { right: parent.right; top: parent.top; margins: 9 }
                    color: root.bone
                    opacity: 0.8
                }
            }
        }
    }

    // ================================================================= modo janela
    FloatingWindow {
        id: big
        visible: root.windowOpen
        title: "Ultron"
        color: root.ink
        implicitWidth: 1120
        implicitHeight: 720
        minimumSize: Qt.size(720, 460)
        // fechar a janela só volta ao ícone: não encerra o Ultron nem responde pedido aberto (o cartão segue)
        onVisibleChanged: if (!visible) root.windowOpen = false

        Item {
            id: bigFace
            anchors.fill: parent
            // Esc fecha a janela. Só isso: os botões de permissão ficam no cartão do ícone, sem teclado.
            focus: true
            Keys.onEscapePressed: event => { root.windowOpen = false; event.accepted = true; }

            // o campo ocupa tudo à esquerda do registro
            Campo {
                id: field
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: ledger.left }
                gateX: 0.75; gateY: -0.66
            }

            // topo: nome e estado
            Row {
                anchors { left: parent.left; top: parent.top; margins: 22 }
                spacing: 14
                Text {
                    text: "ULTRON"
                    color: "#e6e8e1"
                    font.family: archivo.name
                    font.pixelSize: 13
                    font.weight: Font.Black
                    font.letterSpacing: 6
                    font.variableAxes: { "wdth": 125 }
                }
                Text {
                    text: ({ repouso: "em repouso", pensando: "pensando", falando: "falando",
                             pedindo: "contido · aguardando você" })[root.mode] ?? root.mode
                    color: root.mode === "pedindo" ? root.amber : root.dim
                    font.family: root.mono
                    font.pixelSize: 14
                }
            }

            // a fala, grande, sobre o campo, com um fundo para ler por cima das fibras
            Rectangle {
                visible: speechText.text !== ""
                anchors { fill: speechText; margins: -12 }
                radius: 8
                color: root.ink
                opacity: 0.82
            }
            Text {
                id: speechText
                anchors { left: parent.left; right: ledger.left; bottom: parent.bottom; margins: 30 }
                text: root.asking ? "A decisão está no canto da tela: Permitir ou Negar."
                                  : (root.line !== "" ? root.line : (root.mode === "pensando" ? "…" : ""))
                color: root.asking ? root.amber : "#e6e8e1"
                opacity: root.mode === "repouso" && !root.asking ? 0.5 : 1
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideLeft
                font.family: archivo.name
                font.pixelSize: 28
                font.weight: Font.Light
                lineHeight: 1.25
            }

            // o "×": fecha a janela (volta ao ícone)
            // a voz: desligada por padrão; ligar aqui ou com o clique direito no ícone
            Rectangle {
                id: voiceBox
                z: 10
                anchors { right: closeBox.left; top: parent.top; topMargin: 12; rightMargin: 6 }
                width: voiceRow.implicitWidth + 20; height: 36; radius: 8
                color: voiceArea.containsMouse ? "#1a1d22" : "transparent"
                border.width: 1
                border.color: voiceArea.containsMouse ? "#4a4f49" : "transparent"
                Row {
                    id: voiceRow
                    anchors.centerIn: parent
                    spacing: 8
                    Canvas {
                        id: speaker
                        width: 18; height: 16
                        anchors.verticalCenter: parent.verticalCenter
                        property bool on: root.voiceOn
                        onOnChanged: requestPaint()
                        onPaint: {
                            const g = getContext("2d");
                            g.reset();
                            g.strokeStyle = g.fillStyle = on ? "#e6e8e1" : "#7d837c";
                            g.lineWidth = 1.5; g.lineCap = "round";
                            g.beginPath(); g.moveTo(1, 6); g.lineTo(4, 6); g.lineTo(8, 2); g.lineTo(8, 14); g.lineTo(4, 10); g.lineTo(1, 10); g.closePath(); g.fill();
                            if (on) {
                                g.beginPath(); g.arc(9, 8, 4, -0.9, 0.9); g.stroke();
                                g.beginPath(); g.arc(9, 8, 7.5, -0.9, 0.9); g.stroke();
                            } else {
                                g.beginPath(); g.moveTo(11, 5); g.lineTo(17, 11); g.moveTo(17, 5); g.lineTo(11, 11); g.stroke();
                            }
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.voiceOn ? "voz ligada" : "voz desligada"
                        color: root.voiceOn ? "#e6e8e1" : root.dim
                        font.family: root.mono
                        font.pixelSize: 13
                    }
                }
                MouseArea {
                    id: voiceArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setVoice(!root.voiceOn)
                }
            }

            Rectangle {
                id: closeBox
                z: 10
                anchors { right: parent.right; top: parent.top; margins: 12 }
                width: 36; height: 36; radius: 8
                color: closeArea.containsMouse ? "#1a1d22" : "transparent"
                border.width: 1
                border.color: closeArea.containsMouse ? "#4a4f49" : "transparent"
                Canvas {
                    anchors.centerIn: parent
                    width: 14; height: 14
                    onPaint: {
                        const g = getContext("2d");
                        g.strokeStyle = "#c7ccc2"; g.lineWidth = 1.6; g.lineCap = "round";
                        g.beginPath(); g.moveTo(1, 1); g.lineTo(13, 13); g.moveTo(13, 1); g.lineTo(1, 13); g.stroke();
                    }
                }
                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.windowOpen = false
                }
            }

            // o registro: só dados reais do programa
            Rectangle {
                id: ledger
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                width: Math.min(400, parent.width * 0.36)
                color: "#090a0e"
                Rectangle { width: 1; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } color: "#1d2023" }

                Column {
                    anchors { fill: parent; margins: 26; topMargin: 58 } // espaço para o "×"
                    spacing: 22

                    component Label: Text {
                        color: root.dim
                        font.family: archivo.name
                        font.pixelSize: 12
                        font.weight: Font.Bold
                        font.letterSpacing: 2
                        font.variableAxes: { "wdth": 112 }
                    }
                    component Value: Text {
                        color: "#e6e8e1"
                        font.family: root.mono
                        font.pixelSize: 16
                        elide: Text.ElideRight
                        width: parent.width
                    }

                    Text {
                        visible: root.data.demo === true
                        text: "DEMONSTRAÇÃO · sem modelo · dados lidos do banco real"
                        color: root.amber
                        font.family: root.mono
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                        width: parent.width
                    }

                    Column {
                        spacing: 4; width: parent.width
                        Label { text: "MODELO" }
                        Value { text: root.data.modelo ?? "—" }
                    }
                    Column {
                        spacing: 4; width: parent.width
                        Label { text: "MEMÓRIAS" }
                        Value {
                            wrapMode: Text.WordWrap
                            elide: Text.ElideNone
                            text: root.data.memorias === undefined ? "—"
                                  : root.data.memorias.total + "   gustavo " + root.data.memorias.gustavo
                                    + " · mundo " + root.data.memorias.mundo + " · si " + root.data.memorias.si
                        }
                    }
                    Column {
                        spacing: 4; width: parent.width
                        Label { text: "REFLEXÃO" }
                        Value { text: root.data.reflexao ?? "nenhuma ainda" }
                    }
                    Column {
                        spacing: 8; width: parent.width
                        Label { text: "HOJE" }
                        Grid {
                            columns: 2; columnSpacing: 22; rowSpacing: 4
                            component Num: Text { color: "#e6e8e1"; font.family: root.mono; font.pixelSize: 28 }
                            component Cap: Text { color: root.dim; font.family: root.mono; font.pixelSize: 13 }
                            Num { text: root.data.hoje?.falas ?? "—" }
                            Num { text: root.data.hoje?.permissoes ?? "—" }
                            Cap { text: "falas suas" }
                            Cap { text: "permissões pedidas" }
                            Num { text: root.data.hoje?.permitidas ?? "—"; color: root.amber }
                            Num { text: root.data.hoje?.negadas ?? "—" }
                            Cap { text: "permitidas" }
                            Cap { text: "negadas ou barradas" }
                        }
                    }
                    Column {
                        spacing: 4; width: parent.width
                        Label { text: "REQUISIÇÕES AO MODELO HOJE" }
                        Text {
                            text: root.data.requisicoes?.total ?? "—"
                            color: "#e6e8e1"
                            font.family: root.mono
                            font.pixelSize: 28
                        }
                        Text {
                            width: parent.width
                            text: root.data.requisicoes === undefined ? "" :
                                  "conversa " + (root.data.requisicoes.conversa ?? 0)
                                  + " · memória " + (root.data.requisicoes["memória"] ?? 0)
                                  + " · reflexão " + (root.data.requisicoes["reflexão"] ?? 0)
                            color: root.dim
                            font.family: root.mono
                            font.pixelSize: 13
                            wrapMode: Text.WordWrap
                        }
                    }
                    Column {
                        spacing: 6; width: parent.width
                        Label { text: "ÚLTIMAS AÇÕES" }
                        Repeater {
                            model: root.data.acoes ?? []
                            delegate: Text {
                                required property var modelData
                                width: parent.width
                                text: modelData.hora + "  " + (modelData.ok ? "▲ " : "▽ ") + modelData.texto
                                color: modelData.ok ? "#e6e8e1" : root.dim
                                elide: Text.ElideRight
                                font.family: root.mono
                                font.pixelSize: 13
                            }
                        }
                        Text {
                            visible: (root.data.acoes ?? []).length === 0
                            text: "nenhuma"
                            color: root.dim
                            font.family: root.mono
                            font.pixelSize: 13
                        }
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------------- só para testes
    // Com ULTRON_MENTE_FILME=<pasta>, salva um quadro reduzido a cada 100 ms (janela, ou o canto do ícone),
    // marcado com o estado, para montar GIFs do ritmo (testes/interface-demo.py --filme).
    readonly property string film: Quickshell.env("ULTRON_MENTE_FILME") ?? ""
    property int frame: 0
    Timer {
        interval: 100
        repeat: true
        running: root.film !== ""
        onTriggered: {
            const n = String(root.frame++).padStart(5, "0");
            const name = root.asking ? "pedindo" : root.mode;
            const file = root.film + "/" + n + "-" + name + ".png";
            if (big.visible) bigFace.grabToImage(r => r.saveToFile(file), Qt.size(720, Math.round(720 * bigFace.height / Math.max(1, bigFace.width))));
            else icon.grabToImage(r => r.saveToFile(file), Qt.size(192, 192));
        }
    }

    // testes/interface-demo.py: com ULTRON_MENTE_RETRATO=<pasta>, salva o ícone e a janela a cada estado.
    readonly property string portraits: Quickshell.env("ULTRON_MENTE_RETRATO") ?? ""
    Timer {
        id: snap
        interval: 1400
        onTriggered: {
            if (root.portraits === "") return;
            const name = root.asking ? "pedindo" : root.mode;
            cornerFace.grabToImage(r => r.saveToFile(root.portraits + "/icone-" + name + ".png"));
            if (big.visible) bigFace.grabToImage(r => r.saveToFile(root.portraits + "/janela-" + name + ".png"));
        }
    }
}
