# Ditado por voz com o Superwhisper (superwhisper.com), pelo flake e módulo
# home-manager do próprio projeto (github:superultrainc/superwhisper-linux-releases):
# o pacote, o serviço de usuário `superwhisper daemon` junto com a sessão e o
# atualizador desligado (atualiza-se com `nix flake update superwhisper`).
#
#  - atalhos no Umbriel (umbriel.nix): Alt+Espaço ou Super+Ctrl+X começa e
#    termina (`superwhisper record`); segurar o Ctrl direito grava enquanto
#    estiver apertado (`superwhisper start`/`stop`). O Superwhisper só registra
#    atalhos sozinho no Hyprland, KDE, GNOME, niri e COSMIC;
#  - modo (nuvem ou offline), idioma e modelos: em Configuração, no app
#    (`superwhisper`), ou `superwhisper settings --tui`. Ficam em cada conta,
#    nos diretórios XDG dela.
#
# No primeiro ditado, o portal pede permissão para "controlar dispositivos de
# entrada" (a tecla de colar): permita uma vez.
#
# Fora daqueles desktops, o Superwhisper pede os atalhos dele (segurar F9 e
# Escape para cancelar) ao portal GlobalShortcuts, que o Umbriel recusa: o
# `superwhisper doctor` dá erro com "The desktop has no key for: hold, cancel".
# Por isso o cancelar fica vazio em preferences.json (o app exige ao menos um
# atalho de gravação, então o F9 fica, mas sem ele o portal não reclama) e
# passa a ser o Super+Ctrl+Escape do Umbriel. Reaplicado a cada switch e a
# cada início do serviço: um Escape escolhido no app volta a ficar vazio.
{ inputs, ... }:
{
  flake.modules.homeManager.superwhisper =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.superwhisper;
      exe = lib.getExe cfg.package;
      prefs = "${config.xdg.configHome}/superwhisper/preferences.json";

      # Com o serviço parado, edita o arquivo (ou o cria só com essa chave; o
      # app completa o resto com os padrões dele).
      clearCancelFile = pkgs.writeShellScript "superwhisper-clear-cancel" ''
        set -eu
        prefs=${lib.escapeShellArg prefs}
        mkdir -p "$(dirname "$prefs")"
        [ -s "$prefs" ] || echo '{}' >"$prefs"
        if [ "$(${lib.getExe pkgs.jq} -r '.cancelRecordingShortcut // "unset"' "$prefs")" != "" ]; then
          tmp=$(mktemp "$prefs.XXXXXX")
          ${lib.getExe pkgs.jq} '.cancelRecordingShortcut = ""' "$prefs" >"$tmp"
          chmod 600 "$tmp"
          mv "$tmp" "$prefs"
        fi
      '';
    in
    {
      imports = [ inputs.superwhisper.homeManagerModules.default ];

      services.superwhisper.enable = lib.mkDefault true;

      systemd.user.services.superwhisper.Service.ExecStartPre = lib.mkIf cfg.enable "${clearCancelFile}";

      # Com o serviço rodando, pelo próprio app: editado por fora, o arquivo
      # seria sobrescrito pelo estado em memória.
      home.activation.superwhisperClearCancel = lib.mkIf cfg.enable (
        lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          if ${pkgs.systemd}/bin/systemctl --user is-active --quiet superwhisper.service 2>/dev/null; then
            run ${exe} shortcuts set cancel "" >/dev/null || true
          else
            run ${clearCancelFile}
          fi
        ''
      );
    };
}
