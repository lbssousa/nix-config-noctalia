# shellcheck shell=bash
# vault.sh — the vault behind secretspec.toml, sourced by
# install-from-vault.sh, install.sh, store-age-keys.sh and
# noctalia-nix-secrets.sh. Two providers, both through SecretSpec, with the
# same names (secretspec/<project>/<profile>/<KEY>); profile "install" unless
# VAULT_PROFILE says otherwise:
#
#   kdbx       Provider kdbx:<file>: a KeePass database that only holds the
#              secrets of secretspec.toml, unlocked by password alone
#              (SecretSpec doesn't support YubiKey challenge-response), kept
#              next to the personal KeePassXC database in Dropbox
#              (~/Dropbox/KeePass/SecretSpec.kdbx). The value (the whole
#              keys.txt, for the age keys) in the Password field. The database
#              comes from VAULT_KDBX: default ~/Dropbox/KeePass/SecretSpec.kdbx
#              when it exists, else asked (on the live ISO, a copy on a USB
#              stick or downloaded from dropbox.com). The password goes to
#              SecretSpec in SECRETSPEC_KDBX_PASSWORD.
#   bitwarden  Provider bw://?type=securenote&field=notes, through
#              bitwarden-cli: secure notes with those names as titles, the
#              value in the note body. Session in BW_SESSION (lib/bitwarden.sh:
#              e-mail, master password and the two-step code; BW_EMAIL,
#              BW_2FA_METHOD and BW_SERVER preset them).
#
# The provider comes from VAULT_PROVIDER (kdbx or bitwarden); without it,
# VAULT_KDBX picks kdbx and BW_SESSION picks bitwarden, else a dialog asks.
#
# Functions:
#   vault_choose_provider     sets VAULT_PROVIDER
#   vault_open                asks what the provider needs, and checks it
#   vault_get <KEY>           prints the value (keys.txt contents)
#   vault_set <KEY> <file>    stores the value from <file> ("-": stdin)
#   vault_close               forgets the password / locks the session it opened
#   vault_describe            "KeePass (<file>)" / "Bitwarden", for messages
#   vault_install_keys        AGE_KEY_* names declared in the "install" profile
#
# The unlocked state lives in the environment, so child scripts (install.sh)
# reuse it: VAULT_KDBX and SECRETSPEC_KDBX_PASSWORD (kdbx) or BW_SESSION
# (bitwarden).
#
# Prompts use gum when it's on PATH.

_VAULT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT_SPEC="${VAULT_SPEC:-$_VAULT_LIB_DIR/../../secretspec.toml}"
# The --reason recorded by SecretSpec's audit log names the repository.
_VAULT_REASON="$(basename "$(cd "$_VAULT_LIB_DIR/../.." && pwd)")"
VAULT_KDBX_DEFAULT="$HOME/Dropbox/KeePass/SecretSpec.kdbx"
VAULT_BW_PROVIDER="bw://?type=securenote&field=notes"

# shellcheck source-path=SCRIPTDIR source=bitwarden.sh
source "$_VAULT_LIB_DIR/bitwarden.sh"

# _vault_ask VAR "prompt" [--password] [gum input options] — same as _bw_ask.
_vault_ask() { _bw_ask "$@"; }

vault_install_keys() {
  sed -n 's/^\(AGE_KEY_[A-Z0-9_]*\) *=.*/\1/p' "$VAULT_SPEC"
}

vault_describe() {
  case "${VAULT_PROVIDER:-}" in
    kdbx) echo "KeePass (${VAULT_KDBX:-?})" ;;
    bitwarden) echo "Bitwarden" ;;
    *) echo "vault" ;;
  esac
}

vault_choose_provider() {
  if [[ -z "${VAULT_PROVIDER:-}" ]]; then
    if [[ -n "${VAULT_KDBX:-}" ]]; then
      VAULT_PROVIDER=kdbx
    elif [[ -n "${BW_SESSION:-}" ]]; then
      VAULT_PROVIDER=bitwarden
    elif command -v gum >/dev/null 2>&1; then
      local choice
      choice="$(gum choose --header "Where are the secrets of secretspec.toml?" \
        "kdbx      — KeePass database (SecretSpec.kdbx, password only)" \
        "bitwarden — Bitwarden vault (bitwarden-cli)")" || return 1
      VAULT_PROVIDER="${choice%% *}"
    else
      local choice
      echo "Where are the secrets of secretspec.toml?"
      select choice in kdbx bitwarden; do
        [[ -n "$choice" ]] && break
      done
      [[ -n "${choice:-}" ]] || return 1
      VAULT_PROVIDER="$choice"
    fi
  fi
  case "$VAULT_PROVIDER" in
    kdbx | bitwarden) ;;
    *)
      echo "Unknown vault provider '$VAULT_PROVIDER' (kdbx or bitwarden)." >&2
      return 1
      ;;
  esac
  export VAULT_PROVIDER
}

# Commands each provider needs, and the nixpkgs attributes that provide them.
vault_required_cmds() {
  case "$VAULT_PROVIDER" in
    kdbx) echo "secretspec" ;;
    bitwarden) echo "bw secretspec" ;;
  esac
}
vault_required_pkgs() {
  case "$VAULT_PROVIDER" in
    kdbx) echo "nixpkgs#secretspec" ;;
    bitwarden) echo "nixpkgs#bitwarden-cli nixpkgs#secretspec" ;;
  esac
}

# --- kdbx ---------------------------------------------------------------------

_kdbx_ss() {
  local cmd="$1"
  shift
  secretspec "$cmd" --file "$VAULT_SPEC" --profile "${VAULT_PROFILE:-install}" \
    --provider "kdbx:$VAULT_KDBX" --reason "$_VAULT_REASON" "$@"
}

# --- bitwarden ----------------------------------------------------------------

_bw_ss() {
  local cmd="$1"
  shift
  secretspec "$cmd" --file "$VAULT_SPEC" --profile "${VAULT_PROFILE:-install}" \
    --provider "$VAULT_BW_PROVIDER" --reason "$_VAULT_REASON" "$@"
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
    bitwarden)
      # Only a session opened here is locked by vault_close: one that came in
      # BW_SESSION (from install-from-vault.sh, or the user's own) stays.
      if ! { [[ -n "${BW_SESSION:-}" ]] && bw unlock --check >/dev/null 2>&1; }; then
        bw_session "${BW_EMAIL:-}" || return 1
        _VAULT_BW_OPENED=1
      fi
      ;;
  esac
}

vault_get() {
  case "$VAULT_PROVIDER" in
    kdbx) _kdbx_ss get "$1" 2>/dev/null ;;
    bitwarden) _bw_ss get "$1" 2>/dev/null ;;
  esac
}

vault_set() {
  case "$VAULT_PROVIDER" in
    kdbx) _kdbx_ss set "$1" --from-file "$2" >/dev/null ;;
    bitwarden) _bw_ss set "$1" --from-file "$2" >/dev/null ;;
  esac
}

vault_close() {
  case "${VAULT_PROVIDER:-}" in
    kdbx) unset SECRETSPEC_KDBX_PASSWORD ;;
    bitwarden)
      if [[ -n "${_VAULT_BW_OPENED:-}" ]]; then
        bw lock >/dev/null 2>&1 || true
        unset BW_SESSION _VAULT_BW_OPENED
      fi
      ;;
  esac
}
