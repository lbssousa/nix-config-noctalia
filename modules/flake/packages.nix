# Pacotes próprios (modules/packages/_*/package.nix), expostos como
# packages.<system>.<nome> e pelo overlay aplicado a todos os hosts.
{
  config,
  inputs,
  lib,
  ...
}:
let
  overlay =
    final: prev:
    let
      call = path: final.callPackage path { };
    in
    {
      run0-sudo = call ../packages/_run0-sudo/package.nix;
      libfprint-goodix = call ../packages/_libfprint-goodix/package.nix;
      fprintd-goodix = call ../packages/_fprintd-goodix/package.nix;
      yubikey-gpg-import = call ../packages/_yubikey-gpg-import/package.nix;
      dynamic-wallpapers = call ../packages/_dynamic-wallpapers/package.nix;
      game-vibes = call ../packages/_game-vibes/package.nix;

      # Comunidade com patch local no Headroom para o Antigravity CLI >= 1.6
      # (chaveiro username=antigravity-unified e cotas via `agy usage --json`).
      noctalia-plugins-community = final.callPackage ../packages/_noctalia-plugins-community/package.nix {
        src = inputs.noctalia-plugins-community;
      };

      # O greetd 0.10.3 do branch nix-config do fork lbssousa/greetd, com:
      #  - a senha expirada (pam_acct_mgmt: NEW_AUTHTOK_REQD) no login gráfico:
      #    o 0.10.3 só falhava; o patch chama pam_chauthtok na mesma conversa,
      #    e os prompts (senha atual, nova, confirmação) chegam ao greeter como
      #    auth_message. O upstream já tem o equivalente, ainda sem release;
      #  - terminal.graphics (nixos/desktop/session.nix);
      #  - general.include_greeter_time (nixos/desktop/greetd-switch.nix).
      inherit (inputs.greetd.packages.${final.stdenv.hostPlatform.system}) greetd;

      # Família Noctalia (noctalia, noctalia-greeter, umbriel,
      # xdg-desktop-portal-umbriel, luciole): do
      # overlay do flake noctalia-nix (github.com/lbssousa/noctalia-nix),
      # aplicado antes deste. Os patches são commits nos branches nix-config
      # dos forks lbssousa/noctalia, lbssousa/noctalia-greeter e
      # lbssousa/umbriel, rebaseados todo dia sobre o upstream; o CI do
      # noctalia-nix compila e publica tudo no Cachix lbssousa-noctalia, com o
      # mesmo nixpkgs deste flake (nixpkgs.follows em flake.nix).
      #
      # Na Noctalia, o branch nix-config já compila com
      # -Dpam_service=noctalia-lock e -Dpam_service_security_key=noctalia-lock-key
      # (security/pam-policy.nix) e traz, na tela de bloqueio, a digital ao lado
      # da senha (feat/lockscreen-fingerprint) e o PIN da chave de segurança com
      # um botão para a senha (feat/lockscreen-security-key), o
      # "Trocar usuário" (feat/switch-user), os destaques e o "Usar senha" do
      # polkit, e a página Segurança (com o "Pedir o PIN junto com o toque",
      # que o painel do polkit atende com um campo de PIN).
      #
      # O pinentry do GnuPG e o SSH_ASKPASS também vêm do branch nix-config:
      # os clientes noctalia-pinentry e noctalia-askpass e o painel de prompts
      # da shell (feat/pinentry e feat/ssh-askpass do fork, propostos ao
      # upstream depois de uma conversa sobre o escopo, já que o PR #4951, de
      # um prompter de chaveiro, foi recusado). Substituem o plugin
      # lbssousa/secret-prompts.
      #
      # Aqui, só o que é deste nix-config: os templates dos aplicativos de
      # terminal (emuladores e btop) remapeados de `.default` para `.dark`
      # (sempre a variante escura da paleta ativa, mesmo com
      # [theme].mode = "auto"; os demais templates seguem o modo global) e as ferramentas da página Segurança no
      # PATH. Reempacotar os assets (em vez de overrideAttrs/postInstall) evita
      # recompilar a Noctalia: basta copiar a saída já construída, ajustar os
      # templates e apontar NOCTALIA_APP_ASSETS_DIR para a cópia (o nome desde
      # b487b30fb do upstream; o antigo NOCTALIA_ASSETS_DIR é ignorado). --set,
      # não --set-default: um valor herdado de uma geração anterior não pode
      # vencer o desta.
      noctalia =
        let
          base = prev.noctalia;
        in
        final.runCommand "noctalia-${base.version}"
          {
            nativeBuildInputs = [ final.makeWrapper ];
            meta = base.meta // {
              mainProgram = "noctalia";
            };
            passthru = base.passthru or { };
          }
          ''
            mkdir -p $out
            cp -a ${base}/share $out/share
            chmod -R u+w $out/share

            for template in \
              alacritty/alacritty.toml \
              btop/btop.theme \
              foot/foot \
              ghostty/ghostty \
              kitty/kitty.conf \
              wezterm/wezterm.toml
            do
              substituteInPlace "$out/share/noctalia/assets/templates/$template" \
                --replace-fail ".default." ".dark."
            done

            # Salvaguardas contra mudanças do upstream que desfariam o modo
            # escuro dos terminais em silêncio:
            #  - todo template da categoria "terminal" do catálogo precisa
            #    estar remapeado acima (um terminal novo entra na lista);
            #  - o binário precisa ler <prefixo>_APP_ASSETS_DIR (o nome é
            #    montado em tempo de execução; só o sufixo aparece no binário).
            templates="$out/share/noctalia/assets/templates"
            for id in $(awk '
                /^\[catalog\./ { id = $0; sub(/^\[catalog\./, "", id); sub(/\]$/, "", id) }
                /^category *= *"terminal"/ { print id }
              ' "$templates/builtin.toml"); do
              input=$(awk -v sec="[templates.$id]" '
                  $0 == sec { found = 1; next }
                  /^\[/ { found = 0 }
                  found && /^input_path *=/ { gsub(/^input_path *= *"\.\/|"$/, ""); print; exit }
                ' "$templates/builtin.toml")
              if [ -z "$input" ] || grep -q '\.default\.' "$templates/$input"; then
                echo "template de terminal '$id' ($input) sem a variante escura: inclua-o no remapeamento" >&2
                exit 1
              fi
            done
            if ! grep -rqa APP_ASSETS_DIR ${base}/bin; then
              echo "a Noctalia não lê mais <prefixo>_APP_ASSETS_DIR: ajuste o makeWrapper abaixo" >&2
              exit 1
            fi

            # Ferramentas da página Segurança no fim do PATH: as do usuário vêm antes.
            makeWrapper ${base}/bin/noctalia $out/bin/noctalia \
              --set NOCTALIA_APP_ASSETS_DIR "$out/share/noctalia/assets" \
              --suffix PATH : ${
                final.lib.makeBinPath [
                  final.libfido2
                  final.pam_u2f
                  final.openssh
                  final.gnupg
                ]
              }
          '';

      # pinentry-program do gpg-agent; fora da sessão gráfica cai no
      # pinentry-curses. Os clientes vêm do pacote sem o embrulho acima, que só
      # tem bin/noctalia. O secret-tool guarda no chaveiro as frases-senha que
      # o usuário pedir para salvar (os caminhos padrão, em /usr/bin, não
      # existem no NixOS).
      pinentry-noctalia =
        final.runCommand "pinentry-noctalia"
          {
            nativeBuildInputs = [ final.makeWrapper ];
            meta.mainProgram = "pinentry-noctalia";
          }
          ''
            makeWrapper ${prev.noctalia}/bin/noctalia-pinentry $out/bin/pinentry-noctalia \
              --set-default NOCTALIA_PINENTRY_FALLBACK ${final.pinentry-curses}/bin/pinentry-curses \
              --set-default NOCTALIA_SECRET_TOOL ${final.lib.getExe' final.libsecret "secret-tool"}
          '';

      # SSH_ASKPASS (ssh, ssh-add e git); sem a shell, falha com status 1. O
      # ssh-keygen confere uma frase-senha na chave antes de salvá-la no
      # chaveiro ou de usá-la.
      noctalia-askpass =
        final.runCommand "noctalia-askpass"
          {
            nativeBuildInputs = [ final.makeWrapper ];
            meta.mainProgram = "noctalia-askpass";
          }
          ''
            makeWrapper ${prev.noctalia}/bin/noctalia-askpass $out/bin/noctalia-askpass \
              --set-default NOCTALIA_SECRET_TOOL ${final.lib.getExe' final.libsecret "secret-tool"} \
              --set-default NOCTALIA_SSH_KEYGEN ${final.lib.getExe' final.openssh "ssh-keygen"}
          '';
    };
in
{
  flake.overlays.default = overlay;

  # A família Noctalia do noctalia-nix primeiro; este overlay embrulha a
  # Noctalia dele e acrescenta os pacotes próprios.
  flake.modules.nixos.overlay = {
    nixpkgs.overlays = [
      inputs.noctalia-nix.overlays.default
      config.flake.overlays.default
    ];
    nixpkgs.config.allowUnfree = true;
  };

  perSystem =
    { pkgs, system, ... }:
    let
      pkgs' = import pkgs.path {
        inherit system;
        overlays = [
          inputs.noctalia-nix.overlays.default
          overlay
        ];
        config.allowUnfree = true;
      };
    in
    {
      packages = lib.genAttrs [
        "run0-sudo"
        "libfprint-goodix"
        "fprintd-goodix"
        "yubikey-gpg-import"
        "dynamic-wallpapers"
        "game-vibes"
        "noctalia-plugins-community"
        "greetd"
        "noctalia"
        "pinentry-noctalia"
        "noctalia-askpass"
      ] (n: pkgs'.${n});
    };
}
