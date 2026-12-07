// Palco do HUD: mostra o componente de verdade (interface/Hud.qml) para fotos, filme e medida de CPU.
// Usado por testes/hud-demo.py, que monta uma pasta temporária com este arquivo e cópias de Hud.qml, hud.json,
// fonts/ e shaders/ (o Quickshell só carrega componentes de dentro da própria pasta). O Ultron não carrega isto.
//   HUD_MODO=filme   → passa pelo roteiro em tempo simulado (20 quadros/s) e salva cada quadro em HUD_QUADROS
//   HUD_MODO=parado  → a janela aberta em repouso, relógio real (para medir a CPU)
// O palco só mexe nas entradas do HUD, como o shell.qml faz com o que chega do Java.
import QtQuick
import Quickshell

ShellRoot {
    id: root
    readonly property string modo: Quickshell.env("HUD_MODO") ?? "filme"
    readonly property string pasta: Quickshell.env("HUD_QUADROS") ?? ""

    ListModel { id: chat }

    FloatingWindow {
        implicitWidth: 1200
        implicitHeight: 760
        minimumSize: Qt.size(1200, 760)
        maximumSize: Qt.size(1200, 760)
        color: "#0d0c0a"

        Hud {
            id: hud
            anchors.fill: parent
            chat: chat
            ligado: true
            sistema: root.modo !== "filme"
            relogio: root.modo === "filme" ? palco.t : -1
            cpu: root.modo === "filme" ? 7 + 3 * Math.sin(palco.t * 0.7) : -1
            ram: root.modo === "filme" ? 41 : -1
            voz: true
            dados: palco.dados
            enviar: function (t) { return true; }
            fraseFixa: Quickshell.env("HUD_FRASE") ?? "BEM-VINDO DE VOLTA. EU ESTAVA ESPERANDO."
        }
    }

    QtObject {
        id: palco
        property real t: 0
        property int quadro: 0
        property int passo: 0
        property var dados: ({
            t: "dados", modelo: "anthropic/claude-sonnet-5.5",
            requisicoes: { total: 17, conversa: 14, "memória": 2, "reflexão": 1 },
            hoje: { falas: 9, permitidas: 3, negadas: 1 },
            jaulas: [
                { nome: "COMANDO", desc: "sandbox · landlock", ok: true },
                { nome: "APLICATIVO", desc: "sandbox · wayland restrito", ok: true },
                { nome: "ÁUDIO", desc: "voz local · sem rede", ok: true }
            ],
            acoes: [
                { hora: "13:58", texto: "ler_arquivo README.md", estado: "permitida" },
                { hora: "13:41", texto: "rodar_comando curl exemplo.com", estado: "barrada" },
                { hora: "13:12", texto: "abrir_aplicativo spotify", estado: "negada" },
                { hora: "12:55", texto: "rodar_comando git status", estado: "permitida" }
            ]
        })
        property string fala: ""
        property int falaId: -1
        property real falaInicio: 0
        property real falaVel: 0.09

        function msg(quem, texto, vivo) {
            chat.append({ mid: chat.count + 1, who: quem, text: texto, live: vivo === true });
            return chat.count - 1;
        }
        function falar(texto) { fala = texto; falaId = msg("ultron", "", true); falaInicio = t; hud.estado = "falando"; }
        function acao(hora, texto, estado) {
            const d = Object.assign({}, dados);
            d.acoes = [{ hora: hora, texto: texto, estado: estado }].concat(dados.acoes).slice(0, 7);
            if (estado === "permitida") d.hoje = Object.assign({}, d.hoje, { permitidas: d.hoje.permitidas + 1 });
            else d.hoje = Object.assign({}, d.hoje, { negadas: d.hoje.negadas + 1 });
            dados = d;
        }
        function veredito(v) { hud.veredito = ""; hud.veredito = v; }

        // [segundo, ação]
        readonly property var roteiro: [
            [0.0, () => {
                msg("voce", "Bom dia. O que ficou pendente ontem?");
                msg("ultron", "Ficou a ligação da janela com o Java. Já está feita: a conversa passa pela mesma fila do terminal, e a trava não mudou.");
                msg("evento", "✓ ler_arquivo README.md");
                hud.aberto = true;
            }],
            [6.0, () => { msg("voce", "Rode ls na minha pasta de projetos."); hud.estado = "pensando"; }],
            [9.5, () => falar("Para isso preciso rodar um comando na sua pasta. Peço antes, como sempre.")],
            [14.0, () => {
                hud.estado = "pedindo";
                hud.pedido = { id: 1, ferramenta: "rodar_comando", motivo: "Listar a sua pasta de projetos, como você pediu.",
                               exato: ["$ ls -la ~/Documentos/projetos", "em: /home/g",
                                       "sandbox: credenciais ocultas; sem sessão gráfica; TCP só 80/443/53; limite 60 s"] };
            }],
            [14.8, () => hud.armado = true],
            [18.5, () => {
                hud.pedido = null; hud.armado = false; hud.estado = "repouso";
                veredito("permitido");
                msg("evento", "✓ rodar_comando ls -la ~/Documentos/projetos → 4 pastas");
                acao("14:06", "rodar_comando ls -la", "permitida");
            }],
            [20.6, () => falar("Pronto: ultron, marota, notas e site. Quer que eu abra alguma?")],
            [23.8, () => { hud.estado = "repouso"; msg("voce", "Abre o Firefox."); }],
            [24.5, () => {
                hud.estado = "pedindo";
                hud.pedido = { id: 2, ferramenta: "abrir_aplicativo", motivo: "Abrir o Firefox, como você pediu.",
                               exato: ["$ firefox", "sandbox: credenciais ocultas; só GPU, áudio e Wayland restrito; TCP só 80/443/53"] };
            }],
            [25.3, () => hud.armado = true],
            [27.5, () => {
                hud.pedido = null; hud.armado = false; hud.estado = "repouso";
                veredito("negado");
                msg("evento", "✕ abrir_aplicativo firefox · negado");
                acao("14:07", "abrir_aplicativo firefox", "negada");
            }],
            [31.5, null]
        ]

        function aplicar() {
            while (passo < roteiro.length && t >= roteiro[passo][0]) {
                const f = roteiro[passo][1];
                passo++;
                if (f === null) { Qt.quit(); return false; }
                f();
            }
            // a fala chega palavra a palavra; a "voz" é um envelope de mentira (sílabas de ~180 ms)
            if (falaId >= 0) {
                const palavras = fala.split(" ");
                const n = Math.min(palavras.length, Math.floor((t - falaInicio) / falaVel / 3));
                chat.setProperty(falaId, "text", palavras.slice(0, n).join(" "));
                if (n >= palavras.length && t - falaInicio > palavras.length * falaVel * 3 + 0.6) {
                    chat.setProperty(falaId, "live", false);
                    falaId = -1;
                    hud.estado = "repouso";
                }
            }
            if (hud.estado === "falando") {
                const s = Math.sin(t * 2 * Math.PI / 0.36) * 0.5 + 0.5;
                const frase = Math.sin(t * 2 * Math.PI / 2.3) > -0.55 ? 1 : 0;
                hud.nivel = frase * s * (0.55 + 0.45 * Math.abs(Math.sin(t * 7.3)));
            } else hud.nivel = 0;
            return true;
        }
    }

    // Filma em tempo simulado: cada quadro avança 50 ms no relógio do HUD e só depois do quadro salvo vem o
    // próximo. Assim o filme sai certo mesmo fora da tela.
    Timer {
        id: filmar
        interval: 30
        running: root.modo === "filme"
        onTriggered: {
            if (!palco.aplicar()) return;
            hud.grabToImage(r => {
                r.saveToFile(root.pasta + "/q" + String(palco.quadro++).padStart(5, "0") + ".png");
                palco.t += 0.05;
                filmar.restart();
            });
        }
    }
    Timer {      // medida de CPU: a janela aberta e parada em repouso
        running: root.modo === "parado"
        interval: 50
        onTriggered: { palco.aplicar(); hud.aberto = true; }
    }
}
