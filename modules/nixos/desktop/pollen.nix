# Pollen Desktop (pollendesktop.com), o sucessor da Noctalia, como sessão
# opcional ao lado dela: my.pollen.enable = true no host põe "Pollen" na tela de
# login. A sessão "Umbriel" continua com a Noctalia; para voltar, basta
# escolhê-la.
#
# Os pacotes vêm do overlays.pollen do noctalia-nix (mesmo Cachix). O Umbriel,
# o portal e o Luciole passam a ser os do monorepo do Pollen nas duas sessões:
# só cabe uma versão de cada no sistema. A regra default_windowed_fullscreen do
# nosso Umbriel (home/desktop/umbriel.nix) já está no fork lbssousa/pollen.
#
# O que fica igual: greetd, Noctalia Greeter, "Trocar usuário" e homed. O gestor
# de login do Pollen (pollen-login) não entra; do pollen-greeter usa-se só a
# tela de bloqueio, compilada com o serviço PAM noctalia-lock
# (security/pam-policy.nix). A digital é uma pilha à parte, lida ao lado da senha:
# o Pollen a usa quando existe /etc/pam.d/pollen-unlock-fingerprint.
#
# A tela de bloqueio permite alternar entre senha e chave FIDO2. Bloquear
# a tela mantém a home aberta. As pendências da migração estão em PROJETOS.md.
{ inputs, ... }:
{
  flake.modules.nixos.pollen =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      homeReady = import ../security/_home-ready.nix { inherit config lib pkgs; };
      # Confira antes da leitura e na fase account, depois da autenticação.
      requireHome = lib.mkIf ((config.my.homedUsers or { }) != { }) {
        order = 100;
        control = "requisite";
        modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
        args = [
          "quiet"
          "${homeReady}"
        ];
      };
    in
    {
      options.my.pollen.enable = lib.mkEnableOption "a sessão Pollen Desktop ao lado da Noctalia";

      config = lib.mkIf config.my.pollen.enable {
        nixpkgs.overlays = lib.mkAfter [
          inputs.noctalia-nix.overlays.pollen
          (final: prev: {
            # Remover quando noctalia-nix incorporar 403ca731 e f0a5d564.
            pollen-greeter = prev.pollen-greeter.overrideAttrs (old: {
              patches = (old.patches or [ ]) ++ [ ./pollen-greeter.patch ];
            });

            # Sem a Noctalia, o noctalia-pinentry passa a vez ao do Pollen, que
            # sem sessão gráfica usa o pinentry-curses.
            pinentry-noctalia = final.writeShellScriptBin "pinentry-noctalia" ''
              export NOCTALIA_PINENTRY_FALLBACK=${lib.getExe final.pinentry-pollen}
              exec ${lib.getExe prev.pinentry-noctalia} "$@"
            '';
          })
        ];

        environment.systemPackages = [
          pkgs.pollen-session
          pkgs.pollen-desktop
          pkgs.pollen-settings
          pkgs.pollen-greeter # só a tela de bloqueio
          pkgs.pollen-calc
        ];

        services.displayManager.sessionPackages = [ pkgs.pollen-session ];
        systemd.packages = [ pkgs.pollen-session ];

        # O helper só envia o PIN à pilha da chave. A senha continua em noctalia-lock.
        security.pam.services.pollen-unlock-key =
          lib.mkIf (config.security.pam.u2f.enable || (config.my.homedUsers or { }) != { })
            {
              text = lib.mkForce config.security.pam.services.noctalia-lock-key.text;
            };

        # Só a digital: esta pilha não pode perguntar nada (a senha fica na
        # noctalia-lock), por isso sem pam_unix, chave FIDO2 nem homed.
        security.pam.services.pollen-unlock-fingerprint = lib.mkIf config.services.fprintd.enable {
          rules.auth.home-ready = requireHome;
          rules.account.home-ready = requireHome;
          fprintAuth = true;
          unixAuth = false;
          u2f.enable = false;
          rules.auth.systemd_home.enable = lib.mkForce false;
        };

        xdg.portal = {
          configPackages = [ pkgs.pollen-session ];
          extraPortals = [ pkgs.pollen-desktop ];
        };
      };
    };

  # Nas homes de um host com my.pollen.enable: a Noctalia não sobe na sessão
  # Pollen, e os atalhos do Umbriel valem nas duas.
  flake.modules.homeManager.pollen =
    {
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      # O Umbriel publica XDG_CURRENT_DESKTOP no systemd antes do
      # graphical-session.target.
      notInPollen.Unit.ConditionEnvironment = "!XDG_CURRENT_DESKTOP=pollen:umbriel";

      # Traduz os comandos do `noctalia msg` usados em home/desktop/umbriel.nix.
      shellMsg = pkgs.writeShellScript "desktop-shell-msg" ''
        case "''${XDG_CURRENT_DESKTOP:-}" in
          pollen:*) ;;
          *) exec noctalia msg "$@" ;;
        esac
        case "$*" in
          "panel-toggle samuelskovbakke/calculator-plus:panel") exec pollen-calc ;;
          "plugin noctalia/screen_recorder:service all toggle") set -- recording-toggle ;;
          "settings-toggle theme") set -- settings-toggle appearance ;;
          # Sem página Segurança no Pollen.
          "settings-toggle security") set -- settings-toggle ;;
          "session lock") exec umbriel lock ;;
          screenshot-fullscreen) set -- screenshot-output ;;
          volume-mute | mic-mute) set -- "$1-toggle" ;;
          "media play-pause") set -- media-toggle ;;
          "media next" | "media previous") set -- "media-$2" ;;
        esac
        exec pollen-msg "$@"
      '';
    in
    lib.mkIf osConfig.my.pollen.enable {
      my.umbriel.shellMsg = "${shellMsg}";

      systemd.user = {
        services.noctalia = notInPollen;
        services.noctalia-dynamic-wallpaper = notInPollen;
      };
    };
}
