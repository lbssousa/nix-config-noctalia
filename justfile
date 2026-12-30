set shell := ["bash", "-euo", "pipefail", "-c"]

# The working clone is the single source of the system (/etc/nixos links to
# it, see my.flakeDir): every rebuild uses it as is, uncommitted changes
# included, and the generation records the revision (with a -dirty suffix).
flake_root := env_var_or_default("FLAKE_DIR", justfile_directory())
justfile_file := justfile_directory() + "/justfile"

# When "true", flake.lock is committed and pushed automatically after
# update/upgrade, if the file was modified. Upgrade also pushes pending commits.
# Usage: just auto_commit=false update   or   AUTO_COMMIT=false just update
auto_commit := env_var_or_default("AUTO_COMMIT", "true")

# How `upgrade` activates the generation it has just built:
#   switch  apply it right away;
#   boot    make it the default for the next boot;
#   auto    boot when the kernel (or its modules) changed or when switching
#           would restart the graphical session and close the open apps
#           (scripts/activation-step.sh); switch otherwise.
# Usage: just upgrade_mode=boot upgrade   or   UPGRADE_MODE=boot just upgrade
upgrade_mode := env_var_or_default("UPGRADE_MODE", "auto")

# pam_u2f's default per-user authfile, relative to each user's home. The
# Noctalia Security page (Configurações › Segurança) writes the same file.
u2f_keys := ".config/Yubico/u2f_keys"
# Central authfile used before the switch to per-user files; only read by yubikey-migrate.
u2f_legacy_authfile := "/persist/etc/u2f-mappings"

# The flake (including the git+ssh nix-secrets input) is evaluated by the
# calling user, who reaches github.com through the SSH agent
# (SSH_AUTH_SOCK). Only the activation is elevated (nixos-rebuild --elevate run0).
[private]
_rebuild action host='' *args:
  #!/usr/bin/env bash
  set -euo pipefail
  host="{{host}}"
  host="${host:-$(hostname)}"
  elevate_flag=()
  case "{{action}}" in switch|boot|test) elevate_flag=(--elevate run0) ;; esac
  flake="{{flake_root}}"
  # A git flake only sees tracked files: new ones need a `git add` (no commit).
  untracked="$(git -C "$flake" ls-files --others --exclude-standard -- '*.nix' 2>/dev/null || true)"
  if [[ -n "$untracked" ]]; then
    echo "warning: untracked files are not part of this build (git add them):" >&2
    sed 's/^/  /' <<< "$untracked" >&2
  fi
  if [[ -n "$(git -C "$flake" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
    echo "note: building with uncommitted changes (the generation is marked -dirty)" >&2
  fi
  old_system="$(readlink -f /run/current-system)"
  nixos-rebuild "{{action}}" "${elevate_flag[@]}" --flake "${flake}#${host}" {{args}}
  if [[ "{{action}}" == "switch" ]]; then
    new_system="$(readlink -f /run/current-system)"
    if [[ "$old_system" != "$new_system" ]]; then
      echo ""
      echo "Packages changed in this switch:"
      nvd diff "$old_system" "$new_system"
    fi
    # Users with a standalone Home Manager (my.users.<u>.standaloneHome) are
    # not activated by nixos-rebuild: apply the caller's own profile too.
    if [[ "$host" == "$(hostname)" ]] && just --justfile "{{justfile_file}}" _has_home; then
      echo ""
      echo "Applying the standalone Home Manager of ${USER}..."
      just --justfile "{{justfile_file}}" home switch
    fi
  fi

# Succeeds when homeConfigurations."$USER@<hostname>" exists (standalone HM).
[private]
_has_home:
  #!/usr/bin/env bash
  set -euo pipefail
  name="${USER}@$(hostname)"
  [[ "$(nix eval --raw "{{flake_root}}#homeConfigurations" \
    --apply "c: if builtins.hasAttr \"$name\" c then \"yes\" else \"no\"" 2>/dev/null)" == yes ]]

[default]
default:
  @just --justfile "{{justfile_file}}" --list --unsorted

[group("info")]
show:
  cd "{{flake_root}}" && nix flake show

[group("info")]
systems:
  cd "{{flake_root}}" && nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]'

# Applies NixOS from the working clone, with the Home Manager of the users
# managed as a NixOS module and, after it, the caller's standalone one.
switch host='' *args:
  just --justfile "{{justfile_file}}" _rebuild switch "{{host}}" {{args}}

boot host='' *args:
  just --justfile "{{justfile_file}}" _rebuild boot "{{host}}" {{args}}

test host='' *args:
  just --justfile "{{justfile_file}}" _rebuild test "{{host}}" {{args}}

build host='' *args:
  just --justfile "{{justfile_file}}" _rebuild build "{{host}}" {{args}}

# homeConfigurations."$USER@<hostname>" (my.users.<u>.standaloneHome), applied
# without run0 or a system rebuild. Actions: switch, build, news, generations...
# Applies the caller's standalone Home Manager (just home switch / build / ...).
[group("home")]
home action='switch' *args:
  #!/usr/bin/env bash
  set -euo pipefail
  target="{{flake_root}}#${USER}@$(hostname)"
  hm=(home-manager)
  # Before the first activation the command is not installed yet: run the
  # revision pinned in flake.lock.
  command -v home-manager >/dev/null || hm=(nix run --inputs-from "{{flake_root}}" home-manager --)
  case "{{action}}" in
    switch|build|news|instantiate)
      old_home="$(readlink -f "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" 2>/dev/null || true)"
      "${hm[@]}" "{{action}}" -b bkp --flake "$target" {{args}}
      new_home="$(readlink -f "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" 2>/dev/null || true)"
      if [[ "{{action}}" == switch && -n "$old_home" && "$old_home" != "$new_home" ]]; then
        echo ""
        echo "Packages changed in this Home Manager switch:"
        nvd diff "$old_home" "$new_home"
      fi
      ;;
    *) "${hm[@]}" "{{action}}" {{args}} ;;
  esac

