# shellcheck shell=bash
# vault.sh — the vault behind secretspec.toml, sourced by
# install-from-vault.sh, install.sh, store-age-keys.sh and
# noctalia-nix-secrets.sh. One provider:
#
#   kdbx  Through SecretSpec (provider kdbx:<file>): a KeePass database that
#         only holds the secrets of secretspec.toml, unlocked by password
#         alone (SecretSpec doesn't support YubiKey challenge-response), kept
#         next to the personal KeePassXC database in Dropbox
#         (~/Dropbox/KeePass/SecretSpec.kdbx). Entries
#         secretspec/<project>/<profile>/<KEY>, the value (the whole keys.txt,
#         for the age keys) in the Password field. Profile "install" unless
#         VAULT_PROFILE says otherwise.
#
# The database comes from VAULT_KDBX: default ~/Dropbox/KeePass/SecretSpec.kdbx
# when it exists, else asked (on the live ISO, a copy on a USB stick or
# downloaded from dropbox.com). The password goes to SecretSpec in
# SECRETSPEC_KDBX_PASSWORD.
#
# Functions:
#   vault_choose_provider     sets VAULT_PROVIDER (only "kdbx")
#   vault_open                asks the database and its password, and checks them
#   vault_get <KEY>           prints the value (keys.txt contents)
#   vault_set <KEY> <file>    stores the value from <file> ("-": stdin)
#   vault_close               forgets the password
#   vault_describe            "KeePass (<file>)", for messages
#   vault_install_keys        AGE_KEY_* names declared in the "install" profile
#
# The unlocked state (VAULT_KDBX and SECRETSPEC_KDBX_PASSWORD) lives in the
# environment, so child scripts (install.sh) reuse it.
#
# Prompts use gum when it's on PATH.

_VAULT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT_SPEC="${VAULT_SPEC:-$_VAULT_LIB_DIR/../../secretspec.toml}"
# The --reason recorded by SecretSpec's audit log names the repository.
_VAULT_REASON="$(basename "$(cd "$_VAULT_LIB_DIR/../.." && pwd)")"
VAULT_KDBX_DEFAULT="$HOME/Dropbox/KeePass/SecretSpec.kdbx"

# _vault_ask VAR "prompt" [--password] [gum input options]
_vault_ask() {
  local __var="$1" prompt="$2" __value
  if command -v gum >/dev/null 2>&1; then
    __value="$(gum input --prompt "$prompt> " "${@:3}")" || return
  elif [[ "${3:-}" == "--password" ]]; then
    read -r -s -p "$prompt: " __value || return
    echo
  else
    read -r -p "$prompt: " __value || return
  fi
  printf -v "$__var" '%s' "$__value"
}

vault_install_keys() {
  sed -n 's/^\(AGE_KEY_[A-Z0-9_]*\) *=.*/\1/p' "$VAULT_SPEC"
}

vault_describe() {
  case "${VAULT_PROVIDER:-}" in
    kdbx) echo "KeePass (${VAULT_KDBX:-?})" ;;
    *) echo "vault" ;;
  esac
}

vault_choose_provider() {
  case "${VAULT_PROVIDER:-kdbx}" in
    kdbx) ;;
    *)
      echo "Unknown vault provider '$VAULT_PROVIDER' (only kdbx)." >&2
      return 1
      ;;
  esac
  VAULT_PROVIDER=kdbx
  export VAULT_PROVIDER
}

# Commands each provider needs, and the nixpkgs attributes that provide them.
vault_required_cmds() {
  case "$VAULT_PROVIDER" in
    kdbx) echo "secretspec" ;;
  esac
}
vault_required_pkgs() {
  case "$VAULT_PROVIDER" in
    kdbx) echo "nixpkgs#secretspec" ;;
  esac
}

# --- kdbx ---------------------------------------------------------------------

_kdbx_ss() {
  local cmd="$1"
  shift
  secretspec "$cmd" --file "$VAULT_SPEC" --profile "${VAULT_PROFILE:-install}" \
    --provider "kdbx:$VAULT_KDBX" --reason "$_VAULT_REASON" "$@"
}

# --- dispatch -----------------------------------------------------------------

vault_open() {
  case "$VAULT_PROVIDER" in
    kdbx)
      if [[ -z "${VAULT_KDBX:-}" ]]; then
        if [[ -f "$VAULT_KDBX_DEFAULT" ]]; then
          VAULT_KDBX="$VAULT_KDBX_DEFAULT"
        else
          _vault_ask VAULT_KDBX "SecretSpec database (.kdbx)" --placeholder "path, e.g. /run/media/nixos/USB/SecretSpec.kdbx" || return 1
        fi
      fi
      VAULT_KDBX="$(realpath -m "$VAULT_KDBX")"
      if [[ -z "${SECRETSPEC_KDBX_PASSWORD+set}" ]]; then
        local password
        _vault_ask password "Password of $(basename "$VAULT_KDBX")" --password --placeholder "" || return 1
        SECRETSPEC_KDBX_PASSWORD="$password"
      fi
      export VAULT_KDBX SECRETSPEC_KDBX_PASSWORD
      # A database that doesn't exist yet is created by the first vault_set.
      if [[ -f "$VAULT_KDBX" ]] && _kdbx_ss get AGE_KEY_SYSTEM 2>&1 >/dev/null | grep -q 'Failed to unlock'; then
        unset SECRETSPEC_KDBX_PASSWORD
        echo "Could not unlock $VAULT_KDBX (wrong password?)." >&2
        return 1
      fi
      ;;
  esac
}

vault_get() {
  case "$VAULT_PROVIDER" in
    kdbx) _kdbx_ss get "$1" 2>/dev/null ;;
  esac
}

vault_set() {
  case "$VAULT_PROVIDER" in
    kdbx) _kdbx_ss set "$1" --from-file "$2" >/dev/null ;;
  esac
}

vault_close() {
  case "${VAULT_PROVIDER:-}" in
    kdbx) unset SECRETSPEC_KDBX_PASSWORD ;;
  esac
}
