# Ultron

Agente pessoal em Java 27. Build com Maven Wrapper (`./mvnw`, sem instalar nada no sistema).
Dependências: Jackson 3 (JSON) e sqlite-jdbc.

## Rodar
1. Crie `~/.config/ultron/ultron.env` (fora do repositório):
   ```
   OPENROUTER_API_KEY=sk-or-...
   ULTRON_MODEL=openrouter/free      # opcional
   ULTRON_DB=/outro/caminho.db       # opcional
   ULTRON_PORTAS_TCP=3000 5173       # opcional: portas TCP a mais para a sandbox
   ```
2. `./ultron` (recompila sozinho quando o código muda). Com Wayland, a janela de conversa abre junto
   (clique na Marota no canto) e dá para conversar só por ela; o terminal fica como reserva.

Comandos (no terminal ou no campo da janela): `/sair`, `/memoria`, `/lembrar`, `/esquecer <n>`, `/refletir`, `/reflexoes [n]`,
`/reverter <n>`, `/limpar`, `/modelo <id>`.

## Memória
- Banco em `~/.local/share/ultron/ultron.db`.
- Toda fala fica em `messages`. A cada 8 mensagens novas (e ao sair), o modelo digere
  o trecho em memórias curtas (`gustavo`, `mundo`, `si`) na tabela `memories`.
- O prompt de sistema leva a identidade, as memórias e o fim da conversa anterior.
- A digestão não vê os eventos de ferramenta (pedido + aprovação/negativa) e descarta memórias sobre
  permissões, trava ou acordo (`Digest.aboutPermissions`): testar a trava não vira "preferência".

## Reflexão
De tempos em tempos ele relê as memórias e reescreve, em três parágrafos, o que pensa de Gustavo,
do mundo e de si (`mind/Reflection.java`). A versão em vigor entra no prompt logo depois da
identidade, declarada como subordinada a ela: muda tom e opiniões, não as regras.
- **Quando:** depois de uma digestão, se há 10+ memórias novas desde a última versão e passaram
  24h desde a última tentativa (falhas também contam, para não insistir contra o limite do plano).
  Uma requisição por reflexão. `/refletir` força uma agora.
- **Conteúdo:** só o que as memórias ensinaram de novo. A identidade não é enviada; frases que repetem
  5 palavras seguidas dela são cortadas, e um parágrafo que fica vazio vira "Ainda não sei o bastante".
  O prompt proíbe generalizar a partir de um episódio e manda admitir quando sabe pouco.
- **Histórico:** tabela `reflections`, só acrescenta. `/reflexoes` lista as versões e mostra a atual;
  `/reflexoes <n>` mostra uma; `/reverter <n>` grava uma cópia de `n` como versão nova (nada se apaga,
  e a reversão só é substituída quando surgirem memórias novas).
- **Limites:** a reflexão é texto num banco que as ferramentas não alcançam. Não escreve em
  `identity/ultron.md`, no código nem na Gate, que decide sem consultar o prompt. Cada parágrafo é
  achatado em uma linha e cortado em 800 caracteres, para não forjar títulos nem crescer.

## Ferramentas e trava
Ele pode `abrir_aplicativo`, `ler_arquivo` e `rodar_comando`, sempre pela classe
`tools/Gate.java`, que pede confirmação (`[s/N]`, padrão é negar) mostrando o comando exato.

As listas ficam em `tools/Policy.java`:
- **Credenciais (ocultas e recusadas no `ler_arquivo`):** `~/.ssh`, `~/.gnupg`, chaveiros
  (keyrings, kwallet), perfis de navegadores (inclusive Flatpak), tokens (`gh`, git, aws, npm,
  docker…), históricos de shell e `~/.config/ultron`. Também `~/.claude` (credenciais e conversas do
  Claude Code), `~/.config/Claude` (Claude Desktop: cookies e MCP com chaves), `~/.config/spotify`
  (autologin) e, em qualquer pasta de `~/.config` com cara de perfil Chromium/Electron (VS Code, Obsidian,
  Discord…), os cookies, Local Storage, IndexedDB, `Local State` e o `User/globalStorage` do VS Code, onde
  os segredos ficam cifrados com a chave fixa `v10` quando não há chaveiro. Apps Electron abertos pelo
  Ultron, por isso, abrem sem sessão. O `ler_arquivo` também recusa nomes
  com cara de segredo (`.env`, `*.pem`, `*.key`, `id_*`, `*token*`…).
