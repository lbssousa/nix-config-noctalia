# Usuário abutre (administrador).
{ inputs, ... }:
{
  my.users.abutre = {
    uid = 1000;
    sudo = true;
    # home-manager standalone: `just home switch` (hms), sem rebuild do sistema.
    standaloneHome = true;

    home =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        personalAgeKey = "${config.xdg.configHome}/sops/age/keys.txt";
      in
      {
        my = {
          # Assinatura de commits com a chave OpenPGP da YubiKey.
          yubikeyGpg.enable = true;
          # Neovim completo (nixvim com LSPs).
          nixvim.enable = true;
          # Zathura como leitor de PDF padrão (Papers para os demais).
          pdfViewer = "org.pwmt.zathura.desktop";
          # Containers e Traffic Control do Brave só neste perfil (a lista de
          # domínios é global, em my.brave.containers).
          braveContainers.enable = true;
          # Web apps como PWAs do Chrome, no lugar das Taskbar Tabs do Firefox
          # (os mesmos atalhos do Umbriel).
          webappBrowser = "chrome";
          # Dropbox na bandeja, com a sessão (sincroniza o cofre do KeePassXC).
          dropbox.enable = true;
          # Bitwarden ao lado do KeePassXC; o padrão (o que sobe com a sessão e
          # abre no Super+Shift+/) é o KeePassXC. Troca sem rebuild com
          # `password-manager set keepassxc|bitwarden`.
          bitwarden.enable = true;
          passwordManager.default = "keepassxc";
          # Rádios do mundo todo na Noctalia (plugin World Radio, na barra).
          worldRadio.enable = true;
        };

        programs = {
          # App desktop do herdr (herdr-app), cliente do herdr-core, que o
          # módulo do home-manager liga junto. O TUI é para todos
          # (home/base/herdr.nix).
          herdr.desktop.enable = true;
          # Status do NixOS na barra (plugin nix-status) a partir do clone de
          # trabalho (o mesmo de my.flakeDir); o plugin roda `nix flake
          # update` no diretório.
          noctalia.settings.plugin_settings."mindnbytes/nix-status".flake_dir =
            "${config.xdg.userDirs.extraConfig.PROJECTS}/lbssousa/nix-config-noctalia";
          git = {
            signing = {
              key = "BAC0B1B569777A733E37447FB10712C404063D38";
              signByDefault = true;
            };
            settings = {
              user.name = inputs.nix-secrets.abutre.gitName;
              user.email = inputs.nix-secrets.abutre.gitEmail;
            };
            # Repos da AISCGre (em Projetos e Documentos, subpastas inclusive)
            # usam o e-mail institucional.
            includes = lib.mkBefore (
              map
                (dir: {
                  condition = "gitdir:${dir}/AISCGre-BR/";
                  contents.user.email = inputs.nix-secrets.abutre.gitEmailAiscgre;
                })
                [
                  config.xdg.userDirs.extraConfig.PROJECTS
                  config.xdg.userDirs.documents
                ]
            );
          };
        };

        # Chave age pessoal (sops-nix do HM). Na instalação pelo cofre, o
        # install.sh já a grava; com o nix-keys (git-crypt, desbloqueado com a
        # chave GPG da YubiKey), esta ativação a copia de lá. Sem ela, os
        # segredos do HM simplesmente não são instalados até o próximo switch.
        sops.age.keyFile = personalAgeKey;

        home = {
          packages = with pkgs; [
            gcc
            python3
            rustup
            pandoc
            github-copilot-cli
            antigravity-ide
            discord
          ];
          sessionPath = [ "${config.home.homeDirectory}/.cargo/bin" ];

          activation.installPersonalSopsAgeKey = lib.hm.dag.entryBefore [ "reloadSystemd" ] ''
            src="$(${pkgs.xdg-user-dirs}/bin/xdg-user-dir PROJECTS)/lbssousa/nix-keys/sops/age/abutre/keys.txt"
            if [ -f "$src" ] && ${pkgs.gnugrep}/bin/grep -q '^AGE-SECRET-KEY-' "$src"; then
              run ${pkgs.coreutils}/bin/install -Dm600 "$src" ${lib.escapeShellArg personalAgeKey}
            elif [ ! -f ${lib.escapeShellArg personalAgeKey} ]; then
              warnEcho "Chave age pessoal ausente: copie a nota de secretspec/lbssousa-nixos/install/AGE_KEY_ABUTRE do cofre do KeePassXC ou clone e desbloqueie o nix-keys, e rode o switch de novo."
            fi
          '';
        };
      };
  };
}
