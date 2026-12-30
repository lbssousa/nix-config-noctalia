# Testes NixOS (VMs) com os módulos reais dos hosts. O adaptador
# (vmAdapter) faz o que o modules/nixos/core/vm.nix faz no build-vm: sem
# LUKS, swap ou Secure Boot, com GPU virtio (llvmpipe no convidado); e põe um
# TPM emulado (swtpm) no lugar do chip.
#
# Os segredos sops não existem na VM (sem a chave age do host): o
# sops-install-secrets falha na ativação, como no build-vm, e o Wi-Fi e a
# chave SSH do GitHub ficam de fora.
{
  flakeConfig,
  inputs,
  self,
  pkgs,
}:
let
  inherit (pkgs) lib;
  m = flakeConfig.flake.modules.nixos;

  vmAdapter =
    { lib, ... }:
    {
      boot = {
        # O boot silencioso (core/boot.nix) esconderia do log do teste o que
        # a instrumentação mostra.
        consoleLogLevel = lib.mkForce 7;
        initrd.luks.devices = lib.mkForce { };
        resumeDevice = lib.mkForce "";
        lanzaboote.enable = lib.mkForce false;
      };
      swapDevices = lib.mkForce [ ];
      virtualisation = {
        memorySize = 4096;
        cores = 4;
        diskSize = 16384;
        tpm.enable = true;
        qemu.options = [
          "-vga none"
          "-device virtio-vga"
        ];
      };
    };

  # Primeiro boot: o homed-firstboot (security/homed.nix) pede no tty1 a senha
  # do abutre; as demais contas nascem com a provisória do teste.
  adminPassword = "S3nha-do-Admin";
  userPassword = "S3nha-da-Sessao";
  firstboot = ''
    def answer_tty(prompt, text):
        machine.wait_until_succeeds(f"grep -a -q {prompt!r} /dev/vcs1", timeout=600)
        machine.sleep(2)
        machine.send_chars(text + "\n")

    def firstboot():
        answer_tty("Senha nova de abutre", "${adminPassword}")
        answer_tty("Repita a senha", "${adminPassword}")
        machine.wait_for_unit("homed-firstboot.service", timeout=1800)

  '';

  # Teste com os módulos de um host (lista de my.hosts.<host>.modules ou
  # outra composição) mais o adaptador. Os módulos mexem em nixpkgs.* (o
  # overlay da família Noctalia, allowUnfree): o pkgs do nó vem deles.
  workstationTest =
    {
      name,
      modules,
      testScript,
      extraConfig ? { },
    }:
    pkgs.testers.runNixOSTest {
      inherit name;
      testScript = firstboot + testScript;
      enableOCR = true;
      node = {
        specialArgs = { inherit inputs self; };
        pkgsReadOnly = false;
      };
      nodes.machine = {
        imports = modules ++ [
          vmAdapter
          extraConfig
        ];
        networking.hostName = lib.mkForce name;
        my.homedProvisionalPassword = userPassword;
      };
    };

  # Boot da configuração completa de um host: nenhuma unit com falha, nenhum
  # trecho da ativação falhando além dos segredos, o estado nos bind mounts do
  # preservation e o greeter na tela.
  hostSmoke =
    host:
    workstationTest {
      name = "host-${host}";
      modules = flakeConfig.my.hosts.${host}.modules;
      testScript = ''
        import json

        machine.start()
        firstboot()
        machine.wait_for_unit("multi-user.target", timeout=600)

        with subtest("todas as contas no homed, com a mesma cota"):
            users = json.loads(machine.succeed("cat /etc/homed-users.json"))
            assert "abutre" in users and len(users) >= 8, users
            quota = int(machine.succeed("homed-quota"))
            for user in users:
                record = json.loads(machine.succeed(f"homectl inspect --json=short {user}"))
                (size,) = [m["diskSize"] for m in record["perMachine"] if "diskSize" in m]
                assert abs(size - quota) * 100 <= quota, (user, size, quota)

        with subtest("nenhuma unit com falha"):
            machine.wait_until_succeeds("systemctl is-system-running --wait | grep -Eq 'running|degraded'", timeout=300)
            failed = machine.succeed("systemctl --failed --no-legend --plain | awk '{print $1}'").split()
            for unit in failed:
                print(machine.execute(f"journalctl -b -u {unit} --no-pager -n 30")[1])
            assert failed == [], failed

        with subtest("ativação: só os segredos sops falham (sem chave age na VM)"):
            snippets = machine.succeed(
                "journalctl -b --no-pager -o cat -g \"Activation script snippet '.*' failed\" | "
                "sed -E \"s/.*snippet '([^']*)'.*/\\\\1/\" | sort -u"
            ).split()
            assert snippets == ["setupSecrets"], snippets

        with subtest("estado no /persist pelo preservation"):
            for path in ["/var/lib/nixos", "/etc/NetworkManager/system-connections", "/var/lib/systemd"]:
                machine.succeed(f"findmnt --kernel {path}")

        with subtest("o greeter mostra a sessão Umbriel"):
            machine.wait_for_unit("display-manager.service")
            machine.wait_until_succeeds("pgrep -u greeter -f noctalia-greeter", timeout=180)
            machine.wait_for_text("Umbriel", timeout=180)
            machine.screenshot("greeter")
      '';
    };
