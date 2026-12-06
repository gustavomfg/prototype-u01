// Palco da Marota: mostra o componente de verdade (interface/Mascote.qml) para fotos e filme.
// Usado por testes/mascote-demo.py, que monta uma pasta temporária com este arquivo, Mascote.qml, mascote.json
// e interface/mascote/ (o Quickshell só carrega componentes de dentro da própria pasta). O Ultron não carrega isto.
//   MAROTA_MODO=ciclo       → um mascote grande passando pelos estados; salva quadros a 20 por segundo
//   MAROTA_MODO=expressoes  → as 6 expressões lado a lado; salva uma foto
//   MAROTA_MODO=parado      → uma Marota de 88 px em repouso, no tamanho do ícone (para medir a CPU)
//   MAROTA_MODO=vazio       → a mesma janela sem a Marota (a base da medida)
//   MAROTA_QUADROS=<pasta>  → onde salvar
// O palco só mexe nas entradas (estado, reacao, nivel), como o app.
import QtQuick
import Quickshell

ShellRoot {
    id: root
    readonly property string modo: Quickshell.env("MAROTA_MODO") ?? "ciclo"
    readonly property string pasta: Quickshell.env("MAROTA_QUADROS") ?? ""
    readonly property color fundo: "#3b4150"   // um papel de parede médio: mostra a sombra e o brilho

    FloatingWindow {
        visible: root.modo === "expressoes"
        implicitWidth: 3 * 300
        implicitHeight: 2 * 330
        minimumSize: Qt.size(900, 660)
        maximumSize: Qt.size(900, 660)
        color: root.fundo
        Item {
            id: grade
            anchors.fill: parent
            Rectangle { anchors.fill: parent; color: root.fundo }
            Grid {
                anchors.centerIn: parent
                columns: 3
                Repeater {
                    model: ["repouso", "pensando", "falando", "pedindo", "permitido", "negado"]
                    Item {
                        required property string modelData
                        width: 300; height: 330
                        Mascote {
                            id: mm
                            width: 240; height: 240
                            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 24 }
                            estado: modelData === "permitido" || modelData === "negado" ? "repouso" : modelData
                            nivel: modelData === "falando" ? 0.45 : 0
                            Timer { running: true; interval: 200; onTriggered: if (modelData === "permitido" || modelData === "negado") mm.reacao = modelData }
                        }
                        Text {
                            text: modelData
                            color: "#c7ccc2"
                            font.family: "JetBrains Mono"; font.pixelSize: 17
                            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 26 }
                        }
                    }
                }
            }
            Timer {
                running: root.modo === "expressoes"
                interval: 1500
                onTriggered: grade.grabToImage(r => { r.saveToFile(root.pasta + "/expressoes.png"); Qt.quit(); })
            }
        }
    }

    FloatingWindow {
        visible: root.modo === "ciclo"
        implicitWidth: 480
        implicitHeight: 480
        minimumSize: Qt.size(480, 480)
        maximumSize: Qt.size(480, 480)
        color: root.fundo
        Item {
            id: palco
            anchors.fill: parent
            Rectangle { anchors.fill: parent; color: root.fundo }
            // roteiro: [início em s, estado, reação, legenda]
            readonly property var roteiro: [
                [0.0,  "repouso",  "",          "repouso"],
                [3.5,  "pensando", "",          "pensando"],
                [7.0,  "falando",  "",          "falando (boca segue a voz)"],
                [12.0, "pedindo",  "",          "pedindo"],
                [15.5, "repouso",  "permitido", "permitido → volta ao repouso"],
                [19.5, "pedindo",  "",          "pedindo"],
                [22.5, "repouso",  "negado",    "negado → volta ao repouso"],
                [26.5, "",         "",          ""]
            ]
            property int passo: -1
            property string legenda: ""
            Mascote {
                id: marota
                width: 300; height: 300
                anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 56 }
            }
            Text {
                text: palco.legenda
                color: "#c7ccc2"
                font.family: "JetBrains Mono"; font.pixelSize: 18
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 34 }
            }
            Rectangle { id: cutuca; width: 1; height: 1; color: "white"; opacity: 0.01 }
            // Filma em tempo simulado: cada quadro avança 50 ms no relógio da Marota e só depois do quadro
            // salvo vem o próximo. Assim o filme sai certo mesmo se o compositor segurar os quadros da janela.
            property real t: 0
            property int quadro: 0
            function proximo() {
                const r = palco.roteiro;
                while (palco.passo + 1 < r.length && palco.t >= r[palco.passo + 1][0]) {
                    palco.passo++;
                    const p = r[palco.passo];
                    if (p[1] === "") { Qt.quit(); return; }
                    marota.reacao = "";
                    marota.estado = p[1];
                    marota.reacao = p[2];
                    palco.legenda = p[3];
                }
                // voz de mentira: sílabas de ~180 ms com pausas, como o envelope que o Java vai mandar
                const t = palco.t;
                if (marota.estado === "falando") {
                    const s = Math.sin(t * 2 * Math.PI / 0.36) * 0.5 + 0.5;
                    const frase = Math.sin(t * 2 * Math.PI / 2.3) > -0.55 ? 1 : 0;
                    marota.nivel = frase * s * (0.55 + 0.45 * Math.abs(Math.sin(t * 7.3)));
                } else marota.nivel = 0;
                marota.relogio = t;
                marota.step();
                cutuca.opacity = cutuca.opacity > 0.015 ? 0.01 : 0.02;   // o grab espera um quadro novo
                const n = String(palco.quadro++).padStart(5, "0");
                palco.grabToImage(img => {
                    img.saveToFile(root.pasta + "/q" + n + ".png");
                    palco.t += 0.05;
                    Qt.callLater(palco.proximo);
                });
            }
            Timer { running: root.modo === "ciclo"; interval: 600; onTriggered: palco.proximo() }   // depois do mascote.json
        }
    }

    FloatingWindow {
        visible: root.modo === "parado" || root.modo === "vazio"
        implicitWidth: 160
        implicitHeight: 160
        minimumSize: Qt.size(160, 160)
        maximumSize: Qt.size(160, 160)
        color: root.fundo
        Mascote { width: 88; height: 88; anchors.centerIn: parent; visible: root.modo === "parado" }
    }
}
