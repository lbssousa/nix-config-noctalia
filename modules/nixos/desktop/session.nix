# Sessão gráfica: compositor Umbriel + shell Noctalia + Noctalia Greeter.
{ inputs, ... }:
{
  flake.modules.nixos.session =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      imports = [ inputs.noctalia-parental-controls.nixosModules.default ];

      # Instala a extensão. O serviço e as políticas dependem de adesão explícita.
      services.noctalia-parental-controls.enable = true;
      programs.umbriel.enable = true;

      # A shell em si é iniciada pelo home-manager (programs.noctalia.systemd);
      # aqui ficam só os serviços de sistema que as integrações usam
      # (NetworkManager, bluetooth, UPower, power-profiles-daemon).
      programs.noctalia = {
        enable = true;
        recommendedServices.enable = true;
      };

      services = {
        # O VT vai direto ao modo gráfico, sem mostrar o console vazio até o
        # compositor abrir (patch do fork do greetd, flake/packages.nix). Vale
        # também para as telas de login do "Trocar usuário" (greetd-switch.nix).
        # O greeter e as sessões precisam ser todos gráficos.
        greetd.settings.terminal.graphics = true;

        displayManager.noctalia-greeter = {
          enable = true;
          # Até o flake incorporar o novo greeter, aplique a diferença sobre
          # e3c36c0 (já inclui a chave em sessões bloqueadas e o ícone centrado).
          package =
            lib.mkIf
              (inputs.noctalia-nix.inputs.noctalia-greeter.rev == "e3c36c0f5aaca2699f3ef4eb87ae1c855300b983")
              (
                pkgs.noctalia-greeter.overrideAttrs (old: {
                  patches = (old.patches or [ ]) ++ [ ./greeter-session-actions.patch ];
                })
              );
          settings = {
            # Com a home bloqueada pelo homed, a sessão fica congelada e
            # cabe ao greeter desligar os monitores após 30 s de inatividade.
            idle.timeout = 30;
            keyboard = {
              layout = "br";
              variant = "abnt2";
              # Caps Lock = Esc, Shift + Caps Lock = Caps Lock (core/locale.nix).
              options = "caps:escape_shifted_capslock";
            };
            # Quem já tem sessão aberta aparece com um cadeado e destranca com a
            # digital no greeter (desktop/greetd-switch.nix; patch do greeter no
            # fork). Máquina pessoal: mostrar quem está conectado é aceitável.
            auth = {
              show_open_sessions = true;
              fingerprint_unlock_command = "/run/current-system/sw/bin/greetd-switch-fprint";
            };
            appearance = {
              # Patch do PR noctalia-greeter#131 (ver modules/flake/packages.nix):
              # mostra o nome completo (AccountsService RealName/GECOS).
              show_real_names = true;
              # Mesmo tema da shell (paleta padrão Noctalia). Esquemas embutidos
              # usam sempre a variante escura no greeter; fixado aqui, vence a
              # última escolha feita na tela de login (F7), que fica em
              # /var/lib/noctalia-greeter/sync.toml (persistente; guarda também
              # o último usuário e a última sessão).
              scheme = "Noctalia";
            };
            # Enter com o campo vazio envia: é o primeiro login de uma conta sem
            # senha (security/first-login.nix). Quem decide é o PAM, que só
            # aceita senha vazia em conta expirada. O patch do greeter já começa
            # esse fluxo sozinho quando o AccountsService diz SetAtLogin; isto
            # cobre o caso de ele não responder.
            auth.allow_empty_password = true;
          };
        };
      };

      # Botão power: o logind desligaria direto (o padrão é poweroff e ninguém
      # na sessão segura o inhibitor handle-power-key). Ignorado aqui, a tecla
      # XF86PowerOff chega ao compositor, que abre o menu de saída da Noctalia
      # (home/desktop/umbriel.nix). Segurar o botão ainda desliga, como reserva
      # caso a sessão gráfica não responda.
      services.logind.settings.Login = {
        HandlePowerKey = "ignore";
        HandlePowerKeyLongPress = "poweroff";
      };

      # O homed pode congelar a sessão inteira. Conte o tempo com as telas
      # apagadas fora dela, tanto na tomada quanto na bateria.
      systemd.services.noctalia-auto-suspend = {
        description = "Suspender após 10 minutos com as telas desligadas";
        wantedBy = [ "multi-user.target" ];
        path = [
          pkgs.systemd
          pkgs.coreutils
          pkgs.jq
        ];
        serviceConfig.Restart = "on-failure";
        script = ''
          dark_session() {
            local output status power connected=no session user
            for output in /sys/class/drm/card*-*; do
              read -r status < "$output/status" || return 1
              [[ $status != disconnected ]] || continue
              [[ $status == connected ]] || return 1
              connected=yes
              read -r power < "$output/dpms" || return 1
              [[ $power == Off ]] || return 1
            done
            [[ $connected == yes ]] || return 1
            session=$(loginctl show-seat seat0 -p ActiveSession --value) || return 1
            [[ -n $session ]] || return 1
            [[ $(loginctl show-session "$session" -p Active --value) == yes ]] || return 1
            user=$(loginctl show-session "$session" -p Name --value) || return 1
            if [[ $user != "${config.services.greetd.settings.default_session.user}" ]]; then
              [[ $(loginctl show-session "$session" -p LockedHint --value) == yes ]] || return 1
            fi
            echo "$session"
          }

          previous=
          elapsed=0
          while sleep 10; do
            current=$(dark_session) || current=
            if [[ -z $current || $current != "$previous" ]]; then
              previous=$current
              elapsed=0
              continue
            fi
            elapsed=$((elapsed + 10))
            if (( elapsed >= 600 )); then
              systemd-inhibit --list --json=short | jq -e '
                all(.[]; .mode != "block" or (.what | test("(^|:)(idle|sleep)(:|$)") | not))
              ' >/dev/null || continue
              [[ $(dark_session) == "$current" ]] || continue
              elapsed=0
              systemctl --check-inhibitors=yes suspend || echo "Suspensão recusada"
            fi
          done
        '';
      };

      hardware.bluetooth.powerOnBoot = true;

      xdg.portal = {
        enable = true;
        extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      };

      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
        ELECTRON_OZONE_PLATFORM_HINT = "auto";
      };

      environment.systemPackages = with pkgs; [
        # Tema GTK3 que lê os @define-color do noctalia.css (o apply.sh do
        # template gtk3 só define gtk-theme no dconf quando encontra
        # adw-gtk3 / adw-gtk3-dark no XDG_DATA_DIRS).
        adw-gtk3
        wl-clipboard
        libnotify
        xdg-utils
      ];
    };
}
