# KeePassXC, o gerenciador de senhas de todos os usuários. O cofre (.kdbx)
# fica numa pasta sincronizada pelo Dropbox (home/desktop/dropbox.nix), e é
# do mesmo cofre que a instalação lê as chaves age (scripts/lib/vault.sh).
#
#  - Navegadores: a extensão KeePassXC-Browser vem instalada no Chrome, no
#    Firefox e no Brave (nixos/desktop/chrome.nix, firefox.nix e brave.nix). O
#    manifesto de native messaging é o do pacote: no Firefox, pelo
#    programs.firefox do sistema; no Chrome e no Brave, ligado aqui no
#    diretório do perfil. O KeePassXC não regrava os
#    manifestos (Browser.UpdateBinaryPath = false), que apontariam para um
#    caminho do /nix/store que o GC apaga.
#  - Agente SSH: a integração fica desligada (o padrão do app); o KeePassXC
#    não põe chaves do cofre no ssh-agent (home/security/ssh.nix).
#  - Secret Service: continua sendo o oo7 (nixos/desktop/secret-service.nix);
#    a integração do KeePassXC fica desligada (o padrão do app).
#  - Bandeja: inicia com a sessão, minimizado na bandeja, quando é o
#    gerenciador de senhas padrão (home/security/password-manager.nix, que
#    inicia este serviço).
#  - Interface: minimiza na bandeja depois de destravar o cofre, senhas
#    coloridas, notas em fonte monoespaçada, ícone colorido na bandeja; o
#    cofre não trava por inatividade; ícones de sites baixados com fallback;
#    KeeShare sem avisos de sucesso.
#
# Preferências: o KeePassXC grava ~/.config/keepassxc/keepassxc.ini enquanto
# roda (cofres recentes, janela), então o arquivo não pode ser um link para o
# /nix/store. As chaves de `settings`, só as que diferem do padrão do app,
# entram por cima do arquivo antes de cada início pelo serviço e na ativação,
# se o app não estiver aberto; o resto fica como o usuário deixou na interface
# (inclusive a chave própria do KeeShare, que o app gera e que não entra no
# repositório).
{
  flake.modules.homeManager.keepassxc =
    {
      lib,
      pkgs,
      ...
    }:
    let
      package = pkgs.keepassxc;
      manifest = "org.keepassxc.keepassxc_browser.json";

      settings = {
        General.MinimizeAfterUnlock = true;
        Browser = {
          Enabled = true;
          UpdateBinaryPath = false;
        };
        GUI = {
          ShowTrayIcon = true;
          TrayIconAppearance = "colorful";
          MinimizeToTray = true;
          MinimizeOnClose = true;
          MinimizeOnStartup = true;
          ColorPasswords = true;
          MonospaceNotes = true;
        };
        Security = {
          LockDatabaseIdle = false;
          IconDownloadFallback = true;
        };
        KeeShare.QuietSuccess = true;
      };

      applySettings = pkgs.writers.writePython3Bin "keepassxc-apply-settings" { } ''
        import configparser
        import json
        import os
        import sys

        path = os.path.join(
            os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"),
            "keepassxc", "keepassxc.ini")
        ini = configparser.RawConfigParser(strict=False)
        ini.optionxform = str
        ini.read(path, encoding="utf-8")
        for section, keys in json.loads(sys.argv[1]).items():
            if not ini.has_section(section):
                ini.add_section(section)
            for key, value in keys.items():
                if isinstance(value, bool):
                    value = "true" if value else "false"
                ini.set(section, key, str(value))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + ".nix-tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            ini.write(f, space_around_delimiters=False)
        os.replace(tmp, path)
      '';
      apply = "${lib.getExe applySettings} ${lib.escapeShellArg (builtins.toJSON settings)}";
    in
    {
      home.packages = [ package ];

      xdg.configFile =
        lib.genAttrs
          [
            "BraveSoftware/Brave-Origin/NativeMessagingHosts/${manifest}"
            "google-chrome/NativeMessagingHosts/${manifest}"
          ]
          (_: {
            source = "${package}/etc/chromium/native-messaging-hosts/${manifest}";
          });

      home.activation.keepassxcSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        # O processo se chama .keepassxc-wrap (o wrapper do pacote): busca
        # pela linha de comando, sem pegar o keepassxc-cli.
        if ! ${pkgs.procps}/bin/pgrep -u "$(id -u)" -f '/bin/keepassxc( |$)' >/dev/null; then
          run ${apply}
        fi
      '';

      systemd.user.services.keepassxc = {
        Unit = {
          Description = "KeePassXC";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          ExecStartPre = apply;
          ExecStart = lib.getExe package;
          Restart = "on-failure";
        };
      };
    };
}