- **Só leitura:** o projeto, a memória e o que executa sozinho (rc de shells, `~/.config/hypr`,
  autostart, systemd do usuário, `~/.local/bin`, `.desktop`, D-Bus services, gitconfig, noctalia).

Camadas:
- **Recusa sem perguntar:** texto que cite credenciais; rotas de fuga (`sudo`, `hyprctl`,
  `systemd-run`, D-Bus, `secret-tool`…); app que não tem atalho `.desktop`; terminais com argumentos.
- **Confirmação** com o comando exato.
- **Sandbox (bwrap + `native/ultron-cela`):** credenciais vazias, áreas só leitura, pastas mães montadas
  sobre si mesmas (não dá para renomear `~/.config` e recriar por fora), PIDs isolados, `--new-session`.
  - `/dev` mínimo: sem `uinput`, `input`, `hidraw`, câmera ou som. Apps recebem só a GPU (`/dev/dri`, `/dev/nvidia*`).
  - `XDG_RUNTIME_DIR` vazio: sem Hyprland, D-Bus, systemd `--user`, chaveiro, at-spi. Apps recebem só o
    áudio (`pulse/`) e um socket Wayland criado com `wp_security_context_v1`, pelo qual o Hyprland esconde
    teclado/mouse virtuais, input-method, captura de tela e layer-shell. Sem X11 (`DISPLAY` some).
  - Landlock (dentro do bwrap): conexão a sockets Unix por caminho só no áudio/Wayland e no DNS
    (`/run/systemd/resolve`); `docker.sock`, D-Bus do sistema, X11, attach de JVM (`/tmp/.java_pid*`), editores
    e qualquer socket na home ficam negados. Sockets abstratos e sinais só dentro da sandbox. `no_new_privs`.
  - TCP só nas portas 80, 443 e 53 (mais `ULTRON_PORTAS_TCP`): serviços em `localhost` (Claude Code, VS Code,
    kdeconnect, Spotify Connect) ficam fora de alcance. UDP não é afetado (DNS normal e HTTP/3 seguem).
    Servidores de desenvolvimento locais, git://, e-mail, IRC, portas fora do padrão e proxies locais precisam
    entrar em `ULTRON_PORTAS_TCP`. Como o filtro é por porta, um serviço local em 80/443 continuaria alcançável.
  - Sem o helper compilado (gcc, wayland-scanner, wayland-protocols; o `./ultron` compila), as ferramentas recusam rodar.
  - Variáveis com chave/token/segredo, o agente SSH e as que apontam para a sessão saem do ambiente.
- **Teste:** `testes/fugas.sh` tenta escapar das duas jaulas (sockets, dispositivos, sinais, Wayland), alcançar
  o painel real e ler o token dele (processos, ambiente, arquivos), e roda o teste do protocolo do painel
  (`testes/ultron/ui/Painel.java`). Falha se alguma porta abrir.
- **Depois do comando:** o que ele criou em caminho protegido que não existia (ex.: `~/.ssh`,
  `~/.zprofile`) é apagado e avisado.
- Cada ação fica registrada na memória como evento.

Efeitos colaterais esperados: comandos do Ultron não usam `ssh`/`gpg`, `git push` por SSH nem docker;
apps abertos por ele não usam D-Bus (sem notificações, sem falar com uma instância já aberta do mesmo app),
não rodam em X11 e apps Flatpak não abrem (o bwrap aninhado é barrado).

