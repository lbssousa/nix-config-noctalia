# Noctalia: shell no estilo Omarchy (paleta padrão Noctalia, barra no topo, dock
# habilitado por padrão) com um conjunto de plugins pré-instalados.
#
# Camadas de configuração (todas mescladas pela própria Noctalia):
#   ~/.config/noctalia/config.toml    — gerado aqui (somente leitura);
#   ~/.config/noctalia/*.toml         — arquivos do usuário, ex. local.toml;
#   ~/.local/state/noctalia/settings.toml — mudanças feitas pela GUI (vencem).
{ inputs, config, ... }:
let
  users = config.my.users;
in
{
  flake.modules.homeManager.noctalia =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      cursor = osConfig.my.cursor;
      parental = inputs.noctalia-parental-controls.packages.${pkgs.stdenv.hostPlatform.system}.default;
      uid = users.${config.home.username}.uid or null;
      hasSchedule =
        uid != null
        && (osConfig.services.noctalia-parental-controls.policies.${toString uid}.supervised or false);

      # Tema de cursor do modo atual (nixos/desktop/cursor.nix): o diurno no
      # modo claro e o noturno no escuro, nas três fontes que os programas
      # leem. O Umbriel recarrega o cursor.toml sozinho; o GTK e os portais
      # seguem o dconf na hora; o ambiente do systemd vale para o que for
      # aberto depois. Só escreve o que mudou.
      cursorModeSync = pkgs.writeShellScript "noctalia-cursor-mode-sync" ''
        set -euo pipefail

        mode="''${NOCTALIA_THEME_MODE:-}"
        if [ -z "$mode" ]; then
          mode=$(${pkgs.noctalia}/bin/noctalia msg theme-mode-get 2>/dev/null || true)
          mode="''${mode//$'\n'/}"
        fi
        case "$mode" in
          light) theme=${lib.escapeShellArg cursor.day} ;;
          *) theme=${lib.escapeShellArg cursor.night} ;;
        esac

        file="${config.xdg.configHome}/umbriel/cursor.toml"
        content=$(printf '# Escrito pelo hook da Noctalia (modo %s); não editar.\n[input.cursor]\ntheme = "%s"' "$mode" "$theme")
        if [ "$(cat "$file" 2>/dev/null || true)" != "$content" ]; then
          mkdir -p "''${file%/*}"
          printf '%s\n' "$content" >"$file.tmp"
          mv -f "$file.tmp" "$file"
        fi

        key=/org/gnome/desktop/interface/cursor-theme
        if [ "$(${pkgs.dconf}/bin/dconf read "$key" 2>/dev/null || true)" != "'$theme'" ]; then
          ${pkgs.dconf}/bin/dconf write "$key" "'$theme'" || true
        fi

        systemctl --user set-environment XCURSOR_THEME="$theme" || true
      '';

      # Wallpapers dinâmicos (desktop/wallpapers.nix): pares day/night e os do
      # GNOME, todos pelo horário do nascer e do pôr do sol da localização da
      # Noctalia (o bluefin também pelo mês). O conjunto é o da imagem
      # escolhida no painel, por monitor.
      dynamicWallpaper = pkgs.writers.writePython3Bin "noctalia-dynamic-wallpaper" {
        flakeIgnore = [ "E501" ];
        makeWrapperArgs = [
          "--set"
          "NOCTALIA"
          (lib.getExe pkgs.noctalia)
          "--set"
          "WALLPAPERS_DIR"
          "${config.xdg.userDirs.pictures}/Wallpapers"
        ];
      } (builtins.readFile ../../packages/_dynamic-wallpapers/noctalia-dynamic-wallpaper.py);
      dynamicWallpaperExe = lib.getExe dynamicWallpaper;

      # Hooks de início e de troca de modo: cursor do modo e wallpaper do
      # horário (na troca automática, a imagem noturna entra junto).
      modeSync = pkgs.writeShellScript "noctalia-mode-sync" ''
        ${cursorModeSync} || true
        exec ${dynamicWallpaperExe}
      '';
      omarchyPalettes = ../../../assets/palettes;
    in
    {
      # Paletas dos temas do Omarchy que a Noctalia ainda não tem (nem
      # embutidas nem na comunidade), como "Omarchy <Nome>" em
      # ~/.config/noctalia/palettes: aparecem entre as personalizadas. Geradas
      # por scripts/import-omarchy-palettes.py. Arquivos soltos, não a pasta,
      # que continua aberta às paletas criadas pela própria Noctalia.
      # (A pasta vai inteira para o store: nomes com espaço não podem ser
      # caminhos do store sozinhos.)
      xdg.configFile = lib.mapAttrs' (
        name: _: lib.nameValuePair "noctalia/palettes/${name}" { source = "${omarchyPalettes}/${name}"; }
      ) (builtins.readDir omarchyPalettes);

      # A cada 5 minutos: os horários dos dinâmicos e a virada do mês do
      # bluefin (nascer e pôr do sol vêm na hora, pelo hook
      # theme_mode_changed). Sem conjunto dinâmico ativo, não muda nada.
      systemd.user = {
        services.noctalia-dynamic-wallpaper = {
          Unit = {
            Description = "Wallpapers dinâmicos da Noctalia";
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            Type = "oneshot";
            ExecStart = dynamicWallpaperExe;
          };
        };

        timers.noctalia-dynamic-wallpaper = {
          Unit = {
            Description = "Wallpapers dinâmicos da Noctalia (a cada 5 minutos)";
            PartOf = [ "graphical-session.target" ];
          };
          Timer = {
            OnCalendar = "*:0/5";
            Persistent = true;
          };
          Install = {
            WantedBy = [ "timers.target" ];
          };
        };

        # Fora do app.slice, onde o systemd-oomd pode encerrar processos
        # (nixos/core/oomd.nix); os aplicativos que a shell abre vão para lá
        # (shell.launch_apps_as_systemd_services).
        services.noctalia.Service.Slice = "session.slice";
      };

      programs.noctalia = {
        enable = true;
        systemd.enable = true;

        settings = {
          # "Escala da Interface" e "Escala da Fonte" (Aparência ›
          # Acessibilidade): escala de toda a shell (painéis, launcher, central
          # de controle, notificações) e do texto em todos os usuários. A
          # escala da interface fica em 1.0 (o padrão da Noctalia), e a do texto
          # em 1.2, sem alterar ícones nem espaçamento.
          accessibility = {
            ui_scale = lib.mkDefault 1.0;
            font_scale = lib.mkDefault 1.2;
          };

          # Widgets da tela de bloqueio (Configurações › Tela de Bloqueio):
          # desligados. O layout da caixa de login continua sendo gerado pela
          # interface por monitor (estado de execução em settings.toml).
          lockscreen_widgets.enabled = lib.mkDefault false;

          # Luz noturna com ativação automática baseada em geolocalização.
          nightlight = {
            enabled = lib.mkDefault true;
          };

          location = {
            auto_locate = lib.mkDefault true;
          };

          # Como no hypridle do Omarchy: bloqueia aos 5 minutos sem atividade
          # e desliga a tela 30 s depois, sem suspender (a suspensão fica para
          # a tampa, o menu de sessão e a bateria crítica). A cafeína (ou
          # qualquer inibidor de ociosidade, como um vídeo tocando) impede.
          # Definir um comportamento aqui tira os padrões da Noctalia (bloqueio
          # e monitor desligado, ambos desativados).
          idle = {
            behavior_order = lib.mkDefault [
              "lock"
              "screen_off"
            ];
            behavior.lock = {
              enabled = lib.mkDefault true;
              timeout = lib.mkDefault 300;
              action = lib.mkDefault "lock";
            };
            behavior.screen_off = {
              enabled = lib.mkDefault true;
              timeout = lib.mkDefault 330;
              action = lib.mkDefault "screen_off";
            };
          };

          # "Trocar usuário": com o greetd, não sobra tela de login para onde
          # trocar, e a ação some sem um comando. O greetd-switch-user abre uma
          # segunda tela de login num VT novo (nixos/desktop/greetd-switch.nix).
          shell.session.power.switch_user = lib.mkDefault "/run/current-system/sw/bin/greetd-switch-user";

          # Contas do homed (security/homed.nix): só um segredo destranca o home,
          # e a digital não fornece um. A tela de bloqueio fica com a senha
          # e a chave de segurança, que o pam_systemd_home confere.
          lockscreen = lib.mkIf config.my.homed {
            fingerprint = false;
          };

          # Uma pasta só nos dois modos: o painel não sai dela, e os conjuntos
          # (bluefin, nixos, dinamicos/...) precisam ficar à vista. A troca
          # day/night é do noctalia-dynamic-wallpaper, pelo nascer e pôr do sol.
          wallpaper = {
            directory = lib.mkDefault "${config.xdg.userDirs.pictures}/Wallpapers";
            default.path = lib.mkDefault "${config.xdg.userDirs.pictures}/Wallpapers/bluefin/night/01-bluefin.jpg";
          };

          # Wallpapers dinâmicos: no início, na troca de modo (o pôr e o
          # nascer do sol no modo automático) e quando se escolhe uma imagem
          # (já entra a do horário).
          hooks = {
            theme_mode_changed = "${modeSync}";
            started = "${modeSync}";
            wallpaper_changed = dynamicWallpaperExe;
          };

          shell = {
            font_family = lib.mkDefault "Adwaita Sans";
            clipboard_enabled = lib.mkDefault true;
            polkit_agent = lib.mkDefault true;
            # Cada aplicativo na sua unidade do app.slice, e não dentro do
            # serviço da shell: reiniciá-la não os fecha, e a falta de memória
            # encerra só o culpado.
            launch_apps_as_systemd_services = lib.mkDefault true;
            # A config vem do Nix: o assistente de primeiro uso só atrapalharia.
            setup_wizard_enabled = lib.mkDefault false;
            telemetry_enabled = lib.mkDefault false;
            umbriel_overview_type_to_launch_enabled = lib.mkDefault true;
          };

          theme = {
            # Paleta padrão de todos: Noctalia (embutida, como no greeter em
            # nixos/desktop/session.nix). A escolhida na GUI fica em
            # ~/.local/state/noctalia/settings.toml e vence esta.
            source = lib.mkDefault "builtin";
            builtin = lib.mkDefault "Noctalia";
            mode = lib.mkDefault "auto";
            # Superfícies da própria shell acompanham o modo acima (auto).
            shell_mode = lib.mkDefault "follow";
            # Cores das outras aplicações acompanham a paleta da shell. Os
            # aplicativos de terminal (emuladores e btop; o starship usa as
            # cores ANSI do terminal) são a exceção: usam sempre a variante
            # escura, conforme o remapeamento dos templates em
            # flake/packages.nix.
            templates = {
              enable_builtin_templates = lib.mkDefault true;
              builtin_ids = lib.mkDefault [
                "ghostty"
                "kitty"
                "foot"
                "gtk3"
                "gtk4"
                "qt"
                "btop"
                "umbriel"
                "luciole"
              ];
            };
          };

          # Barra padrão da Noctalia com os widgets dos plugins abaixo, que não
          # entram na barra só por estarem habilitados. Cada lista substitui a
          # padrão inteira, por isso os widgets nativos estão repetidos aqui.
          # Emoji, calculadora e temas ficam de fora: já têm atalho no Umbriel
          # (Mod+Ctrl+E, launcher, Mod+Shift+Ctrl+Space). Sem launcher,
          # wallpaper e central de controle na barra.
          bar.default = {
            background_opacity = lib.mkDefault 1.0;
            # Flutuante, em formato de pílula: 6 px abaixo da borda superior,
            # 5% de cada lateral (calculado por monitor) e raio 50 (maior que
            # meia altura da barra, o que deixa as pontas totalmente
            # arredondadas). Escala do conteúdo e margem nas pontas conforme a
            # barra atual configurada pela interface, para todos os usuários.
            margin_edge = lib.mkDefault 6;
            margin_ends = lib.mkDefault "5%";
            radius = lib.mkDefault 50;
            scale = lib.mkDefault 1.1;
            start = lib.mkDefault [
              "noctalia/umbriel-companion:bar"
              "workspaces"
            ];
            # À direita do relógio, depois de um respiro: área de transferência,
            # notificações e status do NixOS. O relógio é ancorado no centro da
            # barra (anchor = true).
            center = lib.mkDefault [
              "clock"
              "spacer-clock-right"
              "clipboard"
              "notifications"
              "mindnbytes/nix-status:status"
            ];
            # "usage": limites dos planos de IA (headroom; widget.usage abaixo),
            # com um respiro antes das impressoras e dos ícones do sistema,
            # todos soltos, sem cápsulas agrupadas.
            end = lib.mkDefault (
              [
                "tray"
                "spacer-tray"
                "usage"
                "spacer-headroom-right"
              ]
              ++ lib.optional hasSchedule "lbssousa/parental-controls:status"
              # Rádio (desktop/world-radio.nix): abre o painel das estações.
              ++ lib.optional config.my.worldRadio.enable "nilsonlinux/world-radio:radio"
              ++ [
                "andrewdems/printers:printer"
                "nightlight"
                "caffeine"
                "bluetooth"
                "network"
                "volume"
                "battery"
                "session"
              ]
            );
            capsule_group = lib.mkDefault [ ];
          };

          # Rede e volume na barra só com o ícone, sem o nome da rede nem a
          # porcentagem; relógio com dia da semana e data (strftime, no idioma
          # do LC_TIME: "dom 18 out 20:15"), em negrito.
          widget = {
            clock = {
              format = lib.mkDefault "{:%a %d %b  %H:%M}";
              # Peso CSS (400 normal, 700 negrito); sem ele, o relógio herda o
              # da barra (500).
              font_weight = lib.mkDefault 700;
              # Ancorado no centro da barra para que o relógio fique na linha média
              # exata do monitor, sem ser deslocado pelos widgets ao seu redor.
              anchor = lib.mkDefault true;
            };
            network.show_label = lib.mkDefault false;
            volume.show_label = lib.mkDefault false;
            # Bateria some da barra quando a carga está completa.
            battery.hide_when_full = lib.mkDefault true;
            # Espaçadores da barra, um por posição (os ids repetidos nas listas
            # seriam o mesmo widget).
            spacer-clock-right.type = "spacer";
            spacer-tray.type = "spacer";
            spacer-headroom-right.type = "spacer";
            usage.type = "ayagmar/headroom:usage";
          };

          # Atalhos padrão da central de controle mais os blocos dos plugins.
          control_center.shortcuts = lib.mkDefault (
            map (type: { inherit type; }) [
              "wifi"
              "bluetooth"
              "caffeine"
              "nightlight"
              "notification"
              "power_profile"
              "noctalia/screen_recorder:toggle"
              "alexander/screen-toolkit:toggle"
              "muhammadessam/umbriel-monitor-control:display"
              # Configurações > Segurança (patch noctalia-security-hardware).
              "security"
            ]
          );

          # Habilitado para todos os usuários.
          dock = {
            enabled = lib.mkDefault true;
            position = lib.mkDefault "bottom";
            # Ocultação inteligente: visível com o workspace vazio, escondida
            # quando ele tem janelas (reaparece na borda). auto_hide é o modo
            # que só esconde quando o ponteiro sai da dock.
            auto_hide = lib.mkDefault false;
            smart_auto_hide = lib.mkDefault true;
            # Sem zona exclusiva: escondida, a dock não deixa a faixa vazia
            # embaixo das janelas lado a lado. Revelada, fica por cima delas.
            reserve_space = lib.mkDefault false;
            # Flutuante: afastada da borda de baixo da tela.
            margin_edge = lib.mkDefault 8;
            # Botão do launcher no fim da dock e pontos nos apps abertos.
            launcher_position = lib.mkDefault "end";
            show_dots = lib.mkDefault true;
            pinned = lib.mkDefault [
              config.my.browserApp.appId
              "com.mitchellh.ghostty"
              config.my.fileManagerApp.appId
              "ai.storyteller.wordcraft"
              "ai.storyteller.gridcraft"
              "ai.storyteller.deckcraft"
            ];
          };

          plugins = {
            # Versões fixadas no flake.lock; atualizadas com `nix flake update`.
            auto_update = "none";
            source = [
              {
                name = "nix-parental-controls";
                kind = "path";
                location = "${parental}/share/noctalia/plugins";
                enabled = true;
              }
              {
                name = "nix-official";
                kind = "path";
                location = "${inputs.noctalia-plugins-official}";
                enabled = true;
              }
              {
                name = "nix-community";
                kind = "path";
                # Patch local do Headroom para o Antigravity 1.6 (flake/packages.nix).
                location = "${pkgs.noctalia-plugins-community}";
                enabled = true;
              }
            ];
            enabled = lib.mkDefault (
              [
                # Oficiais
                "noctalia/screen_recorder"
                "noctalia/timer"
                "noctalia/umbriel-companion"
                # Captura, cor, OCR e emoji (menu de captura do Omarchy)
                "alexander/screen-toolkit"
                "liamwh/emoji-picker"
                "samuelskovbakke/calculator-plus"
                # Temas (menu de temas do Omarchy)
                "theblackdon/theme-switcher"
                # Sistema
                "mindnbytes/nix-status"
                "knyrps/nix-search"
                "muhammadessam/umbriel-monitor-control"
                "andrewdems/printers"
                # Agentes de IA e terminal
                # Limites dos planos do Claude Code, do Codex e do Antigravity
                "ayagmar/headroom"
                "weinguyen/opencode-companion"
                "hy4ri/herdr"
                "notfinaldev/agentik"
                "miguelfm/ai-triage"
              ]
              ++ lib.optional hasSchedule "lbssousa/parental-controls"
              # Rádios do mundo todo, por usuário (desktop/world-radio.nix).
              ++ lib.optional config.my.worldRadio.enable "nilsonlinux/world-radio"
            );
          };

          # Logos coloridos pela paleta da shell no status do NixOS.
          plugin_settings."mindnbytes/nix-status".use_themed_logos = lib.mkDefault true;
        };
      };
    };
}
