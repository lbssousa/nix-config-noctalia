# Firefox (Flatpak org.mozilla.firefox, nixos/desktop/firefox.nix) de cada
# usuário: um perfil fixo ("default") e os web apps como Taskbar Tabs
# (my.firefox.webapps), cada um no container que a extensão da empresa cria.
#
# O perfil fica no host em ~/.var/app/org.mozilla.firefox/.mozilla/firefox, mas
# dentro do sandbox o Flatpak (persistent=.mozilla) monta esse diretório em
# ~/.mozilla/firefox. O Firefox registra o serviço D-Bus remoto pelo caminho do
# perfil; por isso o -profile dos lançadores usa ~/.mozilla/firefox (senão ele
# tenta abrir outra instância no mesmo perfil e falha), enquanto os arquivos do
# perfil e os ícones usam o caminho do host.
#
# O Firefox não tem CLI nem política para criar Taskbar Tabs; o
# firefox-webapps grava o que o "Adicionar aba à barra de tarefas" grava: a
# entrada no taskbartabs/taskbartabs.json do perfil, com um id fixo por web
# app, e o lançador em ~/.local/share/applications. O nome do lançador
# (firefox.webapp-<id>.desktop) é também a classe da janela do web app, que o
# Umbriel abre em tela cheia dentro do tile (home/desktop/umbriel.nix).
# O registro só é gravado com o Firefox fechado (flatpak ps): na ativação e no
# login. Os ícones são os de assets/webapps, copiados para o perfil na ativação.
# `webapp <id>` abre o web app, para os atalhos de teclado.
#
# Override local: web apps criados no próprio Firefox ficam; os declarados
# voltam a ter a URL e o container daqui.
{
  flake.modules.homeManager.firefox =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      cfg = osConfig.my.firefox;
      inherit (cfg) webapps;
      profile = "default";
      appId = "org.mozilla.firefox";
      hostRoot = "${config.home.homeDirectory}/${config.programs.firefox.configPath}";

      # Arquivos do perfil que o programs.firefox gera. Links para o /nix/store
      # não resolvem no sandbox do Flatpak: vão como cópias.
      profileFiles = map (f: "${config.programs.firefox.configPath}/${f}") [
        "profiles.ini"
        "${profile}/user.js"
      ];

      settings = pkgs.writeText "firefox-webapps.json" (
        builtins.toJSON {
          inherit appId;
          # Os do sistema, e não caminhos no /nix/store: os lançadores
          # sobrevivem a atualizações e ao GC sem precisar ser reescritos.
          firefox = "/var/lib/flatpak/exports/bin/${appId}";
          flatpak = "/run/current-system/sw/bin/flatpak";
          profileDir = "${hostRoot}/${profile}";
          sandboxProfileDir = "${config.home.homeDirectory}/.mozilla/firefox/${profile}";
          inherit webapps;
        }
      );

      firefox-webapps = pkgs.writers.writePython3Bin "firefox-webapps" {
        flakeIgnore = [ "E501" ];
        libraries = [ pkgs.python3Packages.pillow ];
        makeWrapperArgs = [
          "--set"
          "FIREFOX_WEBAPPS_CONFIG"
          "${settings}"
        ];
      } (builtins.readFile ../../packages/_firefox-webapps/firefox-webapps.py);

      webapp = pkgs.writeShellScriptBin "webapp" ''
        if [ -z "$1" ]; then
          echo "Uso: webapp <id>   (ids: ${lib.concatStringsSep " " (lib.attrNames webapps)})" >&2
          exit 1
        fi
        exec ${lib.getExe firefox-webapps} launch "$@"
      '';
    in
    {
      home = {
        packages = [
          firefox-webapps
          webapp
        ];

        file = lib.genAttrs profileFiles (_: {
          enable = false;
        });

        activation = {
          # Depois do linkGeneration, que apaga os links de gerações antigas;
          # reescritos a cada ativação, como o home.file faria.
          firefoxProfileFiles = lib.hm.dag.entryAfter [ "linkGeneration" ] (
            ''
              run mkdir -p ${lib.escapeShellArg "${hostRoot}/${profile}"}
            ''
            + lib.concatMapStrings (
              f:
              let
                dst = lib.escapeShellArg "${config.home.homeDirectory}/${f}";
              in
              ''
                run rm -f ${dst}
                run install -m 0644 ${config.home.file.${f}.source} ${dst}
              ''
            ) profileFiles
          );

          # Na ativação (no boot, antes do login, o Firefox está fechado).
          firefoxWebapps = lib.hm.dag.entryAfter [ "firefoxProfileFiles" ] ''
            run ${lib.getExe firefox-webapps} apply || warnEcho "firefox-webapps apply falhou."
          '';
        };
      };

      programs.firefox = {
        enable = true;
        # O Firefox é o Flatpak do sistema; aqui só o perfil.
        package = null;
        configPath = ".var/app/${appId}/.mozilla/firefox";
        profiles.${profile} = {
          id = 0;
          isDefault = true;
          # Taskbar Tabs (web apps em janela própria): desligadas no Linux pelo
          # upstream; o user.js as liga a cada início.
          settings."browser.taskbarTabs.enabled" = true;
        };
      };

      # No login: o mesmo que a ativação, mais os ícones por URL (que precisam de rede).
      systemd.user.services.firefox-webapps = {
        Unit.Description = "Taskbar Tabs do Firefox";
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe firefox-webapps} sync";
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
