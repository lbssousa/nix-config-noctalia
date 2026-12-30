# Testes NixOS (VMs). Ficam fora de `checks` para o `nix flake check` do CI
# continuar só avaliando; rode com `just test-greetd`, `just test-greetd-switch` e `just test-homed`
# (precisam de KVM). Os testes com os módulos reais dos hosts (root efêmero,
# sessão gráfica, boot de cada host) ficam em _tests/workstation.nix.
#
# homed-password: security/homed.nix com as pilhas PAM do sistema
# (pam-policy.nix, first-login.nix). Cria a conta homed "alice" pelo
# homed-firstboot no tty1, com os dados de /etc/homed-users.json (UID 1000
# como o abutre, home LUKS com btrfs) e a área de espera do instalador, e
# confere: o login no TTY destranca e monta o home, a senha errada não entra,
# o "noctalia-lock" (a tela de bloqueio das contas homed) aceita a senha pelo
# pam_systemd_home, o "noctalia-lock-key" não passa pelo pam_unix, o run0 e o
# sudo aceitam a senha, e a conta local "bob" segue entrando com o pam_unix. Sem chave FIDO2 aqui: o QEMU não emula o
# hmac-secret. A conta "carol",
# provisional (fora do wheel), nasce no mesmo homed-firstboot com a senha
# provisória, pedida uma vez, e sai com a troca obrigatória ligada. As duas
# têm a mesma cota, e rodar o homed-create de novo, ou só entrar na conta,
# devolve à alice a cota que um resize mudou (o homed-create também desliga a
# redistribuição). O home que a alice tinha como conta local vai para o novo.
#
# greetd-expired-password: primeiro login de uma conta sem senha e expirada
# (`chage -d 0`), como o "definir senha no próximo login" do GDM. Um greeter
# de teste fala o IPC do greetd (u32 de tamanho + JSON) e roda cenários, um
# usuário cada, respondendo os prompts secretos em ordem. Numa conta sem senha
# e expirada o pam_unix nem pede a senha: a conversa começa na nova senha e
# na confirmação (sem "senha atual"). Os de erro vêm antes e
# não podem abrir a sessão nem mexer no shadow:
#   - bob: senha vazia não expirada → o nullresetok recusa (first-login.nix);
#   - carol: confirmação diferente → pam_unix "required" (secret-service.nix).
# O último (alice) define a senha e abre a sessão. Sem o patch do greetd, o
# primeiro post_auth_message_response já volta
# "pam_acct_mgmt: NEW_AUTHTOK_REQD".
#
# homed-first-login: protótipo do primeiro login de uma conta homed que nasce
# com uma senha provisória e `--password-change-now=yes` (o homed não aceita
# senha vazia: a imagem LUKS precisa de uma, e o pam_systemd_home trata a
# resposta vazia como desistência). Um greeter de teste, como o do
# greetd-expired-password, responde cada prompt pelo texto (provisória,
# nova, confirmação) e grava a conversa. Cenários, um usuário cada:
#   - dora: provisória errada → não entra, a troca continua pendente;
#   - erin: confirmação diferente → pam_chauthtok falha, nada muda;
#   - fred: troca a senha e abre a sessão; a nova entra, a provisória não.
# A provisória é pedida duas vezes: no login e de novo depois da nova senha.
# A libpam apaga a senha do login ao fim do pam_authenticate, o
# pam_systemd_home chama o ChangePasswordHome sem a senha antiga, o homed
# recusa e o módulo pede "Password: " outra vez. Na confirmação diferente, o
# erro final é o do pam_unix ("required", secret-service.nix), que não
# conhece a conta: USER_UNKNOWN.
{
  config,
  inputs,
  self,
  ...
}:
{
  perSystem =
    { pkgs, ... }:
    let
      patched = pkgs.extend config.flake.overlays.default;
      newPassword = "S3nha-Nova!";
      homedPassword = "S3nha-do-homed";
      homedBobPassword = "S3nha-do-bob";
      provisionalPassword = "Provisoria-123";

      # Responde pelo texto do prompt; MAX_PROMPTS evita laço com o
      # pam_systemd_home pedindo a senha de novo a cada recusa.
      firstLoginGreeter =
        pkgs.writers.writePython3 "greetd-first-login-greeter" { flakeIgnore = [ "E501" ]; }
          ''
            import json
            import os
            import socket
            import struct
            import time

            LOG = "/tmp/greeter.log"
            DONE = "/tmp/greeter.done"
            GO = "/tmp/greeter.go"
            MAX_PROMPTS = 8
            # usuário, senha provisória digitada, [nova, confirmação]
            SCENARIOS = [
                ("dora", "errada", ["${newPassword}", "${newPassword}"]),
                ("erin", "${provisionalPassword}", ["${newPassword}", "Outra-Senha!"]),
                ("fred", "${provisionalPassword}", ["${newPassword}", "${newPassword}"]),
            ]

            if os.path.exists(DONE):
                while True:
                    time.sleep(3600)
            while not os.path.exists(GO):
                time.sleep(0.2)

            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            sock.connect(os.environ["GREETD_SOCK"])
            log = open(LOG, "w")


            def recv_exact(n):
                buf = b""
                while len(buf) < n:
                    chunk = sock.recv(n - len(buf))
                    if not chunk:
                        raise EOFError("greetd closed the connection")
                    buf += chunk
                return buf


            def request(msg):
                data = json.dumps(msg).encode()
                sock.sendall(struct.pack("=I", len(data)) + data)
                (size,) = struct.unpack("=I", recv_exact(4))
                reply = json.loads(recv_exact(size))
                log.write(json.dumps(reply) + "\n")
                log.flush()
                return reply


            for user, provisional, new in SCENARIOS:
                log.write(f"SCENARIO {user}\n")
                new = list(new)
                prompts = 0
                reply = request({"type": "create_session", "username": user})
                while reply["type"] == "auth_message" and prompts < MAX_PROMPTS:
                    if reply["auth_message_type"] in ("secret", "visible"):
                        prompts += 1
                        text = reply["auth_message"].lower()
                        response = (new.pop(0) if new else "") if "new password" in text else provisional
                        log.write(f"ANSWER {'new' if 'new password' in text else 'provisional'}\n")
                        reply = request({"type": "post_auth_message_response",
                                         "response": response})
                    else:
                        reply = request({"type": "post_auth_message_response"})
                if reply["type"] == "success":
                    reply = request({"type": "start_session", "cmd": ["true"],
                                     "env": []})
                    log.write(f"RESULT {user} {reply['type']}\n")
                    break
                desc = reply.get("description", reply["type"])
                log.write(f"RESULT {user} error {desc}\n")
                request({"type": "cancel_session"})
            log.close()
            open(DONE, "w").close()
          '';

      testGreeter = pkgs.writers.writePython3 "greetd-test-greeter" { flakeIgnore = [ "E501" ]; } ''
        import json
        import os
        import socket
        import struct
        import time

        LOG = "/tmp/greeter.log"
        DONE = "/tmp/greeter.done"
        GO = "/tmp/greeter.go"
        SCENARIOS = [
            ("bob", [""]),
            ("carol", ["${newPassword}", "Outra-Senha!"]),
            ("alice", ["${newPassword}", "${newPassword}"]),
        ]

        # greetd relança o greeter quando a sessão de teste termina.
        if os.path.exists(DONE):
            while True:
                time.sleep(3600)
        while not os.path.exists(GO):
            time.sleep(0.2)

        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.connect(os.environ["GREETD_SOCK"])
        log = open(LOG, "w")


        def recv_exact(n):
            buf = b""
            while len(buf) < n:
                chunk = sock.recv(n - len(buf))
                if not chunk:
                    raise EOFError("greetd closed the connection")
                buf += chunk
            return buf


        def request(msg):
            data = json.dumps(msg).encode()
            sock.sendall(struct.pack("=I", len(data)) + data)
            (size,) = struct.unpack("=I", recv_exact(4))
            reply = json.loads(recv_exact(size))
            log.write(json.dumps(reply) + "\n")
            log.flush()
            return reply


        for user, answers in SCENARIOS:
            log.write(f"SCENARIO {user}\n")
            reply = request({"type": "create_session", "username": user})
            while reply["type"] == "auth_message":
                if reply["auth_message_type"] in ("secret", "visible"):
                    response = answers.pop(0) if answers else ""
                    reply = request({"type": "post_auth_message_response",
                                     "response": response})
                else:
                    reply = request({"type": "post_auth_message_response"})
            if reply["type"] == "success":
                reply = request({"type": "start_session", "cmd": ["true"],
                                 "env": []})
                log.write(f"RESULT {user} {reply['type']}\n")
                break
            desc = reply.get("description", "")
            log.write(f"RESULT {user} error {desc}\n")
            request({"type": "cancel_session"})
        log.close()
        open(DONE, "w").close()
      '';

      # Confere a senha de um usuário contra o /etc/shadow (crypt da libxcrypt);
      # hash vazio confere com a senha vazia.
      checkPassword = pkgs.writers.writePython3Bin "check-password" { flakeIgnore = [ "E501" ]; } ''
        import ctypes
        import sys

        crypt = ctypes.CDLL("${pkgs.libxcrypt}/lib/libcrypt.so").crypt
        crypt.restype = ctypes.c_char_p
        user, password = sys.argv[1], sys.argv[2].encode()
        with open("/etc/shadow") as f:
            hashes = {p[0]: p[1] for p in (line.split(":") for line in f)}
        h = hashes[user].encode()
        if not h:
            sys.exit(0 if not password else 1)
        sys.exit(0 if crypt(password, h) == h else 1)
      '';

      # greetd-switch: no VT1 entra a alice, cuja sessão roda o
      # greetd-switch-user a cada /tmp/ctl/trigger (/tmp/ctl/trigger-bob na
      # sessão longa do bob). Nos outros VTs, um arquivo de /tmp/ctl, gasto
      # na primeira vez, escolhe: bob-long (o bob, com essa sessão),
      # alice-again (a alice de novo, numa sessão que acaba na hora, como o
      # Umbriel recusando uma segunda sessão do mesmo usuário) ou idle (a tela
      # fica ociosa). Sem nenhum, entra o bob, com uma sessão de 5 s.
      switchSession = pkgs.writeShellScript "greetd-switch-test-session" ''
        # Os clientes de teste não têm compositor para liberar o VT.
        ${pkgs.python3}/bin/python3 -c 'import fcntl; fcntl.ioctl(0, 0x4B3A, 0)'
        suffix=
        [ "$(id -un)" = alice ] || suffix=-$(id -un)
        while true; do
          if [ -e /tmp/ctl/trigger$suffix ]; then
            rm -f /tmp/ctl/trigger$suffix
            /run/current-system/sw/bin/greetd-switch-user 2>> /tmp/ctl/stderr$suffix
            echo "$?" >> /tmp/ctl/result$suffix
          fi
          sleep 0.2
        done
      '';
      switchGreeter =
        pkgs.writers.writePython3 "greetd-switch-test-greeter" { flakeIgnore = [ "E501" ]; }
          ''
            import json
            import os
            import socket
            import struct
            import subprocess
            import time

            # KDSETMODE, KD_TEXT. O greeter intermediário que volta à
            # sessão anterior precisa liberar seu próprio VT antes daqui.
            import fcntl
            fcntl.ioctl(0, 0x4B3A, 0)
            vt = os.environ.get("XDG_VTNR", "")
            with open("/tmp/ctl/greeters", "a") as f:
                f.write(f"vt={vt!r}\n")


            def take(name):
                try:
                    os.remove(f"/tmp/ctl/{name}")
                    return True
                except FileNotFoundError:
                    return False


            if vt == "1":
                user, cmd = "alice", ["${switchSession}"]
            elif take("bob-long"):
                user, cmd = "bob", ["${switchSession}"]
            elif take("alice-again"):
                # Simule o tempo de entrada do PIN antes da sessão curta.
                time.sleep(1.2)
                user, cmd = "alice", ["false"]
            elif os.path.exists("/tmp/ctl/idle"):
                # Ociosa, como uma tela de login onde ninguém entrou. Faz as vezes
                # do greeter que oferece a digital: /tmp/ctl/fprint-user diz para
                # quem, e a saída do cliente vai para /tmp/ctl/fprint-out.
                # Deixa um processo para trás, como o dbus-daemon do greeter de
                # verdade: parada a instância, a sessão fica "closing".
                subprocess.Popen(["sleep", "infinity"], start_new_session=True)
                while True:
                    try:
                        with open("/tmp/ctl/fprint-user") as f:
                            who = f.read().strip()
                        os.remove("/tmp/ctl/fprint-user")
                    except FileNotFoundError:
                        time.sleep(0.2)
                        continue
                    run = subprocess.run(["/run/current-system/sw/bin/greetd-switch-fprint", who], capture_output=True, text=True, timeout=120)
                    with open("/tmp/ctl/fprint-out", "w") as f:
                        f.write(run.stdout)
            else:
                # O bob entra uma vez; quando ele sai, esta tela de login fica
                # ociosa.
                open("/tmp/ctl/idle", "w").close()
                user, cmd = "bob", ["sleep", "5"]
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            sock.connect(os.environ["GREETD_SOCK"])


            def recv_exact(n):
                buf = b""
                while len(buf) < n:
                    chunk = sock.recv(n - len(buf))
                    if not chunk:
                        raise EOFError("greetd closed the connection")
                    buf += chunk
                return buf


            def request(msg):
                data = json.dumps(msg).encode()
                sock.sendall(struct.pack("=I", len(data)) + data)
                (size,) = struct.unpack("=I", recv_exact(4))
                return json.loads(recv_exact(size))


            reply = request({"type": "create_session", "username": user})
            while reply["type"] == "auth_message":
                response = user if reply["auth_message_type"] in ("secret", "visible") else None
                reply = request({"type": "post_auth_message_response", "response": response})
            assert reply["type"] == "success", reply
            # Como o greeter de verdade: uma sessão gráfica.
            reply = request({"type": "start_session", "cmd": cmd, "env": ["XDG_SESSION_TYPE=wayland"]})
            assert reply["type"] == "success", reply
          '';
    in
    {
      legacyPackages.tests = {
        # A política de para onde o greetd-switch volta, sobre listas montadas à mão.
        greetd-switch-sessions =
          pkgs.runCommand "greetd-switch-sessions" { nativeBuildInputs = [ pkgs.jq ]; }
            ''
              s() { jq -n --arg id "$1" --argjson uid "$2" --arg seat "$3" --arg state "$4" --arg type "$5" --arg remote "''${6:-no}" --arg tty "''${7:-}" \
                '{session: $id, uid: $uid, user: "u\($uid)", seat: $seat, class: "user", tty: (if $tty == "" then null else $tty end), state: $state, type: $type, remote: $remote}'; }
              pick() { # pick <uid> <seat> <except> <tty> <sessões...>
                local uid=$1 seat=$2 except=$3 tty=$4
                shift 4
                printf '%s\n' "$@" | jq -s . | jq -r --argjson uid "$uid" --arg seat "$seat" --arg except "$except" --arg tty "$tty" \
                  -f ${../nixos/desktop/greetd-switch-sessions.jq} | paste -sd' '
              }
              expect() { # expect <o que sai> <descrição> <args do pick...>
                local want=$1 what=$2
                shift 2
                got=$(pick "$@")
                if [ "$got" != "$want" ]; then
                  echo "FAIL: $what: queria '$want', veio '$got'" >&2
                  exit 1
                fi
              }
              expect "1" "uma sessão no seat0" 1000 seat0 "" "" "$(s 1 1000 seat0 online wayland)"
              expect "" "só no seat1, greeter no seat0" 1000 seat0 "" "" "$(s 1 1000 seat1 online wayland)"
              expect "1" "seat0 e seat1: só a do seat0" 1000 seat0 "" "" "$(s 1 1000 seat0 online wayland)" "$(s 2 1000 seat1 active wayland)"
              expect "2" "uma encerrando, outra aberta: a aberta" 1000 seat0 "" "" "$(s 1 1000 seat0 closing wayland)" "$(s 2 1000 seat0 online wayland)"
              expect "1 2" "duas abertas: ambíguo, as duas saem" 1000 seat0 "" "" "$(s 1 1000 seat0 online wayland)" "$(s 2 1000 seat0 active x11)"
              expect "" "login de texto num VT" 1000 seat0 "" "" "$(s 1 1000 seat0 online tty)"
              expect "" "sessão remota" 1000 seat0 "" "" "$(s 1 1000 seat0 online wayland yes)"
              expect "" "de outra conta" 1000 seat0 "" "" "$(s 1 1001 seat0 online wayland)"
              expect "1" "a nova sessão (except) fica de fora" 1000 seat0 2 "" "$(s 1 1000 seat0 online wayland)" "$(s 2 1000 seat0 online wayland)"
              expect "2" "a do VT dado fica de fora" 1000 seat0 "" tty1 "$(s 1 1000 seat0 online wayland no tty1)" "$(s 2 1000 seat0 online wayland no tty2)"
              touch $out
            '';

        homed-password = pkgs.testers.runNixOSTest {
          name = "homed-password";

          nodes.machine =
            { pkgs, ... }:
            {
              imports = with config.flake.modules.nixos; [
                homed
                yubikey
                pam-policy
                first-login
                secret-service
              ];

              virtualisation = {
                diskSize = 6144;
                memorySize = 2048;
              };

              programs.fish.enable = true;
              # O run0 pede a autorização ao polkit (ligado no sistema pela sessão gráfica).
              security.polkit.enable = true;
              environment.systemPackages = [
                pkgs.jq
                pkgs.pamtester
              ];

              my.homedUsers =
                let
                  # Faz as vezes do activationPackage do home-manager: registra
                  # quem rodou, onde e o que estava montado no home.
                  homeManager = pkgs.writeTextFile {
                    name = "fake-home-manager";
                    destination = "/activate";
                    executable = true;
                    text = ''
                      #!/bin/sh
                      findmnt -n -o FSTYPE "$HOME" > "$HOME/.hm-activated"
                      echo "$(id -un) $HOME" >> "$HOME/.hm-activated"
                    '';
                  };
                in
                {
                  alice = {
                    uid = 1000;
                    groups = [
                      "users"
                      "wheel"
                    ];
                    realName = "Alice Homed";
                    createArgs = [ "--enforce-password-policy=no" ];
                    inherit homeManager;
                  };
                  carol = {
                    uid = 1002;
                    groups = [ "users" ];
                    realName = "Carol Provisória";
                    provisional = true;
                    inherit homeManager;
                  };
                };

              # Área de espera fora do /persist (a VM não tem) com o que o
              # instalador deixaria para a alice.
              my.homedSeedDir = "/var/lib/homed-seed";
              systemd.tmpfiles.rules = [
                "d /var/lib/homed-seed/alice/Projetos 0700 root root - -"
                "f+ /var/lib/homed-seed/alice/Projetos/semente 0644 root root - semente"
              ];
              # O home de quando a alice era conta local, com o grupo pessoal
              # do NixOS (outro GID) e o armazenamento do podman rootless.
              systemd.services.old-home = {
                requiredBy = [ "homed-firstboot.service" ];
                before = [ "homed-firstboot.service" ];
                serviceConfig.Type = "oneshot";
                script = ''
                  [ ! -e /var/lib/old-home-done ] || exit 0
                  home=/home/alice
                  mkdir -p $home/Documentos $home/.local/share/containers/storage
                  echo antigo > $home/Documentos/carta
                  ln -s Documentos/carta $home/atalho
                  chown -hR 1000:991 $home
                  chmod 700 $home
                  echo camada > $home/.local/share/containers/storage/camada
                  chown 100005:100005 $home/.local/share/containers/storage/camada
                  mkdir /home/carol
                  touch /var/lib/old-home-done
                '';
              };

              users.users.bob = {
                isNormalUser = true;
                uid = 1001;
                password = "${homedBobPassword}";
              };
            };

          testScript = ''
            import json

            machine.wait_for_unit("systemd-homed.service")

            def answer(prompt, text, count=1):
                # Espera a count-ésima ocorrência do prompt no tty1 e só então
                # digita: o `read -s` do ask liga o modo sem eco depois de
                # imprimir o prompt e pode descartar o que já foi digitado.
                machine.wait_until_succeeds(
                    f"test $(fold -w 160 /dev/vcs1 | grep -a -c {prompt!r}) -ge {count}"
                )
                machine.sleep(1)
                machine.send_chars(text + "\n")

            with subtest("primeiro boot cria a conta homed a partir de /etc/homed-users.json"):
                # O homed-firstboot pede a senha no tty1, antes do getty.
                answer("Senha nova de alice", "${homedPassword}")
                answer("Repita a senha", "${homedPassword}")
                # Depois, a provisória das contas fora do wheel (só a carol aqui),
                # numa tela limpa. O console da VM não mostra o "ó": o padrão o
                # evita.
                answer("das contas fora do wheel", "${provisionalPassword}")
                answer("Repita a senha", "${provisionalPassword}")
                machine.wait_for_unit("homed-firstboot.service")

                def disk(user):
                    record = json.loads(machine.succeed(f"homectl inspect --json=short {user}"))
                    (m,) = [m for m in record.get("perMachine", []) if "diskSize" in m]
                    # Peso 0 ou ausente: redistribuição desligada.
                    return m["diskSize"], m.get("rebalanceWeight") or 0

                # A mesma cota para todas: 70% do disco, dividido pelas duas contas.
                quota = int(machine.succeed("homed-quota"))
                total = int(machine.succeed("df -B1 --output=size /home | tail -n 1"))
                assert abs(quota - total * 0.7 / 2) < 2 * 1024**2, (quota, total)

                def assert_quota(user):
                    size, weight = disk(user)
                    assert abs(size - quota) * 100 <= quota and weight == 0, (user, size, weight, quota)

                assert_quota("alice")
                # Rodar de novo numa conta que existe só refaz a ativação e
                # devolve a cota, sem redistribuição.
                machine.succeed("PASSWORD=${homedPassword} homectl update alice --rebalance-weight=100")
                machine.succeed("PASSWORD=${homedPassword} homectl resize alice 1536M")
                assert disk("alice")[0] == 1536 * 1024**2, disk("alice")
                out = machine.succeed("PASSWORD=${homedPassword} homed-create alice")
                assert "já existe" in out, out
                assert_quota("alice")
                machine.fail("homed-create ninguem")
                record = json.loads(machine.succeed("homectl inspect --json=short alice"))
                assert record["uid"] == 1000, record["uid"]
                (binding,) = record["binding"].values()
                assert binding["storage"] == "luks", binding
                assert binding["fileSystemType"] == "btrfs", binding
                assert binding["imagePath"] == "/home/alice.home", binding
                # Inativo, o NSS dá o home "/" e o shell de fallback do homed,
                # que destranca o home; o home e o shell reais vêm no login.
                machine.succeed("getent passwd alice | grep -q '^alice:x:1000:1000:Alice Homed:'")
                machine.succeed("id -nG alice | grep -qw wheel")
                machine.succeed("homectl inspect alice | grep -q 'State: inactive'")
                # A ativação rodou como alice, com o home LUKS montado.
                hm = machine.succeed("PASSWORD=${homedPassword} homectl with alice -- cat /home/alice/.hm-activated")
                assert hm.split() == ["btrfs", "alice", "/home/alice"], hm
                # A área de espera foi movida para o home, com o dono certo.
                seed = machine.succeed(
                    "PASSWORD=${homedPassword} homectl with alice -- "
                    "stat -c '%U %a' /home/alice/Projetos /home/alice/Projetos/semente"
                )
                assert seed.split() == ["alice", "700", "alice", "644"], seed
                # A raiz do home continua da alice.
                root = machine.succeed("PASSWORD=${homedPassword} homectl with alice -- stat -c '%U' /home/alice")
                assert root.strip() == "alice", root
                machine.fail("test -e /var/lib/homed-seed/alice")

            with subtest("o home da conta local vai para o novo, e o original fica"):
                moved = machine.succeed(
                    "PASSWORD=${homedPassword} homectl with alice -- sh -c '"
                    "cat /home/alice/Documentos/carta /home/alice/atalho; stat -c %u:%g /home/alice/Documentos/carta; "
                    "test ! -e /home/alice/.local/share/containers && test ! -e /home/alice/HOME-ANTERIOR.txt && echo limpo'"
                )
                assert moved.split() == ["antigo", "antigo", "1000:1000", "limpo"], moved
                machine.succeed("grep -qx antigo /home/.antes-do-homed/alice/Documentos/carta")
                machine.succeed("test -e /home/.antes-do-homed/alice/.local/share/containers/storage/camada")
                assert machine.succeed("stat -c '%U %a' /home/.antes-do-homed").split() == ["root", "700"]
                # Vazio, o diretório antigo da carol só saiu do caminho.
                machine.fail("test -e /home/.antes-do-homed/carol")

            with subtest("subuids na faixa que o home do homed mapeia"):
                for path in ["/etc/subuid", "/etc/subgid"]:
                    machine.succeed(f"grep -qx alice:524288:65536 {path}")
                    machine.succeed(f"grep -qx carol:655360:65536 {path}")

            with subtest("conta provisional: senha provisória e troca obrigatória"):
                carol = json.loads(machine.succeed("homectl inspect --json=short carol"))
                assert carol["uid"] == 1002, carol["uid"]
                assert carol.get("passwordChangeNow") is True, carol
                assert_quota("carol")
                machine.succeed("homectl inspect carol | grep -q 'State: inactive'")
                machine.succeed("echo ${provisionalPassword} | pamtester login carol authenticate")
                machine.fail("echo ${homedPassword} | pamtester login carol authenticate")
                # Fechado, o home encolheu do tamanho inicial ao mínimo.
                size = int(machine.succeed("stat -c %s /home/carol.home"))
                assert size < quota, size

            with subtest("noctalia-lock aceita a senha do homed e recusa a errada"):
                machine.succeed("echo ${homedPassword} | pamtester noctalia-lock alice authenticate")
                machine.fail("echo errada | pamtester noctalia-lock alice authenticate")

            with subtest("noctalia-lock-key não passa pelo pam_unix"):
                # A senha do homed passaria aqui: o pam_systemd_home a pede, e
                # quem não responde é o helper da Noctalia.
                machine.fail("echo ${homedBobPassword} | pamtester noctalia-lock-key bob authenticate")

            # Fora da cota: o homed-session a reaplica no login, sem senha.
            machine.succeed("PASSWORD=${homedPassword} homectl resize alice 1536M")

            with subtest("login no TTY: a senha errada não destranca, a certa monta o home"):
                # Mensagens do kernel cobrem o prompt do getty; o Enter o redesenha.
                machine.wait_for_unit("getty@tty1.service")
                machine.send_key("ret")
                machine.wait_until_tty_matches("1", "login: ")
                machine.send_chars("alice\n")
                machine.wait_until_tty_matches("1", "Password: ")
                refused = "journalctl -u systemd-homed -g 'Password for home alice is incorrect' -q --no-pager | wc -l"
                before = int(machine.succeed(refused))
                machine.send_chars("errada\n")
                # O pam_systemd_home recusa e pede a senha de novo, na mesma conversa.
                machine.wait_until_succeeds(f"test $({refused}) -gt {before}")
                machine.wait_until_succeeds("homectl inspect alice | grep -q 'State: inactive'")
                machine.sleep(2)
                machine.send_chars("${homedPassword}\n")
                machine.wait_until_succeeds("pgrep -u alice fish")
                # O homed-session pode estar redimensionando o home ("resizing").
                machine.wait_until_succeeds("homectl inspect alice | grep -q 'State: active'")
                machine.succeed("findmnt -n -o FSTYPE /home/alice | grep -qx btrfs")
                machine.send_chars("echo $HOME > /tmp/alice-home\n")
                machine.wait_for_file("/tmp/alice-home")
                assert machine.succeed("cat /tmp/alice-home").strip() == "/home/alice"

            with subtest("com o home aberto, a cota volta sem pedir senha"):
                machine.wait_until_succeeds("systemctl is-active homed-session-alice.service")
                print(machine.succeed("journalctl -u homed-session-alice.service --no-pager"))
                assert_quota("alice")
                fs = int(machine.succeed("df -B1 --output=size /home/alice | tail -n 1"))
                assert abs(fs - quota) * 100 < 5 * quota, (fs, quota)

            with subtest("bloquear o home preserva a sessão e a senha da tela o reabre"):
                machine.succeed("systemctl start noctalia-lock-home@1000.service")
                machine.succeed("homectl inspect alice | grep -q 'State: locked'")
                machine.succeed("echo ${homedPassword} | pamtester noctalia-lock alice authenticate", timeout=30)
                machine.wait_until_succeeds("homectl inspect alice | grep -q 'State: active'")
                machine.succeed("pgrep -u alice fish")

            with subtest("run0 aceita a senha do homed"):
                # Sem o "Password:" do login na tela, o prompt esperado é o do run0.
                machine.send_chars("clear\n")
                machine.wait_until_succeeds("! fold -w 80 /dev/vcs1 | grep -q assword")
                # O redirecionamento fica dentro do run0: o pedido de senha vai
                # para o terminal.
                machine.send_chars("run0 sh -c 'id -u > /tmp/alice-run0'\n")
                machine.wait_until_tty_matches("1", "assword")
                machine.send_chars("${homedPassword}\n")
                machine.wait_until_succeeds("grep -qx 0 /tmp/alice-run0")

            with subtest("logout tranca o home"):
                machine.send_chars("exit\n")
                machine.wait_until_succeeds("homectl inspect alice | grep -q 'State: inactive'", timeout=60)
                machine.fail("findmnt /home/alice")

            with subtest("a conta local segue entrando pelo pam_unix"):
                machine.succeed("echo ${homedBobPassword} | pamtester login bob authenticate")
                machine.succeed("echo ${homedBobPassword} | pamtester noctalia-lock bob authenticate")
                machine.fail("echo errada | pamtester noctalia-lock bob authenticate")
          '';
        };

        homed-first-login = pkgs.testers.runNixOSTest {
          name = "homed-first-login";

          nodes.machine =
            { pkgs, ... }:
            {
              # O módulo homed só liga o serviço com contas em my.homedUsers, e
              # aí o homed-firstboot pediria a senha no tty1: aqui as contas
              # nascem pelo homectl no testScript, com a senha provisória.
              imports = with config.flake.modules.nixos; [
                homed
                yubikey
                pam-policy
                first-login
                secret-service
              ];
              my.homedUsers = { };
              services.homed.enable = true;

              virtualisation = {
                diskSize = 4096;
                memorySize = 2048;
              };

              environment.systemPackages = [
                pkgs.jq
                pkgs.pamtester
              ];

              services.greetd = {
                enable = true;
                package = patched.greetd;
                settings.default_session.command = "${firstLoginGreeter}";
              };
            };

          testScript = ''
            import json

            machine.wait_for_unit("systemd-homed.service")
            machine.wait_for_unit("greetd.service")

            def record(user):
                return json.loads(machine.succeed(f"homectl inspect --json=short {user}"))

            with subtest("contas homed com senha provisória e troca obrigatória"):
                for uid, user in enumerate(["dora", "erin", "fred"], start=1100):
                    machine.succeed(
                        f"NEWPASSWORD=${provisionalPassword} homectl create {user} --uid={uid} "
                        "--storage=luks --fs-type=btrfs --disk-size=400M "
                        "--enforce-password-policy=no --password-change-now=yes"
                    )
                    assert record(user).get("passwordChangeNow") is True, record(user)

            with subtest("primeiro login pelo greetd"):
                machine.succeed("touch /tmp/greeter.go")
                machine.wait_for_file("/tmp/greeter.done", timeout=300)
                transcript = machine.succeed("cat /tmp/greeter.log")
                print(transcript)

            with subtest("provisória errada não entra"):
                assert "RESULT dora error" in transcript, transcript
                assert record("dora").get("passwordChangeNow") is True, record("dora")

            with subtest("confirmação diferente não troca a senha"):
                assert "RESULT erin error pam_chauthtok" in transcript, transcript
                assert record("erin").get("passwordChangeNow") is True, record("erin")
                machine.succeed("echo ${provisionalPassword} | pamtester login erin authenticate")

            with subtest("troca a senha no primeiro login e abre a sessão"):
                assert "RESULT fred success" in transcript, transcript
                fred = transcript.split("SCENARIO fred")[1]
                assert fred.count("ANSWER provisional") == 2, fred
                assert fred.count("ANSWER new") == 2, fred
                assert "Password change required." in fred, fred
                assert not record("fred").get("passwordChangeNow"), record("fred")
                machine.wait_until_succeeds("homectl inspect fred | grep -q 'State: inactive'", timeout=60)
                machine.succeed("echo '${newPassword}' | pamtester login fred authenticate")
                machine.fail("echo ${provisionalPassword} | pamtester login fred authenticate")
          '';
        };

        greetd-switch = pkgs.testers.runNixOSTest {
          name = "greetd-switch";

          nodes.machine = {
            imports = [ config.flake.modules.nixos.greetd-switch ];
            users.users = {
              alice = {
                isNormalUser = true;
                password = "alice";
              };
              bob = {
                isNormalUser = true;
                password = "bob";
              };
              carol = {
                isNormalUser = true;
                password = "carol";
              };
            };
            # O leitor de mentira: bate se /tmp/ctl/finger-ok existir.
            services.greetd.switchUser.fingerprintVerifier = "${pkgs.writeShellScript "fake-fprintd-verify" ''
              echo "Verify started!"
              sleep 0.2
              if [ -e /tmp/ctl/finger-away ]; then
                # Alguém troca de VT enquanto o dedo está no leitor.
                ${pkgs.kbd}/bin/chvt 1
                # O logind registra a troca de VT.
                sleep 1
                echo "Verify result: verify-match (done)"
              elif [ -e /tmp/ctl/finger-ok ]; then
                echo "Verify result: verify-match (done)"
              else
                echo "Verify result: verify-no-match (done)"
                exit 1
              fi
            ''}";
            security.polkit.enable = true;
            environment.systemPackages = [ pkgs.jq ];
            systemd.tmpfiles.rules = [ "d /tmp/ctl 0777 root root -" ];
            services.greetd = {
              enable = true;
              package = patched.greetd;
              settings.terminal.graphics = true;
              settings.default_session.command = "${switchGreeter}";
            };
          };

          testScript = ''
            import json

            def sessions():
                return json.loads(machine.succeed("loginctl list-sessions --json=short"))

            def of(user, cls="user"):
                return [s["session"] for s in sessions() if s["user"] == user and s["class"] == cls]

            def fg():
                return machine.succeed("fgconsole").strip()

            def trigger(n):
                machine.succeed("touch /tmp/ctl/trigger")
                machine.wait_until_succeeds(f"test $(wc -l < /tmp/ctl/result) -ge {n}", timeout=30)
                return machine.succeed("tail -n1 /tmp/ctl/result").strip()

            machine.wait_for_unit("greetd.service")
            machine.wait_until_succeeds("loginctl list-sessions | grep -q alice", timeout=60)
            alice = of("alice")[0]
            assert fg() == "1", fg()

            # Os pedidos de desbloqueio do logind (sinal Unlock das sessões).
            machine.succeed(
                "systemd-run --unit unlock-monitor -p StandardOutput=file:/tmp/ctl/unlocks "
                + "stdbuf -oL busctl --system --match \"type='signal',interface='org.freedesktop.login1.Session',member='Unlock'\" monitor"
            )
            machine.wait_for_unit("unlock-monitor.service")

            def unlocks():
                return machine.succeed("grep -o 'Path=[^ ]*' /tmp/ctl/unlocks || true").split()

            def path(session):
                return machine.succeed(
                    f"busctl --system call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager GetSession s {session}"
                ).split()[1].strip('"')

            with subtest("troca: segunda tela de login num VT novo, e o bob entra"):
                assert trigger(1) == "0", machine.succeed("cat /tmp/ctl/stderr")
                machine.wait_for_unit(f"greetd-switch@{alice}-1.service")
                machine.wait_until_succeeds("loginctl list-sessions | grep -q bob", timeout=60)
                assert fg() != "1", fg()

            with subtest("o bob sai da conta: a tela de login fica no VT dele"):
                machine.wait_until_succeeds("! loginctl list-sessions --json=short | jq -e 'any(.[]; .user == \"bob\" and .class == \"user\")'", timeout=60)
                machine.wait_until_succeeds(
                    "loginctl list-sessions --json=short | jq -e 'any(.[]; .class == \"greeter\" and .tty != \"tty1\")'",
                    timeout=60,
                )
                assert fg() != "1", fg()
                machine.succeed(f"systemctl is-active greetd-switch@{alice}-1.service")
                # O bob não tinha outra sessão: ninguém foi desbloqueado.
                assert unlocks() == [], unlocks()

            with subtest("tela de login ociosa: a próxima troca volta a ela"):
                machine.succeed("chvt 1")
                machine.wait_until_succeeds("test $(fgconsole) = 1", timeout=30)
                assert trigger(2) == "0", machine.succeed("cat /tmp/ctl/stderr")
                machine.wait_until_succeeds("test $(fgconsole) != 1", timeout=60)
                machine.wait_until_succeeds("test -n \"$(loginctl list-sessions --json=short | jq -r '.[] | select(.class == \"greeter\") | .session')\"", timeout=60)
                idle_vt = fg()
                machine.succeed("chvt 1")
                machine.wait_until_succeeds("test $(fgconsole) = 1", timeout=30)
                assert trigger(3) == "0", machine.succeed("cat /tmp/ctl/stderr")
                machine.wait_until_succeeds(f"test $(fgconsole) = {idle_vt}", timeout=30)
                machine.fail(f"systemctl is-active greetd-switch@{alice}-2.service")

            with subtest("quem volta à própria conta pela tela de login cai na sessão que já tinha"):
                machine.succeed(f"systemctl stop greetd-switch@{alice}-1.service")
                # O processo que o greeter ocioso deixou não segura a sessão
                # dele: a próxima troca não cai num VT sem greeter.
                machine.wait_until_succeeds("! loginctl list-sessions --json=short | jq -e 'any(.[]; .class == \"greeter\")'", timeout=30)
                machine.succeed("rm -f /tmp/ctl/idle; touch /tmp/ctl/bob-long; chvt 1")
                machine.wait_until_succeeds("test $(fgconsole) = 1", timeout=30)
                assert trigger(4) == "0", machine.succeed("cat /tmp/ctl/stderr")
                machine.wait_until_succeeds(
                    "loginctl list-sessions --json=short | jq -e 'any(.[]; .user == \"bob\" and .class == \"user\")'",
                    timeout=60,
                )
                bob = of("bob")[0]
                bob_vt = machine.succeed(f"loginctl show-session {bob} -p VTNr --value").strip()
                machine.wait_until_succeeds(f"test $(fgconsole) = {bob_vt}", timeout=30)
                # O bob pede a troca, e a alice entra de novo.
                machine.succeed("touch /tmp/ctl/alice-again /tmp/ctl/trigger-bob")
                machine.wait_until_succeeds("test -s /tmp/ctl/result-bob", timeout=30)
                assert machine.succeed("cat /tmp/ctl/result-bob").strip() == "0", machine.succeed("cat /tmp/ctl/stderr-bob")
                machine.wait_until_succeeds(f"systemctl show -p ActiveState --value greetd-switch@{bob}-1.service | grep -qx inactive", timeout=60)
                assert fg() == "1", f"o seat foi para o VT {fg()}, não para a sessão da alice"
                assert of("bob") == [bob], sessions()
                # A alice já digitou a senha no greeter: a sessão dela é desbloqueada.
                machine.wait_until_succeeds("grep -q Path= /tmp/ctl/unlocks", timeout=30)
                assert unlocks() == [f"Path={path(alice)}"], unlocks()

            with subtest("no greeter, a digital destranca a sessão aberta; errada, não"):
                for unit in machine.succeed("systemctl list-units --plain --no-legend 'greetd-switch@*' | cut -d' ' -f1").split():
                    machine.succeed(f"systemctl stop {unit}")
                machine.succeed("touch /tmp/ctl/idle; chvt 1")
                machine.wait_until_succeeds("test $(fgconsole) = 1", timeout=30)
                assert trigger(5) == "0", machine.succeed("cat /tmp/ctl/stderr")
                machine.wait_until_succeeds("test $(fgconsole) != 1", timeout=60)
                idle_vt = fg()
                before = unlocks()

                def offer(user):
                    machine.succeed("rm -f /tmp/ctl/fprint-out")
                    machine.succeed(f"echo {user} > /tmp/ctl/fprint-user")
                    machine.wait_until_succeeds("test -e /tmp/ctl/fprint-out", timeout=90)
                    return machine.succeed("cat /tmp/ctl/fprint-out").split()

                # Três leituras erradas: esgota, nada destrancado, o seat fica.
                assert offer("alice") == ["ready", "no-match"] * 3 + ["exhausted"], machine.succeed("cat /tmp/ctl/fprint-out")
                assert unlocks() == before, unlocks()
                assert fg() == idle_vt, fg()
                # O andamento só o grupo do greeter lê.
                assert machine.succeed("stat -c %a:%G /run/greetd-switch-fprint/alice").strip() == "640:greeter"
                # Escolher a conta de novo não dá outras três leituras.
                assert offer("alice") == ["exhausted"], machine.succeed("cat /tmp/ctl/fprint-out")
                # A alice desbloqueia a sessão (pela senha, na tela de bloqueio):
                # a contagem zera.
                machine.wait_for_unit("greetd-switch-fprint-reset.service")
                for hint in ("true", "false"):
                    machine.succeed(f"busctl call org.freedesktop.login1 {path(alice)} org.freedesktop.login1.Session SetLockedHint b {hint}")
                machine.wait_until_succeeds("test ! -e /run/greetd-switch-fprint-fails/alice", timeout=30)
                # Sem sessão aberta: nada a destrancar, e a resposta chega mesmo
                # com a unidade terminando antes de o cliente ler.
                assert offer("carol") == ["unavailable"], machine.succeed("cat /tmp/ctl/fprint-out")
                # Outro seat: só o seat0 tem digital.
                assert machine.succeed("su greeter -s /bin/sh -c 'XDG_SEAT=seat1 greetd-switch-fprint alice'").split() == ["unavailable"]
                # Um nome de unidade que, desfeito, sai da pasta ou vira opção: nada é tocado.
                machine.succeed("echo intacto > /tmp/ctl/probe")
                machine.fail("systemctl start 'greetd-switch-fprint@..-..-tmp-ctl-probe.service'")
                machine.fail("systemctl start 'greetd-switch-fprint@\\x2df.service'")
                assert machine.succeed("cat /tmp/ctl/probe").strip() == "intacto"
                machine.succeed("test ! -e /run/greetd-switch-fprint/-f")
                # O seat sai do greeter no meio da leitura: a digital bate, mas
                # nada é desbloqueado.
                machine.succeed("touch /tmp/ctl/finger-away")
                result = offer("alice")
                assert result[-1] in ("failed", "unavailable"), result
                machine.succeed("rm /tmp/ctl/finger-away")
                assert unlocks() == before, unlocks()
                machine.succeed(f"chvt {idle_vt}")
                machine.wait_until_succeeds(f"test $(fgconsole) = {idle_vt}", timeout=30)
                # A digital certa: destranca e devolve o seat à sessão da alice.
                machine.succeed("touch /tmp/ctl/finger-ok")
                assert offer("alice") == ["ready", "matched"], machine.succeed("cat /tmp/ctl/fprint-out")
                machine.wait_until_succeeds("test $(fgconsole) = 1", timeout=30)
                machine.wait_until_succeeds(f"test $(grep -c Path= /tmp/ctl/unlocks) -gt {len(before)}", timeout=30)
                assert unlocks() == before + [f"Path={path(alice)}"], unlocks()

            with subtest("o polkit só deixa iniciar estas unidades, numa sessão local ativa"):
                machine.fail("su bob -s /bin/sh -c 'systemctl start --no-ask-password greetd-switch@x-1.service'")
                # A da digital, só o usuário do greeter.
                machine.fail("su bob -s /bin/sh -c 'systemctl start --no-ask-password greetd-switch-fprint@alice.service'")
          '';
        };

        greetd-expired-password = pkgs.testers.runNixOSTest {
          name = "greetd-expired-password";

          nodes.machine =
            { lib, ... }:
            {
              environment.systemPackages = [ checkPassword ];

              # Sem senha, como as contas do sistema (users.nix).
              users.users = lib.genAttrs [ "alice" "bob" "carol" ] (_: {
                isNormalUser = true;
                initialHashedPassword = "";
              });

              # Mesma pilha PAM do sistema: nullresetok (first-login.nix), oo7 e
              # pam_unix "required" na troca de senha (secret-service.nix).
              imports = with config.flake.modules.nixos; [
                first-login
                secret-service
              ];

              services.greetd = {
                enable = true;
                package = patched.greetd;
                settings.default_session.command = "${testGreeter}";
              };
            };

          testScript = ''
            machine.wait_for_unit("multi-user.target")

            with subtest("contas sem senha; só alice e carol expiradas"):
                for user in ["alice", "carol"]:
                    machine.succeed(f"chage -d 0 {user}")
                machine.succeed("touch /tmp/greeter.go")
                machine.wait_for_file("/tmp/greeter.done")
                transcript = machine.succeed("cat /tmp/greeter.log")
                print(transcript)

            with subtest("senha definida direto, sem pedir a senha atual"):
                assert "RESULT alice success" in transcript, transcript
                alice = transcript.split("SCENARIO alice")[1]
                assert "Current password" not in alice and '"Password: "' not in alice, alice
                assert alice.count('"auth_message_type": "secret"') == 2, alice
                lastchg = machine.succeed("awk -F: '$1 == \"alice\" { print $3 }' /etc/shadow").strip()
                assert lastchg not in ("", "0"), f"sp_lstchg ainda {lastchg!r}"
                machine.succeed("check-password alice '${newPassword}'")
                machine.fail("check-password alice '''")

            with subtest("senha vazia não expirada não entra"):
                assert "RESULT bob error pam_authenticate: AUTH_ERR" in transcript, transcript
                machine.succeed("check-password bob '''")

            with subtest("confirmação diferente não define a senha"):
                assert "RESULT carol error pam_chauthtok" in transcript, transcript
                machine.succeed("check-password carol '''")
                machine.succeed("test \"$(awk -F: '$1 == \"carol\" { print $3 }' /etc/shadow)\" = 0")
          '';
        };
      }
      // import ./_tests/workstation.nix {
        flakeConfig = config;
        inherit inputs self pkgs;
      };
    };
}
