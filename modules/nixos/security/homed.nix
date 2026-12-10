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
# (UID de my.users, grupos de my.accountGroups, nome do nix-secrets e shell)
# vai para /etc/homed-users.json, lido na criação da conta.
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
    { config, lib, ... }:
    let
      cfg = config.my.homedUsers;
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
            };
          }
        );
        default = lib.mapAttrs (name: u: {
          inherit (u) uid;
          groups = config.my.accountGroups.${name};
          realName = inputs.nix-secrets.${name}.fullName or name;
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
          lib.mapAttrs (_: u: u // { shell = "/run/current-system/sw/bin/fish"; }) cfg
        );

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
