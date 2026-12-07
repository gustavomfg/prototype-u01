//@ pragma AppId ultron
// Ultron · o overlay
//
// Dois modos:
// - o ícone (um anel, 88×88, no canto, camada Top, sem teclado), com balão curto quando a janela está fechada;
// - a janela de conversa, o HUD (Hud.qml, hud.json): app-id "ultron", tamanho fixo, então o Hyprland a deixa
//   flutuante e centralizada sozinho.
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
    // voz: desligada por padrão; quem fala e lembra a escolha é o Java (TTS local na sandbox); aqui só o botão
    property bool voiceOn: false
    property string notice: ""           // aviso curto no balão (ex.: "voz ligada")
    readonly property bool testing: Quickshell.env("ULTRON_MENTE_TESTE") === "1" // só a demonstração liga

    ListModel { id: chat }
    property alias chatModel: chat       // para o HUD (lá dentro, "chat" é a propriedade dele)               // { mid, who: voce|ultron|sistema|evento, text, live }

    // a voz parou (ou nunca tocou): nada de onda sem áudio
    function quiet() { envelopePlay.stop(); root.voiceLevel = 0; root.envelope = []; }

    function setVoice(on) {
        root.voiceOn = on;
        if (!on) root.quiet();
        if (root.linked) {
            link.write(JSON.stringify({ t: "voz", ligada: on }) + "\n");
            link.flush();
        }
        root.notice = on ? "voz ligada" : "voz desligada";
        noticeHide.restart();
    }
    Timer { id: noticeHide; interval: 1800; onTriggered: root.notice = "" }

    // ---------------------------------------------------------------- reação e voz (o HUD usa)
    property string verdict: ""          // permitido | negado: a reação ao fim de um pedido
    // o ícone mostra a reação só por um instante (o HUD tem o próprio relógio para isso)
    readonly property string flashVerdict: verdictShow.running ? verdict : ""
    onVerdictChanged: if (verdict !== "") verdictShow.restart()
    Timer { id: verdictShow; interval: 1800 }
    property bool allowed: false         // passagem recebida (o fim_pedido do Java já traz "permitido")
    property real voiceLevel: 0          // nível da voz agora, tocado do envelope que o Java manda

    // A voz: o Java manda o envelope da fala inteira ({"t":"voz_envelope","passo_ms":40,"niveis":[...]}),
    // e ele é tocado aqui no relógio, para a onda do HUD acompanhar o áudio. São só números entre 0 e 1.
    property var envelope: []
    property real envelopeStep: 40
    property real envelopeStart: 0
    Timer {
        id: envelopePlay
        interval: 33
        repeat: true
        onTriggered: {
            const i = Math.floor((Date.now() - root.envelopeStart) / root.envelopeStep);
            // fora de "falando" o HUD ignora o nível; a fala interrompida para quando chegar outra
            if (i >= root.envelope.length) { root.voiceLevel = 0; stop(); return; }
            root.voiceLevel = root.envelope[i];
        }
    }

    readonly property color ink: "#06070a"
    readonly property color panel: "#0b0d11"
    readonly property color text1: "#e6e8e1"
    readonly property color bone: "#c7ccc2"
    readonly property color dim: "#7d837c"
    readonly property color amber: "#ffb020"
    readonly property string mono: monoFont.name
    FontLoader { id: monoFont; source: Qt.resolvedUrl("fonts/JetBrainsMono-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("fonts/JetBrainsMono-SemiBold.ttf") }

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
        root.request = null;
        root.armed = false;
    }

    // O campo de texto: sempre {"t":"mensagem"}, nunca uma resposta.
    readonly property int maxMessage: 8000
    readonly property int maxLine: 16384               // o teto do Java por linha (Mente.MAX_IN)
    function utf8Bytes(s) {
        let n = 0;
        for (let i = 0; i < s.length; i++) {
            const c = s.charCodeAt(i);
            if (c < 0x80) n += 1;
            else if (c < 0x800) n += 2;
            else if (c >= 0xd800 && c <= 0xdbff) { n += 4; i++; }
            else n += 3;
        }
        return n;
    }
    function send(text) {
        const t = String(text).replace(/\r/g, "").trim();
        if (t === "" || !root.linked) return false;
        const line = JSON.stringify({ t: "mensagem", texto: t });
        if (t.length > root.maxMessage || root.utf8Bytes(line) >= root.maxLine) {
            root.flash("mensagem longa demais (máximo " + root.maxMessage + " caracteres)");
            return false;
        }
        link.write(line + "\n");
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
            root.allowed = false;
            root.armed = false;
            root.request = { id: m.id, ferramenta: String(m.ferramenta ?? ""), motivo: String(m.motivo ?? ""),
                             exato: (m.exato ?? []).map(String) };
            arm.restart();
        } else if (m.t === "fim_pedido") {
            if (root.request && root.request.id === m.id) { root.request = null; root.armed = false; }
            root.verdict = "";                                   // a reação toca de novo a cada pedido
            // o Java diz no próprio fim_pedido como acabou; sem o campo, vale a passagem já recebida
            root.verdict = (typeof m.permitido === "boolean" ? m.permitido : root.allowed) ? "permitido" : "negado";
        } else if (m.t === "passagem") {
            root.allowed = true; // o Java confirma que o pedido foi permitido
        } else if (m.t === "voz") {
            root.voiceOn = m.ligada === true; // o estado lembrado; sem aviso no balão
            if (!root.voiceOn) root.quiet();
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
            // fora de "falando" não há áudio: a onda para na hora (fala interrompida ou terminada)
            if (m.modo !== "falando") root.quiet();
            root.mode = String(m.modo);
            root.line = String(m.fala ?? "");
            root.memories = Number(m.memorias) || 0;
        } else if (m.t === "voz_envelope") {
            root.envelope = (Array.isArray(m.niveis) ? m.niveis : []).slice(0, 20000)
                .map(x => Math.max(0, Math.min(1, Number(x) || 0)));
            root.envelopeStep = Math.max(10, Number(m.passo_ms) || 40);
            root.envelopeStart = Date.now();
            envelopePlay.restart();
        } else if (m.t === "teste" && root.testing) {
            root.test(m);
        }
    }

    // ---------------------------------------------------------------- peças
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
            font.family: root.mono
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
                font.family: root.mono
                font.pixelSize: 11
                font.weight: Font.Bold
                font.letterSpacing: 2
            }
            Text {
                width: parent.width
                text: root.asking && root.request.motivo !== "" ? root.request.motivo
                      : "Quero usar " + (root.request?.ferramenta ?? "") + "."
                textFormat: Text.PlainText
                color: root.text1
                wrapMode: Text.WordWrap
                font.family: root.mono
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
                    font.family: root.mono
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

            // o ícone: um anel (o buraco negro do HUD, em miniatura e parado); a cor diz o estado:
            // âmbar pedindo (com o cartão ao lado), verde/vermelho por um instante no fim de um pedido
            Item {
                id: icon
                width: 88; height: 88
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 8; bottomMargin: 8 }
                readonly property color tom: root.asking ? root.amber : root.flashVerdict === "permitido" ? "#6fcf7a"
                    : root.flashVerdict === "negado" ? "#ff2b3a" : "#e8353a"
                Rectangle {
                    anchors.centerIn: parent
                    width: 62; height: 62; radius: 31
                    color: "#0b0c0e"
                    border.width: 1
                    border.color: "#3a3e45"
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 40; height: 40; radius: 20
                    color: "#050506"
                    border.width: 3
                    border.color: icon.tom
                    opacity: root.mode === "repouso" && !root.asking && root.flashVerdict === "" ? 0.7 : 1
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
        implicitWidth: 1200
        implicitHeight: 760
        minimumSize: Qt.size(1200, 760)
        maximumSize: Qt.size(1200, 760)
        // fechar a janela só volta ao ícone: não encerra o Ultron nem responde pedido aberto
        onVisibleChanged: {
            if (!visible) root.windowOpen = false;
            // abre já recebendo o teclado, menos com pedido aberto: aí o foco fica no corpo da janela (que só
            // conhece o Esc) e vai ao campo só por clique, mesmo que o campo estivesse com ele antes de fechar
            else Qt.callLater(() => { const f = root.asking ? root.windowFace() : root.field(); if (f) f.forceActiveFocus(); });
        }

        // o HUD: só entradas e saídas; as mesmas funções da janela anterior (send, answer, setVoice)
        Loader {
            id: hudLoader
            anchors.fill: parent
            sourceComponent: Component {
                Hud {
                    estado: root.mode
                    pedido: root.request
                    armado: root.armed
                    veredito: root.verdict
                    voz: root.voiceOn
                    nivel: root.voiceLevel
                    dados: root.data
                    chat: root.chatModel
                    ligado: root.linked
                    aberto: big.visible
                    aviso: root.flashText !== "" ? root.flashText : root.notice
                    enviar: function (t) { return root.send(t); }
                    onResponder: allow => root.answer(allow)
                    onAlternarVoz: root.setVoice(!root.voiceOn)
                    onFechar: root.windowOpen = false
                }
            }
        }
    }

    // ---------------------------------------------------------------- só para testes
    // Ligado só com ULTRON_MENTE_TESTE=1 (o Java nunca define): a demonstração digita no campo pelo
    // mesmo caminho do Enter, abre o registro e salva retratos. Sem a variável, {"t":"teste"} é ignorado.
    readonly property string portraits: Quickshell.env("ULTRON_MENTE_RETRATO") ?? ""
    // o campo de texto do HUD e o que se fotografa
    function field() { return hudLoader.item ? hudLoader.item.campo : null; }
    function windowFace() { return hudLoader.item; }
    function test(m) {
        const input = root.field();
        if (!input) return;
        if (m.acao === "digitar") { input.text = String(m.texto ?? ""); input.cursorPosition = input.text.length; }
        else if (m.acao === "enter") hudLoader.item.enter(m.shift === true);
        else if (m.acao === "janela") root.windowOpen = m.aberta === true;
        else if (m.acao === "rolar") hudLoader.item.rolarInicio();
        else if (m.acao === "registro") hudLoader.item.registroAberto = m.aberto === true;
        else if (m.acao === "retrato" && root.portraits !== "") {
            const name = String(m.nome ?? "retrato").replace(/[^a-z0-9-]/g, "");
            if (big.visible) root.windowFace().grabToImage(r => r.saveToFile(root.portraits + "/janela-" + name + ".png"));
            cornerFace.grabToImage(r => r.saveToFile(root.portraits + "/icone-" + name + ".png"));
        } else if (m.acao === "campo") {
            // devolve o que está no campo e o foco, para o teste conferir
            link.write(JSON.stringify({ t: "teste", campo: input.text, foco: input.activeFocus, nivel: root.voiceLevel }) + "\n");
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
            if (big.visible) root.windowFace().grabToImage(r => r.saveToFile(file), Qt.size(720, Math.round(720 * big.height / Math.max(1, big.width))));
            else icon.grabToImage(r => r.saveToFile(file), Qt.size(144, 144));
        }
    }
}
