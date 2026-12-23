# World Radio (plugin nilsonlinux/world-radio da comunidade da Noctalia):
# rádios do mundo todo, do radio-browser.info, por país, num painel aberto pelo
# widget da barra. O plugin e o widget entram nas listas de
# desktop/noctalia.nix; aqui, o que ele precisa além do mpv e do ffmpeg do
# sistema (nixos/desktop/apps.nix): o mpv-mpris, que publica a estação (nome e
# logo) no widget de mídia da Noctalia e dá anterior/próxima, e o gdbus, com
# que o serviço do plugin chama essas ações. O mpris.so vale para todo mpv do
# usuário (vídeos também aparecem no widget de mídia).
{
  flake.modules.homeManager.world-radio =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      options.my.worldRadio.enable = lib.mkEnableOption "World Radio na Noctalia (rádios do mundo todo, por país)";

      config = lib.mkIf config.my.worldRadio.enable {
        home.packages = [ pkgs.glib.bin ];
        xdg.configFile."mpv/scripts/mpris.so".source =
          "${pkgs.mpvScripts.mpris}/share/mpv/scripts/mpris.so";
      };
    };
}
