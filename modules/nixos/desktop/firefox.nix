# Firefox (nixpkgs), navegador padrão de todos os usuários (my.browser em
# home/base/xdg.nix continua aceitando outro, por usuário).
#
# Pelo módulo programs.firefox do NixOS:
#  - extensões instaladas por padrão (o usuário pode desativá-las, não
#    removê-las): KeePassXC-Browser, Multi-Account Containers e os
#    "<empresa> Container" (Facebook, Google, Microsoft, Twitter, Discord,
#    Amazon e TikTok); as demais vêm da sincronização com a conta Mozilla de
#    cada usuário. Os containers não são declarados: cada "<empresa>
#    Container" cria o seu, com o nome da empresa, e abre nele os domínios
#    dela. O da Microsoft inclui o GitHub, a menos que se marque "Ignore
#    GitHub" nas opções dele; o do Twitter inclui o x.com. O YouTube Container
#    fica de fora: o do Google já leva o YouTube;
#  - native messaging com o KeePassXC (o manifesto do pacote keepassxc);
#  - preferências padrão (o usuário ainda muda em about:config): abas de
#    container, Taskbar Tabs (web apps em janela própria, desligadas no Linux
#    pelo upstream) e o diálogo de arquivos pelo portal (o Luciole;
#    nixos/desktop/file-manager.nix).
# Os web apps (my.firefox.webapps) são Taskbar Tabs criadas no perfil de cada
# usuário com my.webappBrowser = "firefox" (o padrão): home/desktop/firefox.nix.
# O Umbriel os abre em tela cheia dentro do tile (home/desktop/umbriel.nix).
{
  flake.modules.nixos.firefox =
    { lib, pkgs, ... }:
    let
      # id da extensão → slug em addons.mozilla.org.
      extensions = {
        "keepassxc-browser@keepassxc.org" = "keepassxc-browser";
        "@testpilot-containers" = "multi-account-containers";
        "@contain-facebook" = "facebook-container";
        "@contain-google" = "google-container";
        "@better-contain-microsoft" = "better-microsoft-container";
        "@contain-twitter" = "twitter-container";
        "@contain-discord" = "discord-container";
        "@contain-amazon" = "amazon-container";
        "@tiktok-container" = "tiktok-container";
      };
    in
    {
      options.my.firefox = {
        webapps = lib.mkOption {
          description = ''
            Web apps criados como Taskbar Tabs do Firefox para todos os usuários
            (`webapp <id>` abre cada um no seu container).
          '';
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                name = lib.mkOption { type = lib.types.str; };
                url = lib.mkOption {
                  type = lib.types.str;
                  description = "URL de início.";
                };
                container = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  description = ''
                    Nome do container em que o web app abre (null: sem
                    container), um dos criados pelas extensões. Até a extensão
                    criá-lo (na primeira vez que o Firefox abre), o web app abre
                    sem container; a partir do login seguinte, no container.
                  '';
                };
                icon = lib.mkOption {
                  type = lib.types.nullOr (lib.types.either lib.types.path lib.types.str);
                  default = null;
                  description = ''
                    Ícone: um PNG do repositório (assets/webapps), gravado já na
                    ativação, sem rede, ou uma URL, baixada no login (null: o
                    maior que o site declara no manifest ou nos
                    <link rel="icon">).
                  '';
                };
                scopes = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  description = ''
                    "host[/caminho]" que continuam na janela do web app; o resto
                    abre no navegador.
                  '';
                };
              };
            }
          );
          default = {
            whatsapp = {
              name = "WhatsApp";
              url = "https://web.whatsapp.com/";
              container = "Facebook";
              icon = ../../../assets/webapps/whatsapp.png;
              scopes = [ "web.whatsapp.com" ];
            };
            youtube = {
              name = "YouTube";
              url = "https://www.youtube.com/";
              container = "Google";
              icon = ../../../assets/webapps/youtube.png;
              scopes = [
                "www.youtube.com"
                "youtube.com"
                "m.youtube.com"
              ];
            };
            google-maps = {
              name = "Google Maps";
              url = "https://www.google.com/maps";
              container = "Google";
              icon = ../../../assets/webapps/google-maps.png;
              scopes = [
                "www.google.com/maps"
                "maps.google.com"
              ];
            };
            google-photos = {
              name = "Google Photos";
              url = "https://photos.google.com/";
              container = "Google";
              icon = ../../../assets/webapps/google-photos.png;
              scopes = [ "photos.google.com" ];
            };
            google-messages = {
              name = "Google Messages";
              url = "https://messages.google.com/web";
              container = "Google";
              icon = ../../../assets/webapps/google-messages.png;
              scopes = [ "messages.google.com" ];
            };
            google-contacts = {
              name = "Google Contacts";
              url = "https://contacts.google.com/";
              container = "Google";
              icon = ../../../assets/webapps/google-contacts.png;
              scopes = [ "contacts.google.com" ];
            };
            teams = {
              name = "Microsoft Teams";
              url = "https://teams.cloud.microsoft/";
              container = "Microsoft";
              icon = ../../../assets/webapps/teams.png;
              scopes = [
                "teams.cloud.microsoft"
                "teams.microsoft.com"
                "teams.live.com"
              ];
            };
          };
        };
      };

      config = {
        programs.firefox = {
          enable = true;
          nativeMessagingHosts.packages = [ pkgs.keepassxc ];
          policies = {
            DisableTelemetry = true;
            DontCheckDefaultBrowser = true;
            ExtensionSettings = lib.mapAttrs (_: slug: {
              installation_mode = "normal_installed";
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
            }) extensions;
          };
          preferencesStatus = "default";
          preferences = {
            "privacy.userContext.enabled" = true;
            "privacy.userContext.ui.enabled" = true;
            "browser.taskbarTabs.enabled" = true;
            "widget.use-xdg-desktop-portal.file-picker" = 1;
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
        ] (_: "firefox.desktop");
      };
    };
}