# Activates the previous standalone Home Manager generation.
[group("home")]
home-rollback:
  #!/usr/bin/env bash
  set -euo pipefail
  profile="${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager"
  current="$(readlink "$profile")"
  n="$(sed 's/.*-\([0-9]*\)-link$/\1/' <<< "$current")"
  prev="$(ls -d "$profile"-*-link 2>/dev/null | sed 's/.*-\([0-9]*\)-link$/\1/' | sort -n | awk -v n="$n" '$1 < n' | tail -1)"
  [[ -n "$prev" ]] || { echo "error: no generation before ${n}" >&2; exit 1; }
  echo "Activating Home Manager generation ${prev}..."
  "$profile-${prev}-link/activate"

# Shows the package diff between the running system and the current config.
diff host='':
  #!/usr/bin/env bash
  set -euo pipefail
  host="{{host}}"
  host="${host:-$(hostname)}"
  next="$(nix build "{{flake_root}}#nixosConfigurations.${host}.config.system.build.toplevel" --no-link --print-out-paths)"
  nvd diff /run/current-system "$next"

# Pulls the branch, updates the lock, pushes pending commits and builds (upgrade_mode).
upgrade host='' *args:
  #!/usr/bin/env bash
  set -euo pipefail
  mode="{{upgrade_mode}}"
  case "$mode" in
    switch|boot|auto) ;;
    *) echo "error: upgrade_mode must be switch, boot or auto (got '$mode')" >&2; exit 1 ;;
  esac
  git -C "{{flake_root}}" pull --ff-only
  just --justfile "{{justfile_file}}" auto_commit="{{auto_commit}}" update
  # update already pushes when it changes the lock. Also retry a pending push
  # when the lock is unchanged, without publishing unrelated staged files.
  if [[ "{{auto_commit}}" == "true" ]] && ! git -C "{{flake_root}}" merge-base --is-ancestor HEAD '@{upstream}'; then
    git -C "{{flake_root}}" push
  fi
  host="{{host}}"
  host="${host:-$(hostname)}"
  toplevel="{{flake_root}}#nixosConfigurations.${host}.config.system.build.toplevel"
  # The Noctalia family comes built from the lbssousa-noctalia Cachix
  # (github.com/lbssousa/noctalia-nix). If any of it would be compiled here,
  # something is off (cache unreachable, a local override): stop, unless
  # ALLOW_LOCAL_NOCTALIA_BUILD=1.
  if [[ "${ALLOW_LOCAL_NOCTALIA_BUILD:-0}" != 1 ]] \
    && ! bash "{{flake_root}}/scripts/check-noctalia-cache.sh" "{{flake_root}}" "$host"; then
    echo "Check the noctalia-nix CI and the cache; ALLOW_LOCAL_NOCTALIA_BUILD=1 builds anyway." >&2
    exit 1
  fi
  echo "Building the next generation of ${host}..."
  next="$(nix build "$toplevel" --no-link --print-out-paths)"
  echo ""
  echo "Packages changed in the next generation:"
  nvd diff /run/current-system "$next"
  echo ""
  if [[ "$mode" == "auto" ]]; then
    if [[ "$host" != "$(hostname)" ]]; then
      echo "error: auto mode compares with the running system; use upgrade_mode=switch or boot for ${host}" >&2
      exit 1
    fi
    mode="$(bash "{{flake_root}}/scripts/activation-step.sh" /run/current-system "$next")"
  fi
  # Same flake, same evaluation: nixos-rebuild finds the generation already built.
  just --justfile "{{justfile_file}}" _rebuild "$mode" "$host" {{args}}
  if [[ "$mode" == "boot" ]]; then
    echo ""
    echo "The new generation takes effect on the next boot."
  fi

