#!/usr/bin/env bash
# install-from-vault.sh — Installation from the live ISO with the age keys
# stored in a vault (recommended path in INSTALLATION.md)
#
# Wraps every manual step around install.sh:
#   1. Provides git, openssh, gum and the vault tools (secretspec, plus
#      bitwarden-cli for Bitwarden), re-running itself inside `nix shell` with
#      the nixpkgs pinned in flake.lock when any is missing
#   2. Unlocks the vault, either (--provider, else a dialog):
#        kdbx       SecretSpec.kdbx (password only; Dropbox, folder KeePass),
#                   copied to the live system (a USB stick, or downloaded
#                   from dropbox.com)
#        bitwarden  Bitwarden (bitwarden-cli): e-mail, master password and
#                   the two-step code (YubiKey OTP by default)
#   3. Checks that every required key of the secretspec "install" profile is
#      there
#   4. Imports the YubiKey resident SSH keys for nix-secrets
#      (import-ssh-yubikey.sh), unless already done or --no-yubikey-ssh
#   5. Runs install.sh --age-keys-from-vault (it elevates itself)
#   6. Stores the LUKS recovery key that install.sh created (step 3c) in the
#      vault, as LUKS_RECOVERY_KEY_<HOST> (secretspec profile "install"), and
#      reads it back
#   7. Locks the vault on exit, whatever the outcome
#
# Usage:
#   bash scripts/install-from-vault.sh [--provider kdbx|bitwarden]
#                                      [--database <SecretSpec.kdbx>]
#                                      [--email <Bitwarden account>]
#                                      [--no-yubikey-ssh] [install.sh options...]
#
# Options:
#   --provider        Where the keys are: kdbx or bitwarden (default:
#                     $VAULT_PROVIDER; kdbx with --database, else a dialog)
#   --database        The SecretSpec database, implies kdbx (default:
#                     $VAULT_KDBX, else ~/Dropbox/KeePass/SecretSpec.kdbx if
#                     present, else asks)
#   --email           The Bitwarden account (default: $BW_EMAIL, else asks).
#                     BW_2FA_METHOD (0 app, 1 e-mail, 3 YubiKey OTP, none) and
#                     BW_SERVER (self-hosted or bitwarden.eu) also apply
#   --no-yubikey-ssh  Don't import the YubiKey SSH keys (another key in the
#                     ssh-agent reaches nix-secrets)
#   Anything else is passed to install.sh (--host, --disk, --user, ...).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CYAN='\033[0;36m'
RED='\033[0;31m'
RESET='\033[0m'
info() { echo -e "${CYAN}[INFO]${RESET} $*"; }
die()  { echo -e "${RED}[ERRO]${RESET} $*" >&2; exit 1; }

[[ $EUID -ne 0 ]] || die "Run WITHOUT run0/sudo: the vault session belongs to the live user (install.sh elevates itself)."

ORIG_ARGS=("$@")
OPT_YUBIKEY_SSH=true
INSTALL_ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --provider)       export VAULT_PROVIDER="$2"; shift 2 ;;
    --database)       export VAULT_KDBX="$2"; shift 2 ;;
    --email)          export BW_EMAIL="$2"; shift 2 ;;
    --no-yubikey-ssh) OPT_YUBIKEY_SSH=false; shift ;;
    --help | -h)      sed -n '2,/^$/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)                INSTALL_ARGS+=("$1"); shift ;;
  esac
done

# shellcheck source-path=SCRIPTDIR source=lib/vault.sh
source "$SCRIPT_DIR/lib/vault.sh"

