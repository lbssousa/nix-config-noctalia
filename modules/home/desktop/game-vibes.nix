# Game Vibes do Omarchy (pacote game-vibes): o lançador no menu de aplicativos
# e, por templates de usuário da Noctalia, as cores da paleta ativa para o
# Studio e os jogos (no formato do omarchy-theme-color, num arquivo que o
# Studio observa para trocar as cores na hora) e o ícone nas mesmas cores.
_: {
  flake.modules.homeManager.game-vibes =
    { config, pkgs, ... }:
    let
      templates = "${pkgs.game-vibes}/share/game-vibes/templates";
    in
    {
      home.packages = [ pkgs.game-vibes ];

      programs.noctalia.settings.theme.templates.user = {
        game-vibes-colors = {
          input_path = "${templates}/game-vibes-colors";
          output_path = "${config.xdg.stateHome}/omarchy/current/game-vibes-colors";
        };
        game-vibes-icon = {
          input_path = "${templates}/omarchy-game-vibes.svg";
          output_path = "${config.xdg.dataHome}/icons/hicolor/scalable/apps/omarchy-game-vibes.svg";
        };
      };
    };
}