[group("maintenance")]
update *inputs:
  #!/usr/bin/env bash
  set -euo pipefail
  cd "{{flake_root}}"
  old_lock=$(mktemp)
  trap 'rm -f "$old_lock"' EXIT
  cp flake.lock "$old_lock"
  nix flake update "$@"
  if ! diff -q "$old_lock" flake.lock > /dev/null 2>&1; then
    echo ""
    echo "Input update summary:"
    jq -r --slurpfile old "$old_lock" '
      def short: if . == null then "-" else .[0:7] end;
      def date: if . == null then "-" else (. | gmtime | strftime("%Y-%m-%d")) end;
      ($old[0].nodes) as $old |
      .nodes as $new |
      ($old | keys) as $old_names |
      ($new | keys) as $new_names |
      ($new_names - ["root"] - $old_names) as $added |
      ($old_names - ["root"] - $new_names) as $removed |
      (($new_names - ["root"]) - $added - $removed) as $common |
      ( $common[] |
        ($old[.].locked // {}) as $ol |
        ($new[.].locked // {}) as $nl |
        select($ol != $nl) |
        "  ~ \(.): \($ol.rev | short) (\($ol.lastModified | date)) -> \($nl.rev | short) (\($nl.lastModified | date))"
      ),
      ( $added[] | "  + \(.): new input" ),
      ( $removed[] | "  - \(.): removed" )
    ' flake.lock
    echo ""
  fi
  if [[ "{{auto_commit}}" == "true" ]] && ! git diff --quiet flake.lock; then
    git commit -m "flake: update flake.lock" -- flake.lock
    git push
  fi

[group("maintenance")]
gc period='30d':
  #!/usr/bin/env bash
  set -euo pipefail
  period_spec="${1:-30d}"

  case "$period_spec" in
    full)
      nix-collect-garbage --delete-old
      ;;
    *)
      nix-collect-garbage --delete-older-than "$period_spec"
      ;;
  esac

[group("verification")]
check *args:
  #!/usr/bin/env bash
  set -euo pipefail
  cd "{{flake_root}}"
  nix flake check "$@"

[group("verification")]
lint:
  cd "{{flake_root}}" && nix run nixpkgs#statix -- check .

[group("verification")]
deadcode:
  cd "{{flake_root}}" && nix run nixpkgs#deadnix -- --fail .

[group("verification")]
fmt:
  #!/usr/bin/env bash
  set -euo pipefail
  cd "{{flake_root}}"
  nix run nixpkgs#nixfmt -- $(find . -name '*.nix' -not -path './.git/*')

