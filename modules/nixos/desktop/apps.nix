# Aplicativos gráficos e TUIs padrão — levantados a partir do sistema Omarchy
# do usuário.
#
# Papers, Xournal++, Zoom, LocalSend, OBS, Kdenlive, Pinta e
# Inkscape vêm do Flathub (flatpak.nix), assim como os navegadores
# (firefox.nix e brave.nix) e o Bitwarden (bitwarden.nix). Os dados que já
# estavam nos apps do nixpkgs vão para ~/.var/app uma vez
# (home/desktop/nix-to-flatpak.nix). O WordCraft, o GridCraft e o
# DeckCraft vêm do FlatPark. Ficam no nixpkgs:
#  - os que não estão no Flathub (ghostty, kitty, foot, discos, imv);
#  - os editores, com as toolchains do host, e o zathura, que o vimtex do
#    nixvim usa com SyncTeX;
#  - o que plugins e scripts chamam pela linha de comando (mpv,
#    gpu-screen-recorder, as TUIs e os utilitários dos plugins);
#  - o FontForge, que no Flathub não é mantido pelo projeto e só roda em X11.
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

      services.flatpak.packages = [
        # PDF, escritório e notas
        "org.gnome.Papers"
        "com.github.xournalpp.xournalpp"
        {
          appId = "ai.storyteller.wordcraft"; # WordCraft: documentos
          origin = "flatpark";
        }
        {
          appId = "ai.storyteller.gridcraft"; # GridCraft: planilhas
          origin = "flatpark";
        }
        {
          appId = "ai.storyteller.deckcraft"; # DeckCraft: apresentações
          origin = "flatpark";
        }

        # Rede
        "org.localsend.localsend_app"
        "us.zoom.Zoom"

        # Gráficos, áudio e vídeo
        "com.obsproject.Studio"
        "org.kde.kdenlive"
        "com.github.PintaProject.Pinta"
        "org.inkscape.Inkscape"
      ];

      environment.systemPackages = with pkgs; [
        # Vídeo e fontes
        mpv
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

      # A porta do LocalSend precisa estar aberta para receber arquivos.
      networking.firewall = {
        allowedTCPPorts = [ 53317 ];
        allowedUDPPorts = [ 53317 ];
      };
    };
}
