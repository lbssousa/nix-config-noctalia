#!/usr/bin/env python3
"""Converte temas do Omarchy em paletas da Noctalia (assets/palettes).

Uso, num sistema com o Omarchy instalado:
  scripts/import-omarchy-palettes.py [pasta-dos-temas] [pasta-de-saída]

Padrões: /usr/share/omarchy/themes e assets/palettes. As cores vêm de
`omarchy-theme-color --all`, que aplica as mesmas regras do Omarchy (aliases,
cores derivadas, modo). Cada tema vira "Omarchy <Nome>.json", no formato 2
das paletas da Noctalia, com o mapeamento:

  primary/hover          accent / green
  secondary, tertiary    bright_magenta, green
  error                  red
  surface, container     background, lighter_background
  on_surface, variant    bright_foreground, foreground
  outline_variant        muted
  shadow                 darker_background
  on_*                   background (como o Omarchy põe texto sobre o accent)
  terminal               o mesmo do alacritty.toml.tpl do Omarchy

O tema do Omarchy tem um modo só (claro ou escuro): a paleta não muda com o
modo da Noctalia.

Ficam de fora os temas que a Noctalia já tem, embutidos ou na comunidade
(SKIP).
"""

import json
import subprocess
import sys
from pathlib import Path

SKIP = {
    # embutidas
    "catppuccin": "Catppuccin (embutida, Mocha)",
    "catppuccin-latte": "Catppuccin (embutida, modo claro Latte)",
    "gruvbox": "Gruvbox (embutida)",
    "kanagawa": "Kanagawa (embutida)",
    "nord": "Nord (embutida)",
    "rose-pine": "Rosé Pine (embutida, modo claro Dawn)",
    "tokyo-night": "Tokyo-Night (embutida)",
    # comunidade
    "everforest": "Everforest (comunidade)",
    "flexoki-light": "Flexoki (comunidade)",
    "miasma": "Miasma (comunidade)",
}

# Nomes com grafia própria; os demais: palavras capitalizadas.
TITLES = {"retro-82": "Retro-82"}


def title(slug):
    return "Omarchy " + TITLES.get(slug, " ".join(w.capitalize() for w in slug.split("-")))


def resolve(colors_toml):
    out = subprocess.run(
        ["omarchy-theme-color", "--file", str(colors_toml), "--all"],
        check=True, capture_output=True, text=True,
    ).stdout
    return dict(line.split("\t", 1) for line in out.splitlines() if "\t" in line)


def palette(c):
    on = c["background"]
    mode = {
        "primary": c["accent"],
        "on_primary": on,
        "secondary": c["bright_magenta"],
        "on_secondary": on,
        "tertiary": c["green"],
        "on_tertiary": on,
        "error": c["red"],
        "on_error": on,
        "surface": c["background"],
        "on_surface": c["bright_foreground"],
        "surface_container": c["lighter_background"],
        "on_surface_variant": c["foreground"],
        "outline_variant": c["muted"],
        "shadow": c["darker_background"],
        "hover": c["green"],
        "on_hover": on,
        "terminal": {
            "normal": {
                "black": c["background"],
                "red": c["red"],
                "green": c["green"],
                "yellow": c["yellow"],
                "blue": c["blue"],
                "magenta": c["magenta"],
                "cyan": c["cyan"],
                "white": c["foreground"],
            },
            "bright": {
                "black": c["muted"],
                "red": c["bright_red"],
                "green": c["bright_green"],
                "yellow": c["bright_yellow"],
                "blue": c["bright_blue"],
                "magenta": c["bright_magenta"],
                "cyan": c["bright_cyan"],
                "white": c["bright_foreground"],
            },
            "foreground": c["foreground"],
            "background": c["background"],
            "cursor": c["bright_foreground"],
            "cursor_text": c["background"],
            "selection_fg": c["selection_foreground"],
            "selection_bg": c["selection_background"],
        },
    }
    for key, value in list(mode.items()) + list(mode["terminal"]["normal"].items()):
        if isinstance(value, str) and not (value.startswith("#") and len(value) == 7):
            raise ValueError(f"{key}: cor inválida {value!r}")
    return {"version": 2, "dark": mode, "light": mode}


def main(themes=Path("/usr/share/omarchy/themes"), dest=Path("assets/palettes")):
    themes, dest = Path(themes), Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    for old in dest.glob("Omarchy *.json"):
        old.unlink()
    for theme in sorted(p for p in themes.iterdir() if (p / "colors.toml").is_file()):
        if theme.name in SKIP:
            print(f"pulado: {theme.name} → {SKIP[theme.name]}")
            continue
        name = title(theme.name)
        with open(dest / f"{name}.json", "w", encoding="utf-8") as f:
            json.dump(palette(resolve(theme / "colors.toml")), f, indent=2)
            f.write("\n")
        print(f"importado: {theme.name} → {name}")


if __name__ == "__main__":
    main(*sys.argv[1:])
