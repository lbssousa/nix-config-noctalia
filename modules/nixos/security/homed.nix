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
# (UID de my.users, grupos de my.accountGroups, nome do nix-secrets, shell e
# a ativação do home-manager standalone) vai para /etc/homed-users.json, lido
# pelo `homed-create <usuário>` (`just homed-create`), que:
#   1. cria a conta com o homectl, com esses dados; o homectl pede a senha
#      (ou a lê de NEWPASSWORD) e aceita as opções extras, como
#      --fido2-device=auto, --recovery-key=yes ou --disk-size=;
#   2. faz a primeira ativação do home-manager como o usuário, com o home
#      aberto por `homectl with` (que pede a senha de novo, ou a lê de
#      PASSWORD): o home só existe montado, e a sessão gráfica depende dos
#      arquivos do HM. Depois, quem ativa é o próprio usuário (`just home
#      switch`), como nas demais contas standalone.
# Rodar de novo numa conta que já existe só refaz a ativação.
#
# A digital não destranca o home (o leitor só confirma, não fornece segredo):
# para estas contas, a tela de bloqueio da Noctalia pula a digital e a etapa
# do pam_u2f (home/desktop/noctalia.nix) e vai direto ao "noctalia-lock", onde
# o pam_systemd_home pede a senha ou o PIN e o toque da chave. No sudo, run0 e
# polkit a digital continua, porque ali o home já está aberto.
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

      homedCreate = pkgs.writeShellApplication {
        name = "homed-create";
        runtimeInputs = [
          config.systemd.package
          pkgs.jq
          pkgs.util-linux
          pkgs.coreutils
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

          if homectl inspect "$user" >/dev/null 2>&1; then
            echo "A conta $user já existe no homed; só a ativação do home-manager."
          else
            echo "Criando a conta $user (o homectl pede a senha nova)..."
            homectl create "$user"               --uid="$(field uid)"               --real-name="$(field realName)"               --member-of="$(jq -r '.groups | join(",")' <<<"$entry")"               --shell="$(field shell)"               "$@"
          fi

          activation=$(field homeManager)
          if [[ -z $activation ]]; then
            echo "Sem home-manager declarado para $user: pronto."
            exit 0
          fi
          echo "Primeira ativação do home-manager (o homectl pede a senha de $user para abrir o home)..."
          home=/home/$user
          homectl with "$user" -- runuser -u "$user" -- env -i             HOME="$home" USER="$user" LOGNAME="$user"             PATH=/run/current-system/sw/bin             HOME_MANAGER_BACKUP_EXT=bkp             "$activation/activate"
          echo "Pronto: $user pode entrar pelo greeter."
        '';
      };
    in
    {
      options.my.homedUsers = lib.mkOption {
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
              homeManager = lib.mkOption {
                type = lib.types.nullOr lib.types.package;
                default = null;
                description = "Pacote de ativação do home-manager (com bin/../activate); null: sem ativação.";
              };
            };
          }
        );
        default = lib.mapAttrs (name: u: {
          inherit (u) uid;
          groups = config.my.accountGroups.${name};
          realName = inputs.nix-secrets.${name}.fullName or name;
          homeManager = config.my.homeConfigurations.${name}.activationPackage or null;
        }) homedUsers;
        defaultText = lib.literalMD "as contas de my.users com homed = true";
      };

      config = lib.mkIf (cfg != { }) {
        services.homed = {
          enable = true;
          # Contas criadas pela receita, nunca pelo assistente do primeiro boot.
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

        environment.systemPackages = [ homedCreate ];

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
