# Secure Boot com o lanzaboote (systemd-boot e UKIs assinados) e chaves
# próprias do sbctl, em /persist/etc/secureboot.
#
# Provisionamento automático (docs/explanation/automatic-provisioning.md do
# lanzaboote), sem passos manuais além do firmware em Setup Mode:
#
#   1. o nixos-install grava tudo sem assinatura (allowUnsigned, implícito no
#      autoGenerateKeys);
#   2. no primeiro boot, generate-sb-keys cria as chaves (só se
#      /persist/etc/secureboot/keys ainda não existir) e prepare-sb-auto-enroll
#      exporta PK/KEK/db como .auth para /boot/loader/keys/auto e assina de
#      novo o systemd-boot e os stubs;
#   3. no boot seguinte, o systemd-boot (secure-boot-enroll = force) cadastra
#      as chaves no firmware, desde que ele esteja em Setup Mode.
#
# O primeiro boot é confiado sem verificação (trust on first use). Em hosts já
# cadastrados, os serviços só geram os .auth no ESP uma vez: o systemd-boot não
# toca no firmware fora do Setup Mode. Se o firmware recusar o cadastro pelo
# systemd-boot, `scripts/setup-secureboot.sh` continua cadastrando pelo sbctl.
#
# O lanzaboote assina o stub de cada geração em /boot/EFI/Linux e o próprio
# systemd-boot; kernel e initrd ficam em /boot/EFI/nixos sem assinatura,
# verificados pelo hash gravado no stub.
{ inputs, ... }:
{
  flake.modules.nixos.secureboot =
    { lib, pkgs, ... }:
    {
      imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

      # O lanzaboote substitui o instalador do systemd-boot; timeout, editor,
      # modo do console e limite de gerações vêm de core/boot.nix.
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.lanzaboote = {
        enable = true;
        # Direto em /persist: as chaves sobrevivem ao / em tmpfs. O lanzaboote
        # grava /etc/sbctl/sbctl.conf apontando o sbctl para cá.
        pkiBundle = "/persist/etc/secureboot";

        autoGenerateKeys.enable = true;
        autoEnrollKeys = {
          enable = true;
          # As chaves da Microsoft continuam no db (o padrão): as option ROMs
          # de GPUs e afins são assinadas por ela, e sem elas o firmware pode
          # não chegar ao boot.
          includeMicrosoftKeys = true;
          # Sem reinício automático: o serviço também roda (uma vez) no
          # `nixos-rebuild switch` dos hosts já instalados, e lá um reboot no
          # meio da troca de geração não serviria para nada.
          autoReboot = false;
        };
      };

      environment.systemPackages = [ pkgs.sbctl ];

      # / é tmpfs: o sbctl procura as chaves em /var/lib/sbctl quando não há
      # /etc/sbctl/sbctl.conf (scripts/setup-secureboot.sh conta com isso).
      systemd.tmpfiles.rules = [ "L+ /var/lib/sbctl - - - - /persist/etc/secureboot" ];
    };
}
