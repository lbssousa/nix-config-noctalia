# Game Vibes, do Omarchy (MIT): jogos de navegador em three.js e o Studio, um
# servidor Node local aberto como web app, com recarga ao salvar e os agentes
# de código (Claude Code, Codex, OpenCode, Antigravity) para criar e mudar
# jogos em ~/Games/vibes.
#
# O nixarchy (olafkfreund/nixarchy) não o empacota em separado: vem dentro da
# derivação do Omarchy inteiro, com Hyprland e QuickShell. Aqui vai só o Game
# Vibes, com OMARCHY_PATH apontando para $out/share/omarchy (a árvore que os
# scripts e o servidor esperam) e substitutos para o que o Omarchy fornecia:
#   omarchy-theme-color   as cores da paleta da Noctalia (template de usuário
#                         em home/desktop/game-vibes.nix), no formato do Omarchy;
#   omarchy-default-agent claude;
#   omarchy-launch-webapp Brave (Flatpak) com --app (o Firefox não abre web apps
#                         assim);
#   omarchy-i18n          o texto em inglês do prompt do install.
# Sem Hyprland, o botão de tela cheia do Studio não faz nada (F11 faz), e os
# modelos locais (omarchy-models) ficam de fora.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  coreutils,
  curl,
  findutils,
  git,
  gnused,
  gum,
  jq,
  nodejs,
  util-linux,
  browser ? "/var/lib/flatpak/exports/bin/com.brave.Browser",
}:
let
  version = "4.6.1";
  src = fetchFromGitHub {
    owner = "omacom";
    repo = "omarchy";
    rev = "v${version}";
    # Modo cone: as pastas de cada arquivo vêm inteiras (~7 MB).
    sparseCheckout = [
      "default/games"
      "default/agents/skills/omarchy-make-game"
      "bin/omarchy-games-vibes-launch"
      "bin/omarchy-games-vibes-copy"
      "bin/omarchy-games-vibes-update"
      "bin/omarchy-games-vibes-install"
      "bin/omarchy-git-url-check"
      "applications/Game Vibes.desktop"
      "icons/arcade/omarchy-game-vibes.svg.tpl"
      "LICENSE"
    ];
    hash = "sha256-JBaD2r7pqJXgbk9RJFM+z4tz/bxTMWonD6nKt6wPksk=";
  };
  scripts = [
    "omarchy-games-vibes-launch"
    "omarchy-games-vibes-copy"
    "omarchy-games-vibes-update"
    "omarchy-games-vibes-install"
  ];
  runtimePath = lib.makeBinPath [
    coreutils
    curl
    findutils
    git
    gnused
    gum
    jq
    nodejs
    util-linux
  ];
  # Papéis de cor dos ícones do Omarchy → cores da Noctalia.
  iconRoles = {
    icon_edge = "outline_variant";
    icon_body = "surface";
    icon_main = "primary";
    icon_mark = "secondary";
    icon_ink = "on_surface_variant";
  };
  # Ícone do lançador antes do primeiro template da Noctalia: os papéis de cor
  # dos ícones do Omarchy no Tokyo Night.
  iconColors = {
    icon_edge = "#414868";
    icon_body = "#1a1b26";
    icon_main = "#7aa2f7";
    icon_mark = "#bb9af7";
    icon_ink = "#565f89";
  };
in
stdenvNoCC.mkDerivation {
  pname = "game-vibes";
  inherit version src;

  nativeBuildInputs = [ makeWrapper ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    root=$out/share/omarchy
    mkdir -p $root/bin $root/default/agents/skills $out/bin

    cp -r default/games $root/default/games
    cp -r default/agents/skills/omarchy-make-game $root/default/agents/skills/
    for s in ${lib.concatStringsSep " " scripts} omarchy-git-url-check; do
      install -Dm755 bin/$s $root/bin/$s
    done

    # Web app: o navegador direto, no lugar do omarchy-launch-webapp.
    substituteInPlace $root/bin/omarchy-games-vibes-launch \
      --replace-fail 'exec omarchy-launch-webapp "$boot_url"' \
                     'exec setsid ${browser} --app="$boot_url"'
    substituteInPlace $root/bin/omarchy-games-vibes-install \
      --replace-fail '"$(omarchy-i18n games.vibesRepoPlaceholder)"' '"Git repository URL"'

    cat > $root/bin/omarchy-default-agent <<'EOF'
    #!/bin/sh
    echo claude
    EOF
    install -m755 ${./omarchy-theme-color} $root/bin/omarchy-theme-color
    chmod +x $root/bin/omarchy-default-agent
    patchShebangs $root/bin

    for s in ${lib.concatStringsSep " " scripts}; do
      makeWrapper $root/bin/$s $out/bin/$s \
        --set OMARCHY_PATH $root \
        --prefix PATH : "$root/bin:${runtimePath}"
    done

    install -Dm644 "applications/Game Vibes.desktop" $out/share/applications/omarchy-game-vibes.desktop
    substituteInPlace $out/share/applications/omarchy-game-vibes.desktop \
      --replace-fail 'Exec=omarchy-games-vibes-launch' "Exec=$out/bin/omarchy-games-vibes-launch" \
      --replace-fail 'StartupWMClass=chrome-' 'StartupWMClass=brave-'

    # Templates de usuário da Noctalia (home/desktop/game-vibes.nix): as cores
    # no formato do Omarchy e o ícone nas cores da paleta ativa.
    install -Dm644 ${./game-vibes-colors} $out/share/game-vibes/templates/game-vibes-colors
    install -Dm644 icons/arcade/omarchy-game-vibes.svg.tpl $out/share/game-vibes/templates/omarchy-game-vibes.svg
    substituteInPlace $out/share/game-vibes/templates/omarchy-game-vibes.svg \
      ${lib.concatStringsSep " " (
        lib.mapAttrsToList (k: v: "--replace-fail '{{ ${k} }}' '{{colors.${v}.default.hex}}'") iconRoles
      )}
    install -Dm644 icons/arcade/omarchy-game-vibes.svg.tpl \
      $out/share/icons/hicolor/scalable/apps/omarchy-game-vibes.svg
    substituteInPlace $out/share/icons/hicolor/scalable/apps/omarchy-game-vibes.svg \
      ${lib.concatStringsSep " " (
        lib.mapAttrsToList (k: v: "--replace-fail '{{ ${k} }}' '${v}'") iconColors
      )}

    install -Dm644 LICENSE $out/share/licenses/game-vibes/LICENSE

    runHook postInstall
  '';

  meta = {
    description = "Game Vibes do Omarchy: jogos em three.js e o Studio para criá-los com agentes";
    homepage = "https://github.com/omacom/omarchy";
    license = lib.licenses.mit;
    mainProgram = "omarchy-games-vibes-launch";
    platforms = lib.platforms.linux;
  };
}