## A Mente na tela: a Marota
`interface/shell.qml` (Quickshell) com o mascote em `interface/Mascote.qml`. A Marota é uma carinha de
grafite, redonda e levemente achatada, com olhos, uma sobrancelha só e um sorriso de lado em âmbar. Tem volume de plástico fosco,
sombra macia e uma respiração lenta. Fica ancorada no canto e não anda pela tela.

![As seis expressões da Marota](mascote/figma/expressoes.png)

- **Estados:**
  - repouso: olhos semicerrados, boca mínima;
  - pensando: olhar para cima e de lado, boca ondulada;
  - falando: a boca abre e fecha com o nível da voz;
  - pedindo: olhos grandes, sobrancelha alta, boca em "o" redondo, anel âmbar em volta;
  - permitido: sorriso curto e piscada;
  - negado: sobrancelha franzida, boca para baixo, olhar desviado.

  "permitido" e "negado" são reações: duram 1,8 s e voltam sozinhas ao estado de fundo.
- **Só entradas:** o app passa o estado, a reação ao fim de um pedido e o nível da voz. O mascote cuida do
  resto: cada traço chega ao alvo em ~0,8 s, pisca sozinho em intervalos sorteados e respira sem parar. O app
  nunca anima direto.
- **Camadas** (o QtQuick3D não está instalado):
  - o corpo é um PNG renderizado no Blender, transparente e com sombra;
  - o anel âmbar do pedido é desenhado ao vivo, em âmbar puro, e entra em fade;
  - olhos, sobrancelha e boca são desenhados ao vivo (QtQuick.Shapes) com as mesmas fórmulas do desenho, com
    brilho âmbar e gotas de vidro.
- **`interface/mascote.json`:** geometria, cores, as 6 expressões e os tempos (transição, reação, piscada,
  respiração, suavização da boca). Recarrega ao salvar.
- **`interface/visual.json`:** o véu atrás do texto e o tempo da gaveta.
- **Arte e como regenerar:** em `mascote/` (SVG, Figma, `.blend`, renders), ver
  [mascote/README.md](mascote/README.md).

### A janela de conversa
A conversa em primeiro plano, com a Marota (120 px) no canto de baixo à esquerda, fora da coluna de texto.
Ela some enquanto a gaveta está aberta.
- **Topo:** nome, o estado (em repouso, pensando, falando, aguardando você) e três controles: voz, registro e
  "×".
- **Conversa:** histórico rolável; as suas falas à direita, as dele à esquerda com um fio que fica aceso
  enquanto a resposta chega em streaming (com cursor); ações de ferramenta em linha fina (▲ feita, ▽ negada);
  saídas de comando (`/memoria`, `/reflexoes`) em bloco monoespaçado; "pensando ·" enquanto ele pensa.
- **Campo de texto embaixo:** Enter envia, Shift+Enter quebra a linha, `/` mostra os comandos com descrição
  (clique ou Tab completa), Esc fecha a janela. Máximo de 8000 caracteres por mensagem (e 16 KB na linha).
  Com um pedido aberto, a janela abre sem foco no campo: ele só recebe o teclado se você clicar nele.
- **Ligada ao Java:** o que você digita entra no mesmo turno da conversa do terminal (Gate, Policy, jaulas,
  contador de requisições e memória iguais). A resposta chega em streaming, as ações aparecem como eventos e
  a saída dos comandos vem num bloco só. Mensagem mandada enquanto ele pensa aparece na hora e entra numa
  fila: é respondida depois, na ordem. Ao abrir, a janela recebe o histórico (o fim da conversa anterior e o
  que já foi dito nesta). O botão de voz vale como antes, lembrado no banco.
- **Pedido de permissão:** com a janela aberta, o cartão aparece sobre a conversa, logo acima do campo; com
  ela fechada, sobre o ícone, como antes. Os dois têm o motivo, o comando ou caminho completo, Permitir e Negar.
