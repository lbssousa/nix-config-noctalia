# Desbloqueio automático do LUKS pelo TPM2 (systemd-cryptenroll).
#
# Depois da instalação e do Secure Boot ativo, rode `just tpm2-enroll`:
# PCRs 0+2+7 (firmware, option ROMs e estado do Secure Boot) mais o PCR 15
# exigido em zero. Se as medições mudarem, o initrd pede a senha do LUKS.
# Com `--pin`, o TPM exige também um PIN no boot; isso fica no token do LUKS, e
# nada muda aqui.
#
# PCR 15: com tpm2-measure-pcr=yes, o systemd-cryptsetup estende o PCR 15 com
# a chave do volume logo depois de abri-lo. Como o TPM só libera a chave com o
# PCR 15 ainda zerado, ela sai uma única vez, antes de qualquer volume ser
# aberto: nem um volume LUKS forjado no lugar do verdadeiro (aberto pelo initrd
# com a chave do atacante, que então tentaria pedir a chave ao TPM) nem o
# sistema já em execução conseguem obtê-la.
#
# A política (PCRs e valores) fica no token do LUKS, gravada pelo
# `just tpm2-enroll`; o crypttab não repete a lista de PCRs.
#
# Chaves SSH no TPM (my.sshTpm.enable, home/security/ssh-tpm.nix): quem liga a
# opção entra no grupo tss, dono do /dev/tpmrm0. Pelo my.accountGroups
# (core/users.nix), que vale para as contas locais e para as do homed.
{ config, ... }:
let
  # Os nomes vêm de my.users (flake), não de my.homes: as chaves de
  # my.accountGroups (e de users.users, que sai dele) não podem depender da
  # avaliação do home-manager, que lê users.users.
  userNames = builtins.attrNames config.my.users;
in
{
  flake.modules.nixos.tpm2 =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      my.accountGroups = lib.genAttrs userNames (
        name: lib.optional (config.my.homes.${name}.my.sshTpm.enable or false) config.security.tpm2.tssGroup
      );

      security.tpm2 = {
        enable = true;
        pkcs11.enable = true;
        tctiEnvironment.enable = true;
      };

      boot.initrd = {
        kernelModules = [
          "tpm_tis"
          "tpm_crb"
        ];
        # O initrd do systemd inclui o suporte a TPM2 do systemd-cryptsetup.
        systemd.tpm2.enable = true;
        # "crypted" é o nome do volume LUKS no disko.
        luks.devices.crypted.crypttabExtraOpts = [
          "tpm2-device=auto"
          "tpm2-measure-pcr=yes"
        ];
      };

      environment.systemPackages = with pkgs; [
        tpm2-tools
        tpm2-tss
      ];
    };
}