[group("verification")]
fmt-check:
  #!/usr/bin/env bash
  set -euo pipefail
  cd "{{flake_root}}"
  nix run nixpkgs#nixfmt -- --check $(find . -name '*.nix' -not -path './.git/*')

[group("verification")]
hooks:
  git config core.hooksPath .githooks
  @echo "✅ Git hooks configured in .githooks/"

[group("verification")]
validate:
  just --justfile "{{justfile_file}}" fmt-check
  just --justfile "{{justfile_file}}" lint
  just --justfile "{{justfile_file}}" deadcode
  just --justfile "{{justfile_file}}" check --show-trace

# Secure Boot (lanzaboote, modules/nixos/security/secureboot.nix). The keys
# are normally created and enrolled on their own: the first boot creates them
# and systemd-boot enrolls them on the next. These recipes inspect that and
# enroll by hand when the firmware refuses systemd-boot's enrollment.
secureboot_pki := "/persist/etc/secureboot"
efi_global_guid := "8be4df61-93ca-11d2-aa0d-00e098032b8c"

# Firmware mode, keys, automatic provisioning and signatures on the ESP.
[group("secureboot")]
secureboot-status:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  sbctl status || true
  echo ""
  echo "Keys: $(ls -d "{{secureboot_pki}}/keys" 2>/dev/null || echo "none yet in {{secureboot_pki}}")"
  echo "Staged for systemd-boot: $(ls /boot/loader/keys/auto 2>/dev/null | tr '\n' ' ' || true)"
  echo ""
  systemctl --no-pager --lines=0 status generate-sb-keys.service prepare-sb-auto-enroll.service || true
  echo ""
  "{{just_executable()}}" --justfile "{{justfile_file}}" _secureboot-verify

# Fails when a boot file the firmware loads is unsigned. Kernels and initrds
# in /boot/EFI/nixos are expected to be unsigned: the signed lanzaboote stub
# checks them by the hash it carries.
[private]
_secureboot-verify:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  out="$(sbctl verify 2>&1 || true)"
  echo "$out"
  unsigned="$(grep -i 'not signed' <<< "$out" | grep -Eo '/[^[:space:]]+\.efi' | grep -v '^/boot/EFI/nixos/' | sort -u || true)"
  if [[ -n "$unsigned" ]]; then
    echo "" >&2
    echo "error: unsigned boot files (Secure Boot would refuse them):" >&2
    sed 's/^/  /' <<< "$unsigned" >&2
    exit 1
  fi
  echo ""
  echo "OK  systemd-boot and the stubs are signed."

# Needs the firmware in Setup Mode; re-signs the ESP first and stops before
# touching the firmware if anything stays unsigned. Microsoft's keys are
# included (GPU option ROMs need them).
# Enrolls the keys by hand (sbctl), when systemd-boot's enrollment fails.
[group("secureboot")]
secureboot-enroll:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  pki="{{secureboot_pki}}"
  if [[ ! -f "$pki/GUID" || ! -d "$pki/keys" ]]; then
    echo "error: no keys in $pki. They are created on boot; to create them now:" >&2
    echo "  run0 systemctl start generate-sb-keys.service" >&2
    exit 1
  fi
  setup_mode="$(od -An -tx1 -j4 -N1 "/sys/firmware/efi/efivars/SetupMode-{{efi_global_guid}}" 2>/dev/null | tr -d ' \n' || true)"
  if [[ "$setup_mode" != 01 ]]; then
    echo "error: the firmware is not in Setup Mode. In its Secure Boot settings, clear" >&2
    echo "the keys (\"Delete all Secure Boot keys\" or similar) and turn off restoring the" >&2
    echo "factory keys, then boot back here and run this again." >&2
    exit 1
  fi
  echo "Re-signing systemd-boot and the stubs (lanzaboote)..."
  /run/current-system/bin/switch-to-configuration boot
  echo ""
  "{{just_executable()}}" --justfile "{{justfile_file}}" _secureboot-verify
  echo ""
  # Some firmwares leave the key variables immutable even in Setup Mode.
  for var in /sys/firmware/efi/efivars/{PK,KEK,db,dbx}-*; do
    [[ -e "$var" ]] && chattr -i "$var" 2>/dev/null || true
  done
  sbctl enroll-keys --microsoft
  echo ""
  echo "Keys enrolled. Reboot, turn Secure Boot on in the firmware if it is still"
  echo "off, and check with: just secureboot-status"

