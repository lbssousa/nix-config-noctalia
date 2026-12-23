# Wallpapers em ~/Imagens/Wallpapers:
#   bluefin/, omadwaita/ — importados do Omarchy (assets/wallpapers);
#   nixos/day|night/     — o padrão do NixOS no GNOME (simple-blue de dia,
#                          simple-dark-gray à noite);
#   dinamicos/<conjunto>/ — wallpapers dinâmicos do GNOME, por horário do dia
#                          (pacote dynamic-wallpapers).
# Os pares day/night e os dinâmicos são mantidos pelo
# noctalia-dynamic-wallpaper (desktop/noctalia.nix), todos pelo nascer e pôr
# do sol da localização da Noctalia: basta escolher no painel qualquer imagem
# de um conjunto.
_: {
  flake.modules.homeManager.wallpapers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.wallpapers;
      picturesRel =
        if lib.hasPrefix "${config.home.homeDirectory}/" config.xdg.userDirs.pictures then
          lib.removePrefix "${config.home.homeDirectory}/" config.xdg.userDirs.pictures
        else
          "Imagens";
      inherit (pkgs.nixos-artwork) wallpapers;
    in
    {
      options.my.wallpapers.dynamicSets = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = [
          "Firewatch"
          "Mojave"
          "Minimal Mojave"
        ];
        description = ''
          Conjuntos de wallpapers dinâmicos a instalar, pelos nomes em
          github.com/Chillsmeit/linux-dynamic-wallpapers (pasta
          dynamic-wallpapers). null instala todos (~1,6 GB no store); [ ] não
          instala nenhum.
        '';
      };

      config.home.file = {
        "${picturesRel}/Wallpapers" = {
          source = ../../../assets/wallpapers;
          recursive = true;
        };
        "${picturesRel}/Wallpapers/nixos/day/nixos.png".source = wallpapers.simple-blue.gnomeFilePath;
        "${picturesRel}/Wallpapers/nixos/night/nixos.png".source =
          wallpapers.simple-dark-gray.gnomeFilePath;
      }
      // lib.optionalAttrs (cfg.dynamicSets != [ ]) {
        "${picturesRel}/Wallpapers/dinamicos".source = "${
          pkgs.dynamic-wallpapers.override { sets = cfg.dynamicSets; }
        }/share/backgrounds/dynamic";
      };
    };
}
