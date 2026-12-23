# Web apps como PWAs do Chrome (nixos/desktop/chrome.nix), para quem tem
# my.webappBrowser = "chrome" (home/base/xdg.nix): `webapp <id>` abre o PWA
# que a política WebAppInstallForceList instalou para my.chrome.webapps, com
# os mesmos ids (e os mesmos atalhos do Umbriel) das Taskbar Tabs do Firefox.
# A janela do PWA tem a classe chrome-<app id>-Default, que o Umbriel abre em
# tela cheia dentro do tile (home/desktop/umbriel.nix).
#
# O app id não é fixo (sai do manifest do site); o chrome-webapps o acha no
# registro de web apps do perfil.
#
# Para o dono da paleta (my.chrome.themeOwner), as cores da Noctalia: como no
# Brave (home/desktop/brave.nix), o color.json do "chromium-based" da
# comunidade, gravado no arquivo de política que o tmpfiles do sistema prepara
# para este usuário; o post_hook faz o Chrome aberto reler as políticas.
{ inputs, ... }:
{
  flake.modules.homeManager.chrome =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      cfg = osConfig.my.chrome;
      pgrep = lib.getExe' pkgs.procps "pgrep";

      settings = pkgs.writeText "chrome-webapps.json" (
        builtins.toJSON {
          # O do sistema, como nos lançadores que o próprio Chrome cria.
          chrome = "/run/current-system/sw/bin/google-chrome-stable";
          userDataDir = "${config.xdg.configHome}/google-chrome";
          profile = "Default";
          inherit (cfg) webapps;
        }
      );

      chrome-webapps = pkgs.writers.writePython3Bin "chrome-webapps" {
        flakeIgnore = [ "E501" ];
        libraries = [ pkgs.python3Packages.plyvel ];
        makeWrapperArgs = [
          "--set"
          "CHROME_WEBAPPS_CONFIG"
          "${settings}"
        ];
      } (builtins.readFile ../../packages/_chrome-webapps/chrome-webapps.py);

      webapp = pkgs.writeShellScriptBin "webapp" ''
        if [ -z "$1" ]; then
          echo "Uso: webapp <id>   (ids: ${lib.concatStringsSep " " (lib.attrNames cfg.webapps)})" >&2
          exit 1
        fi
        exec ${lib.getExe chrome-webapps} launch "$@"
      '';
    in
    lib.mkMerge [
      (lib.mkIf (config.my.webappBrowser == "chrome") {
        home.packages = [
          chrome-webapps
          webapp
        ];
      })
      (lib.mkIf (cfg.themeOwner == config.home.username) {
        programs.noctalia.settings.theme.templates.user.chrome = {
          input_path = "${inputs.noctalia-templates-community}/chromium-based/color.json";
          output_path = "/etc/opt/chrome/policies/managed/noctalia-color.json";
          # Só pede releitura se o Chrome já estiver aberto: um Chrome novo só
          # para --refresh-platform-policy abriria uma janela.
          post_hook = "sh -c '${pgrep} -x chrome >/dev/null 2>&1 || exit 0; exec timeout --kill-after=1s 5s /run/current-system/sw/bin/google-chrome-stable --refresh-platform-policy --no-startup-window'";
        };
      })
    ];
}
