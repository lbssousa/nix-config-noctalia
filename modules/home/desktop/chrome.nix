# Chrome (nixos/desktop/chrome.nix) de cada usuário.
#
# Handoff (como o omarchy-cmd-browser-handoff do Omarchy): com o Chrome
# aberto, cada abertura (janela, link, PWA) iniciava um segundo processo só
# para passar a linha de comando pelo SingletonSocket do perfil e sair, ~165ms
# antes de o Chrome aberto saber dela. O chrome-handoff manda a mensagem
# direto e espera o ACK. Um google-chrome-stable no perfil do usuário (antes
# do do sistema no PATH) tenta o handoff e, sem resposta, abre o Chrome; os
# atalhos do Umbriel, os lançadores dos PWAs (que chamam google-chrome-stable
# pelo nome), o google-chrome.desktop (copiado com o Exec pelo nome, para a
# dock, o launcher e os links), o $BROWSER e o webapp passam por ele.
#
# Web apps como PWAs do Chrome, para quem tem
# my.webappBrowser = "chrome" (home/base/xdg.nix): `webapp <id>` abre o PWA
# que a política WebAppInstallForceList instalou para my.chrome.webapps, com
# os mesmos ids (e os mesmos atalhos do Umbriel) das Taskbar Tabs do Firefox.
# A janela do PWA tem a classe chrome-<app id>-Default, que o Umbriel abre
# maximizada e sem barra de título (home/desktop/umbriel.nix).
#
# O app id não é fixo (sai do manifest do site); o chrome-webapps o acha no
# registro de web apps do perfil.
#
# A política instala os PWAs em todo perfil do Chrome, e o Chrome não deixa
# desinstalá-los: nos perfis além do Default (e também nele, para quem usa os
# web apps do Firefox), o `chrome-webapps hide` os tira do menu
# (NoDisplay=true no lançador), sempre que o Chrome escreve os
# lançadores (path unit em ~/.local/share/applications).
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

      # O do sistema, e não um caminho no /nix/store, como nos lançadores
      # que o próprio Chrome cria.
      systemChrome = "/run/current-system/sw/bin/google-chrome-stable";

      chrome-handoff = pkgs.writeShellApplication {
        name = "chrome-handoff";
        runtimeInputs = [ pkgs.socat ];
        text = ''
          # Só o que o Chrome aberto faria igual a um segundo processo: URLs,
          # arquivos e as opções de abertura. Qualquer outra (--version,
          # --user-data-dir, --headless...) fica para o Chrome de verdade.
          for arg in "$@"; do
            case $arg in
            -*)
              case $arg in
              --new-window | --incognito | --profile-directory=* | --app-id=* | --app=*) ;;
              *) exit 1 ;;
              esac
              ;;
            esac
          done

          # Um diretório de dados do ambiente é outro Chrome.
          [[ -z ''${CHROME_USER_DATA_DIR:-}''${CHROME_CONFIG_HOME:-} ]] || exit 1

          # O socket fica num diretório do /tmp, que outro usuário poderia
          # recriar depois de uma queda do Chrome: só um socket nosso.
          socket="''${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/SingletonSocket"
          [[ -S $socket && -O $socket ]] || exit 1

          # O token de ativação (foco da janela) vai na linha de comando,
          # como o segundo processo do Chrome o repassaria.
          args=("$@")
          token=''${XDG_ACTIVATION_TOKEN:-''${DESKTOP_STARTUP_ID:-}}
          [[ -z $token ]] || args+=("--xdg-activation-token=$token")

          reply=$({
            printf 'START\0%s\0google-chrome-stable' "$PWD"
            printf '\0%s' "''${args[@]}"
          } | socat -t2 - "UNIX-CONNECT:$socket" 2>/dev/null) || exit 1
          [[ $reply == "ACK" ]]
        '';
      };

      chromeLauncher = pkgs.writeShellScriptBin "google-chrome-stable" ''
        ${lib.getExe chrome-handoff} "$@" || exec ${systemChrome} "$@"
      '';

      # O lançador do pacote com o Exec pelo nome (o google-chrome-stable
      # acima), e não pelo caminho no /nix/store.
      desktopEntry = pkgs.runCommand "google-chrome.desktop" { } ''
        sed -E 's|^Exec=[^ ]*/google-chrome-stable|Exec=google-chrome-stable|' \
          ${cfg.package}/share/applications/google-chrome.desktop > $out
      '';

      settings = pkgs.writeText "chrome-webapps.json" (
        builtins.toJSON {
          chrome = lib.getExe chromeLauncher;
          userDataDir = "${config.xdg.configHome}/google-chrome";
          profile = "Default";
          hideMain = config.my.webappBrowser != "chrome";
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
      {
        home.packages = [
          chrome-handoff
          chromeLauncher
        ];
        xdg.dataFile."applications/google-chrome.desktop".source = desktopEntry;

        systemd.user = {
          services.chrome-webapps-hide = {
            Unit.Description = "Oculta os PWAs da política que não são do menu";
            Service = {
              Type = "oneshot";
              ExecStart = "${lib.getExe chrome-webapps} hide";
            };
            Install.WantedBy = [ "default.target" ];
          };
          paths.chrome-webapps-hide = {
            Unit.Description = "Lançadores de PWAs do Chrome";
            Path = {
              PathChanged = "${config.xdg.dataHome}/applications";
              Unit = "chrome-webapps-hide.service";
            };
            Install.WantedBy = [ "paths.target" ];
          };
        };
      }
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
          post_hook = "sh -c '${pgrep} -x chrome >/dev/null 2>&1 || exit 0; exec timeout --kill-after=1s 5s ${systemChrome} --refresh-platform-policy --no-startup-window'";
        };
      })
    ];
}
