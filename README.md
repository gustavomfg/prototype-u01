# Ultron

Agente pessoal em Java 27. Build com Maven Wrapper (`./mvnw`, sem instalar nada no sistema).
Dependências: Jackson 3 (JSON) e sqlite-jdbc.

## Rodar
1. Crie `~/.config/ultron/ultron.env` (fora do repositório):
   ```
   OPENROUTER_API_KEY=sk-or-...
   ULTRON_MODEL=openrouter/free      # opcional
   ULTRON_DB=/outro/caminho.db       # opcional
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
  docker, claude…), históricos de shell e `~/.config/ultron`. O `ler_arquivo` também recusa nomes
  com cara de segredo (`.env`, `*.pem`, `*.key`, `id_*`, `*token*`…).
- **Só leitura:** o projeto, a memória e o que executa sozinho (rc de shells, `~/.config/hypr`,
  autostart, systemd do usuário, `~/.local/bin`, `.desktop`, D-Bus services, gitconfig, noctalia).

Camadas:
- **Recusa sem perguntar:** texto que cite credenciais; rotas de fuga (`sudo`, `hyprctl`,
  `systemd-run`, D-Bus, `secret-tool`…); app que não tem atalho `.desktop`; terminais com argumentos.
- **Confirmação** com o comando exato.
- **Sandbox (bwrap):** credenciais vazias, áreas só leitura, pastas mães montadas sobre si mesmas
  (não dá para renomear `~/.config` e recriar por fora), PIDs isolados; comandos não veem
  `/run/user` (Hyprland, D-Bus, chaveiro). Variáveis com chave/token/segredo e o agente SSH saem do ambiente.
- **Depois do comando:** o que ele criou em caminho protegido que não existia (ex.: `~/.ssh`,
  `~/.zprofile`) é apagado e avisado.
- Cada ação fica registrada na memória como evento.

Efeito colateral esperado: comandos do Ultron não usam `ssh`/`gpg` nem fazem `git push` por SSH.

A personalidade mora em `identity/ultron.md`.
