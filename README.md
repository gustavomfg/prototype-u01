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

## A Mente na tela: A Contenção
`interface/shell.qml` (Quickshell) com o campo em `interface/shaders/campo.frag`: feixes neurais com sinais
e nós de decisão presos num lacre. O fluxo pressiona a parede; a permissão é o único momento em que algo passa.
- **Estados, com movimento calmo e pesado:** repouso apagado e quase parado, com a parede em fio fino;
  pensando firme mas lento, com sinais densos, nós acesos e a parede acesa; falando com ondas suaves saindo do
  centro; no pedido, o fluxo vira funil para um ponto da parede, que abre em âmbar; ao permitir, um feixe
  atravessa. A diferença vem de intensidade, densidade e brilho, não de velocidade. Nada treme: a parede só
  respira. Toda transição leva ~0,8 s, e cada evento (pensar, falar, pedir) dá um pico de energia que sobe e
  desce devagar.
- **`interface/visual.json`:** velocidades máximas por estado (fluxo, sinais, ondas), energia, densidade e
  brilho, duração das transições, pico dos eventos e respiração da parede. Recarrega ao salvar, sem reiniciar.
- **Dois modos:** um ícone de 96×96 no canto inferior direito (só ele recebe cliques; balão curto com o fim da
  fala) e uma janela normal e redimensionável. Clicar no ícone abre e fecha a janela; dentro dela, o "×" ou Esc
  fecham. Fechar só volta ao ícone: não encerra o Ultron nem responde um pedido aberto, que segue no cartão.
- **Registro da janela, só dados reais** (`ui/Registro.java`): modelo, memórias por tipo, reflexão em vigor,
  falas e permissões do dia (tabela `decisions`), requisições ao modelo hoje (tabela `requests`, contadas a cada
  envio ao OpenRouter, por conversa, memória e reflexão) e últimas ações.
- **Instância separada** (`qs -p interface`): não mexe no noctalia nem no `hyprland.lua`. O `./ultron` abre a
  interface ao iniciar e ela fecha junto; `ULTRON_OVERLAY=0` desliga, e o terminal segue igual.
- **Protocolo:** `$XDG_RUNTIME_DIR/ultron/mente.sock` (pasta 0700, socket 0600), JSON por linha: `ola`
  (token), `estado`, `dados`, `pedido`, `resposta`, `fim_pedido`, `passagem`.
- **Pedidos de permissão:** com a interface aberta, a decisão sai do cartão que se abre sobre o ícone, com o
  motivo, o comando ou caminho completo, Permitir e Negar (o terminal mostra o mesmo pedido e o resultado). Só o
  mouse decide; os botões armam depois de 0,8 s; com pedido aberto, a superfície sobe para a camada `Overlay`
  (acima de tela cheia) e só o cartão e o ícone recebem cliques. A janela normal nunca tem botões. Sem resposta
  em 60 s, interface fechada, erro ou resposta malformada: negado. Sem interface, o terminal pergunta.
- **Quem pode aprovar:** só a conexão que apresentar o token da sessão (256 bits, gerado a cada execução,
  passado só no ambiente do `qs`; nunca em argumentos ou arquivos). Uma conexão autenticada por vez; resposta
  vale só para o pedido aberto. Nada que o Ultron executa alcança o socket (runtime vazio + Landlock), lê o token
  (PIDs isolados) ou clica (sem `uinput`, sem Wayland nos comandos, sem mouse/teclado virtual nos apps).
- **Custo:** o campo roda na GPU; a CPU só avança os relógios (10 Hz em repouso, 20 Hz no resto). Medido em
  repouso: ~1,1% de um núcleo só com o ícone, ~2,5% com a janela aberta em tela cheia.
- **Modo demonstração, para testes:** `testes/interface-demo.py [--janela] [--retratos <pasta>]` passa pelos
  estados e por um pedido de mentira sem o Java e sem o modelo, com o mesmo protocolo e dados lidos do banco real
  só para leitura (marcados "DEMONSTRAÇÃO"). Com `ULTRON_MENTE_RETRATO=<pasta>` (também no `./ultron`), a
  interface salva um PNG do ícone e da janela a cada estado; `ULTRON_MENTE_JANELA=1` já abre a janela.
  Com `--filme <pasta>` (ou `ULTRON_MENTE_FILME`), salva quadros a cada 100 ms e monta um GIF por estado.
  `interface/shaders/build.sh` recompila o shader (precisa do `qsb`).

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