# LUKS unlock by the TPM2 (modules/nixos/security/tpm2.nix). The policy binds
# PCRs 0 (firmware), 2 (option ROMs) and 7 (Secure Boot state), plus PCR 15
# required to be zero: the initrd extends it with the volume key right after
# unlocking (crypttab tpm2-measure-pcr=yes), so the TPM releases the key once
# per boot, before any volume (genuine or forged) is open, and never to the
# running system. Override with: just tpm2_pcrs=0+2+15:sha256=<zeros> tpm2-enroll
luks_device := env_var_or_default("LUKS_DEVICE", "/dev/disk/by-partlabel/luks")
zero_sha256 := "0000000000000000000000000000000000000000000000000000000000000000"
tpm2_pcrs := env_var_or_default("TPM2_PCRS", "0+2+7+15:sha256=" + zero_sha256)

# TPM, the LUKS token slots (TPM2 policy, recovery key) and PCR 15.
[group("tpm2")]
tpm2-status:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  dev="{{luks_device}}"
  echo "TPM: $(ls /dev/tpm* 2>/dev/null | tr '\n' ' ' || echo none)"
  echo "LUKS: $dev"
  echo ""
  systemd-cryptenroll "$dev"
  echo ""
  cryptsetup luksDump "$dev" | grep -A8 'systemd-tpm2' || echo "No TPM2 token: run just tpm2-enroll"
  echo ""
  pcr15="$(systemd-analyze pcrs 15 2>/dev/null | awk '$1 == "15" { print $NF }')"
  if [[ "$pcr15" == "{{zero_sha256}}" ]]; then
    echo "--  PCR 15 is zero: the booted initrd does not measure the volume key."
  elif [[ -n "$pcr15" ]]; then
    echo "OK  PCR 15 measured by the initrd (${pcr15:0:16}…): the TPM refuses the key to the running system."
  fi
  cryptsetup luksDump "$dev" | grep -q 'systemd-recovery' \
    || echo "--  No recovery key: just tpm2-recovery-key"
  if [[ -f /persist/etc/luks/tpm2-auto-enroll.key ]]; then
    echo "--  Automatic TPM2 enrollment pending (waits for Secure Boot); last attempt:"
    journalctl -b -u tpm2-auto-enroll.service -o cat --no-pager | tail -n 3
  fi

# Needs a recovery key on the disk (just tpm2-recovery-key). The enrollment is
# rehearsed on a copy of the LUKS header first, and an existing TPM2 slot is
# removed only after the new one is in; the passphrase always stays. Run it
# again after firmware updates or Secure Boot changes.
#   --pin     also ask for a PIN at boot (a stolen computer does not open the
#             disk by itself); kept when enrolling again
#   --no-pin  go back to unlocking without a PIN
#   --force   enroll PCR 15 even when the initrd does not measure it
# Enrolls the TPM2 for the LUKS volume (asks for the passphrase).
[group("tpm2")]
tpm2-enroll *flags:
  #!/usr/bin/env bash
  set -euo pipefail
  run=(bash "{{flake_root}}/scripts/tpm2-enroll.sh" "{{luks_device}}" "{{tpm2_pcrs}}" {{flags}})
  [[ $EUID -eq 0 ]] || exec run0 "${run[@]}"
  exec "${run[@]}"

# For when the TPM refuses and the passphrase is lost: store the key it prints
# in the password manager.
# Adds a LUKS recovery key.
[group("tpm2")]
tpm2-recovery-key:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  systemd-cryptenroll --recovery-key "{{luks_device}}"