- **Registro numa gaveta** (botão do meio no topo): hoje (falas, permitidas, negadas), requisições ao modelo,
  modelo com "trocar" (preenche `/modelo `), memórias com "esquecer" em cada uma, reflexões com "ver" e
  "reverter", "lembrar agora", "refletir", "limpar conversa" e "encerrar o Ultron". O que apaga ou encerra
  pede um segundo clique ("apagar?", "voltar?", "encerrar?"). Todos os controles mandam o mesmo texto que você
  digitaria (`/esquecer 3`, `/lembrar`...), pelo mesmo caminho do campo.
- **O ícone:** a Marota com 88×88 no canto inferior direito; no pedido, ganha o anel âmbar.
  Clique esquerdo abre e fecha a janela; direito liga e desliga a voz. É uma camada `Top` sem teclado
  (`keyboardFocus: None`): não rouba foco e fica abaixo de janelas em tela cheia; só com um pedido aberto e a
  janela fechada ela sobe para `Overlay`. Isso eu não testei com uma janela em tela cheia.

**Segurança do campo de texto:** o campo só produz `{"t":"mensagem","texto":…}`, e no Java a mensagem só vai
para a fila da conversa: não há caminho dela até o pedido aberto. A única saída que responde a pedido é o
clique no cartão (só mouse, armado em 0,8 s, com o token). Só a conexão autenticada pode mandar mensagem. Texto que vem do modelo, de arquivos ou de
comandos é mostrado como texto puro (`PlainText`, inclusive nos números da gaveta): nada vira HTML, link ou ação.
O roteiro da demonstração confere isso:
- com um pedido aberto e armado, digitar e dar Enter em `{"t":"resposta","id":…,"permitir":true}`,
  "Permitir", "sim" e o mesmo com quebra de linha ou U+2028 nunca gera uma resposta;
- cada texto sai como uma única linha de mensagem, intacta;
- branco e textos longos demais não saem; Shift+Enter não envia;
- `<b>`, `<a href>`, `<img onerror>`, `<script>` e markdown aparecem como letras.

### O HUD (a janela padrão)
Uma janela de painel de controle, 1200×760, mesma classe `ultron`, em dois temas (`tema` no `hud.json`):
`vermelho` (o padrão: vermelho, prata e chumbo sobre preto frio) e `ambar` (fósforo âmbar sobre preto-quente).
É a janela do `./ultron`; `ULTRON_HUD=0 ./ultron` volta para a janela de cima. Sem o Java,
`testes/hud-demo.py`. Tudo original, nada copiado de outro projeto.
- **Topo:** ULTRON, estado (REPOUSO, PENSANDO, FALANDO, PEDINDO; PERMITIDO/NEGADO por um instante), CPU e RAM
  do sistema (de `/proc/stat` e `/proc/meminfo`, só leitura, uma vez por segundo), tempo ligado, relógio e ×.
- **Esquerda:** o lugar da Marota (120 px, vazio por enquanto), requisições de hoje (x/50, com barra), voz
  (clique liga e desliga; forma de onda do `voz_envelope`) e o modelo.
- **Centro:** a conversa em mono, com prefixos discretos (`você ›`, `ultron ›`, `ação ›`, `sistema ›`) e a
  resposta em streaming. Com pedido aberto, a conversa recua e o cartão vira o painel central.
- **Direita, CONTENÇÃO:** jaulas (comando, aplicativo, áudio), o indicador do pedido (nenhum, aguardando com
  contagem, permitido ou negado), as últimas ações com hora e os números do dia.
- **Rodapé:** `ultron>` com cursor em bloco, Enter envia, Shift+Enter quebra, `/` sugere comandos, Esc fecha.
- **Cartão de permissão:** a mesma lógica de sempre. Botões só de mouse, apagados enquanto armam (0,8 s, com
  uma linha que enche), 60 s sem resposta = negado, nada digitado decide.
