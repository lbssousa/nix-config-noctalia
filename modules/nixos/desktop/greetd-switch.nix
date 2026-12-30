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
# Quando a sessão aberta no VT novo termina, o greetd chama o greeter de
# novo, pelo `greetd-switch-greeter`. Se quem entrou por último neste VT já
# tinha outra sessão no seat, o seat vai para ela e a instância some (o
# greeter sai sem abrir sessão, o greetd encerra com "greeter exited without
# creating a session"): o Umbriel recusa uma segunda sessão do mesmo
# usuário, então quem volta à própria conta pela tela de login cai na
# sessão que já tinha, como no GDM. Senão (a pessoa saiu da conta), a tela de
# login fica neste VT, como no GDM; quem pediu a troca volta por ela, com a
# senha ou a digital, e a próxima troca reaproveita essa tela ociosa.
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
# Digital no greeter: quem já tem sessão aberta no seat aparece com um cadeado
# na lista de usuários do greeter ([auth] show_open_sessions) e, ao ser
# escolhido, pode desbloquear essa sessão pela digital, ao lado da senha, como
# na tela de bloqueio. O greeter ([auth] fingerprint_unlock_command) roda o
# `greetd-switch-fprint <usuário>`, que reinicia a
# `greetd-switch-fprint@<usuário>`: como root, ela roda o fprintd-verify desse
# usuário e, se a digital bater, traz a sessão dele para a frente e a
# desbloqueia. O greeter não pode verificar a digital de outra pessoa no
# fprintd, nem o greetd conduzir duas autenticações ao mesmo tempo, daí a
# unidade. O cliente repassa ao greeter, linha a linha, o que a unidade
# escreve em /run/greetd-switch-fprint/<usuário>: ready, retry, no-match,
# exhausted, unavailable, failed (a digital bateu, mas a sessão não voltou)
# ou matched (a sessão está na frente e desbloqueada).
#
# Para onde se volta é uma política só (`sessionPolicy`), a mesma da senha
# digitada no greeter: uma sessão da pessoa neste seat, da classe user, local,
# gráfica (wayland ou x11) e ainda aberta (active ou online). Se houver
# exatamente uma, é ela; com nenhuma ou com duas, nada é desbloqueado (a
# pessoa digita a senha na tela bloqueada). A digital só vale no seat0, onde
# o greetd roda: o polkit e o cliente recusam outro seat. A unidade escolhe a
# sessão antes da leitura e confere de novo depois dela, junto com o greeter
# ainda na frente do seat; se algo mudou, responde failed sem desbloquear. Ela
# para a leitura se o greeter sair da frente, e no máximo 3 leituras erradas
# a cada 2 minutos valem para a conta, somadas entre as execuções; desbloquear
# a sessão da conta (pela senha ou pela digital) zera a contagem.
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
      homeReady = import ../security/_home-ready.nix { inherit config lib pkgs; };
      method = pkgs.runCommand "greetd-switch-method.so" { nativeBuildInputs = [ pkgs.stdenv.cc ]; } ''
        $CC -shared -fPIC -I${lib.getDev pkgs.linux-pam}/include \
          ${./greetd-switch-method.c} -L${lib.getLib pkgs.linux-pam}/lib -lpam -o "$out"
      '';
      # Só uma sessão gráfica bloqueada no seat permite usar a chave.
      # Confira de novo no PAM, independentemente da escolha do greeter.
      lockedSession = pkgs.writeShellScript "greetd-locked-session" ''
        set -eu
        session=$(${lib.getExe sessions} "$PAM_USER" ${fprintSeat})
        [[ -n $session && $session != *$'\n'* ]] || exit 1
        [[ $(${pkgs.systemd}/bin/loginctl show-session "$session" -p LockedHint --value) == yes ]] || exit 1
        exec ${homeReady} "$PAM_USER"
      '';
      greeterUser = cfg.settings.default_session.user;
      fprintDir = "/run/greetd-switch-fprint";
      # As leituras erradas recentes de cada conta: só do root.
      fprintFailDir = "/run/greetd-switch-fprint-fails";
      fprintAttempts = 3;
      fprintWindowSec = 120;
      # O cliente desiste um pouco depois do RuntimeMaxSec da unidade.
      fprintClientTimeoutSec = 330;
      greeterGroup = config.users.users.${greeterUser}.group;
      fprintSeat = "seat0";

      # A política de para onde se volta, sobre a lista que `sessionsJson`
      # monta: os ids das sessões de $uid em $seat da classe user, locais,
      # gráficas e ainda abertas, menos $except e a do VT $tty.
      sessionPolicy = ./greetd-switch-sessions.jq;

      # greetd-switch-sessions <usuário> <seat> [sessão a excluir] [tty a excluir]
      sessions = pkgs.writeShellApplication {
        name = "greetd-switch-sessions";
        runtimeInputs = [
          pkgs.systemd
          pkgs.jq
          pkgs.coreutils
        ];
        text = ''
          user=$1
          seat=$2
          uid=$(id -u -- "$user" 2>/dev/null) || exit 0
          # O list-sessions não traz estado, origem nem tipo: um show-session por candidata.
          list=$(loginctl list-sessions --json=short)
          for id in $(jq -r --argjson uid "$uid" --arg seat "$seat" \
            '.[] | select(.uid == $uid and .class == "user" and .seat == $seat) | .session' <<<"$list"); do
            props=$(loginctl show-session "$id" -p State -p Remote -p Type 2>/dev/null) || continue
            jq -c --arg id "$id" --argjson list "$list" -R -s '
              (split("\n") | map(select(contains("=")) | split("=") | {(.[0] | ascii_downcase): (.[1:] | join("="))}) | add) as $p
              | ($list[] | select(.session == $id)) + $p' <<<"$props"
          done | jq -r -s --argjson uid "$uid" --arg seat "$seat" --arg except "''${3:-}" --arg tty "''${4:-}" \
            -f ${sessionPolicy}
        '';
      };

      # ExecStartPre, como root: confere o nome da conta e deixa o arquivo de
      # andamento vazio antes de o `systemctl restart` do cliente voltar, para
      # que ele não leia nada de uma execução anterior.
      fprintPrepare = pkgs.writeShellApplication {
        name = "greetd-switch-fprint-prepare";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          user=$1
          # O %I vem desfeito do nome da unidade: nada de "/", "." ou opções.
          if [[ ! $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || ! id -u -- "$user" >/dev/null 2>&1; then
            echo "greetd-switch-fprint: not a user name: $user" >&2
            exit 1
          fi
          install -d -m 0750 -o root -g ${greeterGroup} ${fprintDir}
          install -d -m 0700 -o root -g root ${fprintFailDir}
          install -m 0640 -o root -g ${greeterGroup} /dev/null ${fprintDir}/"$user"
        '';
      };

      # Como root, na greetd-switch-fprint@<usuário> (%I), depois do fprintPrepare.
      fprintVerify = pkgs.writeShellApplication {
        name = "greetd-switch-fprint-verify";
        runtimeInputs = [
          pkgs.systemd
          pkgs.coreutils
          sessions
        ];
        text = ''
          user=$1
          [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || exit 1
          seat=${fprintSeat}
          out=${fprintDir}/$user
          fails=${fprintFailDir}/$user
          finished=
          say() { printf '%s\n' "$1" >> "$out"; }
          finish() {
            finished=1
            say "$1"
            exit 0
          }
          # Toda execução termina com uma palavra final, para o cliente não esperar à toa.
          trap '[[ -n $finished ]] || say unavailable' EXIT

          homeReady() {
            ${homeReady} "$user"
          }
          # A sessão para onde voltar: exatamente uma.
          target() {
            local found
            mapfile -t found < <(greetd-switch-sessions "$user" "$seat")
            if (( ''${#found[@]} == 1 )); then
              printf '%s\n' "''${found[0]}"
            fi
          }
          # Um greeter na frente do seat: ninguém trocou de VT.
          greeterInFront() {
            local active
            active=$(loginctl show-seat "$seat" -p ActiveSession --value 2>/dev/null) || return 1
            [[ -n $active && $(loginctl show-session "$active" -p Class --value 2>/dev/null) == greeter ]]
          }
          recentFails() {
            local now t count=0
            now=$(date +%s)
            if [[ -f $fails ]]; then
              while read -r t; do
                if (( now - t < ${toString fprintWindowSec} )); then
                  count=$((count + 1))
                fi
              done < "$fails"
            fi
            echo "$count"
          }
          recordFail() {
            local now t
            now=$(date +%s)
            {
              if [[ -f $fails ]]; then
                while read -r t; do
                  if (( now - t < ${toString fprintWindowSec} )); then
                    echo "$t"
                  fi
                done < "$fails"
              fi
              echo "$now"
            } > "$fails.new"
            mv "$fails.new" "$fails"
          }

          session=$(target)
          if [[ -z $session ]] || ! greeterInFront || ! homeReady; then
            finish unavailable
          fi

          busy=0
          while :; do
            if (( $(recentFails) >= ${toString fprintAttempts} )); then
              finish exhausted
            fi
            result=
            # fprintd-verify, sem tradução: "Verify started!", depois
            # "Verify result: <resultado> (done)".
            exec 3< <(exec env LC_ALL=C stdbuf -oL ${config.services.greetd.switchUser.fingerprintVerifier} -f any -- "$user" 2>&1)
            verifier=$!
            # Se o greeter sair da frente (outro VT), a leitura para.
            (
              while sleep 1; do
                if ! greeterInFront || ! homeReady; then
                  kill "$verifier" 2>/dev/null
                  exit 0
                fi
              done
            ) &
            watcher=$!
            while IFS= read -r line <&3; do
              case $line in
                "Verify started!"*) say ready ;;
                *verify-match*) result=match ;;
                *verify-no-match*) result=no-match ;;
                *verify-retry-scan* | *verify-swipe-too-short* | *verify-finger-not-centered* | *verify-remove-and-retry*)
                  say retry
                  ;;
                # A tela de bloqueio que pediu a troca pode ainda estar soltando o leitor.
                *AlreadyInUse*) result=busy ;;
              esac
            done
            exec 3<&-
            kill "$watcher" 2>/dev/null || true
            wait "$watcher" 2>/dev/null || true
            case $result in
              match)
                rm -f "$fails"
                # Confere de novo o destino e o greeter, traz a sessão para a
                # frente, confirma que o seat foi para ela e só então desbloqueia:
                # nunca uma sessão desbloqueada atrás de outra.
                if [[ $(target) != "$session" ]] || ! greeterInFront || ! homeReady; then
                  finish failed
                fi
                loginctl activate "$session" || finish failed
                for _ in $(seq 20); do
                  [[ $(loginctl show-seat "$seat" -p ActiveSession --value 2>/dev/null) == "$session" ]] && break
                  sleep 0.1
                done
                [[ $(loginctl show-seat "$seat" -p ActiveSession --value 2>/dev/null) == "$session" ]] || finish failed
                homeReady || finish failed
                loginctl unlock-session "$session" || finish failed
                finish matched
                ;;
              no-match)
                recordFail
                say no-match
                ;;
              busy)
                busy=$((busy + 1))
                if (( busy > 3 )); then
                  finish unavailable
                fi
                sleep 1
                ;;
              *)
                # Sem leitor, sem digital cadastrada, um erro do fprintd, ou o greeter saiu da frente.
                finish unavailable
                ;;
            esac
          done
        '';
      };

      # Como root, sempre: quando uma sessão é desbloqueada (a tela de bloqueio
      # tira o LockedHint), zera as leituras erradas da conta. Quem provou
      # quem é, pela senha ou pela digital, volta a ter as três leituras.
      fprintReset = pkgs.writeShellApplication {
        name = "greetd-switch-fprint-reset";
        runtimeInputs = [
          pkgs.systemd
          pkgs.jq
          pkgs.coreutils
          pkgs.gnused
        ];
        text = ''
          busctl monitor --system --json=short \
            --match "type='signal',sender='org.freedesktop.login1',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.freedesktop.login1.Session'" |
            jq --unbuffered -r 'select(.payload.data[1].LockedHint.data == false) | .path' |
            while IFS= read -r path; do
              user=$(busctl --system get-property org.freedesktop.login1 "$path" org.freedesktop.login1.Session Name 2>/dev/null |
                sed -n 's/^s "\(.*\)"$/\1/p') || continue
              if [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
                rm -f ${fprintFailDir}/"$user"
              fi
            done
        '';
      };

      # Como o usuário do greeter: $1 é o usuário escolhido.
      fprintClient = pkgs.writeShellApplication {
        name = "greetd-switch-fprint";
        runtimeInputs = [
          pkgs.systemd
          pkgs.coreutils
        ];
        text = ''
          user=$1
          if [[ ''${XDG_SEAT:-${fprintSeat}} != ${fprintSeat} ]]; then
            echo unavailable
            exit 0
          fi
          unit="greetd-switch-fprint@$(systemd-escape -- "$user").service"
          tailpid=
          trap '[[ -z $tailpid ]] || kill "$tailpid" 2>/dev/null || true' EXIT
          trap 'systemctl stop --no-block --no-ask-password "$unit" 2>/dev/null || true; exit 0' TERM INT HUP
          # Uma execução nova a cada pedido: o ExecStartPre esvazia o arquivo
          # antes de o restart voltar, e nada de um pedido anterior é lido.
          if ! systemctl restart --no-ask-password "$unit" 2>/dev/null; then
            echo unavailable
            exit 0
          fi
          exec 3< <(exec tail -n +1 -F "${fprintDir}/$user" 2>/dev/null)
          tailpid=$!
          deadline=$((SECONDS + ${toString fprintClientTimeoutSec}))
          ended=0
          while (( SECONDS < deadline )); do
            if IFS= read -r -t 1 word <&3; then
              echo "$word"
              case $word in
                matched | failed | exhausted | unavailable) exit 0 ;;
              esac
            else
              status=$?
              if systemctl is-active --quiet "$unit"; then
                ended=0
              else
                # A unidade acabou: a palavra final já estaria no arquivo. Mais um instante, e desiste.
                ended=$((ended + 1))
                if (( ended >= 3 )); then
                  break
                fi
              fi
              if (( status <= 128 )); then
                sleep 1
              fi
            fi
          done
          echo unavailable
        '';
      };
      toml = pkgs.formats.toml { };
      maxPerSession = 4;

      # Com terminal.graphics o greetd entrega o VT em KD_GRAPHICS.
      # O atalho de retorno não inicia o compositor que assumiria o VT.
      # Em VT_AUTO, o Linux ignora a troca enquanto ele estiver gráfico.
      releaseVT = pkgs.runCommand "greetd-release-vt" { nativeBuildInputs = [ pkgs.stdenv.cc ]; } ''
        $CC -x c - -o "$out" <<'EOF'
        #include <linux/kd.h>
        #include <stdio.h>
        #include <sys/ioctl.h>
        #include <unistd.h>
        int main(void) {
            if (ioctl(STDIN_FILENO, KDSETMODE, KD_TEXT) == 0) return 0;
            perror("KDSETMODE KD_TEXT");
            return 1;
        }
        EOF
      '';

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
            seat=''${XDG_SEAT:-$(loginctl show-session "''${instance%-*}" -p Seat --value 2>/dev/null || true)}
            # Se essa pessoa já tinha uma sessão no seat (o compositor recusa
            # uma segunda, e a nova acaba na hora), é para ela que o seat vai.
            target=
            if [[ -n $user && -n $seat ]]; then
              # A mesma política da digital e da senha: só uma sessão inequívoca.
              mapfile -t found < <(${lib.getExe sessions} "$user" "$seat" "" "tty$vt")
              if (( ''${#found[@]} == 1 )); then
                target=''${found[0]}
              fi
            fi
            # Senão, a tela de login fica.
            if [[ -n $target ]]; then
              if ${releaseVT} && loginctl activate "$target"; then
                for _ in {1..20}; do
                  if [[ $(loginctl show-seat "$seat" -p ActiveSession --value) == "$target" ]]; then
                    exit 0
                  fi
                  sleep 0.1
                done
              fi
              # A aceitação do pedido pelo logind não garante a troca.
              echo "Falha ao voltar do tty$vt à sessão $target. Reabrindo o greeter." |
                systemd-cat -t greetd-switch-greeter || true
            fi
          fi
          : > "$state/had-session"
          # Para o ExecStopPost encerrar esta sessão quando a instância parar.
          # (O greetd não passa as variáveis do PAM ao greeter: pergunta ao logind.)
          loginctl show-session self -p Id --value > "$state/session" 2>/dev/null || true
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
            # A sessão duplicada dura milissegundos. Conte a interação no
            # greeter para que o limite de reinícios não atrase a volta ao VT.
            general.include_greeter_time = true;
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

      # O greetd só passa o ambiente de start_session após autenticar.
      # O alvo tem de ser a única sessão gráfica local da própria conta.
      endSession = pkgs.writeShellApplication {
        name = "greetd-end-session";
        runtimeInputs = [
          pkgs.systemd
          sessions
        ];
        text = ''
          [[ ''${PAM_TYPE:-} == open_session && -n ''${NOCTALIA_END_SESSION:-} ]] || exit 0
          [[ -n ''${PAM_USER:-} && ''${XDG_SEAT:-} == ${fprintSeat} ]] || exit 1
          [[ $NOCTALIA_END_SESSION =~ ^[a-zA-Z0-9]+$ ]] || exit 1
          tty=''${PAM_TTY:-}
          target=$(greetd-switch-sessions "$PAM_USER" "$XDG_SEAT" "''${XDG_SESSION_ID:-}" "''${tty#/dev/}")
          [[ $target == "$NOCTALIA_END_SESSION" ]] || exit 1
          [[ $(loginctl show-session "$target" -p LockedHint --value) == yes ]] || exit 1
          exec loginctl terminate-session "$target"
        '';
      };

      # pam_exec, como root, ao abrir e fechar a sessão; o PAM_USER já se
      # autenticou. A sessão nova (XDG_SESSION_ID, do pam_systemd) e a do VT
      # dela ficam de fora. Mesma política da digital: só uma sessão
      # inequívoca é desbloqueada; com duas, nenhuma.
      unlock = pkgs.writeShellApplication {
        name = "greetd-switch-unlock";
        runtimeInputs = [
          pkgs.systemd
          sessions
        ];
        text = ''
          [[ ''${PAM_TYPE:-} == open_session && -n ''${PAM_USER:-} ]] || exit 0
          tty=''${PAM_TTY:-}
          [[ -z ''${NOCTALIA_END_SESSION:-} ]] || exit 0
          mapfile -t found < <(greetd-switch-sessions "$PAM_USER" "''${XDG_SEAT:-seat0}" "''${XDG_SESSION_ID:-}" "''${tty#/dev/}")
          if (( ''${#found[@]} == 1 )); then
            loginctl unlock-session "''${found[0]}" || true
          fi
        '';
      };

      # ExecStopPost, como root: o greeter de uma instância parada pode deixar
      # um processo (um dbus-daemon) na sessão, que fica "closing", sem
      # greeter, e segura o VT. Encerra a sessão que o greetd-switch-greeter
      # anotou, se for mesmo uma sessão de greeter do usuário do greeter (o
      # arquivo é dele).
      reapGreeter = pkgs.writeShellApplication {
        name = "greetd-switch-reap-greeter";
        runtimeInputs = [
          pkgs.systemd
          pkgs.coreutils
        ];
        text = ''
          file=/run/greetd-switch/$1/session
          [[ -r $file ]] || exit 0
          id=$(head -c 32 "$file" | tr -dc 0-9a-z)
          [[ -n $id ]] || exit 0
          [[ $(loginctl show-session "$id" -p Class --value 2>/dev/null) == greeter ]] || exit 0
          [[ $(loginctl show-session "$id" -p Name --value 2>/dev/null) == ${greeterUser} ]] || exit 0
          # O terminate-session sozinho não pega um processo que fugiu do
          # grupo do líder: SIGKILL em todos os da sessão, e então encerra.
          loginctl kill-session "$id" --signal=SIGKILL || true
          loginctl terminate-session "$id" 2>/dev/null || true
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
            # Ociosa e de pé: "closing" é uma que já acabou, mas ainda tem
            # um processo sobrando, sem greeter nenhum.
            if [[ $(loginctl show-session "$id" -p State --value) == online ]]; then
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
      options.services.greetd.switchUser.fingerprintVerifier = lib.mkOption {
        type = lib.types.str;
        default = "${config.services.fprintd.package}/bin/fprintd-verify";
        internal = true;
        description = "fprintd-verify, ou um substituto nos testes.";
      };

      config = {
        systemd = {
          services = {
            "greetd-switch@" = {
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
                ExecStopPost = [
                  "${lib.getExe reapGreeter} %i"
                  "${pkgs.coreutils}/bin/rm -rf /run/greetd-switch/%i /run/greetd-switch/%i.toml"
                ];
                IgnoreSIGPIPE = false;
                SendSIGHUP = true;
                TimeoutStopSec = "30s";
                KeyringMode = "shared";
              };
            };

            "greetd-switch-fprint@" = {
              description = "Unlock %I's open session by fingerprint, for the greeter";
              restartIfChanged = false;
              serviceConfig = {
                # O nome vem do usuário do greeter: o script confere antes de usar.
                ExecStartPre = "${lib.getExe fprintPrepare} %I";
                ExecStart = "${lib.getExe fprintVerify} %I";
                # O arquivo fica até a próxima execução: o cliente pode chegar
                # depois do fim, e lê a palavra final.
                # Não fica esperando um dedo para sempre.
                RuntimeMaxSec = "5min";
              };
            };

            greetd-switch-fprint-reset = {
              description = "Reset the greeter's fingerprint attempts when a session is unlocked";
              wantedBy = [ "multi-user.target" ];
              after = [ "systemd-logind.service" ];
              serviceConfig = {
                ExecStart = lib.getExe fprintReset;
                Restart = "always";
                RestartSec = "2s";
              };
            };
          };

          tmpfiles.rules = [
            "d /run/greetd-switch 0755 root root -"
            "d ${fprintDir} 0750 root ${greeterGroup} -"
            "d ${fprintFailDir} 0700 root root -"
          ];
        };

        # Nos dois greeters, a senha alimenta login (inclusive o oo7).
        # A chave termina a autenticação aqui, sem cair na pilha de senha.
        security.pam.services.greetd.rules.auth =
          lib.mkIf (config.security.pam.services ? noctalia-lock-key)
            {
              method = {
                order = 9000;
                # PAM_IGNORE em um salto de pam_setcred contamina o resultado
                # da pilha. Pule as duas regras da chave com PAM_SUCCESS.
                control = "[success=2 ignore=ignore default=die]";
                modulePath = "${method}";
                args = lib.attrNames (config.my.homedUsers or { });
              };
              locked-session = {
                order = 9010;
                control = "requisite";
                modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
                args = [
                  "quiet"
                  "${lockedSession}"
                ];
              };
              resume-key = {
                order = 9020;
                control = "[success=done default=die]";
                modulePath =
                  if config.security.pam.u2f.enable then
                    "${pkgs.pam_u2f}/lib/security/pam_u2f.so"
                  else
                    "${pkgs.linux-pam}/lib/security/pam_deny.so";
                args = lib.optionals config.security.pam.u2f.enable [
                  "cue"
                  "pinverification=1"
                  "userpresence=1"
                ];
              };
            };

        # O greeter só oferece o botão quando o módulo PAM está instalado.
        environment.etc."noctalia-end-session".text = "1\n";
        security.pam.services.greetd.rules.session.end-locked-session = {
          order = 20000;
          control = "required";
          modulePath = "${config.security.pam.package}/lib/security/pam_exec.so";
          args = [
            "quiet"
            "${lib.getExe endSession}"
          ];
        };

        security.pam.services.greetd-switch.text = lib.mkForce ''
          ${config.security.pam.services.greetd.text}
          session optional ${config.security.pam.package}/lib/security/pam_exec.so quiet ${lib.getExe unlock}
        '';

        security.polkit.extraConfig = ''
          polkit.addRule(function (action, subject) {
            if (["org.freedesktop.login1.suspend", "org.freedesktop.login1.suspend-multiple-sessions"].indexOf(action.id) >= 0 &&
                subject.user == "${greeterUser}" && subject.local && subject.active &&
                subject.seat == "${fprintSeat}") {
              return polkit.Result.YES;
            }
          });
          polkit.addRule(function (action, subject) {
            if (action.id == "org.freedesktop.systemd1.manage-units" &&
                action.lookup("verb") == "start" &&
                /^greetd-switch@[A-Za-z0-9]+-[1-${toString maxPerSession}]\.service$/.test(action.lookup("unit")) &&
                subject.local && subject.active) {
              return polkit.Result.YES;
            }
          });
          polkit.addRule(function (action, subject) {
            if (action.id == "org.freedesktop.systemd1.manage-units" &&
                ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0 &&
                /^greetd-switch-fprint@[a-z_]([a-z0-9_]|\\x2d)*\.service$/.test(action.lookup("unit")) &&
                subject.user == "${greeterUser}" && subject.local && subject.active &&
                subject.seat == "${fprintSeat}") {
              return polkit.Result.YES;
            }
          });
        '';

        environment.systemPackages = [
          switchUser
          fprintClient
        ];

      };
    };
}
