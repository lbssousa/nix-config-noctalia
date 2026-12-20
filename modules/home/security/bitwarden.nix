# Bitwarden Desktop (nixpkgs) de cada usuário com my.bitwarden.enable, lado a
# lado com o KeePassXC (home/security/keepassxc.nix), que continua instalado.
#
# Serviço do systemd --user, como o do KeePassXC, que abre o app direto na
# bandeja (--autostart); sobe com a sessão quando o Bitwarden é o gerenciador
# de senhas padrão (home/security/password-manager.nix, que o inicia). O "Iniciar com o
# sistema" do próprio app deve ficar desligado, senão ele grava um
# ~/.config/autostart/bitwarden.desktop e sobe duas vezes. O ExecStartPre
# segura o início até a Noctalia registrar a bandeja (StatusNotifierHost) e o
# xdg-desktop-portal responder: o Electron só consulta os dois ao iniciar.
{
  flake.modules.homeManager.bitwarden =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.bitwarden;
      package = pkgs.bitwarden-desktop;

      # Espera a bandeja e o portal (até o timeout) e depois libera o início
      # de qualquer jeito.
      waitForDesktop = pkgs.writeShellApplication {
        name = "bitwarden-wait-for-desktop";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text = ''
          timeout=''${BITWARDEN_AUTOSTART_TIMEOUT:-60}

          for ((i = 0; i < timeout; i++)); do
            tray=$(busctl --user get-property \
              org.kde.StatusNotifierWatcher /StatusNotifierWatcher \
              org.kde.StatusNotifierWatcher IsStatusNotifierHostRegistered 2>/dev/null || true)

            if [[ $tray == *" true"* ]] &&
              busctl --user --timeout=2 call \
                org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop \
                org.freedesktop.portal.Settings ReadOne ss \
                org.freedesktop.appearance color-scheme &>/dev/null; then
              exit 0
            fi

            sleep 1
          done

          echo "Bandeja ou portal ausentes após ''${timeout}s; iniciando o Bitwarden assim mesmo" >&2
        '';
      };
    in
    {
      options.my.bitwarden.enable = lib.mkEnableOption "Bitwarden Desktop";

      config = lib.mkIf cfg.enable {
        home.packages = [ package ];

        systemd.user.services.bitwarden = {
          Unit = {
            Description = "Bitwarden";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            ExecStartPre = lib.getExe waitForDesktop;
            ExecStart = "${lib.getExe package} --autostart";
            # O ashpd 0.12 (via oo7) toma GTK_USE_PORTAL=1 (nixos/desktop/
            # file-manager.nix) por sandbox e manda o chaveiro para o portal
            # Secret, que recusa o app (ele se faz não-dumpable e o portal não
            # lê /proc/PID/root). Sem o chaveiro não há desbloqueio por polkit;
            # fora do portal ele usa o Secret Service (oo7-daemon) direto.
            UnsetEnvironment = [ "GTK_USE_PORTAL" ];
            TimeoutStartSec = 90;
            Restart = "on-failure";
          };
        };
      };
    };
}
