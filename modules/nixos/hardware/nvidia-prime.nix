# NVIDIA MX230 em PRIME offload com a Intel UHD 620 (barbudus).
# Uso: `nvidia-offload <app>` ou `run-with-nvidia <app>`.
{
  flake.modules.nixos.nvidia-prime =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      # O 580.196.07 não compila no kernel 7.4, que tirou o `reset` de
      # drm_crtc_funcs (nvidia-drm-crtc.c). Até sair um 580 que compile, fica na
      # série 7.3, a última que o aceita, no lugar do linuxPackages_latest
      # (core/boot.nix).
      brokenOnLatest = "580.196.07";
      latest580 = pkgs.linuxPackages_latest.nvidiaPackages.legacy_580.version;
    in
    {
      boot.kernelPackages = pkgs.linuxPackages_7_3;
      warnings = lib.optional (latest580 != brokenOnLatest) ''
        nvidia-prime: o legacy_580 do nixpkgs passou a ${latest580}; confira se
        ele já compila no linuxPackages_latest e tire a fixação no kernel 7.3
        (modules/nixos/hardware/nvidia-prime.nix).
      '';

      hardware.graphics = {
        enable = true;
        enable32Bit = true;
        extraPackages = with pkgs; [
          intel-media-driver
          intel-vaapi-driver
          nvidia-vaapi-driver
        ];
      };
      environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

      hardware.nvidia = {
        # 595.x (stable) não suporta a MX230.
        package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
        modesetting.enable = true;
        open = false;
        powerManagement = {
          enable = true;
          finegrained = true;
        };
        prime = {
          intelBusId = "PCI:0:2:0";
          nvidiaBusId = "PCI:1:0:0";
          offload = {
            enable = true;
            enableOffloadCmd = true;
          };
        };
      };

      services = {
        # "nvidia" precisa constar aqui mesmo em offload: o módulo do nixpkgs só
        # constrói o driver quando ele está em videoDrivers.
        xserver.videoDrivers = [
          "modesetting"
          "nvidia"
        ];

        # Carregamento dos módulos pelo udev, em paralelo com o resto do boot (e
        # não no systemd-modules-load, que segura o sysinit.target): o nvidia
        # vem pelo modalias da GPU, o nvidia-uvm pelo softdep do nixpkgs, e esta
        # regra carrega o nvidia_drm (que puxa o nvidia_modeset).
        udev.extraRules = ''
          ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x0302*", RUN{builtin}+="kmod load nvidia_drm"
        '';

        switcherooControl.enable = true;
      };

      environment.systemPackages = [
        (pkgs.writeShellScriptBin "run-with-nvidia" ''
          if [ -z "$1" ]; then
            echo "Uso: run-with-nvidia <comando> [args...]" >&2
            exit 1
          fi
          exec nvidia-offload "$@"
        '')
      ];
    };
}
