# Flatpak (Flathub e FlatPark), com o Bazaar pré-instalado, para os aplicativos que cada
# um queira instalar por fora. Os que o sistema já traz são declarados em cada
# feature (apps.nix, firefox.nix, brave.nix e bitwarden.nix).
# Declarado com o nix-flatpak, que acrescenta os remotos e instala, no
# primeiro boot ou switch com rede, o que está em services.flatpak.packages.
#
# /var/lib/flatpak é o subvolume @flatpak (hosts/_disko-btrfs.nix), porque o
# "/" é efêmero; os dados de cada app ficam em ~/.var/app/<id>.
#
# Override local: `flatpak override --user` vence os overrides daqui, e apps
# instalados à mão (Bazaar, `flatpak install`) não são removidos
# (uninstallUnmanaged = false).
{ inputs, ... }:
{
  flake.modules.nixos.flatpak = {
    imports = [ inputs.nix-flatpak.nixosModules.nix-flatpak ];

    services.flatpak = {
      enable = true;
      # Declarar remotes substitui o padrão do módulo, por isso o Flathub consta
      # aqui. Os pacotes sem `origin` continuam vindo dele (defaultOrigin).
      remotes = [
        {
          name = "flathub";
          location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
        }
        {
          name = "flatpark"; # https://flatpark.org
          location = "https://dl.flatpark.org/flatpark.flatpakrepo";
        }
      ];
      packages = [
        "io.github.kolunmi.Bazaar" # loja do Flathub
        # Tema GTK3 nos Flatpaks (par do pkgs.adw-gtk3 do sistema): lê as
        # variáveis @define-color de ~/.config/gtk-3.0/noctalia.css.
        "org.gtk.Gtk3theme.adw-gtk3"
        "org.gtk.Gtk3theme.adw-gtk3-dark"
      ];
      uninstallUnmanaged = false;
      update.onActivation = true;
      update.auto = {
        enable = true;
        onCalendar = "daily";
      };

      # Aparência da Noctalia nos Flatpaks: o gtk.css que o template GTK grava
      # (claro/escuro chega pelo portal) e os ícones do usuário.
      overrides.settings.global.Context.filesystems = [
        "xdg-config/gtk-3.0:ro"
        "xdg-config/gtk-4.0:ro"
        "~/.local/share/icons:ro"
      ];
    };

    # A instalação no switch/boot precisa de rede.
    systemd.services.flatpak-managed-install = {
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
    };

    # Os Flatpaks só enxergam as fontes do sistema por /run/host/fonts.
    fonts.fontDir.enable = true;

    # Administradores gerenciam Flatpaks do sistema sem senha.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("org.freedesktop.Flatpak") === 0 &&
            subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
