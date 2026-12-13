# Swap híbrido: zram (rápido, prioridade alta) + LV de swap em disco
# (criada pelo disko, usada para hibernação). Ajustes de memória como no
# Omarchy 4.5 (MIT):
# - page-cluster 0: a zram não tem busca a compensar, e cada página lida a
#   mais é uma descompressão;
# - watermarks: o kswapd mantém ~1,25% da RAM livre em segundo plano, em vez
#   de as alocações pararem para recuperar memória;
# - dirty em bytes, não em % da RAM: escritas pendentes descem em rajadas
#   curtas (64/256 MiB). Substitui vm.dirty_ratio (um anula o outro).
{
  flake.modules.nixos.swap = {
    zramSwap = {
      enable = true;
      memoryPercent = 50;
      algorithm = "zstd";
      priority = 100;
    };

    boot.kernel.sysctl = {
      "vm.swappiness" = 10;
      "vm.vfs_cache_pressure" = 50;
      "vm.page-cluster" = 0;
      "vm.watermark_boost_factor" = 0;
      "vm.watermark_scale_factor" = 125;
      "vm.dirty_background_bytes" = 67108864;
      "vm.dirty_bytes" = 268435456;
    };
  };
}
