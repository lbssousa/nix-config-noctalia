# Migração única dos dados dos apps que voltaram de Flatpak para o nixpkgs:
# na ativação, cada diretório em ~/.var/app/<id> volta para o caminho do app
# nativo. O destino, se existir (uma cópia antiga de antes do Flatpak), é
# guardado ao lado com o sufixo .antes-do-nix; ~/.var/app fica intacto, para o
# usuário apagar quando quiser. Uma marca em
# ~/.local/state/nix-config/flatpak-to-nix/<nome> impede a repetição.
# Quem não tem o que migrar também é marcado: um Flatpak instalado depois (pelo
# Bazaar, desktop/flatpak.nix) não substitui a configuração do app nativo.
#
# Roda antes do checkLinkTargets: os perfis do Firefox e do Brave têm arquivos
# do home-manager (user.js, manifesto do KeePassXC), que são ligados depois,
# por cima da cópia. Com o navegador aberto, a cópia do perfil dele fica para
# a ativação seguinte.
#
# O Bitwarden saiu (o cofre agora é o do KeePassXC) e o Dropbox sempre usou o
# home direto: nenhum dos dois tem o que migrar.
{
  flake.modules.homeManager.flatpak-to-nix =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      home = config.home.homeDirectory;
      state = "${config.xdg.stateHome}/nix-config/flatpak-to-nix";
      # nome → { app; origem relativa a ~/.var/app/<app>; destino relativo ao
      # home; processo que precisa estar fechado; o que tirar da cópia }
      moves = {
        firefox = {
          app = "org.mozilla.firefox";
          from = ".mozilla/firefox/default";
          to = "${config.programs.firefox.configPath}/default";
          process = "firefox";
          drop = [
            "user.js"
            "lock"
            ".parentlock"
            "compatibility.ini"
          ];
        };
        brave = {
          app = "com.brave.Browser";
          # O perfil do Brave em Flatpak vira o do Brave Origin.
          from = "config/BraveSoftware/Brave-Browser";
          to = ".config/BraveSoftware/Brave-Origin";
          process = "brave";
          drop = [
            "SingletonLock"
            "SingletonCookie"
            "SingletonSocket"
            "NativeMessagingHosts"
          ];
        };
        obs = {
          app = "com.obsproject.Studio";
          from = "config/obs-studio";
          to = ".config/obs-studio";
        };
        inkscape = {
          app = "org.inkscape.Inkscape";
          from = "config/inkscape";
          to = ".config/inkscape";
        };
        kdenlive = {
          app = "org.kde.kdenlive";
          from = "config/kdenliverc";
          to = ".config/kdenliverc";
        };
        xournalpp = {
          app = "com.github.xournalpp.xournalpp";
          from = "config/xournalpp";
          to = ".config/xournalpp";
        };
        zoom = {
          app = "us.zoom.Zoom";
          from = "config/zoomus.conf";
          to = ".config/zoomus.conf";
        };
        onlyoffice = {
          app = "org.onlyoffice.desktopeditors";
          from = "config/onlyoffice";
          to = ".config/onlyoffice";
        };
        pinta = {
          app = "com.github.PintaProject.Pinta";
          from = "config/Pinta";
          to = ".config/Pinta";
        };
        fontforge = {
          app = "org.fontforge.FontForge";
          from = "config/fontforge";
          to = ".config/fontforge";
        };
        localsend = {
          app = "org.localsend.localsend_app";
          from = "data/org.localsend.localsend_app";
          to = ".local/share/org.localsend.localsend_app";
        };
      };

      move =
        name: m:
        let
          src = lib.escapeShellArg "${home}/.var/app/${m.app}/${m.from}";
          dst = lib.escapeShellArg "${home}/${m.to}";
          mark = lib.escapeShellArg "${state}/${name}";
        in
        ''
          if [[ -e ${src} && ! -e ${mark} ]]; then
            ${lib.optionalString (m ? process) ''
              if ${pkgs.procps}/bin/pgrep -u "$(id -u)" -f ${lib.escapeShellArg m.process} >/dev/null; then
                warnEcho "flatpak-to-nix: ${m.process} aberto; ${name} migra na próxima ativação."
              else
            ''}
            if [[ -e ${dst} || -L ${dst} ]]; then
              backup=${dst}.antes-do-nix
              [[ ! -e $backup ]] || backup=$backup.$(date +%s)
              run mv ${dst} "$backup"
            fi
            run mkdir -p "$(dirname ${dst})"
            run cp -a --reflink=auto ${src} ${dst}
            ${lib.concatMapStrings (f: ''
              run rm -rf ${lib.escapeShellArg "${home}/${m.to}/${f}"}
            '') (m.drop or [ ])}
            run mkdir -p ${lib.escapeShellArg state}
            run touch ${mark}
            noteEcho "flatpak-to-nix: ${name} copiado de ~/.var/app/${m.app}."
            ${lib.optionalString (m ? process) "fi"}
          elif [[ ! -e ${mark} ]]; then
            run mkdir -p ${lib.escapeShellArg state}
            run touch ${mark}
          fi
        '';
    in
    {
      home.activation.flatpakToNix = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
        ${lib.concatStrings (lib.mapAttrsToList move moves)}
      '';
    };
}
