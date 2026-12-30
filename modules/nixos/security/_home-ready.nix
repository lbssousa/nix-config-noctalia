# O pam_u2f lê o cadastro no home. A digital também só pode liberar uma
# sessão com o volume aberto. Falha de consulta ao homed recusa os dois.
{
  config,
  lib,
  pkgs,
}:
let
  users = lib.attrNames (config.my.homedUsers or { });
in
pkgs.writeShellScript "noctalia-home-ready" ''
  set -eu -o pipefail
  user=''${1:-$PAM_USER}
  ${lib.optionalString (users != [ ]) ''
    case "$user" in
      ${lib.concatStringsSep "|" (map lib.escapeShellArg users)})
        ${pkgs.systemd}/bin/busctl --timeout=2s --json=short call org.freedesktop.home1 /org/freedesktop/home1 \
          org.freedesktop.home1.Manager GetHomeByName s "$user" |
          ${pkgs.jq}/bin/jq -e '.data[1] == "active"' >/dev/null
        ;;
    esac
  ''}
''
