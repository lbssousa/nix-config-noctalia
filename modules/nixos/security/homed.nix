# systemd-homed para as contas com my.users.<u>.homed (flake/lib.nix). Sem
# nenhuma, o módulo não liga nada.
#
# O home de cada conta é uma imagem LUKS própria em /home/<usuário>.home, com
# btrfs dentro, montada em /home/<usuário> no login e destrancada pela senha
# ou pela chave FIDO2 cadastrada (hmac-secret), pelo pam_systemd_home que o
# NixOS põe em todas as pilhas PAM com o homed ligado. Fora da sessão, nem o
# root lê o home. O registro da conta (UID, grupos, nome, chaves) mora no
# próprio home, assinado pela chave do host em /var/lib/systemd/home, que fica
# no /persist com o resto de /var/lib/systemd (core/preservation.nix).
#
# As contas não são declaradas aqui: o NixOS não sabe criar contas do homed,
# e elas ficam fora de users.users (core/users.nix). O que o Nix sabe delas
# (UID de my.users, grupos de my.accountGroups, nome do nix-secrets, shell,
# opções do homectl e a ativação do home-manager standalone) vai para
# /etc/homed-users.json, lido pelo `homed-create <usuário>`, que:
#   1. pede a senha nova uma vez (ou a lê de NEWPASSWORD) e cria a conta com
#      o homectl, com esses dados e as opções extras da linha de comando
#      (--fido2-device=auto, --recovery-key=yes, --disk-size=...);
#   2. abre o home (`homectl activate`, com a mesma senha) e, dentro dele, move
#      para o home o que o instalador deixou na área de espera
#      (my.homedSeedDir/<usuário>: o clone do flake, a chave age pessoal),
#      já que antes da conta não há home onde gravar;
#   3. faz a primeira ativação do home-manager como o usuário: a sessão
#      gráfica depende dos arquivos do HM. Depois, quem ativa é o próprio
#      usuário (`just home switch`), como nas demais contas standalone.
# Numa conta que já existe, pede a senha atual (ou PASSWORD) e só refaz os
# passos 2 e 3.
#
# Numa instalação nova, ninguém consegue entrar para rodar o comando (o root
# vem trancado): o serviço homed-firstboot roda, antes do greeter, o
# homed-create de cada conta que ainda não existe, no tty1. Para cadastrar a
# YubiKey depois: `homectl update <usuário> --fido2-device=auto`.
#
# Contas fora do wheel (provisional) nascem com uma senha provisória, a mesma
# para todas: my.homedProvisionalPassword ou, sem ela, pedida uma vez só pelo
# homed-firstboot. O homed não aceita senha vazia (ela é a chave do LUKS). Depois da preparação, o homed-create
# liga o passwordChangeNow e cada usuário escolhe a sua no primeiro login
# (greetd corrigido, teste homed-first-login). Elas também não rodam o
# `just home switch`: o home-manager-sync, serviço de usuário, ativa no login
# a geração do último nixos-rebuild quando ela difere do perfil ativo.
#
# Espaço em disco: todas as contas têm a mesma cota, calculada no host:
# o tamanho do sistema de arquivos do /home, menos a reserva do sistema
# (my.homedReservePercent; /nix, /persist e containers moram no mesmo btrfs),
# dividido pelo número de contas. É sobre o tamanho total, não o livre: o
# livre muda com quem está na sessão, porque o homed encolhe a imagem ao mínimo
# no logout e a devolve no login (auto-resize-mode shrink-and-grow, padrão com
# btrfs). A soma das cotas mais a reserva dá o disco, então todos cabem abertos
# ao mesmo tempo. O homed-create cria a conta com a cota; se ela mudar (disco,
# reserva ou número de contas), o serviço homed-session-<usuário> a reaplica no
# login, com o home aberto, quando o homed não precisa da senha. Quem já usa
# mais que a cota nova fica como está até liberar espaço. A redistribuição
# automática do homed (--rebalance-weight) fica desligada: no systemd 262, ao
# abrir um home ela o esticou até quase todo o espaço livre do disco, e o
# nix-daemon, sem espaço no /nix, falhou.
#
# Migração de uma conta local: o homed não cria a conta enquanto existir
# /home/<usuário>. O homed-create move o home antigo para
# /home/.antes-do-homed/<usuário> (só do root), cria a conta e copia o conteúdo
# para o home novo, se couber na cota. O antigo nunca é apagado: fica para
# conferir e remover à mão. Os containers rootless não vão junto: os arquivos
# deles pertencem a subuids que o home do homed não mapeia. Pelo mesmo motivo,
# os subuids destas contas vêm da faixa de containers do systemd (524288 em
# diante), a única que o home do homed aceita.
#
# Coleta de lixo do Nix: com o home trancado, as raízes que apontam para dentro
# dele somem, e o nix-gc apagaria a geração do home-manager em uso. O
# homed-session-<usuário> a segura em /nix/var/nix/gcroots/homed.
#
# A digital só destranca a tela com o home ativo. Com lockscreen.lock_home,
# a senha ou a chave FIDO2 cadastrada no homed reabre o volume.
{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (config.my) users;
  homedUsers = lib.filterAttrs (_: u: u.homed) users;
in
{
  flake.modules.nixos.homed =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.homedUsers;
      seedDir = config.my.homedSeedDir;
      oldHomes = "/home/.antes-do-homed";

      # A cota de cada conta, em bytes (múltiplo de 1 MiB).
      homedQuota = pkgs.writeShellApplication {
        name = "homed-quota";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          total=$(df -B1 --output=size /home | tail -n 1)
          accounts=$(jq length /etc/homed-users.json)
          mib=$((1024 * 1024))
          echo $((total * (100 - ${toString config.my.homedReservePercent}) / 100 / accounts / mib * mib))
        '';
      };

      # Com o home aberto: a cota atual e a raiz do nix-gc.
      homedSession = pkgs.writeShellApplication {
        name = "homed-session";
        runtimeInputs = [
          config.systemd.package
          homedQuota
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          user=$1 action=$2
          roots=/nix/var/nix/gcroots/homed
          generation=$(readlink -f "/home/$user/.local/state/nix/profiles/home-manager" || true)
          if [[ $generation == /nix/store/* && -e $generation ]]; then
            mkdir -p "$roots"
            ln -sfnT "$generation" "$roots/$user"
          fi
          [[ $action == start ]] || exit 0

          want=$(homed-quota)
          have=$(homectl inspect --json=short "$user" |
            jq -r '[.perMachine[]?.diskSize | select(. != null)] | last // 0')
          # Diferenças de até 1% (arredondamento do homed) não contam.
          (((have > want ? have - want : want - have) * 100 > want)) || exit 0
          echo "Cota de $user: $(numfmt --to=iec "$have") → $(numfmt --to=iec "$want")."
          # Com o home aberto, a chave está no keyring do homed e nenhuma senha
          # é pedida. Encolher abaixo do que está em uso falha sem mexer em nada.
          homectl --no-ask-password resize "$user" "$want" ||
            echo "Não foi possível aplicar a cota agora; nova tentativa no próximo login." >&2
        '';
      };
      provisionalPassword = config.my.homedProvisionalPassword;

      # Roda como root, com o home aberto pelo homed-create.
      homedPopulate = pkgs.writeShellApplication {
        name = "homed-populate";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.rsync
          pkgs.util-linux
        ];
        text = ''
          user=$1 uid=$2 gid=$3 activation=$4
          home=/home/$user
          seed=${seedDir}/$user
          old=${oldHomes}/$user

          # Uma vez só: a marca evita que rodar o homed-create de novo traga de
          # volta o que o usuário já apagou.
          if [[ -d $old && ! -e $old.copiado ]]; then
            containers=.local/share/containers
            note=$home/HOME-ANTERIOR.txt
            need=$(du -sB1 --exclude="$old/$containers" "$old" | cut -f1)
            free=$(df -B1 --output=avail "$home" | tail -n 1)
            if ((need > free * 95 / 100)); then
              echo "O home anterior de $user ($(numfmt --to=iec "$need")) não cabe na cota: fica em $old."
              printf '%s\n' \
                "O home anterior desta conta não coube na cota nova e não foi copiado." \
                "Ele está em $old, só acessível pelo root." >"$note"
            else
              echo "Copiando o home anterior de $user ($(numfmt --to=iec "$need"))..."
              if rsync -aHAX --numeric-ids --info=progress2 \
                --usermap="$(stat -c %u "$old"):$uid" --groupmap="$(stat -c %g "$old"):$gid" \
                --exclude="/$containers" "$old/" "$home/"; then
                touch "$old.copiado"
                echo "Copiado. O original continua em $old; confira e apague-o depois."
              else
                echo "Parte do home anterior de $user não foi copiada; o original está em $old."
                printf '%s\n' \
                  "Parte do home anterior desta conta não foi copiada." \
                  "O original está em $old, só acessível pelo root." >"$note"
              fi
            fi
            if [[ -e $note ]]; then
              chown "$uid:$gid" "$note"
            fi
          fi

          if [[ -d $seed ]]; then
            echo "Movendo para $home o que o instalador deixou em $seed..."
            # Item por item: copiar "$seed/." levaria o dono e o modo da área de
            # espera (root, 0700) para a raiz do home.
            find "$seed" -mindepth 1 -maxdepth 1 -printf '%P\0' |
              while IFS= read -r -d "" item; do
                cp -a --reflink=auto "$seed/$item" "$home/"
                chown -R "$uid:$gid" "$home/$item"
              done
            rm -rf "$seed"
          fi

          if [[ -n $activation ]]; then
            echo "Primeira ativação do home-manager de $user..."
            # setpriv, não runuser: sem sessão PAM. Ao fim de uma sessão, o
            # logind avisa o homed, que tranca o home no meio da preparação.
            setpriv --reuid="$uid" --regid="$gid" --init-groups -- env -i \
              HOME="$home" USER="$user" LOGNAME="$user" \
              PATH=/run/current-system/sw/bin \
              HOME_MANAGER_BACKUP_EXT=bkp \
              "$activation/activate"
          fi
        '';
      };

      homedCreate = pkgs.writeShellApplication {
        name = "homed-create";
        runtimeInputs = [
          config.systemd.package
          homedQuota
          pkgs.jq
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.util-linux
        ];
        text = ''
          if [[ $# -lt 1 || $1 == -h || $1 == --help ]]; then
            echo "Uso: homed-create <usuário> [opções do homectl create...]" >&2
            echo "Contas: $(jq -r 'keys | join(" ")' /etc/homed-users.json)" >&2
            exit 1
          fi
          [[ $EUID -eq 0 ]] || { echo "Rode como root (run0 homed-create ...)." >&2; exit 1; }
          user=$1
          shift
          entry=$(jq -ce --arg u "$user" '.[$u]' /etc/homed-users.json) ||
            { echo "$user não é conta do homed neste host (my.users.$user.homed)." >&2; exit 1; }
          field() { jq -r --arg f "$1" '.[$f] // empty' <<<"$entry"; }
          uid=$(field uid)

          # A senha é pedida uma vez e passada ao homectl pelo ambiente
          # (NEWPASSWORD na criação, PASSWORD para abrir o home).
          ask() { local p; printf '%s' "$1" >/dev/tty; read -rs p </dev/tty; echo >/dev/tty; printf '%s' "$p"; }

          provisional=$(jq -r '.provisional' <<<"$entry")
          size=$(homed-quota)
          old=${oldHomes}/$user

          if homectl inspect "$user" >/dev/null 2>&1; then
            echo "A conta $user já existe no homed: só a preparação do home."
            created=false
            if [[ -z ''${PASSWORD:-} ]]; then
              PASSWORD=$(ask "Senha de $user: ")
              export PASSWORD
            fi
          else
            if [[ -z ''${NEWPASSWORD:-} ]]; then
              while :; do
                NEWPASSWORD=$(ask "Senha nova de $user: ")
                [[ -n $NEWPASSWORD ]] || { echo "A senha não pode ser vazia."; continue; }
                [[ $(ask "Repita a senha: ") == "$NEWPASSWORD" ]] && break
                echo "As senhas não conferem; de novo."
              done
            fi
            export NEWPASSWORD
            export PASSWORD=''${PASSWORD:-$NEWPASSWORD}
            # O homed recusa a conta se o diretório existe, mesmo vazio.
            moved=false
            if [[ -d /home/$user ]] && ! mountpoint -q "/home/$user" && ! rmdir "/home/$user" 2>/dev/null; then
              [[ ! -e $old ]] || { echo "Existem /home/$user e $old; deixe só um deles." >&2; exit 1; }
              install -d -m 700 ${oldHomes}
              mv "/home/$user" "$old"
              moved=true
            fi
            # Com o disco quase cheio (o home anterior ainda ocupa espaço), a
            # imagem nasce menor; o homed-session a leva à cota depois.
            free=$(df -B1 --output=avail /home | tail -n 1)
            if ((size > free * 85 / 100)); then
              size=$((free * 85 / 100))
            fi
            echo "Criando a conta $user ($(numfmt --to=iec "$size"))..."
            mapfile -t extra < <(jq -r '.createArgs[]' <<<"$entry")
            # A provisória pode ser curta e repetida entre as contas.
            $provisional && extra=(--enforce-password-policy=no "''${extra[@]}")
            if ! homectl create "$user" \
              --uid="$uid" \
              --real-name="$(field realName)" \
              --member-of="$(jq -r '.groups | join(",")' <<<"$entry")" \
              --shell="$(field shell)" \
              --disk-size="$size" \
              --rebalance-weight=off \
              "''${extra[@]}" "$@"; then
              # Sem a conta, o home volta ao lugar: uma geração anterior do
              # sistema ainda abre a conta local.
              if $moved; then
                mv "$old" "/home/$user"
              fi
              exit 1
            fi
            created=true
          fi

          # A cota e a redistribuição desligada, também nas contas que já
          # existem. O homectl grava os dois na seção perMachine do registro
          # (peso 0 ou ausente: desligada); o tamanho só muda se diferir em
          # mais de 1%.
          perMachine() {
            homectl inspect --json=short "$user" |
              jq -r --arg f "$1" '[.perMachine[]?[$f] | select(. != null)] | last // empty'
          }
          weight=$(perMachine rebalanceWeight)
          if [[ -n $weight && $weight != 0 ]]; then
            echo "Desligando a redistribuição automática do disco de $user."
            homectl update "$user" --rebalance-weight=off
          fi
          have=$(perMachine diskSize)
          if ! $created && { [[ -z $have ]] || (( (have > size ? have - size : size - have) * 100 > size )); }; then
            echo "Cota do home de $user: $(numfmt --to=iec "$size")."
            homectl resize "$user" "$size"
          fi

          # Abre o home pelo tempo da preparação e o tranca de novo, se não
          # estava aberto. activate/deactivate explícitos, não `homectl with`:
          # o homed tranca sozinho o home de quem fica sem sessões, e assim ele
          # só fecha quando a preparação termina.
          if homectl inspect "$user" | grep -q 'State: active'; then
            opened=false
          else
            homectl activate "$user"
            opened=true
          fi
          # O grupo pessoal do homed tem o mesmo número do UID.
          status=0
          ${lib.getExe homedPopulate} "$user" "$uid" "$uid" "$(field homeManager)" || status=$?
          if $opened; then
            homectl deactivate "$user" || true
          fi
          [[ $status -eq 0 ]] || { echo "A preparação do home de $user falhou." >&2; exit "$status"; }
          # Só agora: com a troca pendente, o homed não abriria o home acima.
          if $created && $provisional; then
            homectl update "$user" --password-change-now=yes
            echo "Pronto: $user entra pelo greeter com a senha provisória e escolhe a sua."
          else
            echo "Pronto: $user pode entrar pelo greeter."
          fi
        '';
      };

      homedFirstboot = pkgs.writeShellApplication {
        name = "homed-firstboot";
        runtimeInputs = [
          config.systemd.package
          pkgs.jq
          homedCreate
        ];
        text = ''
          ask() { local p; printf '%s' "$1" >/dev/tty; read -rs p </dev/tty; echo >/dev/tty; printf '%s' "$p"; }
          provisional=${
            lib.escapeShellArg (lib.optionalString (provisionalPassword != null) provisionalPassword)
          }
          for user in $(jq -r 'keys[]' /etc/homed-users.json); do
            homectl inspect "$user" >/dev/null 2>&1 && continue
            printf '\033[H\033[2J'
            echo "Primeiro boot: criando a conta $user (systemd-homed)."
            if [[ $(jq -r --arg u "$user" '.[$u].provisional' /etc/homed-users.json) == true ]]; then
              echo "A conta nasce com a senha provisória, a mesma das outras contas fora"
              echo "do wheel; $user escolhe a própria senha no primeiro login."
              echo
              while [[ -z $provisional ]]; do
                provisional=$(ask "Senha provisória das contas fora do wheel: ")
                [[ -n $provisional ]] || { echo "A senha não pode ser vazia."; continue; }
                [[ $(ask "Repita a senha: ") == "$provisional" ]] && break
                echo "As senhas não conferem; de novo."
                provisional=
              done
              until NEWPASSWORD=$provisional homed-create "$user"; do
                echo
                echo "Não deu certo; tecle Enter para tentar de novo."
                read -r </dev/tty
              done
              continue
            fi
            echo "O home fica cifrado com a senha escolhida aqui; a YubiKey pode ser"
            echo "cadastrada depois com: homectl update $user --fido2-device=auto"
            echo
            until homed-create "$user"; do
              echo
              echo "Não deu certo; tente de novo."
            done
          done
        '';
      };
    in
    {
      options.my = {
        homedUsers = lib.mkOption {
          description = ''
            Contas do systemd-homed deste host; por padrão, as de my.users com
            homed = true. O teste de VM (flake/tests.nix) define as suas.
          '';
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                uid = lib.mkOption { type = lib.types.int; };
                groups = lib.mkOption { type = lib.types.listOf lib.types.str; };
                realName = lib.mkOption { type = lib.types.str; };
                provisional = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                  description = ''
                    Nasce com a senha provisória comum (pedida uma vez pelo
                    homed-firstboot) e troca obrigatória no primeiro login, e
                    o home-manager é ativado no login (home-manager-sync), não
                    pelo `just home switch`.
                  '';
                };
                createArgs = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Opções a mais do homectl create (antes das da linha de comando).";
                };
                homeManager = lib.mkOption {
                  type = lib.types.nullOr lib.types.package;
                  default = null;
                  description = "Pacote de ativação do home-manager (com ./activate); null: sem ativação.";
                };
              };
            }
          );
          default = lib.mapAttrs (name: u: {
            inherit (u) uid;
            provisional = !u.sudo;
            groups = config.my.accountGroups.${name};
            realName = inputs.nix-secrets.${name}.fullName or name;
            homeManager = config.my.homeConfigurations.${name}.activationPackage or null;
          }) homedUsers;
          defaultText = lib.literalMD "as contas de my.users com homed = true";
        };

        homedReservePercent = lib.mkOption {
          type = lib.types.ints.between 5 90;
          default = 30;
          example = 40;
          description = ''
            Parte do disco do /home, em %, que fica para o sistema (/nix,
            /persist, containers, Flatpaks). O resto é dividido em cotas iguais
            entre as contas do homed.
          '';
        };

        homedProvisionalPassword = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Senha provisória das contas provisional, trocada no primeiro login.
            Fica legível no /nix/store: só para isso. null: o homed-firstboot
            a pede uma vez.
          '';
        };

        homedSeedDir = lib.mkOption {
          type = lib.types.str;
          default = "/persist/homed-seed";
          description = ''
            Área de espera (só do root) do que o instalador põe no home das
            contas homed antes de elas existirem: <dir>/<usuário>/<caminho no
            home>. O homed-create move o conteúdo para o home e apaga o resto.
          '';
        };
      };

      config = lib.mkIf (cfg != { }) {
        # Os usuários nixbld* têm UIDs altos por padrão e o userdbd os
        # classifica como "regulares". Este host não usa o fluxo de primeiro
        # boot do systemd-homed (usa homed-firstboot/homed-create), então o
        # aviso é inócuo.
        services.userdbd.silenceHighSystemUsers = true;

        services.homed = {
          enable = true;
          # Contas criadas pelo homed-firstboot/homed-create, com os dados do
          # Nix, nunca pelo assistente genérico do homectl.
          promptOnFirstBoot = false;
          settings.Home = {
            DefaultStorage = "luks";
            DefaultFileSystemType = "btrfs";
          };
        };

        environment.etc."homed-users.json".text = builtins.toJSON (
          lib.mapAttrs (
            _: u:
            u
            // {
              shell = "/run/current-system/sw/bin/fish";
              homeManager = if u.homeManager == null then null else "${u.homeManager}";
            }
          ) cfg
        );

        environment.systemPackages = [
          homedCreate
          homedFirstboot
          homedQuota
        ];

        system = {
          # /etc/subuid e /etc/subgid: o NixOS só os escreve para users.users.
          activationScripts.homedSubids = {
            deps = [ "users" ];
            text = lib.concatStrings (
              lib.mapAttrsToList (name: u: ''
                for file in /etc/subuid /etc/subgid; do
                  if ! grep -qs '^${name}:' "$file"; then
                    echo '${name}:${toString (524288 + (u.uid - 1000) * 65536)}:65536' >> "$file"
                  fi
                done
              '') cfg
            );
          };

          # Tirar uma conta local de users.users a apaga na hora, com a sessão
          # aberta e antes de o homed ter a dela.
          preSwitchChecks.homedMigration = ''
            if [[ ''${2:-} == switch || ''${2:-} == test ]]; then
              for user in ${lib.escapeShellArgs (lib.attrNames cfg)}; do
                if ${pkgs.gnugrep}/bin/grep -qs "^$user:" /etc/passwd; then
                  echo "A conta $user ainda é local e passa ao systemd-homed: aplique com 'just boot' e reinicie."
                  exit 1
                fi
              done
            fi
          '';
        };

        security.polkit.extraConfig = ''
          polkit.addRule(function (action, subject) {
            var units = ${
              builtins.toJSON (lib.mapAttrs (_: u: "noctalia-lock-home@${toString u.uid}.service") cfg)
            };
            if (action.id == "org.freedesktop.systemd1.manage-units" &&
                action.lookup("verb") == "start" && subject.local && subject.active &&
                units[subject.user] && action.lookup("unit") == units[subject.user]) {
              return polkit.Result.YES;
            }
          });
        '';

        systemd = {
          # Contas provisional: ativa no login a geração do home-manager do
          # último nixos-rebuild (/etc/homed-users.json), quando o perfil ativo é
          # outro. Sem ordem com a sessão gráfica: o activate reinicia serviços
          # de usuário e esperar por eles travaria o login.
          user.services.home-manager-sync = lib.mkIf (lib.any (u: u.provisional) (lib.attrValues cfg)) {
            description = "Ativação da geração atual do home-manager";
            wantedBy = [ "default.target" ];
            unitConfig.ConditionUser = lib.mapAttrsToList (name: _: "|${name}") (
              lib.filterAttrs (_: u: u.provisional) cfg
            );
            path = [
              config.nix.package
              pkgs.coreutils
              pkgs.jq
            ];
            environment.HOME_MANAGER_BACKUP_EXT = "bkp";
            serviceConfig.Type = "oneshot";
            script = ''
              want=$(jq -r --arg u "$USER" '.[$u].homeManager // empty' /etc/homed-users.json)
              [[ -n $want ]] || exit 0
              have=$(readlink -f "$HOME/.local/state/nix/profiles/home-manager" || true)
              [[ $have == "$want" ]] && exit 0
              echo "Ativando $want (perfil ativo: ''${have:-nenhum})."
              exec "$want/activate"
            '';
          };

          tmpfiles.rules = [ "d ${seedDir} 0700 root root - -" ];

          # Sobe com o gerenciador do usuário e para antes dele, com o home
          # aberto nos dois casos; num switch, reaplica a cota se ela mudou.
          services =
            lib.mapAttrs' (
              name: u:
              lib.nameValuePair "homed-session-${name}" {
                description = "Cota do home e raiz do nix-gc de ${name}";
                wantedBy = [ "user@${toString u.uid}.service" ];
                partOf = [ "user@${toString u.uid}.service" ];
                after = [ "user@${toString u.uid}.service" ];
                restartTriggers = [ config.environment.etc."homed-users.json".source ];
                serviceConfig = {
                  Type = "oneshot";
                  RemainAfterExit = true;
                  ExecStart = "${lib.getExe homedSession} ${name} start";
                  ExecStop = "${lib.getExe homedSession} ${name} stop";
                };
              }
            ) cfg
            // lib.mapAttrs' (
              name: u:
              lib.nameValuePair "noctalia-lock-home@${toString u.uid}" {
                description = "Bloquear o home de ${name} com a tela";
                serviceConfig = {
                  Type = "oneshot";
                  ExecStart = "${pkgs.systemd}/bin/homectl lock ${name}";
                };
              }
            ) cfg
            // {
              # Antes do greeter e do getty do tty1, que ele usa; sai na hora quando
              # todas as contas existem.
              homed-firstboot = {
                description = "Criação das contas do systemd-homed que ainda não existem";
                wantedBy = [ "multi-user.target" ];
                # Só no boot: num switch, tomaria o tty1 com a sessão gráfica aberta.
                # Para criar as contas novas sem reiniciar: `run0 homed-firstboot`.
                restartIfChanged = false;
                requires = [ "systemd-homed.service" ];
                after = [
                  "systemd-homed.service"
                  "systemd-user-sessions.service"
                  "plymouth-quit-wait.service"
                ];
                before = [
                  "display-manager.service"
                  "getty@tty1.service"
                ];
                serviceConfig = {
                  Type = "oneshot";
                  RemainAfterExit = true;
                  ExecStartPre = lib.optional config.boot.plymouth.enable "-${config.boot.plymouth.package}/bin/plymouth quit";
                  ExecStart = lib.getExe homedFirstboot;
                  StandardInput = "tty";
                  StandardOutput = "tty";
                  StandardError = "tty";
                  TTYPath = "/dev/tty1";
                  TTYReset = true;
                  TTYVHangup = true;
                };
              };
            };
        };

        # Os grupos suplementares precisam existir em /etc/group: o homed
        # ignora os que não existem.
        assertions = lib.concatLists (
          lib.mapAttrsToList (
            name: u:
            map (group: {
              assertion = config.users.groups ? ${group};
              message = "my.homedUsers.${name}: o grupo ${group} não existe em users.groups.";
            }) u.groups
          ) cfg
        );
      };
    };
}
