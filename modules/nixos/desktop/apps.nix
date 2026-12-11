# Aplicativos gráficos e TUIs padrão — levantados a partir do sistema Omarchy
# do usuário. Todos do nixpkgs (sem Flatpak). Os navegadores ficam em
# firefox.nix e brave.nix; o KeePassXC e o Dropbox, por usuário
# (home/security/keepassxc.nix, home/desktop/dropbox.nix).
{
  flake.modules.nixos.apps =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        # Só a ação de polkit do Quick Unlock do KeePassXC
        # (org.keepassxc.KeePassXC.unlockDatabase): o polkitd só lê ações de
        # /run/current-system/sw/share/polkit-1/actions, e o app vem do perfil
        # de cada usuário. Sem ela, o desbloqueio rápido falha no
        # CheckAuthorization. Mesmo pkgs.keepassxc do home-manager
        # (useGlobalPkgs).
        (runCommand "keepassxc-polkit-actions" { } ''
          install -Dm644 -t $out/share/polkit-1/actions \
            ${keepassxc}/share/polkit-1/actions/org.keepassxc.KeePassXC.policy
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

        # Tema Qt e ditado por voz (Superwhisper: packages/_superwhisper)
        libsForQt5.qt5ct
        kdePackages.qt6ct
        superwhisper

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

      # Serviço de usuário do Superwhisper (o daemon que grava, transcreve e
      # cola), na sessão gráfica de todo usuário. Os atalhos chamam
      # `superwhisper record` (home/desktop/umbriel.nix).
      systemd.packages = [ pkgs.superwhisper ];
      systemd.user.services.superwhisper.wantedBy = [ "graphical-session.target" ];

      # LocalSend, com a porta aberta para receber arquivos.
      programs.localsend = {
        enable = true;
        openFirewall = true;
      };
    };
}
