#!/usr/bin/env bash
# tpm2-enroll.sh — binds the LUKS volume to the TPM2 (run by `just tpm2-enroll`)
#
#   tpm2-enroll.sh <luks device> <pcrs> [--pin|--no-pin] [--force]
#                  [--passphrase-file <file>]
#
#   --pin      ask for a PIN at boot as well (the TPM alone does not unlock)
#   --no-pin   drop the PIN. Without either flag, a disk already enrolled keeps
#              its mode, and a new one gets no PIN.
#   --force    enroll PCR 15 even if the booted initrd does not measure it
#   --passphrase-file
#              read the LUKS passphrase from <file> (its whole contents)
#              instead of asking; used by the automatic enrollment
#              (tpm2-auto-enroll.service, nixos/security/tpm2.nix)
#
# The LUKS passphrase always stays. What it does, in order, stopping at the
# first failure:
#
#   1. requires a recovery key (just tpm2-recovery-key);
#   2. rehearses on a copy of the LUKS header, in RAM: enrolls the TPM2 there
#      and opens the copy with it. The disk has not been touched yet;
#   3. enrolls the TPM2 on the disk and checks the new token;
#   4. only then removes the previous TPM2 slots.
#
# The rehearsal leaves PCR 15 out: the policy wants it still zero, and the
# running system has already measured the volume key into it, so the TPM refuses
# the real slot until the next boot. That slot is proved by rebooting.
set -euo pipefail
# The passphrase and the PIN live in variables; never trace them.
set +x

die() { echo "error: $*" >&2; exit 1; }