# E.g. before handing the hardware over; the disk then asks for the
# passphrase on every boot.
# Removes the TPM2 slot from the LUKS volume.
[group("tpm2")]
tpm2-revoke:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $EUID -eq 0 ]] || exec run0 bash "$0" "$@"
  read -rp "Remove the TPM2 slot from {{luks_device}}? [y/N] " answer
  case "$answer" in
    [yY]*) systemd-cryptenroll --wipe-slot=tpm2 "{{luks_device}}" ;;
    *) echo "Cancelled." ;;
  esac

# Run inside `nix develop`.
# Copies the age keys from an unlocked nix-keys clone to the installation vault
# (secretspec "install"): SecretSpec.kdbx or Bitwarden (--provider kdbx|bitwarden).
[group("secrets")]
store-age-keys *args:
  bash "{{flake_root}}/scripts/store-age-keys.sh" {{args}}

# CI secrets of lbssousa/noctalia-nix (CACHIX_AUTH_TOKEN, FORKS_TOKEN) from
# SecretSpec.kdbx or Bitwarden; a token missing from the vault is asked once.
[group("secrets")]
noctalia-nix-secrets *args:
  bash "{{flake_root}}/scripts/noctalia-nix-secrets.sh" {{args}}

# Registers a YubiKey in the user's authfile (~/.config/Yubico/u2f_keys; default: current user).
# First key: creates the line. Additional key: appends to the existing line.
# Another user's file is written as that user (run0 --user).
# Reference: security/yubikey/setup.sh (dotfiles)
[group("yubikey")]
yubikey-register user='':
  #!/usr/bin/env bash
  set -euo pipefail
  target="{{user}}"
  target="${target:-$(id -un)}"
  home=$(getent passwd "${target}" | cut -d: -f6)
  authfile="${home}/{{u2f_keys}}"
  as_target=()
  [ "${target}" = "$(id -un)" ] || as_target=(run0 --user="${target}")

  echo "Registering YubiKey for '${target}'..."
  echo "Insert the YubiKey and touch it when prompted."
  echo ""

  "${as_target[@]}" mkdir -p -m 700 "$(dirname "${authfile}")"
  if "${as_target[@]}" grep -q "^${target}:" "${authfile}" 2>/dev/null; then
    # Keys registered with the PIN required (+pin, "Pedir o PIN junto com o
    # toque" on the Noctalia Security page): the new one asks for it too.
    pin_flag=()
    if "${as_target[@]}" grep -q "^${target}:.*[+]pin" "${authfile}"; then
      pin_flag=(-N)
      echo "Your keys ask for their PIN: this one will too (the key needs a PIN set)."
    fi
    # -n prints ":<credential>" (no user name); normalize to a single leading ':'.
    new_cred=$(pamu2fcfg -n "${pin_flag[@]}" -u "${target}")
    new_cred="${new_cred#:}"
    "${as_target[@]}" sed -i "/^${target}:/ s|$|:${new_cred}|" "${authfile}"
    echo "Additional key registered for '${target}'."
  else
    new_line=$(pamu2fcfg -u "${target}")
    printf '%s\n' "${new_line}" | "${as_target[@]}" sh -c 'umask 077; cat >> "$1"' sh "${authfile}"
    echo "First key registered for '${target}'."
  fi

  echo ""
  n=$("${as_target[@]}" grep "^${target}:" "${authfile}" | tr ':' '\n' | tail -n +2 | grep -c ',' || true)
  echo "Total keys for '${target}': ${n}"

# Removes all keys of a user from their authfile (asks for confirmation).
# Reference: security/yubikey/uninstall.sh (dotfiles)
[group("yubikey")]
yubikey-remove user='':
  #!/usr/bin/env bash
  set -euo pipefail
  target="{{user}}"
  target="${target:-$(id -un)}"
  home=$(getent passwd "${target}" | cut -d: -f6)
  authfile="${home}/{{u2f_keys}}"
  as_target=()
  [ "${target}" = "$(id -un)" ] || as_target=(run0 --user="${target}")

  if ! "${as_target[@]}" grep -q "^${target}:" "${authfile}" 2>/dev/null; then
    echo "No key registered for '${target}'."
    exit 0
  fi

  n=$("${as_target[@]}" grep "^${target}:" "${authfile}" | tr ':' '\n' | tail -n +2 | grep -c ',' || true)
  read -rp "Remove ${n} key(s) from '${target}'? [y/N] " answer
  case "${answer}" in
    [yY]*)
      "${as_target[@]}" sed -i "/^${target}:/d" "${authfile}"
      echo "Entries for '${target}' removed from ${authfile}."
      ;;
    *)
      echo "Operation cancelled."
      ;;
  esac

