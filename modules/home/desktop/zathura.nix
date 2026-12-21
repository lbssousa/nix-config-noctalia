# Zathura (desktop/apps.nix): fonte da barra de status e do inputbar um pouco
# maior que o padrão (monospace normal 9).
{
  flake.modules.homeManager.zathura = {
    xdg.configFile."zathura/zathurarc".text = ''
      set font "monospace normal 11"
    '';
  };
}
