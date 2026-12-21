# Impressora Epson L4160 em fila CUPS driverless (IPP Everywhere), declarada
# para sobreviver ao root efêmero. Sem o epson-printer-utility.
#
# O PPD é fixo (_epson-l4160-driverless.ppd, gerado uma vez com
# `driverless ipp://EPSONE0321F.local/ipp/print`, do cups-filters) em vez de
# `model = "everywhere"`: com "everywhere", o lpadmin do pós-início do cups
# consulta a impressora; se o mDNS ainda não resolve EPSONE0321F.local (boot,
# Wi-Fi conectando), ele falha, o cups reinicia em ciclo e, nesse meio-tempo,
# a fila fica sem PPD (fila "raw"): o PDF vai cru para a impressora, que
# imprime páginas de caracteres estranhos. Com o PPD fixo, criar a fila não
# depende da rede.
{
  flake.modules.nixos.printing =
    { pkgs, ... }:
    {
      services.printing = {
        enable = true;
        drivers = [
          (pkgs.runCommand "epson-l4160-driverless-ppd" { } ''
            install -Dm644 ${./_epson-l4160-driverless.ppd} \
              $out/share/cups/model/epson-l4160-driverless.ppd
          '')
        ];
      };

      services.avahi = {
        enable = true;
        nssmdns4 = true;
        openFirewall = true;
      };

      hardware.printers = {
        ensurePrinters = [
          {
            name = "L4160_driverless";
            location = "Wi-Fi";
            description = "L4160 (driverless)";
            deviceUri = "ipp://EPSONE0321F.local/ipp/print";
            model = "epson-l4160-driverless.ppd";
            ppdOptions = {
              # A4 por padrão (o PPD da impressora vem com Letter).
              PageSize = "A4";
              # Uma falha de filtro descarta só o trabalho, sem desabilitar a fila.
              "printer-error-policy" = "abort-job";
            };
          }
        ];
        ensureDefaultPrinter = "L4160_driverless";
      };

      environment.systemPackages = [ pkgs.system-config-printer ];
    };
}
