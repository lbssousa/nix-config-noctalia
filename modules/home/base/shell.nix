# Shells: fish (padrão de todos os usuários) e bash, com as ferramentas do
# Omarchy (eza, bat, zoxide, fzf, direnv).
#
# Override local: ~/.config/fish/conf.d/*.fish do usuário (lidos
# automaticamente) e ~/.config/fish/local.fish (carregado por último).
{
  flake.modules.homeManager.shell =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # $BROWSER: o navegador padrão numa unidade própria, como a Noctalia abre
      # os apps (app-<id>@<uuid>.service em app.slice). Quem roda "$BROWSER
      # <url>" e espera o comando terminar (o gh, o webbrowser do Python, o
      # git web--browse) volta na hora, mesmo quando o navegador não estava
      # aberto e o comando vira a instância inteira; e o navegador não morre
      # junto com o terminal. Sem o gerenciador do usuário (ex.: SSH), abre
      # direto.
      browser = config.my.browserApp;
      # Com o navegador aberto, o handoff entrega a linha de comando a ele,
      # sem unidade nem processo novos.
      browserOpen = pkgs.writeShellScriptBin "browser-open" ''
        ${
          lib.optionalString (browser ? handoff) ''
            if ${lib.escapeShellArg browser.handoff} "$@" 2>/dev/null; then
              exit 0
            fi
          ''
        }uuid=$(</proc/sys/kernel/random/uuid)
        activation=()
        if [ -n "''${XDG_ACTIVATION_TOKEN:-}" ]; then
          activation=(-E XDG_ACTIVATION_TOKEN -E DESKTOP_STARTUP_ID="$XDG_ACTIVATION_TOKEN")
        fi
        if ${pkgs.systemd}/bin/systemd-run --user --quiet --collect \
          --slice=app.slice \
          --property=ExitType=cgroup --property=OOMPolicy=continue \
          --unit="app-$(${pkgs.systemd}/bin/systemd-escape ${lib.escapeShellArg browser.appId})@''${uuid//-/}.service" \
          "''${activation[@]}" \
          -- ${lib.escapeShellArg browser.command} "$@" 2>/dev/null; then
          exit 0
        fi
        exec ${lib.escapeShellArg browser.command} "$@"
      '';

      # Sempre o justfile do sistema (/etc/nixos → my.flakeDir): dentro de
      # outro projeto com justfile próprio o wrapper do just usaria o local.
      sysJust = "just --justfile /etc/nixos/justfile";
      aliases = {
        ls = "eza";
        ll = "eza -la";
        lt = "eza --tree";
        cat = "bat";
        g = "git";
        gs = "git status";
        ga = "git add";
        gc = "git commit";
        gp = "git push";
        gl = "git pull";
        lg = "lazygit";
        dk = "podman";
        dkc = "podman-compose";
        # O sistema é reconstruído a partir do clone de trabalho (/etc/nixos),
        # inclusive com alterações não commitadas; o flake é avaliado pelo
        # próprio usuário (que alcança o nix-secrets pelo agente SSH) e só a
        # ativação usa run0.
        nrs = "${sysJust} switch";
        nrb = "${sysJust} boot";
        nrt = "${sysJust} test";
        nrB = "${sysJust} build";
        nrd = "${sysJust} diff";
        nru = "${sysJust} upgrade";
        nrr = "nixos-rebuild switch --elevate run0 --rollback";
        nfc = "nix flake check /etc/nixos";
        nfs = "nix flake show /etc/nixos";
        ngl = "nixos-rebuild list-generations";
        ngc = "sudo nix-collect-garbage --delete-older-than 30d";
      }
      # home-manager standalone (my.users.<u>.standaloneHome): o perfil é
      # aplicado pelo próprio usuário, sem rebuild do sistema nem run0.
      // lib.optionalAttrs config.my.standaloneHome {
        hms = "${sysJust} home switch";
        hmb = "${sysJust} home build";
        hmn = "${sysJust} home news";
        hmg = "home-manager generations";
        hmr = "${sysJust} home-rollback";
      };
    in
    {
      home = {
        stateVersion = "26.05";
        packages = with pkgs; [
          run0-sudo
          grc
          browserOpen
        ];
        sessionVariables = {
          EDITOR = lib.mkDefault "nvim";
          VISUAL = lib.mkDefault "nvim";
          # Pelo nome, não pelo caminho na store: um shell aberto antes de um
          # switch continua achando o launcher depois do GC.
          BROWSER = lib.mkDefault "browser-open";
        };
      };

      programs = {
        fish = {
          enable = true;
          shellAliases = aliases;
          interactiveShellInit = lib.mkAfter ''
            set -g fish_greeting
            if test -f ~/.config/fish/local.fish
              source ~/.config/fish/local.fish
            end
          '';
          plugins =
            map
              (name: {
                inherit name;
                inherit (pkgs.fishPlugins.${name}) src;
              })
              [
                "autopair"
                "forgit"
                "grc"
              ];
        };

        bash = {
          enable = true;
          historyControl = [ "ignoredups" ];
          shellAliases = aliases;
          initExtra = lib.mkAfter ''
            [ -f ~/.config/bash/local.sh ] && . ~/.config/bash/local.sh
          '';
        };

        zoxide.enable = true;
        fzf.enable = true;
        bat.enable = true;
        eza = {
          enable = true;
          icons = "auto";
          git = true;
        };
        direnv = {
          enable = true;
          nix-direnv.enable = true;
        };
      };
    };
}
