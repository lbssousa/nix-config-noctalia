# Google Chrome (nixpkgs google-chrome, unfree), navegador padrão de todos os
# usuários (my.browser em home/base/xdg.nix continua aceitando outro, por
# usuário). Perfil em ~/.config/google-chrome.
#
# Políticas em /etc/opt/chrome/policies/managed (valem para todos os usuários:
# o Chrome não tem política por usuário no Linux):
#  - extensão do KeePassXC-Browser instalada por padrão (o usuário pode
#    desativá-la, não removê-la); o native messaging com o app vem de
#    home/security/keepassxc.nix. As demais extensões vêm da sincronização de
#    cada usuário;
#  - sem o aviso de navegador padrão;
#  - os web apps de my.chrome.webapps instalados como PWAs
#    (WebAppInstallForceList) em todo perfil. Sites que só mostram o manifest
#    com login (Fotos, Contatos) entram como atalho até o login, e o Chrome
#    tenta de novo nos inícios seguintes. Só quem tem my.webappBrowser =
#    "chrome" abre esses PWAs com `webapp <id>` e os atalhos do Umbriel
#    (home/desktop/chrome.nix); os demais continuam com as Taskbar Tabs do
#    Firefox, e os PWAs aparecem só no menu de aplicativos.
#
# Preferências iniciais (initial_preferences, que o Chrome só lê ao lado do
# binário, por isso dentro do pacote): valem para perfis novos, e o usuário
# muda em Configurações > Aparência. Barra de título e bordas do sistema (as
# do Umbriel), no lugar das desenhadas pelo Chrome.
#
# Cores da Noctalia: como no Brave (nixos/desktop/brave.nix), o template
# "chromium-based" da comunidade grava BrowserThemeColor em
# noctalia-color.json, que vale para a máquina inteira; um só usuário
# (my.chrome.themeOwner) é o dono do arquivo e a cor é a da paleta dele
# (home/desktop/chrome.nix).
{
  flake.modules.nixos.chrome =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.chrome;
      keepassxcBrowser = "oboonakemofpalcgghocfoadofidjkkk";
      policyDir = "opt/chrome/policies/managed";

      initialPreferences = pkgs.writeText "initial_preferences" (
        builtins.toJSON {
          browser.custom_chrome_frame = false;
        }
      );
      package = pkgs.google-chrome.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          install -Dm644 ${initialPreferences} $out/share/google/chrome/initial_preferences
        '';
      });
    in
    {
      options.my.chrome.themeOwner = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = config.my.brave.themeOwner;
        defaultText = lib.literalExpression "config.my.brave.themeOwner";
        description = ''
          Usuário cuja paleta da Noctalia colore o Chrome de todos
          (BrowserThemeColor); null desliga.
        '';
      };

      options.my.chrome.webapps = lib.mkOption {
        description = ''
          PWAs instalados no Chrome de todos os usuários (WebAppInstallForceList).
          `webapp <id>` abre cada um, para quem tem my.webappBrowser = "chrome".
        '';
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              url = lib.mkOption {
                type = lib.types.str;
                description = ''
                  URL de instalação: o Chrome instala o PWA do manifest que a
                  página declara, e o webapp acha o PWA instalado por ela.
                '';
              };
            };
          }
        );
        # Os mesmos ids de my.firefox.webapps: os atalhos do Umbriel servem aos dois.
        default = {
          whatsapp = {
            name = "WhatsApp";
            url = "https://web.whatsapp.com/";
          };
          youtube = {
            name = "YouTube";
            url = "https://www.youtube.com/";
          };
          google-maps = {
            name = "Google Maps";
            url = "https://www.google.com/maps";
          };
          google-photos = {
            name = "Google Photos";
            url = "https://photos.google.com/";
          };
          google-messages = {
            name = "Google Messages";
            url = "https://messages.google.com/web";
          };
          google-contacts = {
            name = "Google Contacts";
            url = "https://contacts.google.com/";
          };
          teams = {
            name = "Microsoft Teams";
            url = "https://teams.cloud.microsoft/";
          };
        };
      };

      config = {
        environment.systemPackages = [ package ];

        environment.etc."${policyDir}/nix.json".text = builtins.toJSON {
          DefaultBrowserSettingEnabled = false;
          ExtensionSettings.${keepassxcBrowser} = {
            installation_mode = "normal_installed";
            update_url = "https://clients2.google.com/service/update2/crx";
          };
          WebAppInstallForceList = lib.mapAttrsToList (_: app: {
            inherit (app) url;
            default_launch_container = "window";
            # Só a entrada no menu de aplicativos, sem ícone na área de trabalho.
            create_desktop_shortcut = false;
          }) cfg.webapps;
        };

        # Gravável pelo dono da paleta; "f" (sem "+") preserva a cor entre
        # rebuilds, e a Noctalia a regrava ao iniciar.
        systemd.tmpfiles.settings."10-noctalia-chrome" = lib.mkIf (cfg.themeOwner != null) {
          "/etc/${policyDir}/noctalia-color.json".f = {
            user = cfg.themeOwner;
            group = cfg.themeOwner;
            mode = "0644";
            argument = "{}";
          };
        };

        # Padrão do sistema; cada usuário troca com my.browser, na camada de
        # defaults do HM (que fica em XDG_CONFIG_DIRS, antes deste arquivo).
        xdg.mime.defaultApplications = lib.genAttrs [
          "text/html"
          "application/xhtml+xml"
          "x-scheme-handler/http"
          "x-scheme-handler/https"
          "x-scheme-handler/about"
          "x-scheme-handler/unknown"
        ] (_: "google-chrome.desktop");
      };
    };
}
