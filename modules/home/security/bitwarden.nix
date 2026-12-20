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

      # bitwarden-desktop sem o "Process Isolation" do upstream. Ao iniciar, o
      # app chama PR_SET_DUMPABLE=0 e o /proc/PID/root dele passa a ser do
      # root; o xdg-desktop-portal, que lê esse caminho para identificar quem
      # chama, recusa então toda chamada do app ("Portal operation not
      # allowed: Unable to open /proc/PID/root"): sem o color-scheme do
      # portal a interface fica sempre clara. O upstream só pula o isolamento
      # no snap (flatpak/xdg-desktop-portal#785). Aqui o ptrace_scope=1 do
      # Yama já impede outro processo do usuário de depurá-lo, e o bin/bitwarden
      # do nixpkgs já zera o core dump (ulimit -c 0).
      #
      # Sem recompilar: uma cópia em symlinks do pacote, com o app.asar
      # trocado por um cuja condição do isolamento vira sempre falsa, num texto
      # do mesmo tamanho (o cabeçalho do asar guarda tamanhos e offsets; o
      # Electron não confere a integridade no Linux). O build falha se o
      # trecho não aparecer exatamente uma vez, como depois de uma atualização
      # que mude o código.
      #
      # O bin/bitwarden também tira o GTK_USE_PORTAL (nixos/desktop/
      # file-manager.nix), venha o app do serviço, do menu ou do autostart: o
      # ashpd 0.12 (via oo7) o toma por sandbox e manda o chaveiro para o
      # portal Secret em vez do Secret Service (oo7-daemon), onde estão as
      # chaves e de que depende o desbloqueio por polkit.
      package =
        let
          upstream = pkgs.bitwarden-desktop;
          asar = "opt/Bitwarden/resources/app.asar";
        in
        pkgs.runCommand "bitwarden-desktop-${upstream.version}"
          {
            nativeBuildInputs = [ pkgs.perl ];
            inherit (upstream) version meta;
            passthru.upstream = upstream;
          }
          ''
            cp -rs --no-preserve=mode ${upstream} $out

            rm $out/${asar}
            perl -0777 -pe '
              $n = s/if \(!isConfinedSnap\(\)\) \{/if ((0)\/*          *\/) {/g;
              die "trecho do Process Isolation encontrado $n vez(es), esperado 1\n" if $n != 1;
            ' ${upstream}/${asar} > $out/${asar}
            if [ "$(stat -c %s ${upstream}/${asar})" != "$(stat -c %s $out/${asar})" ]; then
              echo "o app.asar mudou de tamanho" >&2
              exit 1
            fi

            rm $out/bin/bitwarden
            {
              echo '#! ${pkgs.runtimeShell} -e'
              echo 'unset GTK_USE_PORTAL'
              sed -e '1d' -e 's|${upstream}/${asar}|'"$out"'/${asar}|' ${upstream}/bin/bitwarden
            } > $out/bin/bitwarden
            chmod +x $out/bin/bitwarden
            grep -qF "$out/${asar}" $out/bin/bitwarden
          '';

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
      options.my.bitwarden = {
        enable = lib.mkEnableOption "Bitwarden Desktop";

        # O pacote corrigido acima, para quem mais abre o app
        # (home/security/password-manager.nix).
        package = lib.mkOption {
          type = lib.types.package;
          default = package;
          readOnly = true;
          internal = true;
          description = "bitwarden-desktop sem o isolamento de processo e sem GTK_USE_PORTAL.";
        };
      };

      config = lib.mkIf cfg.enable {
        home.packages = [ cfg.package ];

        systemd.user.services.bitwarden = {
          Unit = {
            Description = "Bitwarden";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            ExecStartPre = lib.getExe waitForDesktop;
            ExecStart = "${lib.getExe cfg.package} --autostart";
            TimeoutStartSec = 90;
            Restart = "on-failure";
          };
        };
      };
    };
}
