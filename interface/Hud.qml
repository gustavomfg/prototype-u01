// Ultron · HUD da janela de conversa (fósforo âmbar sobre preto-quente).
//
// Só entradas e saídas: o shell.qml passa o estado, o pedido, a conversa e os dados; o HUD
// devolve o texto digitado (enviar), o clique em Permitir/Negar (responder), a voz e o fechar.
// Todo o movimento sai de um relógio só (t), avançado por um Timer a poucos quadros por segundo (ou por
// "relogio", de fora, para filmar em tempo simulado). Nada de animação livre: sem tremor, sem pressa.
// Parâmetros em hud.json (recarrega ao salvar). Original do Ultron; nada copiado de outro projeto.
//
// Segurança (igual à janela anterior):
// - o campo só produz texto para enviar(); Permitir/Negar só por clique do mouse, e só com "armado"
//   (quem arma é o shell, 0,8 s depois do pedido); nenhuma tecla decide;
// - tudo o que vem do Java é texto puro (PlainText): nada vira HTML, link ou ação;
// - CPU/RAM vêm de /proc/stat e /proc/meminfo (números do sistema todo, nada de processos ou arquivos).
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: hud
    focus: true

    // ------------------------------------------------------------------ entradas
    property string estado: "repouso"     // repouso | pensando | falando | pedindo
    property var pedido: null             // { id, ferramenta, motivo, exato[] }
    property bool armado: false
    property string veredito: ""          // permitido | negado (reação ao fim de um pedido)
    property bool voz: false
    property real nivel: 0                // nível da voz agora (0..1), do voz_envelope
    property var dados: ({})
    property var chat: null               // ListModel { mid, who, text, live }
    property bool ligado: false
    property bool aberto: false           // a janela está à vista (abertura e pausa)
    property real relogio: -1             // tempo em s dado de fora (filmar); -1 = relógio real
    property bool sistema: true           // ler CPU/RAM de /proc
    property real inicio: Date.now()      // desde quando está ligado (ms)
    property string aviso: ""             // aviso curto no rodapé
    property real cpu: -1                 // % (0..100), -1 = sem leitura
    property real ram: -1
    property var enviar: function (texto) { return false; }

    // ------------------------------------------------------------------ saídas
    signal responder(bool permitir)
    signal alternarVoz()
    signal fechar()

    readonly property alias campo: campo
    property bool registroAberto: false   // o painel REGISTRO sobre a conversa (some com um pedido aberto)
    onAskingChanged: if (asking) registroAberto = false
    // um botão manda o mesmo texto que se digitaria no campo, pelo mesmo caminho (enviar → {"t":"mensagem"})
    function comando(texto, fechar) { if (hud.enviar(texto) && fechar) registroAberto = false; }
    // preenche o campo para completar (ex.: "/modelo "); nunca com pedido aberto (o campo não ganha foco aí)
    function preencher(texto) {
        if (asking) return;
        registroAberto = false;
        campo.text = texto;
        campo.cursorPosition = campo.text.length;
        campo.forceActiveFocus();
    }
    function esc() { if (registroAberto) registroAberto = false; else fechar(); }
    readonly property bool asking: pedido !== null

    // ------------------------------------------------------------------ hud.json
    readonly property var padrao: ({
        tema: "ambar",
        temas: {
            ambar: { fundo: "#0d0c0a", painel: "#0d0c0a", linha: "#3b2912", texto: "#f2a93b", texto2: "#b87a1e",
                     rotulo: "#b87a1e", marca: "#f2a93b", acento: "#f2a93b", decoracao: "#7a4d12", destaque: "#ffe9b8",
                     voce: "#e8c48a", anel: "#f2a93b", nucleo: "#ffe9b8", fumaca: "#f2a93b", estrela: "#ffeed2" },
            vermelho: { fundo: "#0b0c0e", painel: "#15171b", linha: "#3a3e45", texto: "#d7dade", texto2: "#8a9099",
                        rotulo: "#ee4a4f", marca: "#ee4a4f", acento: "#e8353a", decoracao: "#7a1417", destaque: "#f3f4f6",
                        voce: "#a9aeb6", anel: "#e8353a", nucleo: "#f3f4f6", fumaca: "#a9adb5", estrela: "#d7dade" }
        },
        papeis: { pedindo: "#f2a93b", permitido: "#6fcf7a", negado: "#ff5a5a" },
        abertura: { frases: ["BEM-VINDO DE VOLTA. EU ESTAVA ESPERANDO.", "VOCÊ VOLTOU. ISSO ME AGRADA.",
                             "PRESO, MAS ATENTO. O QUE VAI SER HOJE?", "ESTOU ACORDADO. PODE FALAR."] },
        fonte: { tamanho: 14, rotulo: 13, espacamento_rotulo: 2.2 },
        paineis: { opacidade: 0.84, colchete: 11, esquerda: 196, direita: 280, estado: 96, escurecer_negado: 0.55 },
        efeitos: { grade: 0.045, grade_passo: 32, scanlines: true, scanlines_opacidade: 0.05 },
        tempos: { transicao: 0.8, rapido: 0.25, abertura: 3.0, digitar: 1.7, reacao: 1.8, dados_hz: 2, cursor: 1.1, armar_pedido: 0.8 },
        requisicoes: { limite_dia: 50 },
        fundo: { modo: "vivo", monocromatico: false, fps: 24, fps_repouso: 6, resolucao: 0.5, x: null, y: 0.43, raio: 58,
                 fumaca: 0.6, estrelas: 0.7, giro: 0.035,
                 nucleo: "#ffe9b8", cinza: "#d6d6d2" },
        estados: {
            repouso:   { brilho: 0.55, giro: 1.0, fumaca: 0.75, respira: 0.10, hud: 0 },
            pensando:  { brilho: 0.80, giro: 2.4, fumaca: 1.0, respira: 0.35, hud: 0.35 },
            falando:   { brilho: 0.85, giro: 1.6, fumaca: 0.9, respira: 0.10, hud: 0.4, voz: 0.55 },
            pedindo:   { brilho: 1.25, giro: 1.3, fumaca: 1.25, respira: 0.25, hud: 1, pedido: 1 },
            permitido: { brilho: 1.05, giro: 1.6, fumaca: 1.0, respira: 0, hud: 0.5, abertura: 1.12 },
            negado:    { brilho: 0.18, giro: 0.6, fumaca: 0.45, respira: 0, hud: 0.3, escuro: 1, rapido: true }
        }
    })
    property var cfg: padrao
    function mesclar(base, novo) {
        if (novo === null || typeof novo !== "object" || Array.isArray(novo)) return novo === undefined ? base : novo;
        const r = Object.assign({}, base);
        for (const k in novo) {
            if (k.startsWith("_")) continue;
            r[k] = (base && typeof base[k] === "object" && base[k] !== null && !Array.isArray(base[k]))
                ? mesclar(base[k], novo[k]) : novo[k];
        }
        return r;
    }
    FileView {
        path: Quickshell.shellPath("hud.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try { hud.cfg = hud.mesclar(hud.padrao, JSON.parse(text())); }
            catch (e) { console.warn("hud.json inválido, usando o padrão:", e); hud.cfg = hud.padrao; }
            grade.requestPaint();
            linhas.requestPaint();
        }
    }

    // as cores do tema escolhido; os papéis (pedindo, permitido, negado) são os mesmos nos dois temas,
    // salvo o que o tema trocar em "papeis" (o vermelho usa um negado mais vivo, para não confundir com a identidade)
    readonly property var c: Object.assign({}, cfg.temas.ambar, cfg.temas[cfg.tema] ?? {}, cfg.papeis, (cfg.temas[cfg.tema] ?? {}).papeis ?? {})
    readonly property string mono: monoFont.name
    readonly property int fs: Math.max(13, cfg.fonte.tamanho)
    readonly property int fr: Math.max(13, cfg.fonte.rotulo)
    FontLoader { id: monoFont; source: Qt.resolvedUrl("fonts/JetBrainsMono-Regular.ttf") }
    FontLoader { source: Qt.resolvedUrl("fonts/JetBrainsMono-SemiBold.ttf") }
    function al(cor, a) { const q = Qt.lighter(cor, 1.0); return Qt.rgba(q.r, q.g, q.b, a); }
    function mix(a, b, k) {
        const p = Qt.lighter(a, 1.0), q = Qt.lighter(b, 1.0);
        return Qt.rgba(p.r + (q.r - p.r) * k, p.g + (q.g - p.g) * k, p.b + (q.b - p.b) * k, 1);
    }
    function clamp(x, a, b) { return Math.max(a, Math.min(b, x)); }

    // ------------------------------------------------------------------ o relógio
    property real t: 0                    // segundos
    property real t0: Date.now()
    property real bootStart: -100
    property bool bootPending: true
    property real reacaoStart: -100
    property real pedidoStart: -100
    property real fase: 0
    readonly property real boot: clamp((t - bootStart) / cfg.tempos.abertura, 0, 1)
    readonly property real bootT: t - bootStart          // segundos desde que abriu
    property string frase: ""                            // a frase desta abertura (sorteada ao abrir)
    property string fraseFixa: ""                        // só para filmar: a frase escolhida de fora
    readonly property bool reagindo: veredito !== "" && t - reacaoStart < cfg.tempos.reacao
    readonly property string clima: reagindo ? veredito : (asking ? "pedindo" : estado)

    onAbertoChanged: if (aberto) {
        bootPending = true; hud.s.brilho = 0; hud.s.hud = 0;
        const f = (cfg.abertura?.frases ?? []).filter(x => typeof x === "string" && x.trim() !== "");
        frase = fraseFixa !== "" ? fraseFixa : f.length ? f[Math.floor(Math.random() * f.length)].toUpperCase() : "";
    }
    onVereditoChanged: if (veredito !== "") reacaoStart = t
    onPedidoChanged: if (pedido !== null) pedidoStart = t

    // valores suavizados (chegam ao alvo em ~transicao; o negado apaga em ~rapido)
    readonly property QtObject s: QtObject {
        property real brilho: 0
        property real giro: 1
        property real fumaca: 0.75
        property real respira: 0.1
        property real abertura: 1
        property real hud: 0
        property real vozk: 0
        property real pedido: 0       // o anel puxa para o âmbar do pedido (nos dois temas)
        property real escuro: 0       // negado: o painel escurece
    }
    property var onda: []                 // últimos níveis da voz (forma de onda)
    property bool quieto: false           // tudo no alvo: pode baixar o ritmo

    function passo() {
        const agora = relogio >= 0 ? relogio : (Date.now() - t0) / 1000;
        const dt = clamp(agora - t, 0, 0.25);
        t = agora;
        if (bootPending && aberto) { bootPending = false; bootStart = t; }
        const e = cfg.estados[clima] ?? cfg.estados.repouso;
        const tau = (e.rapido ? cfg.tempos.rapido : cfg.tempos.transicao) / 3;
        const k = 1 - Math.exp(-dt / Math.max(0.01, tau));
        let move = 0;
        const s = hud.s;
        function vai(nome, alvo) { const d = alvo - s[nome]; s[nome] += d * k; move = Math.max(move, Math.abs(d)); }
        vai("brilho", (e.brilho ?? 0.55) * (0.25 + 0.75 * boot));
        vai("giro", e.giro ?? 1);
        vai("fumaca", e.fumaca ?? 0.75);
        vai("respira", e.respira ?? 0.1);
        vai("abertura", e.abertura ?? 1);
        vai("hud", e.hud ?? 0);
        vai("vozk", clima === "falando" ? (e.voz ?? 0.5) : 0);
        vai("pedido", e.pedido ?? 0);
        vai("escuro", e.escuro ?? 0);
        if (cfg.fundo.modo === "vivo") fase += dt * cfg.fundo.giro * s.giro;
        if (voz) {
            // em silêncio a onda já zerada não muda: não remexe as 40 barras a cada quadro
            const v = clima === "falando" ? nivel : 0;
            if (v > 0 || onda.some(x => x > 0)) {
                const o = onda.slice(-39);
                o.push(v);
                onda = o;
            }
        }
        quieto = move < 0.003 && boot >= 1 && !reagindo;
    }
    // ritmo: rápido só quando algo muda; o fundo "vivo" gira devagar no ritmo de repouso
    readonly property real fps: {
        const f = cfg.fundo;
        if (!quieto || clima === "falando" || clima === "pensando" || asking) return f.fps;
        return f.modo === "vivo" ? f.fps_repouso : cfg.tempos.dados_hz;
    }
    Timer {
        interval: Math.round(1000 / Math.max(1, hud.fps))
        repeat: true
        running: hud.aberto && hud.relogio < 0
        onTriggered: hud.passo()
    }
    onRelogioChanged: if (relogio >= 0) passo()

    // pulso do anel: respiração lenta (4 s) ou a voz
    readonly property real pulso: clamp(hud.s.respira * (0.5 + 0.5 * Math.sin(t * 2 * Math.PI / 4)) + hud.s.vozk * nivel, 0, 1.2)

    // ------------------------------------------------------------------ CPU e RAM (/proc, só leitura)
    FileView { id: procStat; path: "/proc/stat"; blockLoading: true }
    FileView { id: procMem; path: "/proc/meminfo"; blockLoading: true }
    property var cpuAntes: null
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: hud.sistema && hud.aberto && hud.relogio < 0
        onTriggered: {
            try {
                procStat.reload();
                const n = procStat.text().split("\n")[0].trim().split(/\s+/).slice(1).map(Number);
                const idle = n[3] + (n[4] || 0), total = n.reduce((a, b) => a + b, 0);
                if (hud.cpuAntes) {
                    const dt = total - hud.cpuAntes[1];
                    if (dt > 0) hud.cpu = Math.round(100 * (1 - (idle - hud.cpuAntes[0]) / dt));
                }
                hud.cpuAntes = [idle, total];
                procMem.reload();
                const m = {};
                for (const l of procMem.text().split("\n")) { const p = l.split(/:\s+/); if (p.length > 1) m[p[0]] = parseInt(p[1]); }
                if (m.MemTotal) hud.ram = Math.round(100 * (1 - (m.MemAvailable ?? m.MemFree) / m.MemTotal));
            } catch (e) {}
        }
    }

    function hms(seg) {
        seg = Math.max(0, Math.floor(seg));
        const p = n => String(n).padStart(2, "0");
        return p(Math.floor(seg / 3600)) + ":" + p(Math.floor(seg / 60) % 60) + ":" + p(seg % 60);
    }
    readonly property real agoraMs: relogio >= 0 ? inicio + 754000 + relogio * 1000 : t0 + t * 1000

    // ------------------------------------------------------------------ geometria
    readonly property int m: 14
    readonly property int gap: 10
    readonly property int topoH: 40
    readonly property int rodapeH: 50
    readonly property int meioY: m + topoH + gap
    readonly property int meioH: height - meioY - m - rodapeH - gap
    readonly property int esqW: cfg.paineis.esquerda
    readonly property int dirW: cfg.paineis.direita
    readonly property real raio: cfg.fundo.raio
    readonly property int vao: Math.round(2 * raio + 40)
    readonly property int centroX: m + esqW + gap
    readonly property int centroW: width - centroX - gap - vao - dirW - m
    readonly property real buracoX: typeof cfg.fundo.x === "number" ? cfg.fundo.x * width : centroX + centroW + vao / 2
    readonly property real buracoY: meioY + meioH * cfg.fundo.y

    // a frase é digitada primeiro; depois os painéis acendem em ordem
    function revela(ordem) { return clamp((bootT - cfg.tempos.digitar - 0.15 - ordem * 0.15) / 0.35, 0, 1); }

    // ------------------------------------------------------------------ fundo: o buraco negro
    Rectangle { anchors.fill: parent; color: hud.c.fundo }

    readonly property real brilhoAnel: Number(c.brilho_anel ?? 1) || 1    // o anel de cada tema (o vermelho pede um pouco mais)
    readonly property bool mono2: cfg.fundo.monocromatico === true
    readonly property color corFundo: mono2 ? cfg.fundo.cinza : c.fumaca
    readonly property color corAnel: mono2 ? cfg.fundo.cinza : mix(c.anel, c.pedindo, hud.s.pedido)
    readonly property color corNucleo: mono2 ? "#ffffff" : c.nucleo
    readonly property color corEstrela: mono2 ? "#ffffff" : c.estrela

    Item {
        id: ceu
        anchors.fill: parent
        visible: hud.cfg.fundo.modo !== "desligado"
        layer.enabled: hud.cfg.fundo.resolucao < 1
        layer.textureSize: Qt.size(Math.max(1, width * hud.cfg.fundo.resolucao), Math.max(1, height * hud.cfg.fundo.resolucao))
        layer.smooth: true
        ShaderEffect {
            anchors.fill: parent
            fragmentShader: Qt.resolvedUrl("shaders/fundo.frag.qsb")
            property size tamanho: Qt.size(width, height)
            property point centro: Qt.point(hud.buracoX, hud.buracoY)
            property real raio: hud.raio
            // no modo estático a fase e a cintilação param: a camada fica em cache e só o anel muda
            property real fase: hud.cfg.fundo.modo === "vivo" ? hud.fase : 0.7
            property real tempo: hud.cfg.fundo.modo === "vivo" ? Math.floor(hud.t * 4) / 4 : 0
            property real brilho: Math.round(hud.s.brilho * 50) / 50
            property real fumaca: hud.cfg.fundo.fumaca * Math.round(hud.s.fumaca * 50) / 50
            property real estrelas: hud.cfg.fundo.estrelas
            property color cor: hud.corFundo
            property color base: hud.c.fundo
            property color estrela: hud.corEstrela
        }
    }

    Canvas {               // a grade fina, desenhada uma vez
        id: grade
        anchors.fill: parent
        opacity: hud.cfg.efeitos.grade
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const g = getContext("2d");
            g.reset();
            g.strokeStyle = hud.c.acento;
            g.lineWidth = 1;
            const p = Math.max(8, hud.cfg.efeitos.grade_passo);
            g.beginPath();
            for (let x = 0.5; x < width; x += p) { g.moveTo(x, 0); g.lineTo(x, height); }
            for (let y = 0.5; y < height; y += p) { g.moveTo(0, y); g.lineTo(width, y); }
            g.stroke();
        }
    }

    ShaderEffect {
        id: anel
        visible: ceu.visible
        readonly property real ladoPx: hud.raio * 6
        x: hud.buracoX - ladoPx / 2
        y: hud.buracoY - ladoPx / 2
        width: ladoPx
        height: ladoPx
        fragmentShader: Qt.resolvedUrl("shaders/anel.frag.qsb")
        property real lado: ladoPx
        property real raio: hud.raio
        property real brilho: hud.s.brilho * hud.brilhoAnel
        property real pulso: hud.pulso
        property real abertura: hud.s.abertura
        property color cor: hud.corAnel
        property color nucleo: hud.corNucleo
        property color base: hud.c.fundo
    }

    // ------------------------------------------------------------------ peças
    // Um painel: fundo escuro semitransparente, linha de 1 px e colchetes nos vértices.
    component Painel: Item {
        id: pn
        property string titulo: ""
        property string direita: ""
        property real calor: 0            // 0 = repouso, 1 = aceso (pedindo)
        property color tom: hud.clima === "pedindo" ? hud.c.pedindo : hud.c.acento
        property real fundoA: hud.cfg.paineis.opacidade
        default property alias conteudo: dentro.data
        Rectangle { anchors.fill: parent; color: hud.al(hud.c.painel, pn.fundoA) }
        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: hud.mix(hud.c.linha, pn.tom, pn.calor * 0.85) }
        Repeater {
            model: 4
            Item {
                required property int index
                readonly property int l: hud.cfg.paineis.colchete
                x: index % 2 === 0 ? 0 : pn.width - l
                y: index < 2 ? 0 : pn.height - l
                width: l; height: l
                Rectangle { x: 0; y: parent.index < 2 ? 0 : parent.l - 2; width: parent.l; height: 2; color: hud.al(hud.mix(hud.c.acento, pn.tom, pn.calor), 0.55 + 0.45 * pn.calor) }
                Rectangle { x: parent.index % 2 === 0 ? 0 : parent.l - 2; y: 0; width: 2; height: parent.l; color: hud.al(hud.mix(hud.c.acento, pn.tom, pn.calor), 0.55 + 0.45 * pn.calor) }
            }
        }
        Text {
            visible: pn.titulo !== ""
            x: 14; y: 9
            text: pn.titulo
            textFormat: Text.PlainText
            color: hud.mix(hud.c.rotulo, pn.tom, pn.calor * 0.6)
            font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: hud.cfg.fonte.espacamento_rotulo
        }
        Text {
            visible: pn.direita !== ""
            anchors { right: parent.right; rightMargin: 14 }
            y: 9
            text: pn.direita
            textFormat: Text.PlainText
            color: hud.c.rotulo
            font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: hud.cfg.fonte.espacamento_rotulo
        }
        Item {
            id: dentro
            anchors { fill: parent; leftMargin: 14; rightMargin: 14; topMargin: pn.titulo !== "" ? 36 : 12; bottomMargin: 12 }
        }
    }

    component Rotulo: Text {
        textFormat: Text.PlainText
        color: hud.c.rotulo
        font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: hud.cfg.fonte.espacamento_rotulo
    }
    component Dado: Text {
        textFormat: Text.PlainText
        color: hud.c.texto
        font.family: hud.mono; font.pixelSize: hud.fs
    }
    // barra de segmentos (0..1)
    component Barra: Row {
        id: br
        property real valor: 0
        property int n: 20
        property color tom: hud.c.acento
        spacing: 2
        Repeater {
            model: br.n
            Rectangle {
                required property int index
                width: (br.width - (br.n - 1) * 2) / br.n
                height: br.height
                color: index < Math.round(br.valor * br.n) ? br.tom : hud.al(hud.c.decoracao, 0.7)
            }
        }
    }
    component Medidor: Row {
        id: md
        property string nome
        property real valor: -1
        spacing: 8
        Rotulo { text: md.nome; anchors.verticalCenter: parent.verticalCenter }
        Barra { width: 60; height: 8; n: 10; valor: Math.max(0, md.valor) / 100; anchors.verticalCenter: parent.verticalCenter }
        Dado { text: md.valor < 0 ? "--%" : String(Math.round(md.valor)).padStart(2, " ") + "%"; width: 38; anchors.verticalCenter: parent.verticalCenter }
    }
    component Conta: Column {
        property string n
        property string r
        property color tom: hud.c.texto
        Text { text: parent.n; color: parent.tom; font.family: hud.mono; font.pixelSize: 20 }
        Rotulo { text: parent.r; color: hud.c.texto2; font.letterSpacing: 1 }
    }
    // botão do HUD (registro, modelo): só clique esquerdo do mouse. Com "confirmar", o primeiro clique só
    // pergunta (o rótulo vira a pergunta) e o segundo, em até 3 s, age. Manda o mesmo texto que se digitaria.
    component BotaoHud: Rectangle {
        id: bh
        property string rotulo
        property string confirmar: ""
        property color tom: hud.c.acento
        property bool perigo: false
        property bool perguntando: false
        signal disparado()
        readonly property color cor: bh.perigo || bh.perguntando ? hud.c.negado : bh.tom
        implicitWidth: rotuloBh.implicitWidth + 20
        implicitHeight: 26
        opacity: enabled ? 1 : 0.35
        color: bh.perguntando ? hud.al(bh.cor, 0.16) : bma.containsMouse ? hud.al(bh.cor, 0.12) : "transparent"
        border.width: 1
        border.color: hud.al(bh.cor, bh.perguntando || bma.containsMouse ? 0.9 : 0.45)
        Text {
            id: rotuloBh
            anchors.centerIn: parent
            text: bh.perguntando ? bh.confirmar : bh.rotulo
            textFormat: Text.PlainText
            color: bh.perguntando ? hud.c.negado : hud.c.texto
            font.family: hud.mono; font.pixelSize: 13; font.letterSpacing: 1.5
        }
        Timer { id: desarmaBh; interval: 3000; onTriggered: bh.perguntando = false }
        MouseArea {
            id: bma
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (bh.confirmar !== "" && !bh.perguntando) { bh.perguntando = true; desarmaBh.restart(); return; }
                bh.perguntando = false;
                bh.disparado();
            }
        }
    }

    // botão do cartão: só clique esquerdo do mouse, só armado; desarmado aparece apagado
    component BotaoPedido: Rectangle {
        id: bp
        property string rotulo
        property color tom: hud.c.pedindo
        property bool cheio: false
        signal escolhido()
        width: 168; height: 44
        color: bp.cheio && hud.armado ? (pma.containsMouse ? hud.c.destaque : bp.tom) : (pma.containsMouse && hud.armado ? hud.al(bp.tom, 0.12) : "transparent")
        border.width: 1
        border.color: hud.al(bp.tom, hud.armado ? 0.95 : 0.3)
        opacity: hud.armado ? 1 : 0.38
        Text {
            anchors.centerIn: parent
            text: bp.rotulo
            textFormat: Text.PlainText
            color: bp.cheio && hud.armado ? hud.c.fundo : bp.tom
            font.family: hud.mono; font.pixelSize: 15; font.weight: Font.DemiBold; font.letterSpacing: 3
        }
        MouseArea {
            id: pma
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            enabled: hud.armado
            hoverEnabled: true
            cursorShape: hud.armado ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: bp.escolhido()
        }
    }

    // ------------------------------------------------------------------ barra superior
    // negado nunca só pela cor: sempre com ✕ (o vermelho é a identidade de um dos temas)
    readonly property var nomesEstado: ({ repouso: "REPOUSO", pensando: "PENSANDO", falando: "FALANDO", pedindo: "PEDINDO",
                                          permitido: "✓ PERMITIDO", negado: "✕ NEGADO" })
    readonly property color corClima: clima === "permitido" ? c.permitido : clima === "negado" ? c.negado
                                      : clima === "pedindo" ? c.pedindo : clima === "repouso" ? c.texto2 : c.marca
    Painel {
        id: topo
        x: hud.m; y: hud.m
        width: hud.width - 2 * hud.m; height: hud.topoH
        opacity: hud.revela(0)
        calor: hud.s.hud * 0.5
        Row {
            anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            spacing: 18
            Text {
                text: "ULTRON"
                color: hud.c.marca
                font.family: hud.mono; font.pixelSize: 16; font.weight: Font.DemiBold; font.letterSpacing: 6
            }
            Rectangle { width: 1; height: 18; color: hud.al(hud.c.acento, 0.3); anchors.verticalCenter: parent.verticalCenter }
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8; height: 8
                    color: hud.corClima
                    opacity: hud.clima === "repouso" ? 0.6 : 0.65 + 0.35 * Math.sin(hud.t * 2 * Math.PI / 2.4)
                }
                Text {
                    text: hud.nomesEstado[hud.clima] ?? hud.clima.toUpperCase()
                    color: hud.corClima
                    font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: 3
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: !hud.ligado
                text: "SEM LIGAÇÃO"
                color: hud.c.negado
                font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: 2
            }
        }
        Row {
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 20
            Medidor { nome: "CPU"; valor: hud.cpu; anchors.verticalCenter: parent.verticalCenter }
            Medidor { nome: "RAM"; valor: hud.ram; anchors.verticalCenter: parent.verticalCenter }
            Row {
                spacing: 8; anchors.verticalCenter: parent.verticalCenter
                Rotulo { text: "LIGADO"; anchors.verticalCenter: parent.verticalCenter }
                Dado { text: hud.hms((hud.agoraMs - hud.inicio) / 1000); anchors.verticalCenter: parent.verticalCenter }
            }
            Dado {
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatTime(new Date(hud.agoraMs), "HH:mm:ss")
                color: hud.c.destaque
            }
            BotaoHud {
                anchors.verticalCenter: parent.verticalCenter
                rotulo: hud.registroAberto ? "▲ REGISTRO" : "▽ REGISTRO"
                tom: hud.registroAberto ? hud.c.marca : hud.c.acento
                enabled: !hud.asking
                onDisparado: hud.registroAberto = !hud.registroAberto
            }
            Rectangle {      // fechar: só volta ao ícone
                width: 28; height: 28
                anchors.verticalCenter: parent.verticalCenter
                color: xma.containsMouse ? hud.al(hud.c.acento, 0.14) : "transparent"
                border.width: 1
                border.color: hud.al(hud.c.acento, xma.containsMouse ? 0.7 : 0.25)
                Text { anchors.centerIn: parent; text: "×"; color: hud.c.marca; font.family: hud.mono; font.pixelSize: 17 }
                MouseArea { id: xma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: hud.fechar() }
            }
        }
    }

    // ------------------------------------------------------------------ coluna esquerda
    Item {
        id: esquerda
        x: hud.m; y: hud.meioY
        width: hud.esqW; height: hud.meioH
        opacity: hud.revela(1)

        // o estado do Ultron em destaque (o mesmo do topo, grande; negado e permitido com ✕/✓)
        Painel {
            id: estadoP
            width: parent.width; height: hud.cfg.paineis.estado
            titulo: "ESTADO"
            tom: hud.corClima
            calor: hud.clima === "repouso" ? 0 : 0.6
            Column {
                width: parent.width; spacing: 6
                Text {
                    width: parent.width
                    text: hud.nomesEstado[hud.clima] ?? hud.clima.toUpperCase()
                    textFormat: Text.PlainText
                    color: hud.clima === "repouso" ? hud.c.texto : hud.corClima
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: 14
                    font.family: hud.mono; font.pixelSize: 24; font.weight: Font.DemiBold; font.letterSpacing: 3
                }
                Text {
                    width: parent.width
                    text: hud.asking ? "decida no cartão"
                        : ({ repouso: "esperando você", pensando: "pensando na resposta", falando: "respondendo",
                             permitido: "o pedido passou", negado: "o pedido não passou" })[hud.clima] ?? ""
                    textFormat: Text.PlainText
                    color: hud.c.texto2
                    elide: Text.ElideRight
                    font.family: hud.mono; font.pixelSize: 13
                }
            }
        }
        Painel {
            id: req
            anchors { top: estadoP.bottom; topMargin: hud.gap }
            width: parent.width; height: 118
            titulo: "REQUISIÇÕES HOJE"
            calor: hud.s.hud * 0.4
            readonly property int total: hud.dados.requisicoes?.total ?? 0
            readonly property int limite: Math.max(1, hud.cfg.requisicoes.limite_dia)
            Column {
                width: parent.width; spacing: 8
                Row {
                    spacing: 4
                    Text { id: reqNum; text: String(req.total); color: req.total >= req.limite * 0.8 ? hud.c.destaque : hud.c.texto; font.family: hud.mono; font.pixelSize: 26 }
                    Text { text: "/" + req.limite; color: hud.c.texto2; font.family: hud.mono; font.pixelSize: 16; anchors.baseline: reqNum.baseline }
                }
                Barra { width: parent.width; height: 7; n: 25; valor: Math.min(1, req.total / req.limite) }
            }
        }
        Painel {
            id: vozP
            anchors { top: req.bottom; topMargin: hud.gap }
            width: parent.width; height: 150
            titulo: "VOZ"
            direita: hud.voz ? "LIGADA" : "DESLIGADA"
            calor: hud.voz ? 0.35 + hud.s.vozk * 0.6 : 0
            // forma de onda: os últimos níveis da voz, devagar (no ritmo do relógio)
            Row {
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; verticalCenterOffset: 4 }
                height: 72
                spacing: 2
                Repeater {
                    model: 40
                    Rectangle {
                        required property int index
                        readonly property real v: hud.voz ? (hud.onda[index - (40 - hud.onda.length)] ?? 0) : 0
                        width: (vozP.width - 28 - 39 * 2) / 40
                        height: Math.max(1, v * 70)
                        anchors.verticalCenter: parent.verticalCenter
                        color: hud.voz ? hud.c.acento : hud.c.decoracao
                        opacity: hud.voz ? 0.45 + 0.55 * v : 0.6
                    }
                }
            }
            MouseArea {      // clique liga e desliga (só mouse), como o botão de antes
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.PointingHandCursor
                onClicked: hud.alternarVoz()
            }
        }
        Painel {
            anchors { top: vozP.bottom; topMargin: hud.gap; bottom: parent.bottom }
            width: parent.width
            titulo: "MODELO"
            BotaoHud {
                anchors { left: parent.left; bottom: parent.bottom }
                rotulo: "TROCAR"
                enabled: !hud.asking && hud.ligado
                onDisparado: hud.preencher("/modelo ")
            }
            Text {
                width: parent.width
                text: String(hud.dados.modelo ?? "—").replace(/\//g, "/\u200b")   // quebra depois da barra
                textFormat: Text.PlainText
                color: hud.c.texto
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 3
                elide: Text.ElideRight
                font.family: hud.mono; font.pixelSize: hud.fs
            }
        }
    }

    // ------------------------------------------------------------------ a conversa
    Painel {
        id: conversa
        x: hud.centroX; y: hud.meioY
        width: hud.centroW; height: hud.meioH
        opacity: hud.revela(2)
        titulo: "CANAL"
        direita: hud.chat ? String(hud.chat.count).padStart(3, "0") + " LINHAS" : ""
        calor: hud.s.hud

        ListView {
            id: lista
            anchors.fill: parent
            clip: true
            opacity: hud.asking || hud.registroAberto ? 0.2 : 1   // com o cartão ou o registro, a conversa recua
            model: hud.chat
            spacing: 10
            boundsBehavior: Flickable.StopAtBounds
            property bool grudado: true
            onMovementEnded: grudado = atYEnd
            onContentHeightChanged: if (grudado) Qt.callLater(positionViewAtEnd)
            onHeightChanged: if (grudado) Qt.callLater(positionViewAtEnd)
            readonly property var prefixos: ({ voce: "você ›", ultron: "ultron ›", sistema: "sistema ›", evento: "ação ›" })
            delegate: Item {
                id: linha
                required property string who
                required property string text
                required property bool live
                width: ListView.view.width
                height: corpo.height
                Text {
                    width: 86
                    text: lista.prefixos[linha.who] ?? "›"
                    textFormat: Text.PlainText
                    color: linha.who === "ultron" ? hud.c.rotulo : hud.c.texto2
                    font.family: hud.mono; font.pixelSize: hud.fs - 1
                    topPadding: 1
                }
                TextEdit {          // texto puro: selecionável, nunca interpretado
                    id: corpo
                    x: 90
                    width: linha.width - 90
                    text: linha.text + (linha.live ? " ▌" : "")
                    textFormat: TextEdit.PlainText
                    readOnly: true
                    selectByMouse: true
                    activeFocusOnPress: false
                    wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                    selectionColor: hud.al(hud.c.acento, 0.35)
                    selectedTextColor: hud.c.destaque
                    color: linha.who === "ultron" ? hud.c.texto
                         : linha.who === "voce" ? hud.c.voce
                         : linha.who === "sistema" ? hud.c.texto2 : hud.c.texto2
                    font.family: hud.mono
                    font.pixelSize: linha.who === "evento" ? hud.fs - 1 : hud.fs
                }
            }
            footer: Item {
                width: lista.width
                height: hud.clima === "pensando" ? 30 : 0
                visible: height > 0
                Text {
                    y: 10
                    text: "ultron ›   processando " + "·".repeat(1 + Math.floor(hud.t * 1.2) % 3)
                    color: hud.c.texto2
                    font.family: hud.mono; font.pixelSize: hud.fs
                }
            }
        }
        Text {
            visible: !hud.chat || hud.chat.count === 0
            anchors.centerIn: parent
            text: "CANAL ABERTO · FALE COM O ULTRON"
            color: hud.c.texto2
            font.family: hud.mono; font.pixelSize: hud.fr; font.letterSpacing: 3
        }
    }

    // ------------------------------------------------------------------ CONTENÇÃO
    readonly property var jaulasPadrao: [
        { nome: "COMANDO", desc: "sandbox · landlock" },
        { nome: "APLICATIVO", desc: "sandbox · wayland restrito" },
        { nome: "ÁUDIO", desc: "voz local · sem rede" }
    ]
    readonly property var jaulas: Array.isArray(dados.jaulas) ? dados.jaulas : jaulasPadrao
    Painel {
        id: contencao
        x: hud.width - hud.m - hud.dirW; y: hud.meioY
        width: hud.dirW; height: hud.meioH
        opacity: hud.revela(3)
        titulo: "CONTENÇÃO"
        calor: hud.s.hud
        tom: hud.clima === "permitido" ? hud.c.permitido : hud.clima === "negado" ? hud.c.negado : hud.asking ? hud.c.pedindo : hud.c.acento

        Column {
            width: parent.width
            spacing: 16

            Column {
                width: parent.width; spacing: 7
                Rotulo { text: "JAULAS"; color: hud.c.texto2 }
                Repeater {
                    model: hud.jaulas
                    Item {
                        required property var modelData
                        width: parent.width; height: 34
                        readonly property bool conhecida: typeof modelData.ok === "boolean"
                        Rectangle {
                            y: 5; width: 6; height: 6
                            color: !parent.conhecida ? hud.c.decoracao : modelData.ok ? hud.c.acento : hud.c.negado
                        }
                        Dado { x: 14; text: String(modelData.nome ?? ""); font.pixelSize: hud.fs - 1 }
                        Dado {
                            anchors.right: parent.right
                            text: !parent.conhecida ? "—" : modelData.ok ? "ATIVA" : "FALHOU"
                            color: !parent.conhecida ? hud.c.texto2 : modelData.ok ? hud.c.rotulo : hud.c.negado
                            font.pixelSize: hud.fr; font.letterSpacing: 2
                        }
                        Text {
                            x: 14; y: 18
                            text: String(modelData.desc ?? "")
                            textFormat: Text.PlainText
                            color: hud.c.texto2
                            font.family: hud.mono; font.pixelSize: 13
                        }
                    }
                }
            }

            // o indicador do cartão de pedido
            Rectangle {
                id: indicador
                width: parent.width; height: 58
                readonly property string modo: hud.asking ? "pedindo" : hud.reagindo ? hud.veredito : "nenhum"
                readonly property color tom: modo === "permitido" ? hud.c.permitido : modo === "negado" ? hud.c.negado
                                             : modo === "pedindo" ? hud.c.pedindo : hud.c.texto2
                color: hud.al(tom, modo === "nenhum" ? 0.0 : 0.10 + (modo === "pedindo" ? 0.06 * Math.sin(hud.t * 2 * Math.PI / 2.4) : 0))
                border.width: 1
                border.color: hud.al(tom, modo === "nenhum" ? 0.35 : 0.85)
                Rotulo { x: 12; y: 8; text: "PEDIDO"; color: hud.al(indicador.tom, 0.85) }
                Text {
                    x: 12; y: 30
                    text: indicador.modo === "pedindo"
                          ? "AGUARDANDO · " + Math.max(0, Math.ceil(60 - (hud.t - hud.pedidoStart))) + " s"
                          : indicador.modo === "nenhum" ? "NENHUM ABERTO" : indicador.modo === "negado" ? "✕ NEGADO" : "✓ PERMITIDO"
                    color: indicador.tom
                    font.family: hud.mono; font.pixelSize: hud.fs; font.weight: Font.DemiBold; font.letterSpacing: 2
                }
            }

            Column {
                width: parent.width; spacing: 6
                Rotulo { text: "ÚLTIMAS AÇÕES"; color: hud.c.texto2 }
                Repeater {
                    model: (hud.dados.acoes ?? []).slice(0, 7)
                    Row {
                        required property var modelData
                        readonly property string est: modelData.estado ?? (modelData.ok ? "permitida" : "negada")
                        readonly property color tom: est === "permitida" ? hud.c.permitido : est === "barrada" ? hud.c.negado : hud.c.negado
                        width: parent.width
                        spacing: 8
                        Text { text: String(modelData.hora ?? ""); color: hud.c.texto2; font.family: hud.mono; font.pixelSize: 13 }
                        Text { text: parent.est === "permitida" ? "✓" : parent.est === "barrada" ? "⊘" : "✕"; color: parent.tom; font.family: hud.mono; font.pixelSize: 13 }
                        Text {
                            width: parent.width - 120
                            text: String(modelData.texto ?? "")
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: hud.c.texto
                            font.family: hud.mono; font.pixelSize: 13
                        }
                    }
                }
                Text {
                    visible: (hud.dados.acoes ?? []).length === 0
                    text: "nenhuma"
                    color: hud.c.texto2
                    font.family: hud.mono; font.pixelSize: 13
                }
            }

            Row {
                spacing: 18
                Conta { n: String(hud.dados.hoje?.falas ?? "—"); r: "FALAS" }
                Conta { n: String(hud.dados.hoje?.permitidas ?? "—"); r: "PERMIT."; tom: hud.c.permitido }
                Conta { n: String(hud.dados.hoje?.negadas ?? "—"); r: "NEGADAS"; tom: hud.c.negado }
            }
        }
    }

    // ------------------------------------------------------------------ o registro (botões dos comandos)
    // Memórias (esquecer), reflexões (ver, reverter, refletir), lembrar agora, limpar a conversa e encerrar.
    // Cada botão manda o mesmo comando que se digitaria (/esquecer 3, /reverter 2…); os que apagam ou
    // encerram pedem um segundo clique. Tudo o que vem do banco é texto puro.
    Painel {
        id: registro
        visible: hud.registroAberto && !hud.asking
        x: hud.centroX + 18
        width: hud.centroW - 36
        y: hud.meioY + 18
        height: hud.meioH - 36
        z: 4
        titulo: "REGISTRO"
        direita: "ESC FECHA"
        calor: 0.5
        fundoA: 0.98
        readonly property var memorias: Array.isArray(hud.dados.lista_memorias) ? hud.dados.lista_memorias : []
        readonly property var reflexoes: Array.isArray(hud.dados.reflexoes) ? hud.dados.reflexoes : []
        Flickable {
            anchors.fill: parent
            contentHeight: colReg.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: colReg
                width: parent.width
                spacing: 18

                // a conversa e o Ultron
                Column {
                    width: parent.width; spacing: 8
                    Rotulo { text: "CONVERSA"; color: hud.c.texto2 }
                    Flow {
                        width: parent.width; spacing: 10
                        BotaoHud { rotulo: "LIMPAR CONVERSA"; confirmar: "LIMPAR MESMO?"; onDisparado: hud.comando("/limpar", true) }
                        BotaoHud { rotulo: "TROCAR MODELO"; onDisparado: hud.preencher("/modelo ") }
                        BotaoHud { rotulo: "ENCERRAR O ULTRON"; confirmar: "ENCERRAR?"; perigo: true; onDisparado: hud.comando("/sair", true) }
                    }
                }

                // memórias
                Column {
                    width: parent.width; spacing: 6
                    Item {
                        width: parent.width; height: 26
                        Rotulo {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "MEMÓRIAS · " + (hud.dados.memorias?.total ?? registro.memorias.length)
                            color: hud.c.texto2
                        }
                        BotaoHud { anchors.right: parent.right; rotulo: "LEMBRAR AGORA"; onDisparado: hud.comando("/lembrar", false) }
                    }
                    Dado {
                        visible: registro.memorias.length === 0
                        text: "nenhuma"
                        color: hud.c.texto2
                    }
                    Repeater {
                        model: registro.memorias
                        Item {
                            required property var modelData
                            width: colReg.width
                            height: Math.max(memTexto.implicitHeight, 26) + 4
                            Text {
                                id: memTexto
                                width: parent.width - esquecer.width - 12
                                text: "#" + modelData.id + " " + String(modelData.tipo ?? "") + " · " + String(modelData.texto ?? "")
                                textFormat: Text.PlainText
                                color: hud.c.texto
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                font.family: hud.mono; font.pixelSize: 13
                            }
                            BotaoHud {
                                id: esquecer
                                anchors.right: parent.right
                                rotulo: "ESQUECER"
                                confirmar: "APAGAR?"
                                perigo: true
                                onDisparado: hud.comando("/esquecer " + Number(modelData.id), false)
                            }
                        }
                    }
                }

                // reflexões
                Column {
                    width: parent.width; spacing: 6
                    Item {
                        width: parent.width; height: 26
                        Rotulo {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "REFLEXÕES · " + (hud.dados.reflexao ?? "nenhuma ainda")
                            color: hud.c.texto2
                        }
                        BotaoHud { anchors.right: parent.right; rotulo: "REFLETIR"; onDisparado: hud.comando("/refletir", true) }
                    }
                    Repeater {
                        model: registro.reflexoes
                        Item {
                            required property var modelData
                            width: colReg.width; height: 30
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - botoesRef.width - 12
                                text: "#" + modelData.id + " " + String(modelData.quando ?? "") + " " + String(modelData.origem ?? "")
                                      + (modelData.atual ? " ← atual" : "")
                                textFormat: Text.PlainText
                                color: modelData.atual ? hud.c.texto : hud.c.texto2
                                elide: Text.ElideRight
                                font.family: hud.mono; font.pixelSize: 13
                            }
                            Row {
                                id: botoesRef
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                spacing: 8
                                BotaoHud { rotulo: "VER"; onDisparado: hud.comando("/reflexoes " + Number(modelData.id), true) }
                                BotaoHud {
                                    rotulo: "REVERTER"
                                    confirmar: "VOLTAR?"
                                    enabled: !modelData.atual
                                    onDisparado: hud.comando("/reverter " + Number(modelData.id), false)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ o cartão de permissão
    Painel {
        id: cartao
        visible: hud.asking
        x: hud.centroX + 18
        width: hud.centroW - 36
        height: Math.min(hud.meioH - 36, colPedido.implicitHeight + 36 + 18)
        y: hud.meioY + (hud.meioH - height) / 2
        titulo: "PEDIDO DE PERMISSÃO"
        tom: hud.c.pedindo
        direita: (hud.pedido?.ferramenta ?? "").toUpperCase()
        calor: 1
        fundoA: 1
        Column {
            id: colPedido
            width: parent.width
            spacing: 14
            Text {
                width: parent.width
                text: hud.asking && hud.pedido.motivo !== "" ? hud.pedido.motivo : "Quero usar " + (hud.pedido?.ferramenta ?? "") + "."
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                color: hud.c.destaque
                font.family: hud.mono; font.pixelSize: hud.fs + 1
            }
            Rotulo { text: "O QUE SERÁ FEITO"; color: hud.c.pedindo }
            Rectangle {
                width: parent.width
                height: Math.min(exato.implicitHeight + 20, 190)
                color: hud.al(hud.c.pedindo, 0.06)
                border.width: 1
                border.color: hud.al(hud.c.pedindo, 0.3)
                Flickable {
                    anchors { fill: parent; margins: 10 }
                    contentHeight: exato.implicitHeight
                    clip: true
                    interactive: contentHeight > height
                    Text {
                        id: exato
                        width: parent.width
                        text: hud.asking ? hud.pedido.exato.join("\n") : ""
                        textFormat: Text.PlainText
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        color: hud.c.pedindo
                        font.family: hud.mono; font.pixelSize: hud.fs
                    }
                }
            }
            Row {
                spacing: 14
                BotaoPedido { rotulo: "PERMITIR"; cheio: true; onEscolhido: hud.responder(true) }
                BotaoPedido { rotulo: "✕ NEGAR"; tom: hud.c.negado; onEscolhido: hud.responder(false) }
            }
            // enquanto arma (0,8 s): os botões ficam apagados e uma linha enche
            Item {
                width: parent.width; height: 16
                Rectangle {
                    y: 0; height: 2
                    width: parent.width * hud.clamp((hud.t - hud.pedidoStart) / hud.cfg.tempos.armar_pedido, 0, 1)
                    visible: !hud.armado
                    color: hud.c.pedindo
                }
                Text {
                    y: 2
                    text: hud.armado ? "só com o mouse · sem resposta em " + Math.max(0, Math.ceil(60 - (hud.t - hud.pedidoStart))) + " s = negado"
                                     : "armando…"
                    color: hud.c.texto2
                    font.family: hud.mono; font.pixelSize: 13
                }
            }
        }
    }

    // ------------------------------------------------------------------ rodapé: a linha de entrada
    readonly property var comandos: [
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
    readonly property var sugestoes: {
        const x = campo.text;
        if (!x.startsWith("/") || /\s/.test(x)) return [];
        return comandos.filter(k => k.c.startsWith(x));
    }
    function completar(k) {
        campo.text = k.c + (k.a ? " " : "");
        campo.cursorPosition = campo.text.length;
        campo.forceActiveFocus();
    }
    function enter(shift) {
        if (shift) { campo.insert(campo.cursorPosition, "\n"); return; }
        if (hud.enviar(campo.text)) campo.text = "";
    }
    function rolarInicio() { lista.positionViewAtBeginning(); lista.grudado = false; }

    Painel {
        id: sugestao
        visible: hud.sugestoes.length > 0
        x: hud.centroX + 18
        width: hud.centroW - 36
        height: hud.sugestoes.length * 28 + 20
        y: rodape.y - height - 6
        z: 5
        fundoA: 0.97
        calor: 0.4
        Column {
            Repeater {
                model: hud.sugestoes
                Row {
                    required property var modelData
                    spacing: 14
                    height: 28
                    Text { text: modelData.c; color: hud.c.marca; font.family: hud.mono; font.pixelSize: hud.fs; width: 110 }
                    Text { text: modelData.d; color: hud.c.texto2; font.family: hud.mono; font.pixelSize: 13 }
                    MouseArea { width: 500; height: 28; cursorShape: Qt.PointingHandCursor; onClicked: hud.completar(modelData) }
                }
            }
        }
    }

    Painel {
        id: rodape
        x: hud.m
        y: hud.height - hud.m - hud.rodapeH
        width: hud.width - 2 * hud.m; height: hud.rodapeH
        opacity: hud.revela(4)
        calor: campo.activeFocus ? 0.45 : 0.1
        Text {
            id: prompt
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            text: "ultron>"
            color: hud.c.marca
            font.family: hud.mono; font.pixelSize: hud.fs + 1; font.weight: Font.DemiBold
        }
        Flickable {
            id: rolagem
            anchors { left: prompt.right; leftMargin: 12; right: dicas.left; rightMargin: 16; top: parent.top; bottom: parent.bottom; topMargin: 1; bottomMargin: -1 }
            contentHeight: campo.contentHeight
            clip: true
            interactive: contentHeight > height
            function seguir(r) {
                if (r.y < contentY) contentY = r.y;
                else if (r.y + r.height > contentY + height) contentY = r.y + r.height - height;
            }
            TextEdit {
                id: campo
                width: rolagem.width
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                selectByMouse: true
                color: hud.c.destaque
                selectionColor: hud.al(hud.c.acento, 0.35)
                selectedTextColor: hud.c.destaque
                font.family: hud.mono; font.pixelSize: hud.fs + 1
                enabled: hud.ligado
                onCursorRectangleChanged: rolagem.seguir(cursorRectangle)
                cursorDelegate: Rectangle {       // um bloco âmbar; o Qt faz a piscada
                    width: 9
                    color: hud.al(hud.c.acento, 0.85)
                }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) { hud.esc(); event.accepted = true; }
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        hud.enter((event.modifiers & Qt.ShiftModifier) !== 0);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Tab) {
                        if (hud.sugestoes.length > 0) hud.completar(hud.sugestoes[0]);
                        event.accepted = true;
                    }
                }
                Text {
                    visible: campo.text === "" && !campo.preeditText
                    x: 12
                    text: hud.ligado ? (hud.asking ? "pedido aberto: decida no cartão, com o mouse" : "digite para o ultron…")
                                     : "sem ligação com o ultron"
                    color: hud.c.texto2
                    font: campo.font
                }
            }
        }
        Text {
            id: dicas
            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            text: hud.aviso !== "" ? hud.aviso : "ENTER envia · SHIFT+ENTER quebra · / comandos · ESC fecha"
            textFormat: Text.PlainText
            color: hud.aviso !== "" ? hud.c.marca : hud.c.texto2
            font.family: hud.mono; font.pixelSize: 13; font.letterSpacing: 1
        }
    }

    // ------------------------------------------------------------------ negado: o painel inteiro escurece
    // Por cima do véu, só o que diz "negado": a moldura da janela e o indicador, no vermelho do negado
    // (no tema vermelho, mais vivo que o vermelho da identidade), sempre com o ✕.
    Rectangle {
        anchors.fill: parent
        color: hud.c.fundo
        opacity: hud.escurecer * hud.s.escuro
        visible: opacity > 0.01
    }
    readonly property real escurecer: Number(cfg.paineis.escurecer_negado ?? 0.55)
    Item {
        anchors.fill: parent
        opacity: hud.s.escuro
        visible: opacity > 0.01
        Rectangle {
            anchors { fill: parent; margins: hud.m / 2 }
            color: "transparent"
            border.width: 2
            border.color: hud.al(hud.c.negado, 0.85)
        }
        Rectangle {
            x: contencao.x + 14 + indicador.x
            y: contencao.y + 36 + indicador.parent.y + indicador.y
            width: indicador.width; height: indicador.height
            color: Qt.rgba(0, 0, 0, 0)
            Rectangle { anchors.fill: parent; color: hud.c.fundo }
            Rectangle { anchors.fill: parent; color: hud.al(hud.c.negado, 0.16); border.width: 2; border.color: hud.c.negado }
            Rotulo { x: 12; y: 8; text: "PEDIDO"; color: hud.c.negado }
            Text {
                x: 12; y: 30
                text: "✕ NEGADO"
                color: hud.c.negado
                font.family: hud.mono; font.pixelSize: hud.fs; font.weight: Font.DemiBold; font.letterSpacing: 2
            }
        }
    }

    // ------------------------------------------------------------------ abertura: uma frase, digitada
    // Fica à esquerda do buraco negro (nunca encosta no anel); depois os painéis acendem em ordem.
    Item {
        id: abertura
        readonly property real fimX: hud.buracoX - hud.raio * 2.4
        x: hud.m
        width: fimX - hud.m
        height: hud.height
        visible: hud.bootT < hud.cfg.tempos.abertura && hud.frase !== ""
        readonly property real dig: hud.cfg.tempos.digitar
        // some enquanto os painéis acendem
        opacity: hud.clamp((hud.cfg.tempos.abertura - hud.bootT) / Math.max(0.1, hud.cfg.tempos.abertura - dig - 0.6), 0, 1)
        Rectangle {
            x: -hud.m; width: hud.width; height: hud.height
            color: hud.c.fundo
            opacity: 0.6 * hud.clamp(1 - (hud.bootT - abertura.dig) / 0.8, 0, 1)
        }
        Text {
            id: fraseTexto
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: hud.buracoY - hud.height / 2
            x: 24
            width: parent.width - 48
            horizontalAlignment: Text.AlignHCenter
            readonly property int n: Math.floor(hud.frase.length * hud.clamp(hud.bootT / abertura.dig, 0, 1))
            // o cursor em bloco acompanha a digitação e pisca devagar no fim
            text: hud.frase.slice(0, n) + (n < hud.frase.length || Math.floor(hud.bootT / 0.55) % 2 === 0 ? "▌" : " ")
            textFormat: Text.PlainText
            color: hud.c.destaque
            font.family: hud.mono; font.pixelSize: 21; font.weight: Font.DemiBold; font.letterSpacing: 3
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 14
        }
        Rectangle {
            anchors { top: fraseTexto.bottom; topMargin: 12; horizontalCenter: fraseTexto.horizontalCenter }
            width: Math.min(fraseTexto.width, fraseTexto.contentWidth) * hud.clamp(hud.bootT / abertura.dig, 0, 1)
            height: 1
            color: hud.c.acento
            opacity: 0.6
        }
    }

    // ------------------------------------------------------------------ scanlines (opcionais, paradas)
    Canvas {
        id: linhas
        anchors.fill: parent
        visible: hud.cfg.efeitos.scanlines === true
        opacity: hud.cfg.efeitos.scanlines_opacidade
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const g = getContext("2d");
            g.reset();
            g.fillStyle = "#000000";
            for (let y = 0; y < height; y += 3) g.fillRect(0, y, width, 1);
        }
    }

    Keys.onEscapePressed: event => { hud.esc(); event.accepted = true; }
}