- **Papéis de cor fixos nos dois temas** (`papeis` no `hud.json`): âmbar = pedindo (o cartão, o indicador e o
  anel puxam para o âmbar), verde = permitido (com ✓), vermelho = negado, sempre com ✕, a janela inteira
  escurecendo (`paineis.escurecer_negado`, 0,55) e o anel se apagando; por cima do escuro só ficam a moldura da
  janela e o indicador do pedido, no vermelho do negado. Negado nunca depende só da cor. No tema vermelho o
  negado é um vermelho mais vivo (`#ff2b3a`, 4,8:1 no chumbo; `temas.vermelho.papeis`), para não se confundir
  com o vermelho da identidade (bordas, rótulos, barras). Nas
  últimas ações: ✓ permitida, ✕ negada, ⊘ barrada (a trava recusou sem perguntar).
- **Contraste:** todo texto que precisa ser lido tem ≥ 4,5:1 sobre o painel (o secundário do âmbar subiu para
  `#b87a1e`, 5,4:1). No vermelho, o texto é prata (`#d7dade`, 12,8:1; secundário `#8a9099`, 5,6:1); o vermelho
  `#e8353a` ficou só no desenho (anel, linhas, colchetes), porque dá 4,3:1 no chumbo; rótulos em vermelho usam
  `#ee4a4f` (4,9:1).
- **Fundo:** um buraco negro em shader (`interface/shaders/`, GLSL compilado com o `qsb` do Qt já instalado:
  `interface/shaders/compilar.sh`). Disco preto, anel fino com miolo branco-âmbar e um halo de lente,
  filamentos de fumaça (fbm) curvando em volta e estrelas raras; nada cortando o anel. No tema vermelho o anel
  brilha um pouco mais (`brilho_anel`, 1,4), para não ficar apagado na abertura.
  Fica no vão entre a conversa e a CONTENÇÃO, então o texto nunca passa por cima do anel. Os painéis são
  ~84 % opacos. Por estado: repouso apagado e lento; pensando gira mais e respira; falando pulsa com a voz;
  pedindo acende; permitido abre o anel; negado apaga rápido. Transições de
  ~0,8 s, sem tremor.
- **Abertura:** uma frase de boas-vindas sorteada de `abertura.frases` no `hud.json` (edite à vontade), em caixa
  alta, digitada em ~1,7 s à esquerda do buraco negro (nunca encosta no anel); depois os painéis acendem em
  ordem. O status das jaulas fica só no painel CONTENÇÃO.
- **`interface/hud.json`** (recarrega ao salvar): cores, tamanho de fonte (mínimo 13 px), opacidade e
  colchetes dos painéis, grade, scanlines (liga/desliga), tempos, limite diário de requisições, e o fundo:
  modo `vivo`, `estatico` (a fumaça para e fica em cache; só o anel pulsa) ou `desligado`, `monocromatico`
  (branco/cinza), fps (24, e 6 em repouso), resolução (0,5 = meia), posição, raio e intensidades,
  mais os alvos de cada estado.
- **Desempenho:** o fundo é desenhado em meia resolução; tudo anda por um relógio só, a 24 quadros por segundo
  quando algo muda e 6 em repouso (o giro é lento: a 6 fps não se vê degrau), e para com a janela escondida.
  Sem animações livres; a onda da voz, em silêncio, não remexe as barras. Medido com a janela aberta e parada
  (`testes/interface-demo.py --cpu 25`, três vezes cada): vermelho 2,0 a 2,6 %, âmbar 1,9 a 2,0 % de um núcleo
  (a 12 fps em repouso dava 4 a 5 %, e o número varia ±1 ponto com o resto da área de trabalho).
- **Fonte:** JetBrains Mono (OFL) dentro do projeto, em `interface/fonts/` com a licença; nada instalado.
- **Jaulas no painel:** ao iniciar, o Java roda `true` dentro de cada jaula (comando, aplicativo, áudio) pelo
  mesmo caminho das ferramentas (`Gate.check`; comando do próprio Ultron, sem pedir permissão, fora do alcance
  do modelo). ATIVA só se ela subiu e rodou; senão FALHOU, e o terminal avisa. Antes do teste: "—".
- **Ações:** o Java manda `acoes[].estado` = permitida, negada (Gustavo negou, não respondeu ou o painel fechou)
  ou barrada (`Registro.estado`).
