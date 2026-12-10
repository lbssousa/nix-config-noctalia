"""Converte um wallpaper dinâmico do GNOME (XML com <starttime>, <static> e
<transition>) na agenda lida pelo noctalia-dynamic-wallpaper.

Uso: gnome-xml-to-schedule <conjunto.xml> <pasta-das-imagens> <saída.json>

As imagens são procuradas pelo nome do arquivo na pasta do conjunto (o XML
aponta para /usr/share/backgrounds/...), e, se a extensão não bater, pelo
nome sem ela. A agenda:

  {"start": "AAAA-MM-DDTHH:MM:SS",   # hora local, como no GNOME
   "cycle": <segundos de um ciclo>,
   "slots": [{"duration": s, "file": "a.jpg"},
             {"duration": s, "from": "a.jpg", "to": "b.jpg"}, ...]}
"""

import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def text(node, tag):
    child = node.find(tag)
    if child is None or child.text is None:
        raise ValueError(f"<{node.tag}> sem <{tag}>")
    return child.text.strip()


def main(xml_path, images_dir, out_path):
    images = Path(images_dir)
    root = ET.parse(xml_path).getroot()

    start = root.find("starttime")
    if start is None:
        raise ValueError("sem <starttime>")
    fields = [int(text(start, t)) for t in ("year", "month", "day", "hour", "minute", "second")]
    start_iso = "{:04d}-{:02d}-{:02d}T{:02d}:{:02d}:{:02d}".format(*fields)

    def image(path):
        name = Path(path).name
        if (images / name).is_file():
            return name
        # Extensão errada no XML (Earth: Earth-02.jpg é .png): mesmo nome.
        same_stem = [p.name for p in images.iterdir() if p.stem == Path(name).stem]
        if len(same_stem) == 1:
            return same_stem[0]
        raise ValueError(f"imagem {name} não encontrada em {images}")

    slots = []
    for node in root:
        if node.tag == "static":
            slots.append({"duration": float(text(node, "duration")), "file": image(text(node, "file"))})
        elif node.tag == "transition":
            slots.append({
                "duration": float(text(node, "duration")),
                "from": image(text(node, "from")),
                "to": image(text(node, "to")),
            })

    cycle = sum(s["duration"] for s in slots)
    if not slots or cycle <= 0:
        raise ValueError("agenda vazia")

    with open(out_path, "w", encoding="utf-8") as f:
        json.dump({"start": start_iso, "cycle": cycle, "slots": slots}, f, indent=1)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (ValueError, ET.ParseError) as e:
        sys.exit(f"{sys.argv[1]}: {e}")