# _ensure_tools <commands> -- <nixpkgs attributes>: re-runs this script inside
# `nix shell` with the attributes when a command is missing. The provider
# chosen so far travels in VAULT_PROVIDER, so the dialog isn't repeated.
# The global flake registry is disabled (`--option flake-registry ''`):
# `nixpkgs#...` is resolved from the flake's lock via --inputs-from, so the
# tools come from the pinned nixpkgs even when channels.nixos.org is
# unreachable. Without this, Nix fetches the registry anyway and the 404 on
# flake-registry.json aborts the installation.
_ensure_tools() {
  local cmds=() pkgs=() cmd
  while [[ "$1" != "--" ]]; do cmds+=("$1"); shift; done
  shift
  pkgs=("$@")
  for cmd in "${cmds[@]}"; do
    command -v "$cmd" >/dev/null 2>&1 && continue
    [[ -z "${_INSTALL_FROM_VAULT_SHELL:-}" || "$_INSTALL_FROM_VAULT_SHELL" != "${pkgs[*]}" ]] ||
      die "Command '$cmd' still missing inside nix shell."
    info "Fetching ${pkgs[*]} from the flake's nixpkgs..."
    _INSTALL_FROM_VAULT_SHELL="${pkgs[*]}" exec nix --extra-experimental-features "nix-command flakes" \
      --option flake-registry '' \
      shell --inputs-from "$SCRIPT_DIR/.." "${pkgs[@]}" \
      --command bash "${BASH_SOURCE[0]}" "${ORIG_ARGS[@]}"
  done
}

# 1. Tools, vault provider, vault tools
BASE_PKGS=(nixpkgs#git nixpkgs#openssh nixpkgs#gum)
_ensure_tools git ssh gum -- "${BASE_PKGS[@]}"
vault_choose_provider || die "No vault provider chosen."
# shellcheck disable=SC2046 # word splitting of the lists is intended
_ensure_tools $(vault_required_cmds) -- "${BASE_PKGS[@]}" $(vault_required_pkgs)

# 2. Unlock
info "Unlocking the vault: $VAULT_PROVIDER"
vault_open || die "Could not unlock the vault."
# What install.sh hands back (the recovery key), in RAM, owned by this user.
INSTALL_OUTPUT_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/dev/shm}/install-output.XXXXXX")"
export INSTALL_OUTPUT_DIR
trap 'vault_close; rm -rf "$INSTALL_OUTPUT_DIR"' EXIT

# 3. Required keys of the "install" profile
info "Checking the keys in $(vault_describe)"
vault_get AGE_KEY_SYSTEM | grep -q '^AGE-SECRET-KEY-' ||
  die "AGE_KEY_SYSTEM missing in $(vault_describe) (see INSTALLATION.md → 'Chaves no cofre')."

# 4. SSH for nix-secrets
if [[ "$OPT_YUBIKEY_SSH" == "true" ]] && ! grep -qs 'IdentityAgent' "$HOME/.ssh/config"; then
  info "Importing the YubiKey SSH keys (nix-secrets)"
  bash "$SCRIPT_DIR/import-ssh-yubikey.sh"
fi

# 5. Installation (the unlocked session goes in the environment)
bash "$SCRIPT_DIR/install.sh" --age-keys-from-vault "${INSTALL_ARGS[@]}"

# 6. LUKS recovery key → vault
if [[ -s "$INSTALL_OUTPUT_DIR/luks-recovery-key" ]]; then
  host="$(<"$INSTALL_OUTPUT_DIR/host")"
  key="LUKS_RECOVERY_KEY_${host^^}"
  key="${key//-/_}"
  if ! grep -q "^$key *=" "$VAULT_SPEC"; then
    echo -e "${RED}[ERRO]${RESET} $key is not declared in secretspec.toml (profile install):" >&2
    echo "        the recovery key shown above was NOT saved. Store it by hand." >&2
    exit 1
  fi
  info "Storing the LUKS recovery key in $(vault_describe) ($key)"
  if vault_set "$key" "$INSTALL_OUTPUT_DIR/luks-recovery-key" &&
    [[ "$(vault_get "$key")" == "$(<"$INSTALL_OUTPUT_DIR/luks-recovery-key")" ]]; then
    info "Recovery key stored and read back."
  else
    echo -e "${RED}[ERRO]${RESET} Could not store $key in $(vault_describe):" >&2
    echo "        the recovery key shown above was NOT saved. Store it by hand." >&2
    exit 1
  fi
fi
