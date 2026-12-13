# barbudus — Dell Inspiron 14 5490 (i5-10210U, 16 GB, UHD 620 + GeForce MX230)
{ config, inputs, ... }:
let
  m = config.flake.modules.nixos;
in
{
  my.hosts.barbudus.modules = [
    inputs.disko.nixosModules.disko
    m.workstation
    m.nvidia-prime
    m.fingerprint-goodix
    ./_hardware-configuration.nix
    (
      { lib, ... }:
      {
        # Clone de trabalho do administrador (/etc/nixos aponta para ele).
        my.flakeDir = "/home/abutre/Projetos/lbssousa/nix-config-noctalia";

        imports = [
          (import ../_disko-btrfs.nix {
            inherit lib;
            device = "/dev/nvme0n1";
            swapSize = "20G"; # hibernação (16 GB de RAM + margem)
          })
        ];

        services = {
          thermald.enable = true;

          # Greeter no painel de 14" 1920x1080 (~159 dpi): a escala automática
          # dele seria ~1,66, e a lista com os 8 usuários não cabia na tela. O
          # greeter não aceita escala abaixo de 1,0.
          displayManager.noctalia-greeter.settings.output.scales = "eDP-1:1.25";

          # O teclado USB Redragon (0c45:5004) acorda o s2idle ~2 s depois de
          # suspender; acordar fica com a tampa, o botão de energia e o teclado
          # interno.
          udev.extraRules = ''
            ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="0c45", ATTR{idProduct}=="5004", ATTR{power/wakeup}="disabled"
          '';
        };
      }
    )
  ];
}
