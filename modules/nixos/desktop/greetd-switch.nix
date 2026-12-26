# "Trocar usuário" com o greetd: uma segunda tela de login, num VT novo.
#
# O greetd encerra o greeter depois do login, então não sobra tela de login
# para onde a Noctalia mande o seat (a ação "Trocar usuário" some sem um
# comando `switch_user`, home/desktop/noctalia.nix). O `greetd-switch-user`,
# que a Noctalia roda depois de bloquear a tela:
#   1. ativa uma tela de login ociosa deste seat, se houver (uma instância
#      anterior, onde ninguém entrou);
#   2. senão, inicia `greetd-switch@<sessão>-<n>`: outro greetd, com o mesmo
#      greeter, no próximo VT livre, e muda para ele (`switch = true`).
# A outra pessoa entra nesse VT; quem saiu volta pelo VT da sua sessão
# (Ctrl+Alt+F1) e desbloqueia.
#
# Quando a sessão aberta no VT novo termina, o greetd chamaria o greeter de
# novo. O `greetd-switch-greeter` vê que a instância já teve uma sessão,
# devolve o seat e sai sem abrir outra; o greetd então encerra ("greeter
# exited without creating a session"), e a instância some. O seat vai para
# a outra sessão de quem entrou por último neste VT, se houver: o Umbriel
# recusa uma segunda sessão do mesmo usuário, então quem volta à própria
# conta pela tela de login cai na sessão que já tinha, como no GDM. Senão,
# vai para a sessão que pediu a troca (o <sessão> do nome da instância). Se
# nenhuma das duas existe, a tela de login fica.
#
# Quem volta à própria conta já digitou a senha no greeter: não precisa
# digitá-la de novo na tela bloqueada. As sessões abertas nestas instâncias
# usam o serviço PAM `greetd-switch` (o do greetd, mais um passo de sessão):
# ao abrir a sessão, depois de autenticar, o `greetd-switch-unlock` pede ao
# logind que desbloqueie as outras sessões dessa pessoa no seat, como o GDM
# faz. A Noctalia atende ao sinal Unlock do logind e tira a tela de
# bloqueio. Uma senha errada não chega a abrir sessão, e nada é
# desbloqueado.
#
# Iniciar a instância passa pelo polkit: a regra abaixo deixa só o `start`
# destas unidades, e só para quem tem uma sessão local ativa. Voltar a uma
# tela de login ociosa é um `loginctl activate`, que o logind já permite à
# sessão ativa (org.freedesktop.login1.chvt).
{
  flake.modules.nixos.greetd-switch =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.services.greetd;
      toml = pkgs.formats.toml { };
      maxPerSession = 4;

      # Roda como o usuário do greeter. $1: o nome da instância.
      greeter = pkgs.writeShellApplication {
        name = "greetd-switch-greeter";
        runtimeInputs = [
          pkgs.systemd
          pkgs.jq
          pkgs.sqlite
          pkgs.coreutils
        ];
        text = ''
          instance=$1
          shift
          state=/run/greetd-switch/$instance
          if [[ -e $state/had-session ]]; then
            # Quem entrou por último neste VT, depois que a instância começou
            # (pam_lastlog2; o greeter também entra aqui, e fica de fora).
            vt=''${XDG_VTNR:-$(basename "$(readlink /proc/self/fd/0)" | tr -dc 0-9)}
            since=$(stat -c %Y "$state/had-session")
            user=$(sqlite3 -readonly /var/lib/lastlog/lastlog2.db \
              "SELECT Name FROM Lastlog2 WHERE TTY = 'tty$vt' AND Name != '$(id -un)' AND Time >= $since ORDER BY Time DESC LIMIT 1" ||
              true)
            seat=$(loginctl show-session "''${instance%-*}" -p Seat --value 2>/dev/null || true)
            # Se essa pessoa já tinha uma sessão no seat (o compositor recusa
            # uma segunda, e a nova acaba na hora), é para ela que o seat vai;
            # senão, volta a quem pediu a troca.
            target=
            if [[ -n $user && -n $seat ]]; then
              target=$(loginctl list-sessions --json=short |
                jq -r --arg user "$user" --arg seat "$seat" --arg tty "tty$vt" \
                  'first(.[] | select(.user == $user and .class == "user" and .seat == $seat and .tty != $tty) | .session) // empty')
            fi
            if loginctl activate "''${target:-''${instance%-*}}"; then
              exit 0
            fi
          fi
          : > "$state/had-session"
          exec "$@"
        '';
      };

      # A configuração do greetd principal, num VT novo e com o greeter acima.
      greetdConfig =
        instance:
        toml.generate "greetd-switch.toml" (
          lib.recursiveUpdate cfg.settings {
            terminal = {
              vt = "next";
              switch = true;
            };
            default_session.command = "${lib.getExe greeter} ${instance} ${cfg.settings.default_session.command}";
            general.service = "greetd-switch";
          }
        );

      # ExecStart: a instância só é conhecida aqui (%i).
      start = pkgs.writeShellScript "greetd-switch-start" ''
        instance=$1
        install -d -m 0700 -o ${cfg.settings.default_session.user} "/run/greetd-switch/$instance"
        rm -f "/run/greetd-switch/$instance/had-session"
        # Fora da pasta do greeter, que é dele.
        config=/run/greetd-switch/$instance.toml
        ${pkgs.gnused}/bin/sed "s|@instance@|$instance|" ${greetdConfig "@instance@"} > "$config"
        exec ${cfg.package}/bin/greetd --config "$config"
      '';

      # pam_exec, como root, ao abrir e fechar a sessão; o PAM_USER já se
      # autenticou. A sessão nova (XDG_SESSION_ID, do pam_systemd) fica de
      # fora.
      unlock = pkgs.writeShellApplication {
        name = "greetd-switch-unlock";
        runtimeInputs = [
          pkgs.systemd
          pkgs.jq
        ];
        text = ''
          [[ ''${PAM_TYPE:-} == open_session && -n ''${PAM_USER:-} ]] || exit 0
          tty=''${PAM_TTY:-}
          for id in $(loginctl list-sessions --json=short |
            jq -r --arg user "$PAM_USER" --arg seat "''${XDG_SEAT:-seat0}" \
              --arg self "''${XDG_SESSION_ID:-}" --arg tty "''${tty#/dev/}" \
              '.[] | select(.user == $user and .class == "user" and .seat == $seat and
                .session != $self and .tty != $tty) | .session'); do
            loginctl unlock-session "$id" || true
          done
        '';
      };

      switchUser = pkgs.writeShellApplication {
        name = "greetd-switch-user";
        runtimeInputs = [
          pkgs.systemd
          pkgs.jq
        ];
        text = ''
          session=''${XDG_SESSION_ID:-$(loginctl show-user "$(id -un)" -p Display --value)}
          if [[ -z $session ]]; then
            echo "greetd-switch-user: no graphical session" >&2
            exit 1
          fi
          seat=$(loginctl show-session "$session" -p Seat --value)

          # 1. Uma tela de login ociosa deste seat.
          for id in $(loginctl list-sessions --json=short |
            jq -r --arg seat "$seat" '.[] | select(.class == "greeter" and .seat == $seat) | .session'); do
            if [[ $(loginctl show-session "$id" -p Active --value) == no ]]; then
              exec loginctl activate "$id"
            fi
          done

          # 2. Uma instância nova.
          for n in $(seq ${toString maxPerSession}); do
            unit="greetd-switch@$session-$n.service"
            if ! systemctl is-active --quiet "$unit"; then
              exec systemctl start --no-ask-password "$unit"
            fi
          done
          echo "greetd-switch-user: every login screen of session $session is in use" >&2
          exit 1
        '';
      };
    in
    {
      systemd.services."greetd-switch@" = {
        description = "Second greetd login screen for switching users (%i)";
        after = [
          "systemd-user-sessions.service"
          "plymouth-quit-wait.service"
        ];
        wants = [ "systemd-user-sessions.service" ];
        restartIfChanged = false;
        serviceConfig = {
          ExecStart = "${start} %i";
          # O greetd sai com 1 quando o greeter encerra sem sessão: é o fim
          # esperado da instância.
          SuccessExitStatus = 1;
          ExecStopPost = "${pkgs.coreutils}/bin/rm -rf /run/greetd-switch/%i /run/greetd-switch/%i.toml";
          IgnoreSIGPIPE = false;
          SendSIGHUP = true;
          TimeoutStopSec = "30s";
          KeyringMode = "shared";
        };
      };

      systemd.tmpfiles.rules = [ "d /run/greetd-switch 0755 root root -" ];

      security.pam.services.greetd-switch.text = lib.mkForce ''
        ${config.security.pam.services.greetd.text}
        session optional ${config.security.pam.package}/lib/security/pam_exec.so quiet ${lib.getExe unlock}
      '';

      security.polkit.extraConfig = ''
        polkit.addRule(function (action, subject) {
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("verb") == "start" &&
              /^greetd-switch@[A-Za-z0-9]+-[1-${toString maxPerSession}]\.service$/.test(action.lookup("unit")) &&
              subject.local && subject.active) {
            return polkit.Result.YES;
          }
        });
      '';

      environment.systemPackages = [ switchUser ];
    };
}