(($# >= 2)) || { echo "usage: $0 <luks device> <pcrs> [--pin|--no-pin] [--force]" >&2; exit 2; }
dev=$1 pcrs=$2
shift 2
pin_mode=keep force=false passphrase_file=""
while (($#)); do
  case "$1" in
    --pin) pin_mode=yes ;;
    --no-pin) pin_mode=no ;;
    --force) force=true ;;
    --passphrase-file)
      (($# >= 2)) || die "--passphrase-file needs a file"
      passphrase_file=$2
      shift
      ;;
    *) die "unknown flag '$1' (--pin, --no-pin, --force, --passphrase-file)" ;;
  esac
  shift
done
[[ -z $passphrase_file || $pin_mode != yes ]] || die "--pin asks for the PIN: it can't run with --passphrase-file"

((EUID == 0)) || die "must run as root"
[[ -b $dev ]] || die "no LUKS device at $dev (set LUKS_DEVICE)"
cryptsetup isLuks --type luks2 "$dev" || die "$dev is not a LUKS2 volume"
# A glob, not compgen: the non-interactive bash of nixpkgs has no compgen.
tpm_present() { local d; for d in /dev/tpmrm*; do [[ -e $d ]] && return 0; done; return 1; }
tpm_present || die "no TPM2 at /dev/tpmrm* (enable it in the firmware)"

metadata() { cryptsetup luksDump --dump-json-metadata "$1"; }
# "<token> <slot> <pin>" for each TPM2 token in the metadata on stdin.
tpm2_tokens() {
  jq -r '.tokens | to_entries[] | select(.value.type == "systemd-tpm2")
    | "\(.key) \(.value.keyslots[0] // "-") \(.value["tpm2-pin"] // false)"'
}

before=$(metadata "$dev")
jq -e '[.tokens[] | select(.type == "systemd-recovery" and (.keyslots | length) > 0)] | length > 0' \
  <<<"$before" >/dev/null ||
  die "the disk has no recovery key. Create one first and keep it in your password manager: just tpm2-recovery-key"

# The PCR 15 rule only protects anything when the booted initrd extends PCR 15
# after unlocking; then it is no longer zero by now.
if [[ $pcrs =~ (^|\+)15:sha256=0{64}($|\+) && $force != true ]]; then
  pcr15=$(systemd-analyze pcrs 15 2>/dev/null | awk '$1 == "15" { print $NF }')
  if [[ $pcr15 =~ ^0{64}$ ]]; then
    echo "error: PCR 15 is still zero: the booted initrd does not measure the volume key." >&2
    die "boot a generation with tpm2-measure-pcr=yes (just boot, reboot) or use --force"
  fi
fi

old_tokens=$(tpm2_tokens <<<"$before")
if [[ $pin_mode == keep ]]; then
  pin_mode=no
  if grep -q ' true$' <<<"$old_tokens"; then
    pin_mode=yes
    echo "The disk already asks for a PIN: keeping it (--no-pin drops it)."
  fi
fi

if [[ -n $passphrase_file ]]; then
  passphrase=$(<"$passphrase_file")
else
  read -rsp "LUKS passphrase of $dev: " passphrase
  echo
fi
printf '%s' "$passphrase" | cryptsetup open --test-passphrase --disable-external-tokens --key-file=- "$dev" ||
  die "this passphrase does not open $dev"

pin=""
if [[ $pin_mode == yes ]]; then
  read -rsp "New TPM2 PIN (letters allowed, at least 6 characters): " pin
  echo
  ((${#pin} >= 6)) || die "the PIN needs at least 6 characters"
  read -rsp "Repeat the PIN: " again
  echo
  [[ $pin == "$again" ]] || die "the PINs differ"
fi

# enroll <device or header copy> <pcrs>
enroll() {
  PASSWORD=$passphrase NEWPIN=$pin systemd-cryptenroll \
    --tpm2-device=auto --tpm2-pcrs="$2" --tpm2-with-pin="$pin_mode" "$1"
}

# new_token <metadata before> <metadata after>: the TPM2 token only in the
# second, as "<token> <slot> <pin>".
new_token() {
  comm -13 <(tpm2_tokens <<<"$1" | sort) <(tpm2_tokens <<<"$2" | sort)
}

echo "Rehearsing on a copy of the LUKS header..."
tmp=$(mktemp -d /run/tpm2-enroll.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT TERM HUP
header=$tmp/header.img
cryptsetup luksHeaderBackup "$dev" --header-backup-file "$header"
# The PCR list without PCR 15 (see the top of this file).
rehearsal_pcrs=$(tr '+' '\n' <<<"$pcrs" | grep -vE '^15(:|=|$)' | paste -sd+ || true)
# Without the previous TPM2 slots, only the new one can open the copy.
if [[ -n $old_tokens ]]; then
  systemd-cryptenroll --wipe-slot=tpm2 "$header" >/dev/null ||
    die "could not prepare the copy of the header; the disk was not changed"
fi
enroll "$header" "$rehearsal_pcrs" >/dev/null ||
  die "the TPM2 enrollment failed in the rehearsal; the disk was not changed"
# Opening it with systemd-cryptenroll (which needs something to enroll: a
# throwaway passphrase slot on the copy) uses systemd's own TPM2 code, as the
# initrd does. cryptsetup --token-only does not work here: nixpkgs' build does
# not find systemd's token plugins.
PIN=$pin NEWPASSWORD=$passphrase systemd-cryptenroll \
  --unlock-tpm2-device=auto --password "$header" >/dev/null ||
  die "the TPM2 did not open the copy of the header; the disk was not changed"
echo "OK  The TPM2 opens the copy."

echo "Enrolling the TPM2 on $dev with PCRs $pcrs (PIN: $pin_mode)..."
enroll "$dev" "$pcrs"
after=$(metadata "$dev")
read -r token slot has_pin <<<"$(new_token "$before" "$after")"
[[ -n $token && $slot != - ]] || die "no new TPM2 token on $dev; the previous slots were kept"
[[ $has_pin == "$([[ $pin_mode == yes ]] && echo true || echo false)" ]] ||
  die "the new TPM2 token (slot $slot) has the wrong PIN mode; the previous slots were kept"

# Only the ones still there: systemd-cryptenroll itself replaces a slot with the
# same policy, after enrolling the new one.
while read -r _ old _; do
  [[ -n $old && $old != - ]] || continue
  echo "Removing the previous TPM2 slot $old..."
  systemd-cryptenroll --wipe-slot="$old" "$dev"
done < <(comm -12 <(sort <<<"$old_tokens") <(tpm2_tokens <<<"$after" | sort))

echo
systemd-cryptenroll "$dev"
echo
echo "Reboot to prove the new slot. If the TPM2 refuses, the LUKS passphrase still opens the disk."