in
{
  # core/preservation.nix e o /etc/shadow de core/users.nix com "/" em tmpfs
  # e o disco da VM em /persist (no host, um subvolume btrfs): o que está na
  # lista do preservation e as senhas sobrevivem ao reboot, o resto some.
  ephemeral-root = pkgs.testers.runNixOSTest {
    name = "ephemeral-root";
    node.specialArgs = { inherit inputs self; };

    nodes.machine =
      { config, lib, ... }:
      {
        imports = [
          m.preservation
          m.users
        ];
        # Como nos hosts: o NetworkManager também declara
        # /etc/NetworkManager/system-connections no tmpfiles.
        networking.networkmanager.enable = true;
        virtualisation.fileSystems = {
          "/" = lib.mkForce {
            device = "none";
            fsType = "tmpfs";
            options = [ "mode=755" ];
          };
          "/persist" = {
            device = config.virtualisation.rootDevice;
            fsType = "ext4";
            neededForBoot = true;
          };
        };
        # As contas de my.users são do homed; as locais (core/users.nix) nascem
        # assim, sem senha.
        users.users.local = {
          isNormalUser = true;
          initialHashedPassword = "";
        };
      };

    testScript = ''
      import re

      user = "local"

      def initial_passwords_checked():
          # Oneshot sem RemainAfterExit: termina "inactive".
          machine.wait_until_succeeds(
              "test $(systemctl show -P ExecMainExitTimestampMonotonic detectInitialPasswords.service) -gt 0"
          )

      def shadow_entry(name):
          return machine.succeed(f"getent shadow {name}").strip()

      machine.start()
      machine.wait_for_unit("multi-user.target")

      with subtest("raiz em tmpfs, estado em /persist"):
          machine.succeed("findmnt --kernel --types tmpfs /")
          machine.succeed("findmnt --kernel --types ext4 /persist")
          # Bind mounts do preservation.
          machine.succeed("findmnt --kernel /var/lib/systemd")
          machine.succeed("findmnt --kernel /etc/NetworkManager/system-connections")
          machine.succeed("findmnt --kernel /var/lib/nixos")
          machine.succeed("findmnt --kernel /etc/machine-id")

      with subtest("conta sem senha nasce expirada"):
          initial_passwords_checked()
          entry = shadow_entry(user).split(":")
          assert entry[1] == "" and entry[2] == "0", entry
          machine.succeed(f"test -e /run/initial-password/{user}")

      with subtest("estado do primeiro boot"):
          machine_id = machine.succeed("cat /etc/machine-id").strip()
          uid = machine.succeed(f"id -u {user}").strip()
          uid_map = machine.succeed("cat /var/lib/nixos/uid-map")
          machine.succeed(
              "echo preservado > /var/lib/bluetooth/marca",
              "echo preservado > /var/lib/AccountsService/marca",
              "printf '[connection]\\nid=teste\\n' > /etc/NetworkManager/system-connections/teste.nmconnection",
              "echo efemero > /etc/marca-efemera",
              "echo efemero > /var/lib/marca-efemera",
              "echo efemero > /root/marca-efemera",
              # /var/log (e o journal) fica fora da lista.
              "echo efemero > /var/log/marca-efemera",
          )
          # A senha entra pelo chpasswd (rename() do /etc/shadow, que desfaria
          # um bind mount); o persistShadow a copia para /persist.
          machine.succeed(f"echo '{user}:S3nha-Persistida' | chpasswd")
          machine.wait_until_succeeds(f"grep -q '^{user}:\\$' /persist/etc/shadow")
          machine.wait_until_fails(f"test -e /run/initial-password/{user}")
          password_entry = shadow_entry(user)

      machine.shutdown()
      machine.start()
      machine.wait_for_unit("multi-user.target")

      with subtest("o que está na lista sobrevive ao reboot"):
          assert machine.succeed("cat /etc/machine-id").strip() == machine_id
          machine.succeed("grep -qx preservado /var/lib/bluetooth/marca")
          machine.succeed("grep -qx preservado /var/lib/AccountsService/marca")
          machine.succeed("grep -q id=teste /etc/NetworkManager/system-connections/teste.nmconnection")
          assert machine.succeed(f"id -u {user}").strip() == uid
          assert machine.succeed("cat /var/lib/nixos/uid-map") == uid_map
          machine.succeed("test -s /persist/var/lib/nixos/uid-map")

      with subtest("o resto some"):
          for path in [
              "/etc/marca-efemera",
              "/var/lib/marca-efemera",
              "/root/marca-efemera",
              "/var/log/marca-efemera",
          ]:
              machine.fail(f"test -e {path}")

      with subtest("a senha sobrevive e a conta não volta a expirar"):
          initial_passwords_checked()
          assert shadow_entry(user) == password_entry, shadow_entry(user)
          assert re.match(rf"{user}:\$", password_entry), password_entry
          machine.fail(f"test -e /run/initial-password/{user}")
    '';
  };

  # O greetd inicia a conta do greeter sem pam_authenticate. Teste as
  # pilhas geradas sem trocar de VT nem precisar de KVM.
  greetd-setcred =
    let
      pamDir =
        builtins.dirOf
          self.nixosConfigurations.barbudus.config.environment.etc."pam.d/greetd".source;
    in
    pkgs.runCommand "greetd-setcred"
      {
        nativeBuildInputs = [ pkgs.stdenv.cc ];
        buildInputs = [ pkgs.linux-pam ];
      }
      ''
        $CC -x c - -lpam -o check <<'EOF'
        #include <security/pam_appl.h>
        #include <stdio.h>
        int main(int argc, char **argv) {
            struct pam_conv conv = {0};
            pam_handle_t *pam = NULL;
            int rc = pam_start_confdir(argv[1], "greeter", &conv, "${pamDir}", &pam);
            if (rc != PAM_SUCCESS) return rc;
            rc = pam_setcred(pam, PAM_ESTABLISH_CRED);
            if (rc == PAM_SUCCESS) rc = pam_setcred(pam, PAM_DELETE_CRED);
            if (rc != PAM_SUCCESS) fprintf(stderr, "%s: %s\n", argv[1], pam_strerror(pam, rc));
            pam_end(pam, rc);
            return rc;
        }
        EOF
        ./check greetd
        ./check greetd-switch
        touch "$out"
      '';

  # Sessão gráfica do bigodon (sem NVIDIA) com o coelho, usuário sem
  # customizações: o greeter já abre na senha dele ([user].default), o login
  # sobe o Umbriel e a Noctalia, e dentro da sessão o agente de polkit da
  # Noctalia e os prompts de segredo (security/secret-prompts.nix) atendem
  # pkexec, ssh-askpass e pinentry.
  desktop-session = workstationTest {
    name = "desktop-session";
    modules = flakeConfig.my.hosts.bigodon.modules;
    extraConfig = {
      services.displayManager.noctalia-greeter.settings.user.default = "coelho";
    };
    testScript = ''
      import shlex

      user = "coelho"
      password = "${userPassword}"
      # O coelho não está no wheel: o polkit (auth_admin) pede a senha de um
      # administrador, o abutre.
      admin_password = "${adminPassword}"

      def in_session(unit, script):
          # Como os apps que a Noctalia lança (launch_apps_as_systemd_services):
          # um serviço do usuário, fora do escopo da sessão; o polkit acha a
          # sessão gráfica pelo usuário. O systemd não procura o executável no
          # PATH: /bin/sh, e o script usa o PATH do gerenciador do usuário.
          machine.succeed(
              f"systemd-run --user --machine={user}@.host --unit={unit} --collect "
              f"-p StandardOutput=file:/tmp/{unit}.out /bin/sh -c {shlex.quote(script)}"
          )

      def as_user(script):
          return machine.succeed(
              f"systemd-run --user --machine={user}@.host --wait --pipe --quiet "
              f"/bin/sh -c {shlex.quote(script)}"
          )

      def answer(text):
          # O painel aparece antes de o campo receber o foco.
          machine.sleep(3)
          machine.send_chars(text + "\n")

      def panel_open(unit):
          # Sem OCR: o tesseract não termina com o fundo desfocado destes
          # painéis. Quem prova que o painel abriu é a resposta, conferida
          # depois na saída do programa.
          machine.wait_until_succeeds(
              f"systemctl --user --machine={user}@.host is-active --quiet {unit}.service", timeout=60
          )
          machine.sleep(20)

      machine.start()
      firstboot()
      machine.wait_for_unit("multi-user.target", timeout=600)
      # A troca obrigatória da provisória tem teste próprio (homed-first-login).
      machine.succeed(f"PASSWORD={password} homectl update {user} --password-change-now=no")

      with subtest("o greeter abre na senha do coelho"):
          machine.wait_for_unit("display-manager.service")
          # A sessão, e não o "Type password" do campo: na paleta Noctalia ele é
          # apagado demais para o OCR.
          machine.wait_for_text("Umbriel", timeout=600)
          machine.screenshot("greeter")

      with subtest("o login sobe o Umbriel e a Noctalia"):
          answer(password)
          for unit in ["umbriel.service", "noctalia.service"]:
              machine.wait_until_succeeds(
                  f"systemctl --user --machine={user}@.host is-active --quiet {unit}", timeout=300
              )
          # No primeiro início o Umbriel mostra os atalhos; qualquer tecla fecha.
          machine.wait_for_text("keybinds", timeout=300)
          machine.send_key("esc")
          machine.wait_until_succeeds(
              f"systemd-run --user --machine={user}@.host --wait --pipe --quiet "
              "/bin/sh -c 'noctalia msg theme-mode-get'",
              timeout=300,
          )
          # Sem cafeína, a Noctalia apaga a tela por ociosidade no meio do
          # teste (numa VM lenta, os painéis seguintes demoram).
          as_user("noctalia msg caffeine-enable")
          machine.screenshot("sessao")

      with subtest("a senha do primeiro login desbloqueia o chaveiro oo7"):
          machine.wait_until_succeeds(
              f"systemd-run --user --machine={user}@.host --wait --pipe --quiet "
              "/run/current-system/sw/bin/busctl --user get-property org.freedesktop.secrets "
              "/org/freedesktop/secrets/aliases/default org.freedesktop.Secret.Collection Locked "
              "| grep -qx 'b false'",
              timeout=60,
          )

      with subtest("pkexec pelo agente de polkit da Noctalia, com a senha do admin"):
          in_session("pkexec", "pkexec touch /tmp/polkit-ok")
          # O OCR lê bem o texto do pedido; os botões, nem sempre.
          machine.wait_for_text("Authentication is needed", timeout=300)
          machine.screenshot("polkit")
          answer(admin_password)
          machine.wait_for_file("/tmp/polkit-ok", timeout=120)
          assert machine.succeed("stat -c %U /tmp/polkit-ok").strip() == "root"
          machine.wait_until_fails(f"systemctl --user --machine={user}@.host is-active --quiet pkexec.service")

      with subtest("ssh-askpass num painel da Noctalia"):
          in_session("askpass", '"$SSH_ASKPASS" "Frase do teste:"')
          panel_open("askpass")
          machine.screenshot("askpass")
          answer("frase-askpass")
          machine.wait_until_succeeds("grep -qx frase-askpass /tmp/askpass.out", timeout=120)

      with subtest("pinentry do GnuPG num painel da Noctalia"):
          pinentry = machine.succeed("sed -n 's/^pinentry-program //p' /etc/gnupg/gpg-agent.conf").strip()
          # Como o gpg-agent, o stdin fica aberto enquanto o painel espera: o
          # pinentry da Noctalia desiste se o agente fecha a conexão.
          in_session(
              "pinentry",
              f"{{ printf 'SETDESC Teste do pinentry\\nGETPIN\\n'; sleep 900; }} | {pinentry}",
          )
          panel_open("pinentry")
          machine.screenshot("pinentry")
          answer("frase-pinentry")
          machine.wait_until_succeeds("grep -qx 'D frase-pinentry' /tmp/pinentry.out", timeout=120)
          machine.succeed(f"systemctl --user --machine={user}@.host stop pinentry.service")
    '';
  };

  host-barbudus = hostSmoke "barbudus";
  host-bigodon = hostSmoke "bigodon";
}