- **Voz:** a onda só se mexe com áudio tocando; quando o estado sai de "falando" (fala terminada ou
  interrompida) ou a voz é desligada, ela zera na hora, mesmo com envelope sobrando.
- **Testes:** `testes/interface-demo.py --roteiro <pasta>` roda o roteiro da janela no HUD (com
  `ULTRON_HUD=0`, na janela anterior): Enter nunca aprova, texto hostil vira letras, foco, tamanho no Hyprland.
  `testes/hud-demo.py <pasta>` gera, para cada tema, as fotos por estado, `hud.mp4` e `abertura.mp4` (com
  `--gifs`, um GIF por estado) e `comparar-<estado>.png` com os dois temas lado a lado, fora da tela e em tempo
  simulado (na GPU, com `QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl`).

### No Hyprland, sem tocar na sua configuração
Testado no Hyprland 0.57.2 abrindo e fechando a janela de verdade:
- **app-id `ultron`** (`//@ pragma AppId ultron` no `shell.qml`) e título "Ultron";
- **tamanho fixo 980×720** (mínimo = máximo): o Hyprland trata como janela de tamanho fixo e, sem regra
  nenhuma, abre flutuante e centralizada na área útil (descontada a barra do noctalia), fora do mosaico;
- **foco:** ao abrir, a janela fica ativa e o cursor já está no campo de texto (menos com pedido aberto); ao fechar (Esc, "×" ou clique no
  ícone), o foco volta para a janela em que você estava (conferido com `hyprctl activewindow`);
- reabrir repete tudo isso.

Não é preciso regra. Se quiser tirar a borda e fixar o tamanho mesmo se o Quickshell mudar, cole no fim do
`~/.config/hypr/hyprland.lua`, junto das outras `hl.window_rule`. Não apliquei esta regra; os nomes seguem o
formato do seu arquivo:
```lua
-- Ultron: a janela de conversa (já abre flutuante, 980×720 e centralizada sem esta regra)
hl.window_rule({
    name  = "ultron-conversa",
    match = { class = "^ultron$" },

    float       = true,
    size        = "980 720",
    center      = true,
    border_size = 0,
    rounding    = 14,
})
```

### Demonstração e testes
- `testes/interface-demo.py`: conversa interativa na janela, sem o Java e sem o modelo (não gasta requisição).
  As respostas são de mentira e dizem isso. "rode ls" abre um pedido de verdade no cartão; `/memoria` e
  `/reflexoes` leem o banco real só para leitura; os comandos que mudam algo só avisam. `/sair` fecha.
- `testes/interface-demo.py --roteiro <pasta>`: roteiro automático que salva um retrato de cada tela e roda os
  testes do campo de texto, da janela no Hyprland e do foco. Sai com erro se algo falhar.
- `testes/interface-demo.py --cpu [s]`: mede a CPU do `qs` em repouso.
- Só a demonstração liga `ULTRON_MENTE_TESTE=1`, que deixa ela digitar no campo pelo mesmo caminho do Enter;
  o Java nunca define essa variável, e sem ela a mensagem `teste` é ignorada.
- `--filme <pasta>` (ou `ULTRON_MENTE_FILME`) salva quadros a cada 100 ms e monta um GIF por estado. A
  demonstração manda um envelope de voz de mentira enquanto "fala", para a boca da Marota mexer.
- `testes/fugas.sh` também roda `testes/ultron/ui/Conversa.java` (34 verificações): o teto da linha (16 KB,
  1 MB sem cair), só a conexão autenticada conversa, mensagem do chat nunca resolve pedido (nem "sim", nem um
  `resposta` dentro do texto), a fila em ordem, a resposta do terminal que não entra na fila, a queda da
  janela (pedido negado, aviso uma vez só, conversa e pedidos seguem no terminal, histórico preservado) e o
  fim quando não sobra terminal nem janela.
- `testes/mascote-demo.py <pasta>`: as 6 expressões numa foto, o ciclo de estados em `ciclo.mp4` e `ciclo.gif`
  (fora da tela, em tempo simulado), e a CPU da Marota parada contra uma janela vazia. `--cpu` só mede.

