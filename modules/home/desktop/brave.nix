# Brave Origin (nixpkgs, nixos/desktop/brave.nix) de cada usuário: para o dono da
# paleta (my.brave.themeOwner), as cores da Noctalia.
#
# Template de usuário com o color.json do "chromium-based" da comunidade,
# gravado direto no arquivo de política que o tmpfiles do sistema prepara para
# este usuário; o post_hook faz o Brave aberto reler as políticas.
{ inputs, ... }:
{
  flake.modules.homeManager.brave =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    {
      programs.noctalia.settings.theme.templates.user.brave =
        lib.mkIf (osConfig.my.brave.themeOwner == config.home.username)
          {
            input_path = "${inputs.noctalia-templates-community}/chromium-based/color.json";
            output_path = "/etc/brave/policies/managed/noctalia-color.json";
            post_hook = "timeout --kill-after=1s 5s /run/current-system/sw/bin/brave-origin --refresh-platform-policy --no-startup-window";
          };
    };
}
