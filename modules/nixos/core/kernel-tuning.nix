# Rede, disco e CPU como no Omarchy 4.5 (MIT):
# - TCP BBR com pacing fq: estima banda e RTT mínimo em vez de encher a fila
#   até perder pacotes (menos bufferbloat);
# - descoberta de MTU (redes que descartam ICMP), sem voltar ao slow start em
#   conexões ociosas, e até 16 MiB de buffer por socket (QUIC, WireGuard);
# - escalonador kyber nos discos inteiros: segura a latência de leitura
#   enquanto builds, cópias e atualizações enchem o disco de escritas.
#   Partições não têm escalonador próprio, e a zram não tem o que escalonar;
# - NVMe: só estados de economia que acordam em até 15 ms (o padrão do kernel
#   aceita 100 ms, sentidos como pausas depois de ocioso). Não afeta o consumo
#   em suspensão;
# - Intel HWP: sobe a frequência logo que uma E/S termina ("w!": só no boot;
#   sem efeito onde o arquivo não existe);
# - Wi-Fi sem economia de energia, que custa picos de 20 a 300 ms.
{
  flake.modules.nixos.kernel-tuning = {
    boot.kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
      "net.ipv4.tcp_mtu_probing" = 1;
      "net.ipv4.tcp_slow_start_after_idle" = 0;
      "net.core.rmem_max" = 16777216;
      "net.core.wmem_max" = 16777216;
      "net.ipv4.tcp_wmem" = "4096 16384 16777216";
    };

    networking.networkmanager.wifi.powersave = false;

    services.udev.extraRules = ''
      ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme*|sd*|mmcblk*|vd*", ATTR{queue/scheduler}="kyber"
      ACTION=="add|change", SUBSYSTEM=="nvme", KERNEL=="nvme[0-9]*", TEST=="power/pm_qos_latency_tolerance_us", ATTR{power/pm_qos_latency_tolerance_us}=="100000", ATTR{power/pm_qos_latency_tolerance_us}="15000"
    '';

    systemd.tmpfiles.rules = [
      "w! /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost - - - - 1"
    ];
  };
}