### Como está ligado ao Java
- **Instância separada** (`qs -p interface`): não mexe no noctalia nem no `hyprland.lua`. O `./ultron` abre a
  interface ao iniciar e ela fecha junto; `ULTRON_OVERLAY=0` desliga, e o terminal segue igual.
- **Uma fila só** (`ultron.ui.Entradas`): linhas do terminal e mensagens da janela entram na mesma fila e são
  processadas uma de cada vez, em ordem. Só ela lê o terminal; enquanto um pedido espera resposta no terminal
  (sem painel), a próxima linha do terminal vai para o pedido, e mensagem da janela continua indo para a fila.
  O terminal mostra tudo, inclusive o que veio da janela (marcado `· janela`).
- **Terminal como reserva:** se a janela não se conecta em 10 s ou cai, o terminal avisa uma vez
  (`[a janela caiu: a conversa segue aqui no terminal]`) e a conversa continua nele, com o mesmo histórico e
  a mesma memória; pedidos voltam a ser decididos no terminal (`s`/`sim`). Pedido aberto no momento da queda
  conta como negado. Sem terminal (lançado sem console), o Ultron segue pela janela e encerra quando ela cai.
  `/sair` funciona dos dois lados.
- **Protocolo:** `$XDG_RUNTIME_DIR/ultron/mente.sock` (pasta 0700, socket 0600), JSON por linha: `ola`
  (token), `estado`, `dados`, `pedido`, `resposta`, `fim_pedido`, `passagem`, `voz`. O `fim_pedido` traz
  `"permitido": true|false`, e é por ele que a Marota escolhe a reação ("permitido" ou "negado"). Com a voz
  ligada, quando o áudio começa o Java manda `voz_envelope` (`{"passo_ms":40,"niveis":[0..1,…]}`): o RMS do
  WAV a cada 40 ms, normalizado pelo pico da fala. A interface toca esses números no próprio relógio, e a boca
  abre e fecha com o áudio. São só números; se o cálculo falhar, a fala segue e a boca fica parada. A conversa na janela
  usa `msg` (`quem`: voce, ultron, sistema, evento; `vivo` enquanto chega), `trecho`, `fim_msg`, `historico`
  (enviado logo depois do `ola`) e `limpar`, do Java, e `mensagem` (`texto`, até 8000 caracteres), da janela.
  Uma linha vinda da janela pode ter até 16 KB; acima disso é descartada sem ser guardada, a janela recebe
  "mensagem grande demais: recusada" e a conexão continua.
- **Quem pode aprovar:** só a conexão que apresentar o token da sessão (256 bits, gerado a cada execução,
  passado só no ambiente do `qs`; nunca em argumentos ou arquivos). Uma conexão autenticada por vez; resposta
  vale só para o pedido aberto. Sem resposta em 60 s, interface fechada, erro ou resposta malformada: negado.
  Nada que o Ultron executa alcança o socket (runtime vazio + Landlock), lê o token (PIDs isolados) ou clica
  (sem `uinput`, sem Wayland nos comandos, sem mouse/teclado virtual nos apps).
- **Custo:** a Marota redesenha o rosto só quando ele muda (transição, piscada, fala); parada, só a
  respiração (um transform) avança, a 10 Hz. Medido em repouso, em % de um núcleo: ~1,6% só com o ícone,
  ~1,9% com a janela aberta e ~1,4% com a gaveta aberta.

## Voz
TTS local, sem rede e sem gastar requisições: Piper com a voz `pt_BR-faber-medium` (a mais grave e natural das
comparadas), tratada pelo `ffmpeg` do sistema. `voz/falar.py` lê o texto, sintetiza oração a oração com as
pausas do perfil e aplica tom, graves, brilho, ressonância metálica (pente curto), flanger lento, reverb curto e
limitador. **Todos os valores ficam em `voz/voz.json`** (perfis A, B e C; `"perfil"` escolhe o que vale).
`testes/voz-amostras.py <pasta> ["frase"] [--tocar]` gera um WAV de cada perfil para comparar.

