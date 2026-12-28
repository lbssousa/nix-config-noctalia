# Bitwarden Desktop de cada usuário. O app é o Flatpak do sistema
# (nixos/desktop/bitwarden.nix); os dados ficam em
# ~/.var/app/com.bitwarden.desktop.
#
# Agente SSH: em Flatpak, o app escuta em
# ~/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock. O
# SSH_AUTH_SOCK aponta para lá nos shells (sshAuthSock do home-manager, que
# preserva um agente encaminhado por SSH) e no environment.d do systemd --user:
# o Umbriel, a Noctalia, os terminais e tudo o que eles abrem o herdam, mesmo
# antes de o Bitwarden subir. Com o cofre travado, o próprio app pede o
# desbloqueio quando o ssh pede uma chave. Com my.sshTpm.enable, o
# ssh-tpm-agent fica na frente e repassa a este as demais chaves
# (home/security/ssh-tpm.nix).
#
# Serviço do systemd --user, que abre o app com a sessão, direto na bandeja
# (--autostart). O "Iniciar com o sistema" do app fica desligado
# (openAtLogin), senão ele subiria duas vezes. O ExecStartPre segura o início
# até a Noctalia registrar a bandeja (StatusNotifierHost) e o
# xdg-desktop-portal responder: o Electron só consulta os dois ao iniciar.
# Enquanto o Flatpak não estiver instalado (primeiro boot sem rede), o serviço
# não faz nada.
#
# Preferências: o app guarda tudo (inclusive o cofre criptografado) em
# config/Bitwarden/data.json, que ele reescreve inteiro enquanto roda. As de
# `settings` (globais) e `userSettings` (de cada conta logada) entram por cima
# do arquivo, no formato do app (global_<estado>_<chave> e
# user_<id>_<estado>_<chave>), antes de cada início e na ativação, se o app não
# estiver aberto: só o que o agente SSH, o polkit e a bandeja pedem. O resto
# fica como o usuário deixou na interface.
#
# Native messaging do Brave: o Bitwarden só prepara os navegadores em Flatpak
# que conhece, e o Brave não é um deles. No diretório do Firefox em Flatpak ele
# põe o soquete e o desktop_proxy; o Brave recebe acesso a esse diretório
# (nixos/desktop/brave.nix), e o manifesto dele, gravado aqui, aponta para o
# proxy dali. É uma cópia, e não um link: o sandbox não enxerga o /nix/store.
{
  flake.modules.homeManager.bitwarden =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      inherit (osConfig.my.bitwarden) appId package;
      flatpak = lib.getExe osConfig.services.flatpak.package;

      home = config.home.homeDirectory;
      appDir = "${home}/.var/app/${appId}";
      sock = "${appDir}/data/.bitwarden-ssh-agent.sock";

      firefoxHosts = "${home}/.var/app/org.mozilla.firefox/.mozilla/native-messaging-hosts";
      braveHosts = "${home}/.var/app/com.brave.Browser/config/BraveSoftware/Brave-Browser/NativeMessagingHosts";
      braveManifest = pkgs.writeText "com.8bit.bitwarden.json" (
        builtins.toJSON {
          name = "com.8bit.bitwarden";
          description = "Bitwarden desktop <-> browser bridge";
          path = "${firefoxHosts}/.bitwarden_desktop_proxy";
          type = "stdio";
          allowed_origins = [ "chrome-extension://nngceckbapebfimnlniiiahkandclblb/" ];
        }
      );

      settings = pkgs.writeText "bitwarden-settings.json" (
        builtins.toJSON {
          global_desktopSettings_sshAgentEnabled = true;
          # Fechar e minimizar levam à bandeja: o agente SSH continua de pé.
          global_desktopSettings_runInBackground = true;
          global_desktopSettings_openAtLogin = false;
        }
      );
      userSettings = pkgs.writeText "bitwarden-user-settings.json" (
        builtins.toJSON {
          # Desbloqueio pelo polkit, depois do primeiro com a senha mestra.
          biometricSettings_biometricUnlockEnabled = true;
        }
      );

      # Sem o data.json (primeira execução), cria um só com as preferências: o
      # app trata o arquivo sem stateVersion como estado vazio e mantém o que
      # já estiver nele.
      applySettings = pkgs.writeShellApplication {
        name = "bitwarden-apply-settings";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.jq
        ];
        text = ''
          data=${lib.escapeShellArg "${appDir}/config/Bitwarden/data.json"}

          if ${flatpak} ps --columns=application 2>/dev/null | grep -qx ${appId}; then
            echo "Bitwarden aberto: as preferências do Nix entram no próximo início dele." >&2
            exit 0
          fi

          mkdir -p "$(dirname "$data")"
          [[ -s $data ]] || echo '{}' >"$data"

          tmp=$(mktemp "$data.XXXXXX")
          trap 'rm -f "$tmp"' EXIT
          jq --slurpfile global ${settings} --slurpfile user ${userSettings} '
            . + $global[0]
            | reduce ((.global_account_accounts // {}) | keys[]) as $id (.;
                . + ($user[0] | with_entries(.key = "user_\($id)_\(.key)")))
          ' "$data" >"$tmp"
          chmod 600 "$tmp"
          mv "$tmp" "$data"
        '';
      };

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
      sshAuthSock = {
        enable = true;
        initialization = {
          bash = "export SSH_AUTH_SOCK=${lib.escapeShellArg sock}";
          fish = "set -x SSH_AUTH_SOCK ${lib.escapeShellArg sock}";
          nushell = "$env.SSH_AUTH_SOCK = ${builtins.toJSON sock}";
        };
        systemd.socketProviderUnit = "bitwarden.service";
      };

      home.activation = {
        # Depois do linkGeneration, que apaga os links de gerações antigas.
        bitwardenNativeMessaging = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          run mkdir -p ${lib.escapeShellArg firefoxHosts} ${lib.escapeShellArg braveHosts}
          run rm -f ${lib.escapeShellArg "${braveHosts}/com.8bit.bitwarden.json"}
          run install -m 0644 ${braveManifest} ${lib.escapeShellArg "${braveHosts}/com.8bit.bitwarden.json"}
        '';

        bitwardenSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          run ${lib.getExe applySettings} || warnEcho "bitwarden-apply-settings falhou."
        '';
      };

      systemd.user = {
        sessionVariables.SSH_AUTH_SOCK = sock;

        services.bitwarden = {
          Unit = {
            Description = "Bitwarden";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
            ConditionPathExists = "/var/lib/flatpak/app/${appId}";
          };
          Service = {
            ExecStartPre = [
              (lib.getExe waitForDesktop)
              (lib.getExe applySettings)
            ];
            ExecStart = "${lib.getExe package} --autostart";
            # O flatpak run põe o app num scope próprio, fora do cgroup do
            # serviço; o flatpak kill o encerra com SIGKILL.
            ExecStop = "-${flatpak} kill ${appId}";
            SuccessExitStatus = "SIGKILL";
            TimeoutStartSec = 90;
            Restart = "on-failure";
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
