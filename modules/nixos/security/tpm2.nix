# Desbloqueio automático do LUKS pelo TPM2 (systemd-cryptenroll).
#
# PCRs 0+2+7 (firmware, option ROMs e estado do Secure Boot) mais o PCR 15
# exigido em zero. Se as medições mudarem, o initrd pede a senha do LUKS (ou a
# chave de recuperação); `just tpm2-enroll` refaz o cadastro.
#
# Cadastro automático (tpm2-auto-enroll.service), como nos instaladores do
# estilo GNOME OS (Bluefin Dakota): o scripts/install.sh cria no disco a chave
# de recuperação e uma chave de cadastro aleatória, gravada em
# /persist/etc/luks/tpm2-auto-enroll.key (só root; o /persist fica dentro do
# próprio LUKS). A cada boot, enquanto o arquivo existir, o serviço espera o
# Secure Boot ligado e fora do Setup Mode (o lanzaboote cadastra as chaves no
# segundo boot; antes disso o PCR 7 ainda vai mudar), roda o tpm2-enroll.sh
# com essa chave e, se der certo, remove do LUKS o slot dela e apaga o
# arquivo. Sem TPM ou sem Secure Boot, ele só registra no journal e tenta no
# boot seguinte.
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
    let
      luksDevice = "/dev/disk/by-partlabel/luks";
      # Os mesmos do justfile (tpm2_pcrs).
      pcrs = "0+2+7+15:sha256=${lib.strings.replicate 64 "0"}";
      enrollKey = "/persist/etc/luks/tpm2-auto-enroll.key";

      autoEnroll = pkgs.writeShellApplication {
        name = "tpm2-auto-enroll";
        runtimeInputs = with pkgs; [
          coreutils
          cryptsetup
          gawk
          gnugrep
          jq
          systemd
          util-linux
        ];
        text = ''
          key=${enrollKey}
          dev=${luksDevice}

          # efivar <nome>: o byte do valor (depois dos 4 de atributos).
          efivar() {
            local f=/sys/firmware/efi/efivars/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c
            [[ -r $f ]] && od -An -tu1 -j4 -N1 "$f" | tr -d ' '
          }

          tpm_present() { local d; for d in /dev/tpmrm*; do [[ -e $d ]] && return 0; done; return 1; }

          if ! tpm_present; then
            echo "Sem TPM2 (/dev/tpmrm*): o disco segue abrindo pela senha. Ligue o TPM no firmware."
            exit 0
          fi
          if [[ $(efivar SecureBoot) != 1 || $(efivar SetupMode) != 0 ]]; then
            echo "Secure Boot ainda não está ativo: o cadastro no TPM2 fica para um próximo boot."
            exit 0
          fi

          ${lib.getExe pkgs.bash} ${../../../scripts/tpm2-enroll.sh} "$dev" ${lib.escapeShellArg pcrs} --passphrase-file "$key"

          # Só depois do cadastro: a chave temporária sai do LUKS e do disco.
          cryptsetup luksRemoveKey "$dev" "$key"
          shred -u "$key"
          echo "LUKS selado no TPM2; chave de cadastro removida."
        '';
      };
    in
    {
      systemd.services.tpm2-auto-enroll = {
        description = "Cadastro automático do LUKS no TPM2";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" ];
        unitConfig.ConditionPathExists = enrollKey;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe autoEnroll;
        };
      };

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
