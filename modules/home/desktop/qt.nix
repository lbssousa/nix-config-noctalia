# Aparência dos apps Qt (KeePassXC, OBS...) pelo qt5ct/qt6ct, o tema de
# plataforma do sistema (qt.platformTheme em nixos/desktop/apps.nix).
#
#  - Fontes: as mesmas do GTK (Adwaita Sans e Adwaita Mono, 11 pt). Sem isto,
#    o Qt cai na fonte genérica de 9 pt e a interface fica miúda.
#  - Cores: a paleta da Noctalia, que o template "qt" grava em
#    qt{5,6}ct/colors/noctalia.conf a cada troca de tema ou de modo. O Fusion
#    é o estilo que segue a paleta inteira.
#  - Diálogos de arquivo: os do portal (standard_dialogs), como antes, quando
#    o tema de plataforma era o xdgdesktopportal.
#
# Os arquivos são somente leitura: mudanças feitas na GUI do qt5ct/qt6ct não
# são gravadas; o lugar delas é aqui.
{
  flake.modules.homeManager.qt =
    { config, lib, ... }:
    let
      fontSize = 11;

      conf =
        ver:
        let
          # Peso e cauda do QFont::toString(): o Qt 6 usa a escala de 1 a
          # 1000 e mais campos; o Qt 5, a de 0 a 99.
          font =
            family:
            if ver == 6 then
              ''"${family},${toString fontSize},-1,5,400,0,0,0,0,0,0,0,0,0,0,1"''
            else
              ''"${family},${toString fontSize},-1,5,50,0,0,0,0,0"'';
        in
        lib.generators.toINI { } {
          Appearance = {
            color_scheme_path = "${config.xdg.configHome}/qt${toString ver}ct/colors/noctalia.conf";
            custom_palette = true;
            icon_theme = "Adwaita";
            standard_dialogs = "xdgdesktopportal";
            style = "Fusion";
          };
          Fonts = {
            fixed = font "Adwaita Mono";
            general = font "Adwaita Sans";
          };
        };
    in
    {
      xdg.configFile = {
        "qt5ct/qt5ct.conf".text = conf 5;
        "qt6ct/qt6ct.conf".text = conf 6;
      };
    };
}
