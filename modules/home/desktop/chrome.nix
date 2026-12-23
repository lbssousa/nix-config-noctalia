# Web apps como PWAs do Chrome (nixos/desktop/chrome.nix), para quem tem
# my.webappBrowser = "chrome" (home/base/xdg.nix): `webapp <id>` abre o PWA
# que a política WebAppInstallForceList instalou para my.chrome.webapps, com
# os mesmos ids (e os mesmos atalhos do Umbriel) das Taskbar Tabs do Firefox.
# A janela do PWA tem a classe chrome-<app id>-Default, que o Umbriel abre em
# tela cheia dentro do tile (home/desktop/umbriel.nix).
#
# O app id não é fixo (sai do manifest do site); o chrome-webapps o acha no
# registro de web apps do perfil.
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
    lib.mkIf (config.my.webappBrowser == "chrome") {
      home.packages = [
        chrome-webapps
        webapp
      ];
    };
}
