# Leitor de digital Goodix 538d (USB 27c6:538d), com o fork lbssousa do
# libfprint (drivers TLS da Goodix + matcher SIGFM). Ver modules/packages/.
{
  flake.modules.nixos.fingerprint-goodix =
    { pkgs, ... }:
    {
      services.fprintd = {
        enable = true;
        package = pkgs.fprintd-goodix;
      };
      # Sem autosuspend no leitor: pode reduzir as perdas de sincronia do
      # protocolo com o driver (não as resolve sozinho).
      services.udev.extraRules = ''
        ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="27c6", ATTR{idProduct}=="538d", TEST=="power/control", ATTR{power/control}="on"
      '';
      # Onde a digital vale: security/pam-policy.nix.
    };
}