# Lists the U2F keys registered for a user (default: current user).
[group("yubikey")]
yubikey-list user='':
  #!/usr/bin/env bash
  set -euo pipefail
  target="{{user}}"
  target="${target:-$(id -un)}"
  home=$(getent passwd "${target}" | cut -d: -f6)
  authfile="${home}/{{u2f_keys}}"
  as_target=()
  [ "${target}" = "$(id -un)" ] || as_target=(run0 --user="${target}")

  if "${as_target[@]}" grep -q "^${target}:" "${authfile}" 2>/dev/null; then
    n=$("${as_target[@]}" grep "^${target}:" "${authfile}" | tr ':' '\n' | tail -n +2 | grep -c ',' || true)
    echo "${target}: ${n} key(s) registered in ${authfile}"
  else
    echo "No key registered for '${target}'."
  fi

# One-time move from the central authfile ({{u2f_legacy_authfile}}) to each
# user's ~/.config/Yubico/u2f_keys. Run it BEFORE switching to the
# configuration without the central authfile, or sudo loses the YubiKey.
[group("yubikey")]
yubikey-migrate:
  #!/usr/bin/env bash
  set -euo pipefail
  legacy="{{u2f_legacy_authfile}}"
  if [ ! -f "${legacy}" ]; then
    echo "Nothing to migrate: ${legacy} does not exist."
    exit 0
  fi
  while IFS= read -r line; do
    [ -n "${line}" ] || continue
    user="${line%%:*}"
    creds="${line#*:}"
    if ! home=$(getent passwd "${user}" | cut -d: -f6) || [ -z "${home}" ]; then
      echo "Skipping '${user}': no such user."
      continue
    fi
    authfile="${home}/{{u2f_keys}}"
    # Runs as the user, so the file gets the right owner and mode.
    run0 --user="${user}" sh -c '
      set -eu
      umask 077
      mkdir -p "$(dirname "$1")"
      if grep -q "^$2:" "$1" 2>/dev/null; then
        echo "  $2: $1 already has an entry; left untouched."
      else
        printf "%s:%s\n" "$2" "$3" >> "$1"
        echo "  $2: migrated to $1"
      fi
    ' sh "${authfile}" "${user}" "${creds}"
  done < "${legacy}"
  read -rp "Delete ${legacy}? [y/N] " answer
  case "${answer}" in
    [yY]*) run0 rm -f "${legacy}" && echo "Removed ${legacy}." ;;
    *) echo "Kept ${legacy} (no longer read by pam_u2f)." ;;
  esac

# Checks hardware, authfile and PAM stack for U2F authentication diagnostics.
# Reference: security/yubikey/troubleshoot.sh (dotfiles)
[group("yubikey")]
yubikey-check:
  #!/usr/bin/env bash
  set -euo pipefail
  current_user=$(id -un)
  authfile="${HOME}/{{u2f_keys}}"

  echo "=== U2F/FIDO2 diagnostics ==="
  echo ""

  echo "Hardware:"
  if lsusb 2>/dev/null | grep -qi yubico; then
    echo "  OK  YubiKey detected via USB"
    lsusb | grep -i yubico | sed 's/^/       /'
  else
    echo "  --  YubiKey not detected (plug in the YubiKey)"
  fi

  echo ""
  echo "Authfile (${authfile}):"
  if [ -f "${authfile}" ]; then
    echo "  OK  File exists"
    if grep -q "^${current_user}:" "${authfile}"; then
      n=$(grep "^${current_user}:" "${authfile}" | tr ':' '\n' | tail -n +2 | grep -c ',' || true)
      echo "  OK  ${n} key(s) for '${current_user}'"
    else
      echo "  --  No entry for '${current_user}' — run: just yubikey-register"
    fi
  else
    echo "  --  Authfile not found — run: just yubikey-register"
  fi
  if [ -f "{{u2f_legacy_authfile}}" ]; then
    echo "  --  {{u2f_legacy_authfile}} still exists and is no longer read — run: just yubikey-migrate"
  fi

  echo ""
  echo "PAM run0 (polkit-1, auth):"
  grep "^auth" /etc/pam.d/polkit-1 | sed 's|/nix/store/[^/]*/||g; s/^/  /'

