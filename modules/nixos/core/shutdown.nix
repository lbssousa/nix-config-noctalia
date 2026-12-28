# Desligamento e logout sem longas esperas: um serviço que não responde é
# encerrado em 10 s (o padrão do systemd é 90 s). O Omarchy usa 5 s no sistema
# e 2 s no usuário; 10 s dão tempo aos apps de gravar.
# Serviços com TimeoutStopSec próprio mantêm o seu.
{
  flake.modules.nixos.shutdown = {
    systemd.settings.Manager.DefaultTimeoutStopSec = "10s";
    systemd.user.settings.Manager.DefaultTimeoutStopSec = "10s";
  };
}
