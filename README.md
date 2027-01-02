# nix-config-noctalia

Configuração NixOS (flake) com o compositor **Umbriel**, a shell **Noctalia** e
o **Noctalia Greeter**, inspirada no [Omarchy](https://omarchy.org): atalhos,
tema Tokyo Night, web apps, prompt e TUIs do Omarchy, com os
apps gráficos em Flatpak e as ferramentas do nixpkgs. Sucessor do [nix-config](https://github.com/lbssousa/nix-config).

- Root efêmero (`/` em tmpfs) com [preservation](https://github.com/nix-community/preservation);
  btrfs sobre LVM sobre LUKS, swap com hibernação.
- Secure Boot (systemd-boot + lanzaboote, chaves do sbctl geradas e
  cadastradas automaticamente), boot sem
  cintilação (sem menu, Plymouth desde o logo do firmware) e desbloqueio do
  LUKS por TPM2 nos dois hosts.
- Segredos no repositório privado `nix-secrets` (sops-nix); chaves age no `nix-keys`.
- **Bitwarden Desktop** (Flatpak) é o gerenciador de senhas e o agente SSH de
  todos: sobe na bandeja com a sessão, abre no `Super+Shift+/`, desbloqueia
  pelo polkit (depois do primeiro desbloqueio com a senha mestra) e o
  `SSH_AUTH_SOCK` aponta para o soquete dele. A extensão se instala em cada
  navegador; para ela desbloquear pelo app, ligue nele "Permitir integração
  com o navegador".
- Os segredos do `secretspec.toml` (chaves age da instalação, tokens do CI)
  ficam num cofre à parte, `~/Dropbox/KeePass/SecretSpec.kdbx`, só com senha
  (o provedor `kdbx` do SecretSpec não aceita YubiKey), ou em notas seguras
  do Bitwarden (`bitwarden-cli`); os scripts perguntam qual.

Instalação: [INSTALLATION.md](INSTALLATION.md).

## Estrutura (dendritic)

`flake.nix` entrega `./modules` ao [import-tree](https://github.com/denful/import-tree):
**todo arquivo `.nix` em `modules/` é um módulo [flake-parts](https://flake.parts)**,
carregado automaticamente. Arquivos e pastas com prefixo `_` são ignorados
(dados, helpers, pacotes). Cada feature publica um módulo em
`flake.modules.nixos.<nome>` ou `flake.modules.homeManager.<nome>`.

```
modules/
├── flake/      systems, my.hosts/my.users (lib.nix), overlay e pacotes, devshell/checks
├── nixos/      features NixOS (core, desktop, security, hardware, dev, input)
│   └── workstation.nix   perfil comum que compõe as features
├── home/       features home-manager (base, desktop, security, lib)
├── hosts/      barbudus/, bigodon/ (features de hardware + disco), _disko-btrfs.nix
├── users/      um arquivo por usuário (my.users.<nome>), _template.nix.in
└── packages/   pacotes próprios (_fprintd-goodix, …) e patches
```

| Host | Hardware | Features próprias |
|---|---|---|
| `barbudus` | Dell Inspiron 14 5490 | NVIDIA PRIME (MX230), leitor Goodix, thermald |
| `bigodon` | Morefine M6 (N200) | VA-API Intel |

**Adicionar um usuário:** copie `modules/users/_template.nix.in` para
`modules/users/<nome>.nix` (ou use o `install.sh`) e acrescente
`<nome>.fullName` aos outputs do `nix-secrets`. Não há lista central.

**Adicionar um host:** crie `modules/hosts/<nome>/default.nix` com
`my.hosts.<nome>.modules = [ m.workstation … ]`.

## Camadas de configuração

Tudo o que o Nix gera para um usuário é a **camada base**. Cada programa tem um
lugar para ajustes locais do próprio usuário, que o Nix nunca apaga:

| Programa | Override local (não versionado) | Mecanismo |
|---|---|---|
| Noctalia | `~/.config/noctalia/local.toml` (qualquer `*.toml`) e a GUI (`~/.local/state/noctalia/settings.toml`, vence tudo) | mescla nativa da Noctalia |
| Umbriel | `~/.config/umbriel/local.toml` (as cores vêm da paleta da Noctalia) | `[include.optional]` |
| ghostty / kitty / foot | `~/.config/ghostty/local`, `kitty/local.conf`, `foot/local.ini` | include nativo |
| fish / bash | `~/.config/fish/conf.d/*.fish`, `~/.config/fish/local.fish`, `~/.config/bash/local.sh` | `source` |
| git | `~/.config/git/local` | `include.path` |
| ssh | `~/.ssh/config.d/*.conf` (lido antes dos blocos gerados) | `Include` |
| tmux | `~/.config/tmux/local.conf` | `source-file -q` |
| neovim / nixvim | `~/.config/nvim/local.vim` / `~/.config/nvim/lua/local.lua` | `source` / `dofile` |
| starship | `~/.config/starship.toml.local` | mescla na ativação (`my.mutableConfigs`; `config-diff starship.toml`) |
| herdr | o próprio `~/.config/herdr/config.toml` (gravável) | `programs.herdr.mutableSettings` |
| apps padrão (PDF, imagens, pastas, navegador) | `~/.config/mimeapps.list` / `xdg-mime default` | defaults via `XDG_CONFIG_DIRS` |
| Firefox (web apps) | o próprio Firefox; os web apps declarados voltam a ter URL e container | `firefox-webapps` (home/desktop/firefox.nix) |
| agente SSH | `~/.config/environment.d/*.conf` posterior ou `IdentityAgent` em `~/.ssh/config.d/` | agente do Bitwarden (`home/security/bitwarden.nix`) |

Overrides **declarativos** por usuário ficam em `modules/users/<nome>.nix`
(`home = { … }`); os módulos base usam `lib.mkDefault`, então esse arquivo vence.
Exemplos: o leitor de PDF é Papers para todos e Zathura para o `abutre`.

## Desktop

- **Umbriel** em layout dwindle, com o cheatsheet de atalhos embutido (`Super+K`).
- **Noctalia** com tema Tokyo Night, dock, clipboard, capturas,
  agente polkit e plugins fixados no
  `flake.lock` (fonte `path`, sem git em tempo de execução): `screen_recorder`, `timer`, `umbriel-companion`, `screen-toolkit`,
  `emoji-picker`, `calculator-plus`, `theme-switcher`, `nix-status`, `nix-search`,
  `umbriel-monitor-control`, `printers`, `headroom` (limites do Claude Code, do
  Codex e do Antigravity), `opencode-companion` e `herdr` (os três de IA
  juntos num grupo de cápsula na barra).
- **Plugin próprio** da Noctalia, em repositório separado e fixado no `flake.lock`:
  [`secret-prompts`](https://github.com/lbssousa/noctalia-secret-prompts) (pinentry do GnuPG e `SSH_ASKPASS` num painel da shell, com
  os clientes `noctalia-pinentry`/`noctalia-askpass`).
- **Configurações > Segurança** (patch da Noctalia): digitais, login com a chave
  FIDO2/U2F (pam_u2f), a chave OpenPGP do cartão e as chaves SSH residentes da
  YubiKey, com atalho na central de controle e em Mod+Ctrl+K.
- **Wallpapers** em `~/Imagens/Wallpapers`, com troca automática pelo
  `noctalia-dynamic-wallpaper` (hooks da Noctalia e timer de 5 minutos). Basta
  escolher no painel uma imagem do conjunto, por monitor; imagens fora deles
  ficam fixas. Todos os conjuntos seguem o nascer e o pôr do sol da
  localização da Noctalia: os pares `day/`/`night/` trocam neles, e as agendas
  dos dinâmicos são esticadas para que a troca de imagem mais próxima das 18:00
  caia no pôr do sol, e a mais próxima das 06:00, no nascer. A imagem noturna
  entra no mesmo instante que o modo escuro automático da shell.
  - `bluefin/`: de dia e de noite, e pelo mês. É o padrão.
  - `nixos/`: o padrão do NixOS no GNOME, `simple-blue` de dia e
    `simple-dark-gray` à noite.
  - `dinamicos/`: 149 wallpapers dinâmicos do GNOME, por horário do dia, de
    [Chillsmeit/linux-dynamic-wallpapers](https://github.com/Chillsmeit/linux-dynamic-wallpapers)
    (fork de [saint-13/Linux_Dynamic_Wallpapers](https://github.com/saint-13/Linux_Dynamic_Wallpapers)
    com todos os conjuntos de lá). São ~1,6 GB, compilados localmente e fora do
    Cachix, porque os repositórios não têm licença. `my.wallpapers.dynamicSets`
    escolhe só alguns.
- **Paletas do Omarchy**: os 14 temas do Omarchy 4.6 que a Noctalia não tem
  (nem embutidos nem na comunidade), como `Omarchy <Nome>` entre as paletas
  personalizadas: Anduril Bluechip, Ethereal, Hackerman, Jade Horse, Last
  Horizon, Lumon, Lupine, Matte Black, Retro-82, Ristretto, Solitude,
  Starship, Vantablack e White. Ficam em `assets/palettes` e são regeneradas
  com `scripts/import-omarchy-palettes.py`, num sistema com Omarchy. Cada uma
  tem um modo só, o do tema original.
- **Templates de tema** da Noctalia recolorem ghostty, kitty, foot, GTK, Qt,
  btop e Umbriel conforme a paleta ativa. Os aplicativos de terminal (alacritty,
  foot, ghostty, kitty e wezterm) usam sempre a variante escura.
- **Noctalia Greeter** com o patch do PR
  [noctalia-greeter#131](https://github.com/noctalia-dev/noctalia-greeter/pull/131)
  (`appearance.show_real_names`): mostra o nome completo no login.
- **Senha expirada no login gráfico:** patches no greetd (fork [lbssousa/greetd](https://github.com/lbssousa/greetd); chama
  `pam_chauthtok` quando o PAM devolve `NEW_AUTHTOK_REQD`) e no greeter
  (mostra cada prompt no campo). Como no "definir senha no próximo login"
  do GDM, uma conta local (`homed = false`) nasce sem senha e expirada, e o
  greeter pede direto a nova senha e a confirmação (`nullresetok` no PAM:
  senha vazia só entra enquanto expirada). As contas do systemd-homed fora do
  wheel nascem com uma senha provisória comum e a troca obrigatória
  (`passwordChangeNow`), pedida no mesmo fluxo.
- **systemd-homed em todas as contas:** cada home é uma imagem LUKS própria,
  trancada fora da sessão, com a mesma cota de disco, calculada pelo tamanho
  do disco, a reserva do sistema (`my.homedReservePercent`) e o número de
  contas. Ver [Primeiro boot](INSTALLATION.md#primeiro-boot).
- **Chave de segurança na tela de bloqueio:** com uma chave FIDO2 cadastrada
  conectada, o campo pede o PIN dela, com um botão para alternar para a senha.
- **Firefox** (Flatpak) é o navegador padrão de todos (salvo `my.browser` por usuário) e o da dock. Sem políticas: as extensões vêm da sincronização com a conta Mozilla ou são instaladas à mão.
  - **Web apps** (`my.firefox.webapps`): cada um é uma Taskbar Tab criada no perfil, aberta por `webapp <id>` em *tiled fullscreen* no Umbriel: WhatsApp, Teams, YouTube e Google Maps/Photos/Messages/Contacts. Os ícones ficam em `assets/webapps`.
  - **Containers:** cada web app abre no container da sua empresa (Facebook, Microsoft, Google) se ele existir. Quem os cria são as extensões Facebook Container, Google Container e Better Microsoft Container; depois de instalá-las, feche o Firefox e rode `firefox-webapps apply` (ou entre de novo na sessão).
- **Brave** (Flatpak) é mais um navegador, também sem políticas. Os containers e o Traffic Control são gravados no perfil de quem tem `my.braveContainers.enable`.
- **Luciole**, o gerenciador de arquivos da Noctalia, é o padrão de todos:
  pastas, "Mostrar na pasta" (`org.freedesktop.FileManager1`) e o diálogo de
  abrir/salvar (portal FileChooser, com o GTK de reserva), também nos apps Qt.
  Ainda fora do nixpkgs, vem do flake do próprio projeto
  (`github:noctalia-dev/luciole`), compilado no [cache binário](#cache-binário),
  e segue as cores da Noctalia pelo template que vem no pacote.
- **Apps de usuário** (`modules/nixos/desktop/apps.nix`):
  - **Flatpak:** Papers, Xournal++, LocalSend, Zoom, OBS, Kdenlive, Pinta e Inkscape; do FlatPark, WordCraft, GridCraft e DeckCraft.
  - **nixpkgs:** mpv (decodificação por hardware), FontForge, terminais, editores e TUIs. Arquivos MIDI abrem no Audacious, pelo FluidSynth com a SoundFont FluidR3 (`home/desktop/midi.nix`).
  - **Migração:** os dados dos apps que eram do nixpkgs (inclusive os perfis do Firefox e do Brave) são copiados uma vez para `~/.var/app/<id>`, na ativação (`home/desktop/nix-to-flatpak.nix`); os originais ficam, para apagar à mão.
- **Flatpak** (Flathub e [FlatPark](https://flatpark.org)), com o **Bazaar** pré-instalado: declarado com o
  [nix-flatpak](https://github.com/gmodena/nix-flatpak)
  (`modules/nixos/desktop/flatpak.nix`), com atualização diária. O que for
  instalado à mão fica. Os Flatpaks do sistema ficam em `/var/lib/flatpak`, no
  subvolume `@flatpak`, porque o `/` é efêmero; os dados, em `~/.var/app`.
- **Game Vibes** do Omarchy 4.6.1 (MIT, pacote `game-vibes`): jogos em
  three.js e o Studio, um servidor local aberto como web app no Brave,
  para criar e mudar jogos em `~/Games/vibes` com o Claude Code e os outros
  agentes. O nixarchy só o traz dentro do Omarchy inteiro, por isso este pacote
  separado.
  - Substitui o que o Omarchy fornecia: as cores saem da paleta ativa da
    Noctalia (template de usuário, com troca ao vivo) e o ícone também.
  - Comandos: `omarchy-games-vibes-launch`, `-copy`, `-install <url-git>` e
    `-update`.
  - Fica de fora o que depende do Hyprland ou do Omarchy: o botão de tela cheia
    do Studio (o F11 funciona), os modelos locais (`omarchy-models`) e o
    `omarchy agent look page` da skill.
- Do Omarchy 4.5: ajustes de rede, disco, CPU e Wi-Fi
  (`modules/nixos/core/kernel-tuning.nix`) e de memória (`swap.nix`), o
  systemd-oomd encerrando só o aplicativo que esgota a memória (`oomd.nix`) e
  desligamento sem longas esperas (`shutdown.nix`).
- Builds do Nix em baixa prioridade de CPU, para não atrapalhar quem usa o
  computador.
- Agentes de IA para todos: Claude Code, OpenCode e Antigravity CLI (Antigravity IDE no perfil de abutre).

### Atalhos principais (Super = Mod)

| Atalho | Ação | Atalho | Ação |
|---|---|---|---|
| `Super+Return` | terminal (ghostty) | `Super` (sozinho) | launcher |
| `Super+Shift+B` | navegador (Firefox) | `Super+Alt+Space` | central de controle |
| `Super+Shift+F` | arquivos (Luciole) | `Super+Escape` | menu de sessão |
| `Super+Shift+N` | neovim | `Super+K` | cheatsheet de atalhos |
| `Super+Alt+Return` | tmux | `Super+Ctrl+V` | histórico do clipboard |
| `Super+Ctrl+Return` | herdr | `Super+Ctrl+E` | emojis |
| `Super+Shift+/` | gerenciador de senhas padrão | `Super+Ctrl+Space` | papéis de parede |
| `Super+W` / `Super+Q` | fechar janela | `Super+Shift+Ctrl+Space` / `Super+Ctrl+T` | temas |
| `Super+T` / `Super+F` | flutuante / tela cheia | `Print` / `Shift+Print` | captura de região / tela |
| `Super+L` | bloquear | `Alt+Print` | gravação de tela |
| `Super+Ctrl+L` / `+Alt` | próximo / anterior layout (dwindle → scrolling → stacking) | `Super+Shift+T` | btop |
| `Super+J` | alternar o split (dwindle) | `Super+Shift+Q` | calculadora |
| `Super+M` / `Super+Alt+M` | minimizar / restaurar (janela flutuante) | `Super+Ctrl+N` | rede |
| `Super+S` | scratchpad | `Super+'` | console Quake (shell que desce do topo) |
| `Super+,` | agir na última notificação | `Super+Ctrl+Alt+,` | não perturbe |
| `Super+Shift+Ctrl+setas` | janela para outro monitor | `Alt+Space` | ditado (Superwhisper; ou segurar o `Ctrl` direito) |
| `Super+Shift+Alt+↓/↑` | janela para o próximo/anterior workspace | | |
| `Super+1…9` | área de trabalho | `Super+Shift+Y/P/S` | YouTube/Photos/Maps |
| `Super+Shift+Alt+G` | WhatsApp | `Super+Ctrl+W` | papéis de parede |
| `Super+Ctrl+K` | Configurações › Segurança (digitais, YubiKey, SSH) | | |

Caps Lock vira Esc, e Shift+Caps Lock é o Caps Lock (opção XKB
`caps:escape_shifted_capslock`, no TTY, no greeter e no Umbriel).

A tabela completa está em `modules/home/desktop/umbriel.nix`.

## Ferramentas

`nix develop` traz `just`, `nixfmt`, `statix`, `deadnix`, `nvd`, `sops`, `age`,
`secretspec` e `bitwarden-cli`. O `secretspec.toml` declara os segredos de desenvolvimento/CI
(o sops-nix continua cuidando dos segredos do sistema), guardados em
`~/Dropbox/KeePass/SecretSpec.kdbx`:
`secretspec <comando> --provider kdbx:$HOME/Dropbox/KeePass/SecretSpec.kdbx`,
com a senha em `SECRETSPEC_KDBX_PASSWORD`, ou no Bitwarden:
`secretspec <comando> --provider 'bw://?type=securenote&field=notes'`, com a
sessão em `BW_SESSION`.

O CI (`.github/workflows/validate.yml` e `update-noctalia-nix.yml`) precisa
do secret `NIX_SECRETS_SSH_KEY` (deploy key somente leitura do `nix-secrets`);
o cache é do noctalia-nix (ver [Cache binário](#cache-binário)).
`just hooks` ativa o pre-commit (nixfmt, statix, deadnix).

O sistema é reconstruído direto do clone de trabalho (`my.flakeDir`, para o qual
`/etc/nixos` aponta), inclusive com alterações não commitadas, que marcam a
geração como `-dirty`; commit e push vêm depois. Os comandos e aliases (`nrs`, `nru`, …) estão
em [INSTALLATION.md › Manutenção](INSTALLATION.md#manutenção).

## Cache binário

A família Noctalia vem do flake
[**noctalia-nix**](https://github.com/lbssousa/noctalia-nix): Noctalia, Noctalia
Greeter, Umbriel (com o portal), Luciole e o auxiliar do `noctalia-secret-prompts`.
Os patches deste repositório são commits nos branches `nix-config` dos forks:
- [lbssousa/noctalia](https://github.com/lbssousa/noctalia/tree/nix-config): PAM da tela de bloqueio, chave de segurança, polkit e página Segurança;
- [lbssousa/noctalia-greeter](https://github.com/lbssousa/noctalia-greeter/tree/nix-config): nomes completos, prompts PAM e último usuário;
- [lbssousa/umbriel](https://github.com/lbssousa/umbriel/tree/nix-config): fullscreen no tile.

O [lbssousa/greetd](https://github.com/lbssousa/greetd/tree/nix-config) (senha
expirada e VT em modo gráfico, `terminal.graphics`) fica fora do noctalia-nix: é
um input daqui, e o CI do próprio fork o publica no mesmo Cachix, com o nixpkgs
do noctalia-nix. O branch não é rebaseado todo dia: parte da release 0.10.3.

O [**Pollen Desktop**](https://pollendesktop.com), sucessor da Noctalia, sai do
mesmo flake e do mesmo Cachix, a partir do fork
[lbssousa/pollen](https://github.com/lbssousa/pollen/tree/nix-config). Com
`my.pollen.enable = true` num host, a sessão "Pollen" aparece na tela de login ao
lado da atual (`modules/nixos/desktop/pollen.nix`); o que falta portar está em
[PROJETOS.md](PROJETOS.md#trocar-a-noctalia-pelo-pollen-desktop).

O `flake.nix` daqui segue o nixpkgs do noctalia-nix (`nixpkgs.follows`), e o
overlay (`modules/flake/packages.nix`) só acrescenta o que é deste repositório:
o wrapper da Noctalia (templates e ferramentas da página Segurança), o pinentry,
o askpass e o greetd do fork. Assim as derivações são as mesmas que o CI do
noctalia-nix publica no Cachix **lbssousa-noctalia**, que todos os hosts e o
`install.sh` usam como substituter.

**Fluxo diário (CI do noctalia-nix):**
1. Os branches `nix-config` dos forks são rebaseados sobre a release mais nova
   do upstream (o `main`, no Umbriel). O estado anterior fica numa tag
   `nix-config-<base>`; um conflito vira issue no noctalia-nix e não toca no
   branch.
2. `nix flake update`, build de tudo (com os testes da Noctalia) e envio ao
   Cachix. Só se tudo passar o `flake.lock` dele é commitado.
3. Um `repository_dispatch` dispara o `update-noctalia-nix.yml` daqui. Ele
   atualiza o input, avalia os hosts, confere que nada da família Noctalia
   seria compilado localmente e commita o lock no `main`.

Na máquina, `just upgrade` começa com `git pull --ff-only` no clone da
configuração e para se os históricos divergirem. Em seguida, atualiza o
`flake.lock`, faz commit apenas desse arquivo se houver mudanças e envia
os commits pendentes, mesmo quando o lock não muda. Com
`AUTO_COMMIT=false just upgrade`, o pull continua ativo e o commit e o
push automáticos ficam desativados.

Antes de compilar, a receita confere com `--dry-run` se algum pacote da
família Noctalia seria compilado localmente. Nesse caso, ela para.
Para permitir a compilação local, use `ALLOW_LOCAL_NOCTALIA_BUILD=1`.

**Segredos:**
- no noctalia-nix: `CACHIX_AUTH_TOKEN` e `FORKS_TOKEN`, cadastrados a partir
  do `SecretSpec.kdbx` ou do Bitwarden com `just noctalia-nix-secrets`;
- aqui: `NIX_SECRETS_SSH_KEY`.

**Conferir** se um pacote está no cache:

```bash
nix path-info --store https://lbssousa-noctalia.cachix.org \
  "$(nix build .#noctalia --no-link --print-out-paths)"
```

## Créditos

- [Omarchy](https://github.com/basecamp/omarchy) (MIT): prompt do starship,
  atalhos e padrões dos terminais.
- [Noctalia](https://noctalia.dev), [Umbriel](https://github.com/noctalia-dev/umbriel)
  e os autores dos plugins.
- Padrão dendritic: [mightyiam/dendritic](https://github.com/mightyiam/dendritic),
  [vimjoyer/nixconf](https://github.com/vimjoyer/nixconf).
