# Firefox (nixpkgs, nixos/desktop/firefox.nix) de cada usuário: um perfil fixo
# ("default") e os web apps como Taskbar Tabs (my.firefox.webapps), cada um no
# container que a extensão da empresa cria.
#
# O Firefox não tem CLI nem política para criar Taskbar Tabs; o
# firefox-webapps grava o que o "Adicionar aba à barra de tarefas" grava: a
# entrada no taskbartabs/taskbartabs.json do perfil, com um id fixo por web
# app, e o lançador em ~/.local/share/applications. O nome do lançador
# (firefox.webapp-<id>.desktop) é também a classe da janela do web app, que o
# Umbriel abre em tela cheia dentro do tile (home/desktop/umbriel.nix).
# O registro só é gravado com o Firefox fechado: na ativação e no login.
# `webapp <id>` abre o web app, para os atalhos de teclado.
#
# Cores: a extensão Pywalfox (instalada pelas políticas) aplica ao Firefox a
# paleta da Noctalia, no claro e no escuro, e acompanha as trocas com o
# navegador aberto. O template da comunidade grava o colors.json e a ação
# "firefox-theme" avisa a extensão; o host de native messaging é a própria
# Noctalia. O manifesto do host é declarado aqui: o que a Noctalia criaria
# aponta para um caminho do /nix/store que o GC apaga, e só é refeito quando as
# cores mudam. Com outra descrição, ela o trata como alheio e não o regrava
# (só registra um aviso no log). Vai nos dois lugares em que o Firefox procura
# hosts: o legado (~/.mozilla) e o XDG (~/.config/mozilla), onde já está o
# perfil; assim a troca de um pelo outro não desliga as cores.
#
# Override local: web apps criados no próprio Firefox ficam; os declarados
# voltam a ter a URL e o container daqui.
{ inputs, ... }:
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
      profile = "default";

      settings = pkgs.writeText "firefox-webapps.json" (
        builtins.toJSON {
          # O do sistema, e não um caminho no /nix/store: os lançadores
          # sobrevivem a atualizações e ao GC sem precisar ser reescritos.
          firefox = "/run/current-system/sw/bin/firefox";
          icon = "firefox";
          profileDir = "${config.home.homeDirectory}/${config.programs.firefox.configPath}/${profile}";
          inherit (cfg) webapps;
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

      pywalfoxHost = builtins.toJSON {
        name = "pywalfox";
        description = "Noctalia como host do Pywalfox (nix-config)";
        path = lib.getExe pkgs.noctalia;
        type = "stdio";
        allowed_extensions = [ "pywalfox@frewacom.org" ];
      };

      webapp = pkgs.writeShellScriptBin "webapp" ''
        if [ -z "$1" ]; then
          echo "Uso: webapp <id>   (ids: ${lib.concatStringsSep " " (lib.attrNames cfg.webapps)})" >&2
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

        file.".mozilla/native-messaging-hosts/pywalfox.json".text = pywalfoxHost;

        # Na ativação (no boot, antes do login, o Firefox está fechado).
        activation.firefoxWebapps = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          run ${lib.getExe firefox-webapps} apply || warnEcho "firefox-webapps apply falhou."
        '';
      };

      xdg.configFile."mozilla/native-messaging-hosts/pywalfox.json".text = pywalfoxHost;

      programs.noctalia.settings.theme.templates.user.pywalfox = {
        input_path = "${inputs.noctalia-templates-community}/pywalfox/pywalfox.json";
        # Caminho fixo: é onde o host da Noctalia lê as cores.
        output_path = "${config.xdg.cacheHome}/wal/colors.json";
        post_action = "firefox-theme";
      };

      programs.firefox = {
        enable = true;
        # O Firefox é o do sistema (programs.firefox do NixOS, com as políticas
        # e as preferências padrão); aqui só o perfil.
        package = null;
        profiles.${profile} = {
          id = 0;
          isDefault = true;
        };
      };

      # No login: o mesmo que a ativação, mais os ícones (que precisam de rede).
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
