# systemd-oomd como no Omarchy 4.5 (MIT): age quando o sistema passa 60% de
# uma janela de 10 s parado esperando memória, ou com o swap quase cheio,
# antes do OOM killer do kernel, que só entra com a máquina já travada.
#
# O NixOS liga o serviço, mas não lhe dá nada para vigiar. Aqui, só o app.slice
# de cada usuário: o Umbriel e a Noctalia (home/desktop/noctalia.nix) ficam no
# session.slice, e cada aplicativo tem a sua unidade no app.slice. Encerra o
# aplicativo culpado e a sessão continua.
{
  flake.modules.nixos.oomd = {
    systemd.oomd.settings.OOM = {
      DefaultMemoryPressureLimit = "60%";
      DefaultMemoryPressureDurationSec = "10s";
    };

    systemd.user.slices.app = {
      overrideStrategy = "asDropin";
      sliceConfig = {
        ManagedOOMMemoryPressure = "kill";
        ManagedOOMSwap = "kill";
      };
    };
  };
}
