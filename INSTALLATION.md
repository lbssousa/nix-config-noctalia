# Instalação

Guia para instalar `barbudus` ou `bigodon` a partir da ISO do NixOS. O
`scripts/install.sh` automatiza quase tudo; os passos manuais que restam são
ligar o Secure Boot no firmware, se ele não ligar sozinho. O TPM2 se cadastra
sozinho assim que o Secure Boot estiver ativo.

## Pré-requisitos

- ISO gráfica ou mínima do NixOS (unstable) num pendrive.
- As chaves age num cofre do SecretSpec, gravadas antes (ver
  [Chaves no cofre](#chaves-no-cofre)): o `SecretSpec.kdbx` (pasta `KeePass`
  do Dropbox), copiado para um pendrive ou baixado do dropbox.com no ambiente
  live, ou notas seguras no Bitwarden; **ou** a YubiKey (chave SSH residente
  para o GitHub e chave GPG para o git-crypt do `nix-keys`).
- Firmware em modo UEFI, com Secure Boot **desligado** e, de preferência, já
  em **Setup Mode** (chaves de fábrica apagadas) — ver [Secure Boot](#secure-boot).
- Internet no ambiente live (cabo, ou `nmtui`).

## Instalação automatizada

### Com o cofre: SecretSpec.kdbx ou Bitwarden (recomendado)

Como o usuário comum (**sem** sudo):

```bash
nix-shell -p git --run "git clone https://github.com/lbssousa/nix-config-noctalia /tmp/nix-config-noctalia"
bash /tmp/nix-config-noctalia/scripts/install-from-vault.sh
```

Um diálogo pergunta qual dos dois cofres usar. Para pular o diálogo, indique o
cofre na segunda linha:

```bash
# KeePass:
bash /tmp/nix-config-noctalia/scripts/install-from-vault.sh --database /caminho/do/SecretSpec.kdbx
# ou Bitwarden:
bash /tmp/nix-config-noctalia/scripts/install-from-vault.sh --provider bitwarden --email voce@exemplo.com
```

O `install-from-vault.sh` faz o resto:

1. traz `git`, `openssh`, `gum` e `secretspec` (mais o `bitwarden-cli`, no
   Bitwarden) via `nix shell`, do `nixpkgs` travado no `flake.lock`;
2. destrava o cofre:
   - **kdbx:** pede a senha do `SecretSpec.kdbx` (só senha: o provedor `kdbx`
     do SecretSpec não aceita a YubiKey) e confere se ela abre o cofre;
   - **bitwarden:** e-mail, senha mestra e o código OTP da YubiKey (toque
     **longo**, slot 2). Outro segundo fator: `BW_2FA_METHOD=0` (aplicativo
     autenticador), `1` (e-mail) ou `none`; servidor próprio ou o
     bitwarden.eu em `BW_SERVER`;
3. confere se a `AGE_KEY_SYSTEM` está no cofre;
4. importa as chaves SSH residentes da YubiKey para o `nix-secrets`
   (`import-ssh-yubikey.sh`; pule com `--no-yubikey-ssh` se outra chave do
   `ssh-agent` já alcança o GitHub);
5. roda `install.sh --age-keys-from-vault` (que se eleva sozinho);
6. grava no cofre a chave de recuperação do LUKS criada pelo `install.sh`,
   como `LUKS_RECOVERY_KEY_<HOST>`, e a lê de volta para conferir;
7. tranca o cofre ao sair, mesmo em caso de erro.

No kdbx, sem `--database`, usa `VAULT_KDBX`, depois
`~/Dropbox/KeePass/SecretSpec.kdbx` se existir, e por fim pergunta. As demais opções do `install.sh` (`--host`,
`--disk`, `--user`, ...) são repassadas.

Das chaves do perfil `install`, `AGE_KEY_SYSTEM` vai para
`/persist/etc/sops/age/keys.txt` e cada `AGE_KEY_<LOGIN>` para
`~/.config/sops/age/keys.txt` do usuário, depois do `nixos-install`. Até lá
elas ficam num diretório 0700 em `$XDG_RUNTIME_DIR` (RAM), apagado ao fim. O
`~/.ssh/config` gerado pelo `import-ssh-yubikey.sh` reaproveita a conexão por
10 min (`ControlMaster`): um toque na YubiKey cobre todas as buscas do
`nix-secrets`, também as do root.

### Com a YubiKey e o nix-keys

```bash
# 1. No ambiente live: SSH com a YubiKey (extrai os handles residentes e
#    escreve ~/.ssh/config) e GPG do cartão (para o git-crypt)
nix-shell -p git git-crypt openssh gnupg
git clone https://github.com/lbssousa/nix-config-noctalia /tmp/nix-config-noctalia
bash /tmp/nix-config-noctalia/scripts/import-ssh-yubikey.sh
bash /tmp/nix-config-noctalia/scripts/import-gpg-yubikey.sh

# 2. nix-keys ao lado do repositório (o install.sh o encontra sozinho)
git clone git@github.com:lbssousa/nix-keys.git /tmp/nix-keys
git -C /tmp/nix-keys crypt unlock

# 3. Instalação (interativa)
sudo bash /tmp/nix-config-noctalia/scripts/install.sh
```

O script faz **todas as perguntas antes de qualquer ação**, num formulário
com o `gum` (como o instalador do Omarchy): host, disco, senha do LUKS,
usuários novos, chave age do sistema (se não veio do cofre nem do
`nix-keys`) e, opcionalmente, a senha do root (guardada só como hash). Em
seguida mostra um resumo e pede uma única confirmação; nada toca o disco
antes disso. Em qualquer pergunta, Esc recomeça o formulário e Ctrl+C cancela.

Depois da confirmação, o script:

1. lê as chaves do cofre ou desbloqueia o `nix-keys` (chaves age do
   sops-nix) — isso acontece antes do formulário;
2. grava o disco em `modules/hosts/<host>/default.nix`;
3. particiona com o disko (`--flake .#<host>`): ESP + LUKS (`crypted`) → LVM
   (`root_vg`: swap para hibernação + btrfs com `@home @nix @persist @log
   @containers @flatpak @snapshots`); `/` é tmpfs;
4. cria a chave de recuperação do LUKS e uma chave de cadastro temporária
   (ver [Desbloqueio do LUKS por TPM2](#desbloqueio-do-luks-por-tpm2));
   `--no-tpm2-auto-enroll` pula isso;
5. cria `modules/users/<usuario>.nix` para usuários novos (a partir de
   `modules/users/_template.nix.in`) — o nome completo vem do `nix-secrets`;
6. não cria chaves do Secure Boot: o lanzaboote as gera no primeiro boot
   (ver [Secure Boot](#secure-boot));
7. copia a chave age do host para `/persist/etc/sops/age/keys.txt`;
8. faz commit dos arquivos gerados (host e usuários), clona a configuração no
   `my.flakeDir` do host (padrão `/persist/etc/nixos`; em `barbudus` e
   `bigodon`, `~abutre/Projetos/lbssousa/nix-config-noctalia`), com dono
   administrador, e roda `nixos-install`. Para uma conta do systemd-homed
   (o padrão), o que iria para o home dela (o clone,
   a chave age pessoal, o `u2f_keys`) fica em `/persist/homed-seed/<usuário>`,
   só do root, até a conta ser criada no primeiro boot;
9. deixa as contas locais sem senha e expiradas, aplica a senha do root
   escolhida no formulário, grava `/persist/etc/shadow` e registra a
   YubiKey para `pam_u2f` (`~/.config/Yubico/u2f_keys` de cada usuário do
   grupo wheel), se estiver conectada.

Modo não interativo (sem `gum`; sem `--luks-password-file`, o disko pede a
senha do LUKS no terminal):

```bash
sudo bash scripts/install.sh --host bigodon --disk /dev/nvme0n1 \
  --user "abutre:Laércio:sudo" --luks-password-file /run/luks.txt --non-interactive
```

`bash scripts/inspect-installation.sh` confere o resultado antes do reboot.

## Primeiro boot

- O greeter (Noctalia Greeter) mostra o nome completo de cada usuário.
- Todas as contas são do systemd-homed: cada home é uma imagem LUKS própria,
  aberta pela senha do usuário. Antes do greeter, o serviço `homed-firstboot`
  cria no tty1 as que ainda não existem:
  - Contas do wheel (o `abutre`): o serviço pede a senha. Ela cifra o home e
    vale no greeter, na tela de bloqueio, no `run0` e no `sudo`. A YubiKey
    entra depois: `homectl update <usuário> --fido2-device=auto` (abre o home
    com PIN e toque).
  - As demais: nascem com uma senha provisória comum, que o serviço pede uma
    vez (ou `my.homedProvisionalPassword`, legível no `/nix/store`). No
    primeiro login, o greeter pede a provisória, a nova senha e a confirmação,
    e de novo a provisória. O home-manager delas é ativado a cada login
    (`home-manager-sync`), com a geração do último `nixos-rebuild`.
- **Senha esquecida é home perdido:** ela é a chave do LUKS, e nem o root a
  redefine. Crie uma chave de recuperação para cada conta
  (`homectl update <usuário> --recovery-key=yes`) e guarde-a no Bitwarden.
- Para criar uma conta à mão, ou refazer a preparação de uma existente: `just
  homed-create <usuário> [opções do homectl create]`. Para criar as que faltam
  sem reiniciar: `run0 homed-firstboot`.
- **Cota de disco:** todas as contas têm a mesma, calculada em cada host:

  ```
  cota = (tamanho do disco − reserva do sistema) ÷ número de contas
  ```

  A reserva é de 30% (`my.homedReservePercent`, no módulo do host). Um disco
  de 500 GB com 8 contas dá uns 43 GB para cada uma. `homed-quota` mostra o
  valor em bytes. Se o disco, a reserva ou o número de contas mudar, cada
  conta passa à cota nova no login seguinte; quem já usa mais que ela fica
  como está até liberar espaço. Fechado, o home encolhe ao mínimo.
- Uma conta com `homed = false` em `modules/users/<usuário>.nix` é local:
  começa sem senha e expirada, e o greeter pede direto a nova senha no
  "Primeiro acesso" (`modules/nixos/security/first-login.nix`).
- A chave age pessoal do `abutre` já foi gravada pelo passo 7b na instalação
  pelo cofre. Na instalação pelo `nix-keys`, clone-o e desbloqueie-o em
  `~/Projetos/lbssousa/nix-keys` e rode `just switch`: a ativação copia a
  chave.
- Os Flatpaks (navegadores, Bitwarden, OnlyOffice e outros) são instalados no
  primeiro boot com rede; até lá, os atalhos deles não abrem nada. Acompanhe
  com `journalctl -fu flatpak-managed-install`. Depois, entre na conta do
  Bitwarden, que passa a subir na bandeja com a sessão.

### Migração de um host com os apps do nixpkgs

Antes do switch:

1. Ponha no Bitwarden o que só existe no KeePassXC: as senhas e a chave SSH
   que alcança o `nix-secrets`. O KeePassXC e o Dropbox saem do sistema, e o
   agente SSH passa a ser o do Bitwarden. Os arquivos em `~/Dropbox` ficam.
2. Feche o Firefox, o Brave e o Bitwarden.

Na primeira ativação, o home-manager copia uma vez os dados dos apps para
`~/.var/app/<id>` (`modules/home/desktop/nix-to-flatpak.nix`): os perfis do
Firefox e do Brave Origin, Bitwarden, OBS, Inkscape, Kdenlive, Xournal++, Zoom,
OnlyOffice, Pinta e LocalSend. O que já existia no destino fica ao lado, com o
sufixo `.antes-do-flatpak`. Um app aberto fica para a ativação seguinte. Os
originais não são apagados. O perfil do Google Chrome, que saiu, continua em
`~/.config/google-chrome`.

Depois, abra uma sessão nova para o `SSH_AUTH_SOCK` valer em tudo.

### Contas locais para o systemd-homed num host já instalado

O `/home/<usuário>` de cada conta vai para uma imagem nova no próximo boot:

1. Faça backup. Com `just boot`, crie a geração nova e reinicie; o `just
   switch` recusa a troca, porque apagaria as contas com a sessão aberta.
2. Confira a cota: tamanho do disco × 70% ÷ número de contas. Um home maior
   que ela não é copiado. Nesse caso, reduza-o antes ou diminua
   `my.homedReservePercent`.
3. Exporte os volumes do podman rootless (`podman volume export`): os
   containers não vão para o home novo.
4. No boot, o `homed-firstboot` pede as senhas no tty1 e copia os homes antes
   de mostrar o greeter, o que pode demorar.

Os homes antigos ficam em `/home/.antes-do-homed/<usuário>`, só do root. Se
um não couber ou a cópia falhar em parte, o home novo traz um
`HOME-ANTERIOR.txt`. Confira tudo e só então apague os antigos: até lá, eles
ocupam o espaço das cotas. Para voltar a uma geração com as contas locais,
devolva antes cada diretório ao `/home`; as senhas são definidas de novo no
primeiro acesso.

### Subvolume `@flatpak` num host já instalado

O disko só cria os subvolumes na instalação. Num host instalado antes do
`@flatpak`, crie-o **antes** do switch; sem ele, a montagem de
`/var/lib/flatpak` falha e o boot cai no modo de emergência:

```bash
run0 sh -c 'mkdir -p /run/btrfs-top &&
  mount -o subvolid=5 /dev/root_vg/root /run/btrfs-top &&
  btrfs subvolume create /run/btrfs-top/@flatpak &&
  umount /run/btrfs-top'
```

O `@cpak`, que saiu, pode ser apagado do mesmo jeito depois do reboot
(`btrfs subvolume delete /run/btrfs-top/@cpak`).

## Secure Boot

Os dois hosts usam o systemd-boot com o [lanzaboote](https://github.com/nix-community/lanzaboote)
e chaves próprias (sbctl, em `/persist/etc/secureboot`). Não há shim/MOK: as
chaves do projeto substituem as de fábrica no firmware. O menu do systemd-boot
fica escondido (`timeout = 0`); segure Espaço durante o boot para vê-lo.

O provisionamento é automático (`autoGenerateKeys` + `autoEnrollKeys` do
lanzaboote, em `modules/nixos/security/secureboot.nix`):

1. Antes de instalar, apague as chaves no firmware (Setup Mode) e mantenha o
   Secure Boot desligado. Em placas MSI e outras, desligue também a
   restauração das chaves de fábrica, senão elas voltam sozinhas.
2. Primeiro boot (sem assinatura): os serviços `generate-sb-keys` e
   `prepare-sb-auto-enroll` criam as chaves em `/persist/etc/secureboot`,
   copiam PK/KEK/db para `/boot/loader/keys/auto` e assinam o systemd-boot e
   os stubs. Confira com `just secureboot-status`.
3. Reinicie: o systemd-boot cadastra as chaves (com as da Microsoft) antes de
   iniciar o sistema. Se o firmware não ligar o Secure Boot sozinho, ligue-o e
   reinicie; confira com `just secureboot-status`.

O primeiro boot é confiado sem verificação (*trust on first use*). Se o
firmware recusar o cadastro feito pelo systemd-boot (alguns travam as
variáveis EFI), cadastre pelo sbctl, ainda em Setup Mode:

```bash
just secureboot-enroll   # assina de novo o ESP, confere e cadastra as chaves
just secureboot-status   # modo do firmware, chaves, provisionamento e assinaturas
```

Nos hosts instalados antes do provisionamento automático, as chaves já
existem e já estão no firmware: os serviços só deixam os `.auth` no ESP uma
vez, e o systemd-boot não mexe no firmware fora do Setup Mode.

### Migração do Limine (hosts instalados antes do lanzaboote)

As chaves já estão no firmware, e o lanzaboote assina com essas mesmas chaves:

1. `df -h /boot`: os kernels do Limine ainda estão no ESP, então confira se
   há espaço para as gerações do lanzaboote (se faltar, apague gerações antigas
   antes com `sudo nix-collect-garbage --delete-older-than 7d`).
2. `just upgrade_mode=boot upgrade` (ou `just boot`): instala o systemd-boot e
   os stubs assinados.
3. `sudo sbctl verify` (só `/boot/EFI/nixos/*` pode aparecer sem assinatura),
   `bootctl status` e `efibootmgr`: "Linux Boot Manager" deve vir primeiro em
   `BootOrder`.
4. Reinicie com o Secure Boot ligado. Se o LUKS pedir a senha, o PCR 7 mudou
   com o novo bootloader: rode `just tpm2-enroll`.
5. Já no systemd-boot, remova o Limine:
   `sudo rm -rf /boot/EFI/limine /boot/limine` e
   `sudo efibootmgr -b <num> -B` (a entrada "Limine" listada pelo `efibootmgr`).

## Desbloqueio do LUKS por TPM2

**Automático, desde a instalação.** Como no instalador do Bluefin Dakota, o
`install.sh` deixa o disco pronto para se selar no TPM2 sozinho:

1. logo depois do disko, cria uma chave de recuperação
   (`systemd-cryptenroll --recovery-key`) e uma chave de cadastro aleatória,
   num slot próprio do LUKS, gravada em `/persist/etc/luks/tpm2-auto-enroll.key`
   (só root, dentro do próprio volume cifrado);
2. no fim, mostra a chave de recuperação uma vez; pelo `install-from-vault.sh`
   ela também vai para o cofre (SecretSpec.kdbx ou Bitwarden), como
   `LUKS_RECOVERY_KEY_<HOST>`;
3. no sistema instalado, o `tpm2-auto-enroll.service` roda a cada boot
   enquanto a chave de cadastro existir. Ele espera o Secure Boot ligado e
   fora do Setup Mode (o lanzaboote cadastra as chaves no segundo boot, e até
   lá o PCR 7 ainda muda), roda o mesmo cadastro do `just tpm2-enroll` com
   essa chave e, se der certo, tira o slot dela do LUKS e apaga o arquivo.

Do terceiro boot em diante (ou do primeiro com o Secure Boot ligado), o disco
abre sozinho. `just tpm2-status` mostra se o cadastro ainda está pendente e
a última tentativa. Ao contrário do Dakota, que sela só no PCR 7, a política
é a de baixo (0+2+7+15). Quando o TPM2 recusar (ex.: depois de atualizar o
firmware), abra com a senha ou a chave de recuperação e rode `just tpm2-enroll`.

**Manual** (hosts instalados antes, `--no-tpm2-auto-enroll` ou recadastro),
depois do Secure Boot ativo (o PCR 7 mede o estado dele):

```bash
just tpm2-recovery-key   # primeiro: chave de recuperação (guarde no gerenciador de senhas)
just tpm2-enroll         # PCRs 0+2+7+15 em /dev/disk/by-partlabel/luks; também refaz o cadastro
just tpm2-enroll --pin   # idem, pedindo também um PIN no boot
just tpm2-status         # slots do LUKS, política do TPM2 e PCR 15
just tpm2-revoke         # remove o slot do TPM2
```

Recadastrar (ex.: após atualizar o firmware) é rodar `just tpm2-enroll` de
novo: o slot antigo só é apagado depois que o novo entra. Outros PCRs ou
outro disco: `TPM2_PCRS=... just tpm2-enroll`, `LUKS_DEVICE=... just tpm2-enroll`.

O cadastro exige a chave de recuperação e nunca remove a senha do LUKS. Antes
de mexer no disco, ele ensaia numa cópia do cabeçalho LUKS em RAM: cadastra o
TPM2 e abre a cópia com ele. O ensaio deixa o PCR 15 de fora, porque o sistema
em execução já o mediu; o slot definitivo só se prova reiniciando.

**PIN.** Sem PIN, quem liga o computador chega ao greeter, e só a senha de cada
conta protege os arquivos se o computador inteiro for levado. Com `--pin`, o
TPM só entrega a chave a quem souber o PIN, que é um só para todos que ligam o
computador. Faz mais sentido no notebook (`barbudus`) do que no `bigodon`.
Erros repetidos bloqueiam o TPM por um tempo; a senha do LUKS e a chave de
recuperação continuam abrindo o disco. Ao recadastrar, o PIN é pedido de novo;
`--no-pin` volta ao desbloqueio automático.

Se as medições mudarem, o initrd (systemd) pede a senha do LUKS como antes.

**PCR 15.** O initrd mede a chave do volume no PCR 15 logo depois de abrir o
disco (`tpm2-measure-pcr=yes`, em `modules/nixos/security/tpm2.nix`), e o
cadastro exige o PCR 15 ainda zerado. Assim o TPM só entrega a chave uma vez
por boot, antes de qualquer volume ser aberto. Isso barra dois casos:

- um volume LUKS forjado posto no lugar do verdadeiro, que o initrd abriria
  com a chave do atacante para depois pedir a chave real ao TPM;
- o sistema já em execução pedindo a chave ao TPM.

O `just tpm2-enroll` confere que o PCR 15 já foi medido no boot atual e recusa
o cadastro enquanto o initrd não fizer essa medição (`just tpm2-enroll --force`
ignora a checagem).

Migração de um host cadastrado só com 0+2+7:

1. `just boot` e reinicie: o initrd passa a medir o PCR 15, e o desbloqueio
   continua pelo cadastro antigo.
2. `systemd-analyze pcrs 15` não pode mais mostrar só zeros.
3. `just tpm2-recovery-key`, se o disco ainda não tiver uma, e
   `just tpm2-enroll` (pede a senha do LUKS).
4. Reinicie e confira que o disco abre sozinho.

## Chaves SSH no TPM

Por usuário, com `my.sshTpm.enable = true` no `home` dele
(`modules/home/security/ssh-tpm.nix`). O `ssh-tpm-agent` vira o agente SSH
(`SSH_AUTH_SOCK`) e repassa ao agente do Bitwarden a busca das outras
chaves, então as do cofre continuam valendo. O usuário entra no grupo `tss`; faça login
de novo depois do switch.

```bash
ssh-tpm-keygen -C "$USER@$(hostname)"   # cria ~/.ssh/id_ecdsa.tpm e .pub (-N: com senha)
ssh-tpm-add ~/.ssh/id_ecdsa.tpm         # carrega sem reiniciar o agente
ssh-add -l                              # confere
```

A chave privada nunca sai do TPM: não vai para outra máquina e se perde com
um "Clear TPM" no firmware. Mantenha outra chave cadastrada nos servidores.

## Leitor de digital (barbudus)

```bash
fprintd-enroll
fprintd-verify
```

## Manutenção

O sistema é reconstruído direto do **clone de trabalho**, um clone git comum
de um administrador, indicado por `my.flakeDir` no host (por exemplo
`~/Projetos/lbssousa/nix-config-noctalia`). `/etc/nixos` é só um symlink para
ele, recriado a cada boot (`modules/nixos/core/nix.nix`). Não há espelho nem
sincronização: o que está no clone, commitado ou não, é o que o `switch` aplica.

```text
editar ──just switch──▶ sistema      (depois, quando quiser: commit/push)
```

Cada geração registra a revisão do flake (`nixos-version
--configuration-revision`); um switch com alterações não commitadas fica
marcado com o sufixo `-dirty`. Como o flake é um repositório git, arquivos
novos precisam de `git add` (não de commit) para entrar na build; o `just`
avisa quando há arquivos `.nix` não rastreados.

No clone (ou em qualquer diretório, pelos aliases abaixo):

```bash
just switch / boot / test  # aplica a configuração do clone
just build / diff          # constrói / mostra os pacotes que mudariam
just update                # atualiza o flake.lock e faz commit/push (salvo auto_commit=false)
just upgrade               # update + build + switch ou boot (upgrade_mode)
just validate              # nixfmt + statix + deadnix + flake check
```

O `just upgrade` constrói a próxima geração antes de ativá-la, conforme
`upgrade_mode` (ou a variável `UPGRADE_MODE`): `switch` aplica na hora, `boot`
deixa para o próximo boot e `auto` (padrão) escolhe `boot` quando o kernel ou
os módulos mudaram, ou quando o switch reiniciaria a sessão gráfica (fechando
os apps abertos); senão, `switch` (`scripts/activation-step.sh`). Ex.:
`just upgrade_mode=boot upgrade` ou `UPGRADE_MODE=switch nru`.

Aliases do fish/bash (sempre com o justfile de `/etc/nixos`):

```bash
nrs / nrb / nrt    # just switch / boot / test
nrB / nrd          # just build / diff
nru                # just upgrade: update + build + switch ou boot
nrr                # volta para a geração anterior
ngl / ngc          # lista as gerações / coleta de lixo
```

### home-manager standalone

Usuários com `standaloneHome = true` (o padrão das contas do homed) têm o home-manager fora do `nixos-rebuild`: o NixOS só avalia o
perfil (com o mesmo `pkgs` e o `osConfig` do host) e o publica em
`homeConfigurations."<usuário>@<host>"`. O próprio usuário o aplica, sem run0
nem rebuild do sistema. O `just switch` aplica também o perfil standalone de
quem o chama; na instalação nova, o serviço `home-manager-bootstrap-<usuário>`
faz a primeira ativação antes do greeter (nas contas homed, o
`homed-firstboot`).

```bash
just home switch   # hms: aplica o perfil standalone
just home build    # hmb: só constrói
just home news     # hmn: notícias do home-manager
just home-rollback # hmr: volta para a geração anterior do perfil
home-manager generations  # hmg
```

Logo após a instalação, o clone tem um commit local com os arquivos do host e
dos usuários; envie-o com `git -C /etc/nixos push` (o `origin` é o mesmo do
clone usado na instalação).

O `just switch` roda o `nixos-rebuild --elevate run0`: o flake (incluindo o input
`git+ssh` do `nix-secrets`) é avaliado pelo próprio usuário, que alcança o
GitHub pelo agente SSH (`SSH_AUTH_SOCK`) — nada precisa ser repassado ao root.

A chave residente da YubiKey só é usada no ambiente live (`import-ssh-yubikey.sh`).
No sistema instalado, guarde no Bitwarden (item do tipo chave SSH) uma chave
registrada no GitHub com acesso ao `nix-secrets` antes do primeiro
`just switch`: o app a oferece pelo agente SSH
(`modules/home/security/bitwarden.nix`) e pede o desbloqueio do cofre se ele
estiver travado.

## Chaves no cofre

O perfil `install` do `secretspec.toml` declara o que a instalação precisa. O
nome do projeto ali (`lbssousa-nixos`) não é o de um repositório: é o mesmo
em todas as configurações NixOS (nix-config-noctalia, nix-config-omarchy, ...),
que leem as mesmas entradas, `secretspec/lbssousa-nixos/install/<CHAVE>`,
em um destes cofres:

- **kdbx:** o `~/Dropbox/KeePass/SecretSpec.kdbx`, um cofre KeePass só com os
  segredos do `secretspec.toml` e desbloqueado só por senha (o provedor `kdbx`
  do SecretSpec não aceita a YubiKey do cofre pessoal), com o arquivo
  `keys.txt` inteiro no campo Senha;
- **bitwarden:** notas seguras com esses títulos, com o `keys.txt` inteiro no
  corpo da nota (provedor `bw://?type=securenote&field=notes`).

Migração, uma vez, com o `nix-keys` desbloqueado ao lado deste repositório:

```bash
nix develop -c just store-age-keys   # ou: --nix-keys-dir <dir> --database <arquivo.kdbx>
                                     #  ou: --provider bitwarden [--email <conta>]
```

O script destrava o cofre como o `install-from-vault.sh` (o `.kdbx` é criado,
se ainda não existir),
grava cada `AGE_KEY_*` declarada a partir do `nix-keys` (`sops/age/keys.txt`
para o sistema, `sops/age/<login>/keys.txt` para os usuários), lê cada uma de
volta e mostra a chave pública — confira com os recipients do `.sops.yaml`
do `nix-secrets`. Rodar de novo atualiza as entradas.

Para outro usuário com segredos no home-manager, declare `AGE_KEY_<LOGIN>` no
perfil `install` e rode a migração de novo. Mantenha o `nix-keys` como
cópia fria até a primeira instalação pelo cofre dar certo.

## Problemas comuns

**Sistema não inicia depois de mexer no firmware/TPM2:** digite a senha do LUKS
(fallback) e rode `just tpm2-enroll`.

**Recuperação pelo pendrive:**

```bash
sudo cryptsetup open /dev/disk/by-partlabel/luks crypted
sudo vgchange -ay root_vg
sudo mount -t tmpfs none /mnt
sudo mkdir -p /mnt/{boot,nix,persist,home}
sudo mount -o subvol=@nix /dev/root_vg/root /mnt/nix
sudo mount -o subvol=@persist /dev/root_vg/root /mnt/persist
sudo mount -o subvol=@home /dev/root_vg/root /mnt/home
sudo mount /dev/disk/by-partlabel/ESP /mnt/boot
sudo nixos-enter --root /mnt
```

**Depurar a instalação no ambiente live:** o `live-opencode.sh` abre o
opencode na raiz do clone (a versão do `nixos-unstable`, que vem pronta do
cache). Com `--upstream`, usa a última release do projeto, compilada do
código-fonte (demora e consome RAM do store em tmpfs).

```bash
bash /tmp/nix-config-noctalia/scripts/live-opencode.sh
bash /tmp/nix-config-noctalia/scripts/live-opencode.sh --upstream
```

**Digital, YubiKey ou senha?** O login (TTY e tela de login) aceita só a
senha. `sudo`, `run0` e os pedidos do polkit tentam, nesta ordem, a digital
(até 3 tentativas de 10 s), a YubiKey (só se uma chave cadastrada estiver
conectada) e a senha. Na tela de bloqueio, a digital fica ativa o tempo todo;
Enter com o campo vazio pede o toque na YubiKey. Detalhes em
`modules/nixos/security/pam-policy.nix`; cadastre a YubiKey com
`just yubikey-register` ou em Configurações › Segurança › Entrar com Chave de
Segurança (`~/.config/Yubico/u2f_keys`). As digitais se cadastram em
Configurações › Segurança › Leitor de Impressão Digital; a chave OpenPGP do
cartão e as chaves SSH residentes ficam na mesma página (`Super+Ctrl+K`). Quem vem do authfile central antigo
(`/persist/etc/u2f-mappings`) roda `just yubikey-migrate` antes do `switch`.
