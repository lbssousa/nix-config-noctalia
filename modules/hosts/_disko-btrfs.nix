# Base Btrfs partitioning template with LUKS + LVM
# The root (/) uses tmpfs (always clean on boot — no snapshot/rollback needed)
# The other filesystems use Btrfs subvolumes (persistent data)
# Usado pelos hosts: import ../_disko-btrfs.nix { inherit lib; device = "..."; swapSize = "..."; }
{
  device ? throw "Set the disk device, e.g.: /dev/nvme0n1",
  swapSize ? "20G",
  lib,
  ...
}:
let
  hasSwap = swapSize != "0" && swapSize != "";
in
{
  disko.devices = {
    # Ephemeral root: tmpfs — automatically wiped every boot, no rollback needed
    # preservation keeps important files persistent via bind mounts from /persist
    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = [
        "defaults"
        "size=50%" # 50% of RAM; adjust as needed
        "mode=755"
      ];
    };

    disk.main = {
      inherit device;
      type = "disk";
      content = {
        type = "gpt";
        partitions = {
          # EFI partition (systemd-boot + lanzaboote)
          esp = {
            name = "ESP";
            # partlabel fixo (o padrão do disko seria "disk-main-ESP")
            label = "ESP";
            size = "512M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [
                "fmask=0077"
                "dmask=0077"
              ];
            };
          };
          # Main LUKS-encrypted partition
          luks = {
            name = "luks";
            # partlabel fixo: /dev/disk/by-partlabel/luks (just tpm2-enroll)
            label = "luks";
            size = "100%";
            content = {
              type = "luks";
              name = "crypted";
              settings = {
                allowDiscards = true;
                # Leituras decifradas na hora, sem passar pela fila do
                # dm-crypt: menos latência em SSD (como no Omarchy).
                crypttabExtraOpts = [ "no-read-workqueue" ];
              };
              # Inside LUKS, use LVM for swap + Btrfs volume
              content = {
                type = "lvm_pv";
                vg = "root_vg";
              };
            };
          };
        };
      };
    };

    # LVM volume group inside LUKS
    lvm_vg.root_vg = {
      type = "lvm_vg";
      lvs = lib.mkMerge [
        # Disk swap (only if swapSize != "0")
        (lib.mkIf hasSwap {
          swap = {
            size = swapSize;
            content = {
              type = "swap";
              resumeDevice = true; # Hibernation support
            };
          };
        })
        # Logical volume for the Btrfs filesystem
        {
          root = {
            size = "100%FREE";
            content = {
              type = "btrfs";
              extraArgs = [ "-f" ]; # Force creation (overwrites existing fs if needed)

              subvolumes = {
                # User directories — preserved across boots
                "@home" = {
                  mountpoint = "/home";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };

                # Nix store — preserved (essential for the system to work)
                "@nix" = {
                  mountpoint = "/nix";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };

                # Persistent system data — used by the preservation module
                "@persist" = {
                  mountpoint = "/persist";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };

                # System logs — no compression (logs are already compressed internally)
                "@log" = {
                  mountpoint = "/var/log";
                  mountOptions = [ "noatime" ];
                };

                # Container data (Podman, Docker, etc.) — preserved
                "@containers" = {
                  mountpoint = "/var/lib/containers";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };

                # cpak (desktop/cpak.nix): sessões registradas e o ledger de
                # integridade da autoridade de sistema (/var/lib/cpak/sessions e
                # integrity/v1), que não podem sumir com o "/" efêmero. Os
                # pacotes ficam no home de cada usuário (~/.local/share/cpak).
                "@cpak" = {
                  mountpoint = "/var/lib/cpak";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };

                # Btrfs snapshots — for future backups (snapper, timeshift, etc.)
                "@snapshots" = {
                  mountpoint = "/.snapshots";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
              };
            };
          };
        }
      ];
    };
  };
}
