# Bitwarden Desktop, do Flathub (com.bitwarden.desktop), para todos os
# usuários: é o gerenciador de senhas e o agente SSH. O serviço da bandeja, o
# SSH_AUTH_SOCK, as preferências e o native messaging do Brave ficam em
# home/security/bitwarden.nix; o do Firefox em Flatpak é do próprio Bitwarden.
#
# Desbloqueio por polkit: o app no sandbox não instala a ação dele, que vem
# daqui (a mesma do upstream: apps/desktop/resources). O polkitd só lê ações de
# /run/current-system/sw/share/polkit-1/actions.
{
  flake.modules.nixos.bitwarden =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.bitwarden;
      flatpak = lib.getExe config.services.flatpak.package;
    in
    {
      options.my.bitwarden = {
        appId = lib.mkOption {
          type = lib.types.str;
          default = "com.bitwarden.desktop";
          readOnly = true;
          internal = true;
          description = "Id do Bitwarden Desktop no Flathub.";
        };
        package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.writeShellScriptBin "bitwarden" ''
            exec ${flatpak} run ${cfg.appId} "$@"
          '';
          readOnly = true;
          internal = true;
          description = "Comando `bitwarden`, que abre o Flatpak.";
        };
      };

      config = {
        services.flatpak.packages = [ cfg.appId ];

        environment.systemPackages = [
          cfg.package
          (pkgs.writeTextDir "share/polkit-1/actions/com.bitwarden.Bitwarden.policy" ''
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE policyconfig PUBLIC
             "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
             "http://www.freedesktop.org/standards/PolicyKit/1.0/policyconfig.dtd">

            <policyconfig>
                <action id="com.bitwarden.Bitwarden.unlock">
                  <description>Unlock Bitwarden</description>
                  <message>Authenticate to unlock Bitwarden</message>
                  <defaults>
                    <allow_any>no</allow_any>
                    <allow_inactive>no</allow_inactive>
                    <allow_active>auth_self</allow_active>
                  </defaults>
                </action>
            </policyconfig>
          '')
        ];
      };
    };
}
