# Hardware configuration for barbudus (Dell Inspiron 14 5490)
# NOTE: This file should be regenerated with: nixos-generate-config --no-filesystems --root /mnt
# after the disko install. The generated file should replace this template.
{
  lib,
  modulesPath,
  pkgs,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  # Kernel modules for Intel + NVME + USB
  boot = {
    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "ahci"
        "nvme"
        "usb_storage"
        "sd_mod"
        "rtsx_pci_sdmmc"
      ];
      kernelModules = [
        "dm-snapshot"
        # Intel KMS for flicker-free boot
        "i915"
      ];
    };
    # Os módulos da NVIDIA não entram aqui: no systemd-modules-load eles
    # levavam ~3,6 s e seguravam o sysinit.target. O udev os carrega quando
    # a GPU aparece (nixos/hardware/nvidia-prime.nix).
    kernelModules = [ "kvm-intel" ];
    extraModulePackages = [ ];
  };

  hardware = {
    enableRedistributableFirmware = true;
    cpu.intel = {
      updateMicrocode = true;
      # Só o microcode desta CPU (i5-10210U: família 6, modelo 0x8e, stepping
      # 0xc). O pacote completo põe ~16,5 MB sem compressão no initrd, que o
      # firmware lê da ESP e o lanzaboote verifica a cada boot.
      microcodePackage = pkgs.microcode-intel.overrideAttrs (old: {
        preInstall = (old.preInstall or "") + ''
          find intel-ucode -type f ! -name 06-8e-0c -delete
        '';
      });
    };
  };

  # Filesystems e swap (LV com resume) vêm do disko: modules/hosts/_disko-btrfs.nix
  # zram e sysctls de swap: modules/nixos/core/swap.nix

  # Networking
  networking.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