# Tests interactive authentication (fingerprint → YubiKey → password) via run0.
[group("yubikey")]
yubikey-test:
  #!/usr/bin/env bash
  set -euo pipefail
  echo "Testing authentication (fingerprint → YubiKey → password)..."
  echo ""
  if run0 true; then
    echo ""
    echo "OK  Authentication succeeded."
  else
    echo ""
    echo "--  Authentication failed."
    exit 1
  fi

# NixOS VM test: login with an expired password through the patched greetd
# (modules/flake/tests.nix). Needs KVM.
[group("verification")]
test-greetd:
  cd "{{flake_root}}" && nix build -L --no-link ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.greetd-expired-password"

# NixOS VM test: "Trocar usuário" with greetd, a second login screen on a new VT
# (modules/nixos/desktop/greetd-switch.nix). Needs KVM.
[group("verification")]
test-greetd-switch:
  cd "{{flake_root}}" && nix build -L --no-link ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.greetd-switch"

# NixOS VM test: systemd-homed account with a password through the system PAM
# stacks (modules/flake/tests.nix). Needs KVM.
[group("verification")]
test-homed:
  cd "{{flake_root}}" && nix build -L --no-link ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.homed-password"

# NixOS VM test: first login of a systemd-homed account created with a
# provisional password and --password-change-now (modules/flake/tests.nix).
# Needs KVM.
[group("verification")]
test-homed-first-login:
  cd "{{flake_root}}" && nix build -L --no-link ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.homed-first-login"

# NixOS VM test: ephemeral root, with / on tmpfs and the VM disk on /persist;
# what core/preservation.nix lists and passwords survive a reboot
# (modules/flake/_tests/workstation.nix). Needs KVM.
[group("verification")]
test-ephemeral-root:
  cd "{{flake_root}}" && nix build -L --no-link ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.ephemeral-root"

# NixOS VM test: bigodon's desktop. Logs in through the greeter, checks that
# Umbriel and Noctalia come up, and answers pkexec, ssh-askpass and pinentry in
# Noctalia's panels (modules/flake/_tests/workstation.nix). Needs KVM; the
# screenshots land in the result.
[group("verification")]
test-desktop:
  cd "{{flake_root}}" && nix build -L --out-link result-test-desktop ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.desktop-session"

# NixOS VM test: boots a host's full configuration (barbudus or bigodon) and
# fails on any failed unit (modules/flake/_tests/workstation.nix). Needs KVM.
[group("verification")]
test-host host='bigodon':
  cd "{{flake_root}}" && nix build -L --out-link "result-test-host-{{host}}" ".#legacyPackages.$(nix eval --raw --impure --expr builtins.currentSystem).tests.host-{{host}}"

# Boots a host's desktop in a throwaway VM (modules/nixos/core/vm.nix). The disk
# image (<host>.qcow2) stays in `dir` between runs; delete it to start over.
[group("verification")]
vm host='bigodon' dir='/tmp/nix-config-noctalia-vm':
  #!/usr/bin/env bash
  set -euo pipefail
  out="$(nix build "{{flake_root}}#nixosConfigurations.{{host}}.config.system.build.vm" --no-link --print-out-paths)"
  mkdir -p "{{dir}}"
  cd "{{dir}}"
  exec "$out/bin/run-{{host}}-vm"

# Create a systemd-homed account declared with my.users.<user>.homed (from
# /etc/homed-users.json) and run its first home-manager activation with the
# home unlocked. Extra args go to `homectl create`, e.g. --fido2-device=auto
# --recovery-key=yes. Re-running on an existing account only re-activates.
[group("home")]
homed-create user *args:
  run0 homed-create {{ user }} {{ args }}
