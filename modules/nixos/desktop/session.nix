# Sessão gráfica: compositor Umbriel + shell Noctalia + Noctalia Greeter.
{ inputs, ... }:
{
  flake.modules.nixos.session =
    { pkgs, ... }:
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
          # O cadeado e a digital continuam seguindo as sessões abertas.
          # Para oferecer a chave, confirme também o LockedHint do logind.
          package = pkgs.noctalia-greeter.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace src/greeter/open_sessions.h \
                --replace-fail 'openSessionUsers();' 'openSessionUsers(bool lockedOnly = false);' \
                --replace-fail 'bool remote = true;' 'bool remote = true; bool locked = false;'
              substituteInPlace src/greeter/open_sessions.cpp \
                --replace-fail 'openSessionUsers() {' 'openSessionUsers(bool lockedOnly) {' \
                --replace-fail 'gboolean remote = TRUE;' 'gboolean locked = FALSE;
                  session.locked = g_variant_lookup(props, "LockedHint", "b", &locked) && locked;
                  gboolean remote = TRUE;' \
                --replace-fail 'if (readSession(bus, path, timeoutMs, session))' \
                  'if (readSession(bus, path, timeoutMs, session) && (!lockedOnly || session.locked))'
              substituteInPlace src/greeter/greeter_surface.cpp \
                --replace-fail 'm_methodButton->layout(*renderer);' \
                  'm_methodButton->layout(*renderer);
                   // Center the ink bounds, as for the adjacent login button.
                   if (Glyph* glyph = m_methodButton->glyph()) {
                     const auto m = renderer->measureGlyph(glyph->codepoint(), glyph->fontSize());
                     glyph->setPosition(std::round((m_methodButton->width() - m.left - m.right) * 0.5f),
                                        std::round((m_methodButton->height() - m.top - m.bottom) * 0.5f));
                     glyph->setSize(std::max(m.right - m.left, 1.0f), std::max(m.bottom - m.top, 1.0f));
                   }' \
                --replace-fail 'const bool pin = pam_helper::isPinPrompt(message.message);' \
                  'const bool pin = pam_helper::isPinPrompt(message.message);
                   if (pin && !m_keyMode) {
                     (void)cancelAuthentication();
                     return;
                   }' \
                --replace-fail 'const bool key = !user.empty() && fido_device::connected();' \
                  'const bool key = !user.empty() && fido_device::connected() && greeter::openSessionUsers(true).contains(user);'
            '';
          });
          settings = {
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
