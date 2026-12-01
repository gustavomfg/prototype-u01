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
2. `./ultron` (recompila sozinho quando o código muda)

Comandos: `/sair`, `/memoria`, `/lembrar`, `/esquecer <n>`, `/refletir`, `/reflexoes [n]`,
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

## A Mente na tela
Um painel no canto inferior direito (Quickshell, `overlay/shell.qml`), na direção visual "C · Mente":
filamentos neurais em osso (`#e9dcc9`) sobre `#0d070c`, fonte Archivo (OFL, em `overlay/fonts/`), estados
repouso, pensando, falando e pedindo permissão (âmbar `#ffb020`). Os ramos crescem com as memórias (até 100).
- É uma instância separada (`qs -p overlay`): não mexe no noctalia nem no `hyprland.lua`. O `./ultron` abre o
  painel ao iniciar e ele fecha junto; `ULTRON_OVERLAY=0` desliga. Não recebe cliques nem teclado.
- O Java fala com ele por `$XDG_RUNTIME_DIR/ultron/mente.sock` (pasta 0700, socket 0600), JSON por linha.
  As sandboxes não enxergam essa pasta e o Landlock negaria a conexão de qualquer jeito.
- **Pedidos de permissão:** com o painel aberto, a decisão sai dos botões Permitir e Negar, que mostram o
  motivo e o comando ou caminho completo (o terminal mostra o mesmo pedido e o resultado). Só o mouse decide;
  os botões armam depois de 0,8 s; enquanto há pedido, o painel sobe para a camada `Overlay` (acima de tela
  cheia) e só o cartão recebe cliques. Sem resposta em 60 s, painel fechado, erro ou resposta malformada:
  negado. Sem painel, o terminal pergunta como antes.
- **Quem pode aprovar:** só a conexão que apresentar o token da sessão (256 bits, gerado a cada execução,
  passado só no ambiente do `qs`; nunca em argumentos ou arquivos). Um painel autenticado por vez; resposta vale
  só para o pedido aberto. Nada que o Ultron executa alcança o socket (runtime vazio + Landlock), lê o token
  (PIDs isolados) ou clica (sem `uinput`, sem Wayland nos comandos, sem mouse/teclado virtual nos apps).
- Custo: árvore pintada uma vez, balanço na GPU, impulsos a 30 fps (10 em repouso): ~2% de CPU parado.
- `testes/mente-demo.py` passa pelos estados sem o Java; com `ULTRON_MENTE_RETRATO=<pasta>` salva um PNG de cada.

## A Contenção (protótipo da nova interface)
`interface/` substitui o painel acima quando for ligada ao Java; por enquanto roda só em demonstração.
Um campo de feixes neurais (shader em `interface/shaders/campo.frag`) preso num lacre: em repouso, fluxo
lento; pensando, sinais rápidos, nós de decisão acesos e a parede tremendo; falando, ondas do centro; no
pedido, o fluxo vira funil para um ponto da parede, que abre em âmbar; ao permitir, um feixe atravessa.
- Ícone de 96×96 no canto (só ele recebe cliques; balão curto com o fim da fala) e janela normal ao clicar.
- O cartão do pedido mantém as regras do painel; a janela nunca tem botões.
- O registro da janela mostra só dados reais: modelo, memórias, reflexão, falas e permissões do dia,
  requisições ao modelo hoje (contadas pelo programa em `requests`, por conversa, memória e reflexão) e
  últimas ações.
- Contraste: em repouso o campo fica apagado e a parede é um fio; ela só engrossa e acende sob pressão.
- CPU medida: ~1,8% em repouso só com o ícone, ~2% com a janela, ~4% pensando com a janela.
- `testes/interface-demo.py [--janela] [--retratos <pasta>]`: passa pelos estados sem o Java e sem o
  modelo, com dados lidos do banco real só para leitura. `interface/shaders/build.sh` recompila o shader.

A personalidade mora em `identity/ultron.md`.
