//@ pragma AppId ultron
// Ultron · A Contenção
//
// Um campo denso de fibras neurais em relevo, com sinais correndo e nós de decisão, preso dentro de
// um lacre. O fluxo pressiona a parede; pensando, a pressão e o brilho sobem. Ao pedir permissão,
// tudo converge para um ponto da parede, que abre em âmbar; só no "Permitir" um feixe atravessa.
//
// Dois modos:
// - o ícone (72×72, no canto, camada Top, sem teclado), com balão curto quando a janela está fechada;
// - a janela de conversa (app-id "ultron", tamanho fixo: o Hyprland a deixa flutuante e centralizada
//   sozinho): a conversa em primeiro plano, a Mente viva ao fundo, o campo de texto embaixo e o
//   registro numa gaveta lateral.
// O campo é um shader (shaders/campo.frag): a CPU só avança os relógios, 10 vezes por segundo em repouso.
// O ritmo (velocidades por estado, transições, picos, respiração da parede) mora em visual.json.
//
// Segurança:
// - token só pelo ambiente; nada que o Ultron executa alcança o socket;
// - Permitir e Negar só por clique do mouse no cartão, armados depois de 0,8 s; nenhuma tecla decide;
// - o campo de texto só manda {"t":"mensagem"}: Enter envia mensagem, nunca responde a pedido;
// - tudo o que vem do Java (modelo, arquivos, comandos) é mostrado como texto puro (PlainText):
//   nada vira HTML, link ou ação;
// - fechar a janela, não responder ou cair a conexão conta como negado do lado do Java.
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
    property var data: ({})              // dados reais: modelo, memórias, reflexões, ações do dia
    property bool linked: false
    property var request: null           // pedido aberto: { id, ferramenta, motivo, exato[] }
    property bool armed: false
    readonly property bool asking: request !== null
    property bool windowOpen: Quickshell.env("ULTRON_MENTE_JANELA") === "1"
    property bool drawerOpen: false
    // voz: desligada por padrão; quem fala e lembra a escolha é o Java (TTS local na sandbox); aqui só o botão
    property bool voiceOn: false
    property string notice: ""           // aviso curto no balão (ex.: "voz ligada")
    readonly property bool testing: Quickshell.env("ULTRON_MENTE_TESTE") === "1" // só a demonstração liga

    ListModel { id: chat }               // { mid, who: voce|ultron|sistema|evento, text, live }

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
    readonly property color panel: "#0b0d11"
    readonly property color line1: "#1f2328"
    readonly property color text1: "#e6e8e1"
    readonly property color bone: "#c7ccc2"
    readonly property color dim: "#7d837c"
    readonly property color amber: "#ffb020"
    readonly property string mono: "JetBrains Mono"
    readonly property color stateColor: root.asking ? root.amber
        : root.mode === "pensando" || root.mode === "falando" ? root.text1 : root.dim
    readonly property string stateText: root.asking ? "aguardando você"
        : ({ repouso: "em repouso", pensando: "pensando", falando: "falando", pedindo: "aguardando você" })[root.mode] ?? root.mode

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
        parede: { respiracao_s: 8.0, amplitude: 0.30 },
        conversa: { veu: 0.62, gaveta_s: 0.24 }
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
                    parede: Object.assign({}, root.defaults.parede, v.parede ?? {}),
                    conversa: Object.assign({}, root.defaults.conversa, v.conversa ?? {})
                };
            } catch (e) {
                console.warn("visual.json inválido, usando o padrão:", e);
                root.visual = root.defaults;
            }
        }
    }

    // um evento (pensar, falar, pedir) dispara um pico de energia lento
    function surge() { root.peakRising = true; }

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

    // A única saída de um pedido: o clique no cartão. Nada do campo de texto passa por aqui.
    function answer(allow) {
        if (!root.asking || !root.armed) return;
        link.write(JSON.stringify({ t: "resposta", id: root.request.id, permitir: allow }) + "\n");
        link.flush();
        if (allow) root.pass = 1; // o único momento em que ele atravessa
        root.request = null;
        root.armed = false;
    }

    // O campo de texto e os controles da gaveta: sempre {"t":"mensagem"}, nunca uma resposta.
    readonly property int maxMessage: 8000
    function send(text) {
        const t = String(text).replace(/\r/g, "").trim();
        if (t === "" || !root.linked) return false;
        if (t.length > root.maxMessage) {
            root.flash("mensagem longa demais (máximo " + root.maxMessage + " caracteres)");
            return false;
        }
        link.write(JSON.stringify({ t: "mensagem", texto: t }) + "\n");
        link.flush();
        return true;
    }
    property string flashText: ""
    function flash(t) { root.flashText = t; flashHide.restart(); }
    Timer { id: flashHide; interval: 3500; onTriggered: root.flashText = "" }

    // ---------------------------------------------------------------- a conversa
    readonly property var kinds: ["voce", "ultron", "sistema", "evento"]
    function find(id) {
        for (let i = chat.count - 1; i >= 0; i--) if (chat.get(i).mid === id) return i;
        return -1;
    }
    function put(m) {
        const who = root.kinds.indexOf(m.quem) >= 0 ? m.quem : "sistema";
        const item = { mid: Number(m.id) || 0, who: who, text: String(m.texto ?? ""), live: m.vivo === true };
        const i = root.find(item.mid);
        if (i >= 0) chat.set(i, item); else chat.append(item);
        while (chat.count > 400) chat.remove(0);
    }

    function receive(raw) {
        let m;
        try { m = JSON.parse(raw); } catch (e) { return; }
        if (m.t === "pedido") {
            root.surge();
            root.armed = false;
            root.request = { id: m.id, ferramenta: String(m.ferramenta ?? ""), motivo: String(m.motivo ?? ""),
                             exato: (m.exato ?? []).map(String) };
            arm.restart();
        } else if (m.t === "fim_pedido") {
            if (root.request && root.request.id === m.id) { root.request = null; root.armed = false; }
        } else if (m.t === "passagem") {
            root.pass = 1; // o Java confirma que um pedido foi permitido
        } else if (m.t === "voz") {
            root.voiceOn = m.ligada === true; // o estado lembrado; sem aviso no balão
        } else if (m.t === "dados") {
            root.data = m;
        } else if (m.t === "msg") {
            root.put(m);
        } else if (m.t === "trecho") {               // resposta chegando em streaming
            const i = root.find(Number(m.id));
            if (i >= 0) chat.setProperty(i, "text", chat.get(i).text + String(m.texto ?? ""));
        } else if (m.t === "fim_msg") {
            const i = root.find(Number(m.id));
            if (i >= 0) chat.setProperty(i, "live", false);
        } else if (m.t === "historico") {
            chat.clear();
            for (const it of (m.itens ?? [])) root.put(it);
        } else if (m.t === "limpar") {
            chat.clear();
        } else if (m.t === "estado") {
            if (m.modo === "falando" || (m.modo === "repouso" && m.fala !== "")) balloonHide.restart();
            if (m.modo !== root.mode && (m.modo === "pensando" || m.modo === "falando")) root.surge();
            root.mode = String(m.modo);
            root.line = String(m.fala ?? "");
            root.memories = Number(m.memorias) || 0;
        } else if (m.t === "teste" && root.testing) {
            root.test(m);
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

    // ---------------------------------------------------------------- peças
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

    // Um botão só de mouse. Com "confirmar", o primeiro clique pede confirmação e só o segundo age.
    component Botao: Rectangle {
        id: b
        property string label
        property string confirm: ""
        property bool danger: false
        property bool armedConfirm: false
        signal fired()
        implicitWidth: lbl.implicitWidth + 22
        implicitHeight: 30
        radius: 7
        color: b.armedConfirm ? Qt.rgba(1, 0.69, 0.13, 0.14) : (ma.containsMouse ? "#171a1f" : "transparent")
        border.width: 1
        border.color: b.armedConfirm ? root.amber : (ma.containsMouse ? "#3c413c" : root.line1)
        Text {
            id: lbl
            anchors.centerIn: parent
            text: b.armedConfirm ? b.confirm : b.label
            textFormat: Text.PlainText
            color: b.armedConfirm ? root.amber : (b.danger ? "#d9a79a" : root.bone)
            font.family: root.mono
            font.pixelSize: 12
        }
        Timer { id: disarm; interval: 3000; onTriggered: b.armedConfirm = false }
        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (b.confirm !== "" && !b.armedConfirm) { b.armedConfirm = true; disarm.restart(); return; }
                b.armedConfirm = false;
                b.fired();
            }
        }
    }

    // Ícones finos desenhados uma vez (Canvas só repinta quando muda).
    component Glifo: Rectangle {
        id: g
        property string kind            // fechar | voz | gaveta | enviar
        property bool on: false
        property string tip: ""
        signal clicked()
        width: 34; height: 34; radius: 8
        color: gma.containsMouse ? "#171a1f" : "transparent"
        border.width: 1
        border.color: gma.containsMouse ? "#3c413c" : (g.on && g.kind === "gaveta" ? root.line1 : "transparent")
        onOnChanged: cv.requestPaint()
        Canvas {
            id: cv
            anchors.centerIn: parent
            width: 18; height: 18
            onPaint: {
                const c = getContext("2d");
                c.reset();
                c.strokeStyle = c.fillStyle = (g.on || g.kind !== "voz") ? "#d7dbd2" : "#7d837c";
                c.lineWidth = 1.5; c.lineCap = "round"; c.lineJoin = "round";
                if (g.kind === "fechar") {
                    c.beginPath(); c.moveTo(3, 3); c.lineTo(15, 15); c.moveTo(15, 3); c.lineTo(3, 15); c.stroke();
                } else if (g.kind === "voz") {
                    c.beginPath(); c.moveTo(1, 7); c.lineTo(4, 7); c.lineTo(8, 3); c.lineTo(8, 15); c.lineTo(4, 11); c.lineTo(1, 11); c.closePath(); c.fill();
                    if (g.on) {
                        c.beginPath(); c.arc(9, 9, 4, -0.9, 0.9); c.stroke();
                        c.beginPath(); c.arc(9, 9, 7.5, -0.9, 0.9); c.stroke();
                    } else {
                        c.beginPath(); c.moveTo(11, 6); c.lineTo(17, 12); c.moveTo(17, 6); c.lineTo(11, 12); c.stroke();
                    }
                } else if (g.kind === "gaveta") {
                    c.strokeRect(1.5, 2.5, 15, 13);
                    c.beginPath(); c.moveTo(11, 3); c.lineTo(11, 15); c.stroke();
                    if (g.on) c.fillRect(11, 3, 5, 12);
                } else if (g.kind === "enviar") {
                    c.beginPath(); c.moveTo(9, 15); c.lineTo(9, 3); c.moveTo(4, 8); c.lineTo(9, 3); c.lineTo(14, 8); c.stroke();
                }
            }
        }
        Text {
            visible: gma.containsMouse && g.tip !== ""
            anchors { top: parent.bottom; topMargin: 6; horizontalCenter: parent.horizontalCenter }
            text: g.tip
            color: root.dim
            font.family: root.mono
            font.pixelSize: 11
        }
        MouseArea {
            id: gma
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.PointingHandCursor
            onClicked: g.clicked()
        }
    }

    // Um botão do cartão: só clique esquerdo, só depois de armado.
    component Choice: Rectangle {
        id: choice
        property string label
        property bool primary
        signal chosen()
        width: 150; height: 42; radius: 8
        color: primary ? (hover.containsMouse ? "#ffc04d" : root.amber) : (hover.containsMouse ? "#1a1d22" : "#0b0c10")
        border.width: primary ? 0 : 1
        border.color: "#4a4f49"
        Text {
            anchors.centerIn: parent
            text: choice.label
            color: choice.primary ? root.ink : root.text1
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

    // O cartão do pedido: motivo, o comando ou caminho completo, Permitir e Negar (só mouse, armados em 0,8 s).
    component Pedido: Rectangle {
        id: card
        visible: root.asking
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
                textFormat: Text.PlainText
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
                textFormat: Text.PlainText
                color: root.text1
                wrapMode: Text.WordWrap
                font.family: archivo.name
                font.pixelSize: 15
                lineHeight: 1.2
            }
            // tudo o que vai ser feito, sem cortar: rola se for longo
            Rectangle {
                width: parent.width
                height: Math.min(exact.implicitHeight + 20, 170)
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
                        color: root.text1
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

                Choice { label: "Permitir"; primary: true; onChosen: root.answer(true) }
                Choice { label: "Negar"; primary: false; onChosen: root.answer(false) }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "só com o mouse"
                    color: root.dim
                    font.family: root.mono
                    font.pixelSize: 11
                }
            }
        }
    }

    // ================================================================= o ícone
    PanelWindow {
        id: corner
        anchors { right: true; bottom: true }
        margins { right: 18; bottom: 18 }
        implicitWidth: 460
        implicitHeight: 480
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        // Top fica abaixo de janelas em tela cheia; só com pedido aberto (e a janela fechada) sobe acima delas
        WlrLayershell.layer: root.asking && !big.visible ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.namespace: "ultron-mente"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None   // nunca rouba o teclado
        // só o ícone (e, no pedido, o cartão) recebe cliques; o resto é transparente ao mouse
        mask: root.asking && !big.visible ? askMask : iconMask
        Region { id: iconMask; item: icon }
        Region { id: askMask; item: cornerCard; Region { item: icon } }

        Item {
            id: cornerFace
            anchors.fill: parent

            // o balão: curto, some sozinho; só com a janela fechada
            Timer { id: balloonHide; interval: 7000 }
            Rectangle {
                id: balloon
                readonly property string text: {
                    if (root.notice !== "") return root.notice;
                    const t = root.line.replace(/\s+/g, " ").trim();
                    return t.length > 110 ? "…" + t.slice(t.length - 108).replace(/^\S*\s/, "") : t;
                }
                visible: !root.asking && !big.visible && text !== ""
                         && (root.notice !== "" || root.mode === "falando" || balloonHide.running)
                anchors { right: icon.left; bottom: icon.bottom; rightMargin: 10 }
                width: Math.min(340, balloonText.implicitWidth + 28)
                height: balloonText.implicitHeight + 20
                radius: 10
                color: root.panel
                border.width: 1
                border.color: "#2a2f2b"
                Text {
                    id: balloonText
                    anchors.centerIn: parent
                    width: Math.min(312, implicitWidth)
                    text: balloon.text
                    textFormat: Text.PlainText
                    color: root.bone
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    font.family: archivo.name
                    font.pixelSize: 15
                    lineHeight: 1.2
                }
            }

            Pedido {
                id: cornerCard
                visible: root.asking && !big.visible
                anchors { right: parent.right; bottom: icon.top; bottomMargin: 10 }
                width: 440
            }

            // o ícone: o campo em miniatura num lacre, com um anel que diz o estado
            Item {
                id: icon
                width: 72; height: 72
                anchors { right: parent.right; bottom: parent.bottom }
                Rectangle { anchors.fill: parent; radius: 20; color: root.ink; opacity: 0.94 }
                Campo { anchors.fill: parent; anchors.margins: 3; compact: 1; gateX: -0.45; gateY: 0.89 }
                Rectangle {
                    anchors.fill: parent
                    radius: 20
                    color: "transparent"
                    border.width: root.asking ? 2 : 1
                    border.color: root.stateColor
                    opacity: root.asking ? 0.9 : 0.45
                }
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
                Rectangle {
                    visible: root.voiceOn
                    width: 5; height: 5; radius: 2.5
                    anchors { right: parent.right; top: parent.top; margins: 8 }
                    color: root.bone
                    opacity: 0.85
                }
            }
        }
    }

    // ================================================================= a janela de conversa
    FloatingWindow {
        id: big
        visible: root.windowOpen
        title: "Ultron"
        color: root.ink
        // tamanho fixo: o Hyprland trata como janela de tamanho fixo e a abre flutuante e centralizada
        implicitWidth: 980
        implicitHeight: 720
        minimumSize: Qt.size(980, 720)
        maximumSize: Qt.size(980, 720)
        // fechar a janela só volta ao ícone: não encerra o Ultron nem responde pedido aberto
        onVisibleChanged: {
            if (!visible) root.windowOpen = false;
            else Qt.callLater(() => input.forceActiveFocus()); // abre já recebendo o teclado
        }

        Item {
            id: bigFace
            anchors.fill: parent
            focus: true
            // Esc fecha a janela. Só isso: nenhuma tecla decide pedido.
            Keys.onEscapePressed: event => { root.windowOpen = false; event.accepted = true; }

            readonly property real drawerW: 360
            readonly property real colW: Math.min(640, width - (root.drawerOpen ? drawerW : 0) - 72)
            readonly property real colX: Math.round((width - (root.drawerOpen ? drawerW : 0) - colW) / 2)

            // a Mente ao fundo, a janela inteira
            // (recortado onde a gaveta cobre: o shader não gasta desenhando atrás dela)
            Item {
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                width: drawer.visible ? drawer.x : parent.width
                clip: true
                Campo { id: field; width: bigFace.width; height: bigFace.height; gateX: 0.82; gateY: -0.57 }
            }

            // um véu atrás da conversa, para ler por cima das fibras
            Rectangle {
                x: bigFace.colX - 90
                width: bigFace.colW + 180
                anchors { top: parent.top; bottom: parent.bottom }
                Behavior on x { NumberAnimation { duration: root.visual.conversa.gaveta_s * 1000; easing.type: Easing.OutCubic } }
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.16; color: Qt.rgba(0.024, 0.027, 0.04, root.visual.conversa.veu) }
                    GradientStop { position: 0.84; color: Qt.rgba(0.024, 0.027, 0.04, root.visual.conversa.veu) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }

            // ---------------------------------------------------------- topo: nome, estado e controles
            Item {
                id: top
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 60
                Row {
                    anchors { left: parent.left; leftMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 16
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "ULTRON"
                        color: root.text1
                        font.family: archivo.name
                        font.pixelSize: 13
                        font.weight: Font.Black
                        font.letterSpacing: 6
                        font.variableAxes: { "wdth": 125 }
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: chipRow.implicitWidth + 22; height: 26; radius: 13
                        color: root.asking ? Qt.rgba(1, 0.69, 0.13, 0.12) : "#0e1014"
                        border.width: 1
                        border.color: root.asking ? Qt.rgba(1, 0.69, 0.13, 0.5) : root.line1
                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 8
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6; height: 6; radius: 3
                                color: root.stateColor
                                // respira devagar quando há atividade (usa o relógio da batida)
                                opacity: root.mode === "repouso" && !root.asking ? 0.6 : 0.55 + 0.45 * Math.abs(Math.sin(root.real * 1.6))
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.stateText
                                textFormat: Text.PlainText
                                color: root.stateColor
                                font.family: root.mono
                                font.pixelSize: 12
                            }
                        }
                    }
                }
                Row {
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 4
                    Glifo { kind: "voz"; on: root.voiceOn; tip: root.voiceOn ? "voz ligada" : "voz desligada"; onClicked: root.setVoice(!root.voiceOn) }
                    Glifo { kind: "gaveta"; on: root.drawerOpen; tip: "registro"; onClicked: root.drawerOpen = !root.drawerOpen }
                    Glifo { kind: "fechar"; tip: "fechar (Esc)"; onClicked: root.windowOpen = false }
                }
            }

            // ---------------------------------------------------------- a conversa
            ListView {
                id: list
                x: bigFace.colX
                width: bigFace.colW
                Behavior on x { NumberAnimation { duration: root.visual.conversa.gaveta_s * 1000; easing.type: Easing.OutCubic } }
                anchors { top: top.bottom; bottom: inlineCard.visible ? inlineCard.top : composerBox.top; bottomMargin: 14 }
                clip: true
                model: chat
                spacing: 16
                boundsBehavior: Flickable.StopAtBounds
                property bool stick: true      // grudado no fim enquanto não rolar para cima
                onMovementEnded: stick = atYEnd
                onContentHeightChanged: if (stick) Qt.callLater(positionViewAtEnd)
                onHeightChanged: if (stick) Qt.callLater(positionViewAtEnd)
                header: Item { width: 1; height: 8 }

                delegate: Item {
                    id: row
                    required property string who
                    required property string text
                    required property bool live
                    readonly property bool mine: who === "voce"
                    readonly property bool sys: who === "sistema"
                    readonly property bool ev: who === "evento"
                    width: ListView.view.width
                    height: bubble.height

                    // a medida natural (linha mais longa) para a bolha das suas falas
                    Text { id: probe; visible: false; text: row.text; textFormat: Text.PlainText; font: body.font }

                    Rectangle {
                        id: bubble
                        x: row.mine ? row.width - width : 0
                        width: row.mine ? Math.min(row.width * 0.8, probe.implicitWidth + 30) : row.width
                        height: body.height + (row.mine || row.sys ? 22 : 0)
                        radius: 12
                        color: row.mine ? "#13161b" : (row.sys ? Qt.rgba(0.043, 0.051, 0.067, 0.92) : "transparent")
                        border.width: row.sys ? 1 : 0
                        border.color: root.line1
                        // a fala dele: um fio à esquerda, mais vivo enquanto chega
                        Rectangle {
                            visible: row.who === "ultron"
                            width: 2; radius: 1
                            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: 4; bottomMargin: 4 }
                            color: row.live ? root.text1 : "#3a3f3a"
                        }
                        // texto puro: selecionável para copiar, nunca interpretado (sem HTML, sem links)
                        TextEdit {
                            id: body
                            x: row.who === "ultron" ? 18 : (row.mine || row.sys ? 15 : 0)
                            y: row.mine || row.sys ? 11 : 0
                            width: bubble.width - x - (row.mine || row.sys ? 15 : 0)
                            text: row.text + (row.live ? " ▍" : "")
                            textFormat: TextEdit.PlainText
                            readOnly: true
                            selectByMouse: true
                            activeFocusOnPress: false
                            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                            color: row.ev ? root.dim : (row.mine ? root.bone : root.text1)
                            selectionColor: "#3a3f46"
                            font.family: row.sys || row.ev ? root.mono : archivo.name
                            font.pixelSize: row.who === "ultron" ? 17 : (row.mine ? 15 : (row.ev ? 12 : 13))
                            font.variableAxes: { "wght": row.who === "ultron" ? 340 : 400 }
                        }
                    }
                }

                footer: Item {
                    width: list.width
                    height: root.mode === "pensando" && !root.asking ? 34 : 0
                    visible: height > 0
                    Text {
                        anchors { left: parent.left; leftMargin: 18; bottom: parent.bottom }
                        text: "pensando " + "·".repeat(1 + Math.floor(root.real * 1.5) % 3)
                        color: root.dim
                        font.family: root.mono
                        font.pixelSize: 13
                    }
                }
            }

            // vazio: um convite discreto
            Column {
                visible: chat.count === 0
                anchors.centerIn: list
                spacing: 10
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Fale com o Ultron."
                    color: root.bone
                    font.family: archivo.name
                    font.pixelSize: 24
                    font.weight: Font.Light
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Digite / para ver os comandos."
                    color: root.dim
                    font.family: root.mono
                    font.pixelSize: 12
                }
            }

            // o pedido dentro da janela (com ela aberta, o cartão do canto some)
            Pedido {
                id: inlineCard
                visible: root.asking
                x: bigFace.colX
                width: bigFace.colW
                anchors { bottom: composerBox.top; bottomMargin: 14 }
            }

            // ---------------------------------------------------------- comandos sugeridos
            readonly property var commands: [
                { c: "/memoria", a: false, d: "lista as memórias" },
                { c: "/lembrar", a: false, d: "guarda agora o que importa da conversa" },
                { c: "/esquecer", a: true, d: "<n> apaga a memória n" },
                { c: "/limpar", a: false, d: "esquece a conversa atual (memórias ficam)" },
                { c: "/modelo", a: true, d: "<id> troca o modelo" },
                { c: "/refletir", a: false, d: "relê as memórias e reflete agora" },
                { c: "/reflexoes", a: false, d: "[n] lista as reflexões ou mostra uma" },
                { c: "/reverter", a: true, d: "<n> volta ao que pensava na reflexão n" },
                { c: "/sair", a: false, d: "guarda a memória e encerra o Ultron" }
            ]
            readonly property var matches: {
                const t = input.text;
                if (!t.startsWith("/") || /\s/.test(t)) return [];
                return commands.filter(x => x.c.startsWith(t));
            }
            function complete(cmd) {
                input.text = cmd.c + (cmd.a ? " " : "");
                input.cursorPosition = input.text.length;
                input.forceActiveFocus();
            }
            Rectangle {
                id: suggest
                visible: bigFace.matches.length > 0
                x: bigFace.colX
                width: bigFace.colW
                anchors { bottom: composerBox.top; bottomMargin: 8 }
                z: 5
                height: sugCol.implicitHeight + 12
                radius: 10
                color: root.panel
                border.width: 1
                border.color: root.line1
                Column {
                    id: sugCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
                    Repeater {
                        model: bigFace.matches
                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            width: sugCol.width
                            height: 30
                            radius: 6
                            color: sma.containsMouse || (index === 0 && bigFace.matches.length === 1) ? "#171a1f" : "transparent"
                            Row {
                                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                                spacing: 14
                                Text { text: modelData.c; textFormat: Text.PlainText; color: root.text1; font.family: root.mono; font.pixelSize: 13; width: 104 }
                                Text { text: modelData.d; textFormat: Text.PlainText; color: root.dim; font.family: root.mono; font.pixelSize: 12 }
                            }
                            MouseArea {
                                id: sma
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bigFace.complete(modelData)
                            }
                        }
                    }
                }
            }

            // ---------------------------------------------------------- o campo de texto
            // Enter envia a mensagem (nunca responde pedido); Shift+Enter quebra a linha; Tab completa
            // o comando; Esc fecha a janela. Colar entra como texto puro.
            function enter(shift) {
                if (shift) { input.insert(input.cursorPosition, "\n"); return; }
                if (root.send(input.text)) input.text = "";
            }
            Rectangle {
                id: composerBox
                x: bigFace.colX
                width: bigFace.colW
                anchors { bottom: hint.top; bottomMargin: 8 }
                height: Math.min(150, Math.max(input.contentHeight, 22)) + 26
                radius: 14
                color: "#0d0f13"
                border.width: 1
                border.color: input.activeFocus ? "#3c413c" : root.line1
                Flickable {
                    id: inputScroll
                    anchors { left: parent.left; right: sendBtn.left; top: parent.top; bottom: parent.bottom
                              leftMargin: 16; rightMargin: 8; topMargin: 13; bottomMargin: 13 }
                    contentHeight: input.contentHeight
                    clip: true
                    interactive: contentHeight > height
                    function follow(r) {
                        if (r.y < contentY) contentY = r.y;
                        else if (r.y + r.height > contentY + height) contentY = r.y + r.height - height;
                    }
                    TextEdit {
                        id: input
                        width: inputScroll.width
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                        selectByMouse: true
                        persistentSelection: true
                        color: root.text1
                        selectionColor: "#3a3f46"
                        font.family: archivo.name
                        font.pixelSize: 16
                        font.variableAxes: { "wght": 380 }
                        enabled: root.linked
                        onCursorRectangleChanged: inputScroll.follow(cursorRectangle)
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Escape) {
                                root.windowOpen = false;
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                bigFace.enter((event.modifiers & Qt.ShiftModifier) !== 0);
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Tab) {
                                if (bigFace.matches.length > 0) bigFace.complete(bigFace.matches[0]);
                                event.accepted = true;
                            }
                        }
                        Text {
                            visible: input.text === "" && !input.preeditText
                            text: root.linked ? "Fale com o Ultron…" : "sem ligação com o Ultron"
                            color: "#5d625c"
                            font: input.font
                        }
                    }
                }
                Glifo {
                    id: sendBtn
                    kind: "enviar"
                    anchors { right: parent.right; rightMargin: 8; bottom: parent.bottom; bottomMargin: 7 }
                    opacity: input.text.trim() === "" ? 0.35 : 1
                    onClicked: bigFace.enter(false)
                }
            }
            Text {
                id: hint
                x: bigFace.colX + 4
                width: bigFace.colW
                anchors { bottom: parent.bottom; bottomMargin: 14 }
                text: root.flashText !== "" ? root.flashText
                      : "Enter envia · Shift+Enter quebra a linha · / comandos · Esc fecha"
                color: root.flashText !== "" ? root.amber : "#565b55"
                font.family: root.mono
                font.pixelSize: 11
            }

            // ---------------------------------------------------------- a gaveta do registro
            Rectangle {
                id: drawer
                z: 8
                width: bigFace.drawerW
                anchors { top: top.bottom; bottom: parent.bottom }
                x: root.drawerOpen ? parent.width - width : parent.width
                Behavior on x { NumberAnimation { duration: root.visual.conversa.gaveta_s * 1000; easing.type: Easing.OutCubic } }
                visible: x < parent.width
                color: "#090a0e"
                Rectangle { width: 1; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } color: root.line1 }

                Flickable {
                    anchors { fill: parent; leftMargin: 24; rightMargin: 20; topMargin: 6 }
                    contentHeight: led.implicitHeight + 30
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: led
                        width: parent.width
                        spacing: 24

                        component Label: Text {
                            textFormat: Text.PlainText
                            color: root.dim
                            font.family: archivo.name
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            font.letterSpacing: 2
                            font.variableAxes: { "wdth": 112 }
                        }
                        component Small: Text {
                            color: root.dim
                            font.family: root.mono
                            font.pixelSize: 12
                            textFormat: Text.PlainText
                        }

                        Text {
                            visible: root.data.demo === true
                            width: parent.width
                            text: "DEMONSTRAÇÃO · sem modelo · dados lidos do banco real"
                            color: root.amber
                            font.family: root.mono
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        // hoje
                        Column {
                            width: parent.width; spacing: 10
                            Label { text: "HOJE" }
                            Grid {
                                columns: 3; columnSpacing: 26; rowSpacing: 2
                                component Num: Text { textFormat: Text.PlainText; color: root.text1; font.family: root.mono; font.pixelSize: 26 }
                                component Cap: Text { textFormat: Text.PlainText; color: root.dim; font.family: root.mono; font.pixelSize: 11 }
                                Num { text: root.data.hoje?.falas ?? "—" }
                                Num { text: root.data.hoje?.permitidas ?? "—"; color: root.amber }
                                Num { text: root.data.hoje?.negadas ?? "—" }
                                Cap { text: "falas suas" }
                                Cap { text: "permitidas" }
                                Cap { text: "negadas/barradas" }
                            }
                        }

                        // requisições e modelo
                        Column {
                            width: parent.width; spacing: 6
                            Label { text: "REQUISIÇÕES AO MODELO HOJE" }
                            Row {
                                spacing: 12
                                Text { text: root.data.requisicoes?.total ?? "—"; textFormat: Text.PlainText; color: root.text1; font.family: root.mono; font.pixelSize: 26 }
                                Small {
                                    anchors.bottom: parent.bottom; anchors.bottomMargin: 5
                                    text: root.data.requisicoes === undefined ? "" :
                                          "conversa " + (root.data.requisicoes.conversa ?? 0)
                                          + " · memória " + (root.data.requisicoes["memória"] ?? 0)
                                          + " · reflexão " + (root.data.requisicoes["reflexão"] ?? 0)
                                }
                            }
                            Item { width: 1; height: 4 }
                            Row {
                                width: parent.width; spacing: 10
                                Text {
                                    width: parent.width - trocar.width - 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.data.modelo ?? "—"
                                    textFormat: Text.PlainText
                                    color: root.bone
                                    elide: Text.ElideMiddle
                                    font.family: root.mono
                                    font.pixelSize: 13
                                }
                                Botao {
                                    id: trocar
                                    label: "trocar"
                                    onFired: { input.text = "/modelo "; input.cursorPosition = input.text.length; input.forceActiveFocus(); }
                                }
                            }
                        }

                        // memórias
                        Column {
                            width: parent.width; spacing: 8
                            Row {
                                width: parent.width
                                Label {
                                    width: parent.width - lembrar.width
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "MEMÓRIAS · " + (root.data.memorias?.total ?? "—")
                                }
                                Botao { id: lembrar; label: "lembrar agora"; onFired: root.send("/lembrar") }
                            }
                            Small {
                                text: root.data.memorias === undefined ? "" :
                                      "gustavo " + root.data.memorias.gustavo + " · mundo " + root.data.memorias.mundo
                                      + " · si " + root.data.memorias.si
                            }
                            Repeater {
                                model: root.data.lista_memorias ?? []
                                delegate: Item {
                                    required property var modelData
                                    width: led.width
                                    height: Math.max(memText.implicitHeight, 30) + 6
                                    Text {
                                        id: memText
                                        width: parent.width - forget.width - 10
                                        text: "#" + modelData.id + " " + modelData.tipo + " · " + modelData.texto
                                        textFormat: Text.PlainText
                                        color: root.bone
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 3
                                        elide: Text.ElideRight
                                        font.family: archivo.name
                                        font.pixelSize: 13
                                        lineHeight: 1.15
                                    }
                                    Botao {
                                        id: forget
                                        anchors.right: parent.right
                                        label: "esquecer"
                                        confirm: "apagar?"
                                        danger: true
                                        onFired: root.send("/esquecer " + modelData.id)
                                    }
                                }
                            }
                        }

                        // reflexão
                        Column {
                            width: parent.width; spacing: 8
                            Row {
                                width: parent.width
                                Label {
                                    width: parent.width - refletir.width
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "REFLEXÃO · " + (root.data.reflexao ?? "nenhuma ainda")
                                }
                                Botao { id: refletir; label: "refletir"; onFired: root.send("/refletir") }
                            }
                            Repeater {
                                model: root.data.reflexoes ?? []
                                delegate: Row {
                                    required property var modelData
                                    width: led.width
                                    spacing: 6
                                    Small {
                                        width: parent.width - see.width - back.width - 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "#" + modelData.id + " " + modelData.quando + " " + modelData.origem + (modelData.atual ? " ← atual" : "")
                                        color: modelData.atual ? root.text1 : root.dim
                                        elide: Text.ElideRight
                                    }
                                    Botao { id: see; label: "ver"; onFired: root.send("/reflexoes " + modelData.id) }
                                    Botao {
                                        id: back
                                        label: "reverter"
                                        confirm: "voltar?"
                                        opacity: modelData.atual ? 0.3 : 1
                                        enabled: !modelData.atual
                                        onFired: root.send("/reverter " + modelData.id)
                                    }
                                }
                            }
                        }

                        // últimas ações
                        Column {
                            width: parent.width; spacing: 6
                            Label { text: "ÚLTIMAS AÇÕES" }
                            Repeater {
                                model: root.data.acoes ?? []
                                delegate: Text {
                                    required property var modelData
                                    width: led.width
                                    text: modelData.hora + "  " + (modelData.ok ? "▲ " : "▽ ") + modelData.texto
                                    textFormat: Text.PlainText
                                    color: modelData.ok ? root.text1 : root.dim
                                    elide: Text.ElideRight
                                    font.family: root.mono
                                    font.pixelSize: 12
                                }
                            }
                            Small { visible: (root.data.acoes ?? []).length === 0; text: "nenhuma" }
                        }

                        // a conversa e o Ultron
                        Column {
                            width: parent.width; spacing: 8
                            Label { text: "CONVERSA" }
                            Flow {
                                width: parent.width; spacing: 8
                                Botao { label: "limpar conversa"; confirm: "limpar mesmo?"; onFired: root.send("/limpar") }
                                Botao { label: "encerrar o Ultron"; confirm: "encerrar?"; danger: true; onFired: root.send("/sair") }
                            }
                        }
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------------- só para testes
    // Ligado só com ULTRON_MENTE_TESTE=1 (o Java nunca define): a demonstração digita no campo pelo
    // mesmo caminho do Enter, abre a gaveta e salva retratos. Sem a variável, {"t":"teste"} é ignorado.
    readonly property string portraits: Quickshell.env("ULTRON_MENTE_RETRATO") ?? ""
    function test(m) {
        if (m.acao === "digitar") { input.text = String(m.texto ?? ""); input.cursorPosition = input.text.length; }
        else if (m.acao === "enter") bigFace.enter(m.shift === true);
        else if (m.acao === "gaveta") root.drawerOpen = m.aberta === true;
        else if (m.acao === "janela") root.windowOpen = m.aberta === true;
        else if (m.acao === "rolar") list.positionViewAtBeginning();
        else if (m.acao === "retrato" && root.portraits !== "") {
            const name = String(m.nome ?? "retrato").replace(/[^a-z0-9-]/g, "");
            if (big.visible) bigFace.grabToImage(r => r.saveToFile(root.portraits + "/janela-" + name + ".png"));
            cornerFace.grabToImage(r => r.saveToFile(root.portraits + "/icone-" + name + ".png"));
        } else if (m.acao === "campo") {
            // devolve o que está no campo e o foco, para o teste conferir
            link.write(JSON.stringify({ t: "teste", campo: input.text, foco: input.activeFocus }) + "\n");
            link.flush();
        }
    }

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
            else icon.grabToImage(r => r.saveToFile(file), Qt.size(144, 144));
        }
    }
}
