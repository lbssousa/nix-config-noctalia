# Migração única dos dados dos apps que passaram do nixpkgs para o Flatpak:
# na ativação, cada caminho nativo é copiado para o equivalente em
# ~/.var/app/<id>. O destino, se existir (uma cópia antiga, de quando o app já
# foi Flatpak), é guardado ao lado com o sufixo .antes-do-flatpak. Uma marca em
# ~/.local/state/nix-config/nix-to-flatpak/<nome> impede a repetição; quem não
# tem o que migrar também é marcado. Os originais ficam, para o usuário apagar
# quando quiser.
#
# Roda antes do checkLinkTargets: o perfil do Firefox recebe depois, por cima
# da cópia, os arquivos do home-manager (home/desktop/firefox.nix), e o
# Bitwarden, as preferências dele (home/security/bitwarden.nix). Com o app
# aberto, a cópia dos dados dele fica para a ativação seguinte.
#
# O Papers não tem o que migrar. O perfil do Google Chrome, que saiu, continua
# em ~/.config/google-chrome.
{
  flake.modules.homeManager.nix-to-flatpak =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      home = config.home.homeDirectory;
      state = "${config.xdg.stateHome}/nix-config/nix-to-flatpak";
      # nome → { app; origem relativa ao home; destino relativo a
      # ~/.var/app/<app>; processo que precisa estar fechado; o que tirar da
      # cópia }
      moves = {
        bitwarden = {
          app = "com.bitwarden.desktop";
          from = ".config/Bitwarden";
          to = "config/Bitwarden";
          process = "bitwarden-desktop";
          drop = [
            "SingletonLock"
            "SingletonCookie"
            "SingletonSocket"
          ];
        };
        firefox = {
          app = "org.mozilla.firefox";
          from = ".config/mozilla/firefox/default";
          to = ".mozilla/firefox/default";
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
          from = ".config/BraveSoftware/Brave-Origin";
          to = "config/BraveSoftware/Brave-Browser";
          process = "brave-origin";
          drop = [
            "SingletonLock"
            "SingletonCookie"
            "SingletonSocket"
            "NativeMessagingHosts"
          ];
        };
        obs = {
          app = "com.obsproject.Studio";
          from = ".config/obs-studio";
          to = "config/obs-studio";
        };
        inkscape = {
          app = "org.inkscape.Inkscape";
          from = ".config/inkscape";
          to = "config/inkscape";
        };
        kdenlive = {
          app = "org.kde.kdenlive";
          from = ".config/kdenliverc";
          to = "config/kdenliverc";
        };
        xournalpp = {
          app = "com.github.xournalpp.xournalpp";
          from = ".config/xournalpp";
          to = "config/xournalpp";
        };
        zoom = {
          app = "us.zoom.Zoom";
          from = ".config/zoomus.conf";
          to = "config/zoomus.conf";
        };
        onlyoffice = {
          app = "org.onlyoffice.desktopeditors";
          from = ".config/onlyoffice";
          to = "config/onlyoffice";
        };
        pinta = {
          app = "com.github.PintaProject.Pinta";
          from = ".config/Pinta";
          to = "config/Pinta";
        };
        localsend = {
          app = "org.localsend.localsend_app";
          from = ".local/share/org.localsend.localsend_app";
          to = "data/org.localsend.localsend_app";
        };
      };

      move =
        name: m:
        let
          src = lib.escapeShellArg "${home}/${m.from}";
          dst = lib.escapeShellArg "${home}/.var/app/${m.app}/${m.to}";
          mark = lib.escapeShellArg "${state}/${name}";
        in
        ''
          if [[ -e ${src} && ! -e ${mark} ]]; then
            ${lib.optionalString (m ? process) ''
              if ${pkgs.procps}/bin/pgrep -u "$(id -u)" -f ${lib.escapeShellArg m.process} >/dev/null; then
                warnEcho "nix-to-flatpak: ${m.process} aberto; ${name} migra na próxima ativação."
              else
            ''}
            if [[ -e ${dst} || -L ${dst} ]]; then
              backup=${dst}.antes-do-flatpak
              [[ ! -e $backup ]] || backup=$backup.$(date +%s)
              run mv ${dst} "$backup"
            fi
            run mkdir -p "$(dirname ${dst})"
            run cp -a --reflink=auto ${src} ${dst}
            ${lib.concatMapStrings (f: ''
              run rm -rf ${lib.escapeShellArg "${home}/.var/app/${m.app}/${m.to}/${f}"}
            '') (m.drop or [ ])}
            run mkdir -p ${lib.escapeShellArg state}
            run touch ${mark}
            noteEcho "nix-to-flatpak: ${name} copiado para ~/.var/app/${m.app}."
            ${lib.optionalString (m ? process) "fi"}
          elif [[ ! -e ${mark} ]]; then
            run mkdir -p ${lib.escapeShellArg state}
            run touch ${mark}
          fi
        '';
    in
    {
      home.activation.nixToFlatpak = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
        ${lib.concatStrings (lib.mapAttrsToList move moves)}
      '';
    };
}
