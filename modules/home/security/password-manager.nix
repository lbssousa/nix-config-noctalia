# Gerenciador de senhas padrão de cada usuário, escolhido em tempo de
# execução, sem rebuild: é o que sobe com a sessão e o que Super+Shift+/ abre
# (home/desktop/umbriel.nix). Candidatos: o KeePassXC (sempre instalado,
# home/security/keepassxc.nix) e o Bitwarden (com my.bitwarden.enable,
# home/security/bitwarden.nix).
#
#   password-manager                 mostra o padrão atual
#   password-manager list            lista os disponíveis (* = padrão)
#   password-manager set <nome>      troca o padrão; na sessão gráfica, fecha o
#                                    anterior e inicia o novo na bandeja
#   password-manager open            abre o padrão (o atalho)
#   password-manager autostart       inicia o padrão (o serviço da sessão)
#
# A escolha fica em ~/.local/state/password-manager/default; sem o arquivo
# (ou com um nome que não está mais disponível) vale my.passwordManager.default.
# Cada app tem o seu serviço do systemd --user (keepassxc.service,
# bitwarden.service), sem WantedBy próprio: quem os inicia é o
# password-manager.service.
{
  flake.modules.homeManager.password-manager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.passwordManager;

      # nome → executável (o serviço é <nome>.service).
      managers = {
        keepassxc = lib.getExe pkgs.keepassxc;
      }
      // lib.optionalAttrs config.my.bitwarden.enable {
        bitwarden = lib.getExe config.my.bitwarden.package;
      };

      stateFile = "${config.xdg.stateHome}/password-manager/default";

      passwordManager = pkgs.writeShellApplication {
        name = "password-manager";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text = ''
          state=${lib.escapeShellArg stateFile}
          default=${lib.escapeShellArg cfg.default}
          declare -A exe=(
            ${lib.concatStrings (lib.mapAttrsToList (n: e: "[${n}]=${lib.escapeShellArg e} ") managers)}
          )

          current() {
            local name=""
            [[ -r $state ]] && name=$(<"$state")
            [[ -n $name && -n ''${exe[$name]:-} ]] || name=$default
            echo "$name"
          }

          in_session() { systemctl --user -q is-active graphical-session.target; }

          case "''${1:-get}" in
            get) current ;;
            list)
              cur=$(current)
              printf '%s\n' "''${!exe[@]}" | sort | while read -r name; do
                if [[ $name == "$cur" ]]; then echo "* $name"; else echo "  $name"; fi
              done
              ;;
            set)
              new=''${2:-}
              if [[ -z $new || -z ''${exe[$new]:-} ]]; then
                echo "Uso: password-manager set <${lib.concatStringsSep "|" (lib.attrNames managers)}>" >&2
                exit 1
              fi
              old=$(current)
              mkdir -p "$(dirname "$state")"
              echo "$new" >"$state"
              if in_session && [[ $old != "$new" ]]; then
                systemctl --user stop "$old.service" || true
                systemctl --user start --no-block "$new.service"
              fi
              echo "Gerenciador de senhas padrão: $new"
              ;;
            autostart) systemctl --user start --no-block "$(current).service" ;;
            open)
              name=$(current)
              # Com o app já na bandeja, uma segunda instância só traz a janela
              # dele. Sem ele, sobe pelo serviço (o mesmo do autostart) antes.
              if ! systemctl --user -q is-active "$name.service"; then
                systemctl --user start "$name.service"
                sleep 2
              fi
              exec "''${exe[$name]}"
              ;;
            -h | --help)
              cat <<'EOF'
          password-manager                 mostra o padrão atual
          password-manager list            lista os disponíveis (* = padrão)
          password-manager set <nome>      troca o padrão (e o app na bandeja)
          password-manager open            abre o padrão
          password-manager autostart       inicia o padrão na bandeja
          EOF
              ;;
            *)
              echo "Comando desconhecido: $1 (get, list, set <nome>, open, autostart)" >&2
              exit 1
              ;;
          esac
        '';
      };
    in
    {
      options.my.passwordManager.default = lib.mkOption {
        type = lib.types.enum [
          "keepassxc"
          "bitwarden"
        ];
        default = "keepassxc";
        description = ''
          Gerenciador de senhas padrão enquanto o usuário não escolher outro com
          `password-manager set <nome>`.
        '';
      };

      config = {
        assertions = [
          {
            assertion = managers ? ${cfg.default};
            message = "my.passwordManager.default = \"${cfg.default}\", mas ele não está instalado (my.bitwarden.enable).";
          }
        ];

        home.packages = [ passwordManager ];

        systemd.user.services.password-manager = {
          Unit = {
            Description = "Gerenciador de senhas padrão (password-manager)";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            Type = "oneshot";
            ExecStart = "${lib.getExe passwordManager} autostart";
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