**Na conversa:** com a voz ligada, cada resposta do Ultron é falada no perfil `"B"` (ressonante). Enquanto ele
escreve no terminal, a interface fica em "pensando"; "falando" começa quando o áudio começa e termina junto com
ele, com o texto aparecendo no ritmo da fala. Uma fala nova interrompe a anterior, e uma mensagem sua também.
Se a síntese ou o áudio falhar, o texto aparece normalmente e o erro vai para `~/.local/share/ultron/voz.log`.
Sem o `.venv` instalado, nada muda: só texto.

**O que ele fala:** só o texto das respostas dele. Resultado de ferramenta (arquivo lido, saída de comando) nunca
chega à voz, e mesmo na resposta ficam de fora blocos de código, citações (`>`) e trechos recuados, onde costuma ir
conteúdo copiado de arquivo; endereços viram "um endereço". Respostas longas: fala até ~1500 caracteres, cortando
num fim de frase.

**Silenciar:** a voz começa desligada. Liga e desliga no botão "voz" da janela ou com o clique direito no ícone
(um ponto no canto do ícone indica voz ligada). A escolha fica guardada no banco (`meta`, chave `voz`) e volta na
próxima vez; ao conectar, o Java manda `{"t":"voz","ligada":…}` para a interface, e o botão manda o mesmo de volta
(só o cliente com o token muda a escolha, e só com booleano). Desligar no meio de uma fala corta o áudio na hora
e mostra o texto inteiro. Sem interface não há voz, porque não haveria como silenciar.

**Jaulas:** a síntese (`voz/falar.py`, texto pela entrada padrão) roda na jaula de comandos: sem sessão gráfica,
TCP só 80/443/53, o projeto só leitura. O áudio (`paplay`) toca numa jaula só de áudio: o socket do `pulse` e
mais nada, sem GPU, sem Wayland e sem TCP nenhum. Nenhuma regra mudou. `testes/fugas.sh` passa a sonda também
nessa jaula e roda a voz de ponta a ponta em volume zero (`testes/ultron/ui/VozTeste.java`).

Na demonstração, `testes/interface-demo.py --voz [--perfil X]` sintetiza a fala antes e, com a voz ligada
(`ULTRON_VOZ=1` começa ligada), toca o áudio junto com o estado "falando".

### O que baixar (nada vai para o sistema: tudo fica na pasta do projeto, fora do git)
O ambiente Python fica em `.venv/` e os modelos em `voz/modelos/` (os dois no `.gitignore`):
```
uv venv .venv --python /usr/bin/python3
UV_NO_CACHE=1 uv pip install --python .venv/bin/python piper-tts==1.9.0
mkdir -p voz/modelos/piper
H=https://huggingface.co/rhasspy/piper-voices/resolve/main/pt/pt_BR/faber/medium
curl -fL -o voz/modelos/piper/pt_BR-faber-medium.onnx      $H/pt_BR-faber-medium.onnx       # 60 MB
curl -fL -o voz/modelos/piper/pt_BR-faber-medium.onnx.json $H/pt_BR-faber-medium.onnx.json
```
SHA-256 conferidos: `pt_BR-faber-medium.onnx` 75e913eb463db0b6ac7ddf68d3e4c9ac19ace36dc3b710a81039b448352b8ffc,
`pt_BR-faber-medium.onnx.json` 6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261.
Fontes: pacote [`piper-tts`](https://pypi.org/project/piper-tts/) no PyPI (traz o `onnxruntime`) e vozes do
repositório [rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices) no Hugging Face.

Opcional, para comparar: o Kokoro (`kokoro-onnx==0.6.1` no PyPI; `kokoro-v1.0.onnx` e `voices-v1.0.bin` das
[releases do kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0), em
`voz/modelos/kokoro/`). `voz/falar.py` usa o Kokoro com `"motor": "kokoro"` e `"voz": "pm_alex"`.

A personalidade mora em `identity/ultron.md`.
