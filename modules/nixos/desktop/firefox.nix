# Firefox (Flatpak org.mozilla.firefox), navegador padrão de todos os usuários
# (my.browser em home/base/xdg.nix continua aceitando outro, por usuário). Sem
# políticas: extensões e preferências ficam por conta de cada usuário (ou da
# sincronização com a conta Mozilla).
#
# Os web apps (my.firefox.webapps) são Taskbar Tabs criadas no perfil de cada
# usuário, que também as liga no user.js (home/desktop/firefox.nix). O Umbriel
# os abre em tela cheia dentro do tile (home/desktop/umbriel.nix). Cada um abre
# no container da sua empresa, se existir: quem os cria são as extensões
# "<empresa> Container" (Facebook, Google e Better Microsoft Container), que o
# usuário instala.
{
  flake.modules.nixos.firefox =
    { lib, ... }:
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
                    dele ser instalada e criá-lo, o web app abre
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
        services.flatpak = {
          packages = [ "org.mozilla.firefox" ];
          # O profiles.ini é reescrito a cada ativação (home/desktop/firefox.nix).
          # Sem a variável, o Firefox quer um perfil dedicado à instalação e cria
          # um *.default-release em vez de usar o "default" daqui.
          overrides.settings."org.mozilla.firefox".Environment.MOZ_LEGACY_PROFILES = "1";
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
        ] (_: "org.mozilla.firefox.desktop");
      };
    };
}
