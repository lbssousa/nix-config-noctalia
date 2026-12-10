# Dropbox (nixpkgs; cliente gráfico, ícone na bandeja) junto com a sessão,
# para cada usuário com my.dropbox.enable. Sincroniza, entre outras coisas, o
# cofre do KeePassXC (home/security/keepassxc.nix). ~/.dropbox e ~/Dropbox
# ficam onde já estavam. O cliente se atualiza sozinho em ~/.dropbox-dist; o
# pacote só o inicia.
{
  flake.modules.homeManager.dropbox =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      options.my.dropbox.enable = lib.mkEnableOption "Dropbox (cliente gráfico na bandeja, iniciado com a sessão)";

      config = lib.mkIf config.my.dropbox.enable {
        systemd.user.services.dropbox = {
          Unit = {
            Description = "Dropbox";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            ExecStart = lib.getExe pkgs.dropbox;
            Restart = "on-failure";
            KillMode = "control-group";
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
