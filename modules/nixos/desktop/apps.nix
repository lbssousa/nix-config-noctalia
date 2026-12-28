# Aplicativos gráficos e TUIs padrão — levantados a partir do sistema Omarchy
# do usuário. Todos do nixpkgs; o Flatpak (flatpak.nix) fica para o
# que cada um instalar pelo Bazaar. Os navegadores ficam em
# firefox.nix e brave.nix; o KeePassXC, o Bitwarden e o Dropbox, por usuário
# (home/security/keepassxc.nix, bitwarden.nix, home/desktop/dropbox.nix).
{
  flake.modules.nixos.apps =
    { pkgs, ... }:
    {
      # Tema Qt: qt5ct e qt6ct (o qt6ct atende também pela chave "qt5ct"),
      # configurados por usuário em home/desktop/qt.nix.
      qt = {
        enable = true;
        platformTheme = "qt5ct";
      };

      environment.systemPackages = with pkgs; [
        # Ações de polkit dos gerenciadores de senhas: o polkitd só lê ações de
        # /run/current-system/sw/share/polkit-1/actions, e os apps vêm do perfil
        # de cada usuário (home-manager). Sem elas, o desbloqueio por polkit não
        # aparece (Bitwarden) ou falha no CheckAuthorization (Quick Unlock do
        # KeePassXC: org.keepassxc.KeePassXC.unlockDatabase). Mesmo pkgs.* do
        # home-manager (useGlobalPkgs).
        (runCommand "keepassxc-polkit-actions" { } ''
          install -Dm644 -t $out/share/polkit-1/actions \
            ${keepassxc}/share/polkit-1/actions/org.keepassxc.KeePassXC.policy
        '')
        (runCommand "bitwarden-desktop-polkit-actions" { } ''
          install -Dm644 -t $out/share/polkit-1/actions \
            ${bitwarden-desktop}/share/polkit-1/actions/com.bitwarden.Bitwarden.policy
        '')

        # PDF e vídeo
        papers
        mpv

        # Escritório e notas
        onlyoffice-desktopeditors
        xournalpp

        # Rede
        zoom-us

        # Gráficos, áudio e vídeo
        obs-studio
        kdePackages.kdenlive
        pinta
        inkscape
        fontforge-gtk

        # Terminais
        ghostty
        kitty
        foot

        # Arquivos (Luciole: desktop/file-manager.nix), discos, imagens e PDF
        gnome-disk-utility
        imv
        zathura

        # Gravação de tela (usada pelo plugin screen_recorder da Noctalia)
        gpu-screen-recorder

        # Editores. O Zed fica fora do FHS: no bwrap dele, a /nix/store aparece
        # como de nobody, e o ssh do terminal integrado recusa o ~/.ssh/config
        # do home-manager (um link para ela). Os binários que as extensões
        # baixam (Node, servidores de linguagem) rodam pelo nix-ld
        # (dev/nix-ld.nix). Extensões padrão: home/desktop/zed.nix.
        zed-editor
        vscode-fhs
        emacs-pgtk

        # TUIs do Omarchy
        lazygit
        btop
        dua
        fastfetch
        tldr
        gum
        yt-dlp
        mise
        fzf
        ripgrep
        fd
        bat
        eza
        zoxide

        # Usados por plugins da Noctalia (captura, cor, OCR, QR, gravação,
        # calculadora e busca no nixpkgs)
        slurp
        hyprpicker
        tesseract
        imagemagick
        zbar
        translate-shell
        wl-screenrec
        bc
        pulseaudio
        libqalculate
        nix-search-tv
      ];

      # LocalSend, com a porta aberta para receber arquivos.
      programs.localsend = {
        enable = true;
        openFirewall = true;
      };
    };
}
