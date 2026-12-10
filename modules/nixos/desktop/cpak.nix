# cpak (cpak.it): instala aplicativos de imagens OCI, com integração ao
# desktop, camadas deduplicadas e sandbox rootless (namespaces, seccomp,
# Landlock), sem Flatpak. Módulo NixOS do próprio flake
# (github:Containerpak/cpak/v2): o binário, a autoridade de sistema (D-Bus +
# polkit) e, com AppArmor, o perfil cpak-userns. `cpak system setup` reconhece
# a integração declarativa e não escreve em /etc.
#
# Armazenamento: os pacotes de cada usuário ficam em ~/.local/share/cpak (e a
# configuração em ~/.config/cpak), no /home persistente; o estado de sistema,
# em /var/lib/cpak, é o subvolume @cpak (hosts/_disko-btrfs.nix).
#
# Depois de instalar: `cpak doctor` confere user namespaces, OverlayFS
# rootless, seccomp, Landlock e a delegação de cgroups.
{ inputs, ... }:
{
  flake.modules.nixos.cpak = {
    imports = [ inputs.cpak.nixosModules.default ];

    services.cpak.enable = true;
  };
}
