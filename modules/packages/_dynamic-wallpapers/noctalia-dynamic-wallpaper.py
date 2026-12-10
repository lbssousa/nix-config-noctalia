"""Mantém wallpapers dinâmicos na Noctalia, que só conhece imagens fixas.

O wallpaper atual de cada monitor (e o padrão) diz o conjunto ativo; basta
escolher qualquer imagem do conjunto no painel de wallpapers:

  <Wallpapers>/<conjunto>/day|night/<imagem>
      par diurno/noturno: a imagem de mesmo nome na pasta do modo atual
      (claro → day, escuro → night). No bluefin, a do mês (MM-bluefin.jpg).
  <Wallpapers>/.../<conjunto>/<imagem> com .schedule.json na pasta
      wallpaper do GNOME por horário do dia (gnome-xml-to-schedule.py).

Imagens fora desses formatos são fixas e ficam como estão.

Ambiente: NOCTALIA (o binário), WALLPAPERS_DIR e, nos hooks,
NOCTALIA_THEME_MODE.
"""

import fcntl
import json
import os
import subprocess
from datetime import datetime
from pathlib import Path

NOCTALIA = os.environ["NOCTALIA"]
ROOT = Path(os.environ["WALLPAPERS_DIR"])
MONTHLY = {"bluefin": "{month}-bluefin.jpg"}


def msg(*args):
    try:
        r = subprocess.run([NOCTALIA, "msg", *args], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    out = r.stdout.strip()
    if r.returncode != 0 or out.startswith("error"):
        return None
    return out


def period():
    mode = os.environ.get("NOCTALIA_THEME_MODE") or msg("theme-mode-get") or ""
    return "day" if mode.strip() == "light" else "night"


def relative_to_root(path):
    for p in (path, Path(os.path.realpath(path))):
        for root in (ROOT, Path(os.path.realpath(ROOT))):
            try:
                return p.relative_to(root)
            except ValueError:
                pass
    return None


def scheduled(folder, schedule_file, now):
    with open(schedule_file, encoding="utf-8") as f:
        sched = json.load(f)
    start = datetime.fromisoformat(sched["start"])
    offset = (now - start).total_seconds() % sched["cycle"]
    for slot in sched["slots"]:
        if offset < slot["duration"]:
            if "file" in slot:
                return folder / slot["file"]
            # Transição (no GNOME, uma fusão): a origem na primeira metade.
            return folder / (slot["from"] if offset < slot["duration"] / 2 else slot["to"])
        offset -= slot["duration"]
    return None


def target_for(current, now, mode_period):
    path = Path(current)
    rel = relative_to_root(path)
    if rel is None or len(rel.parts) < 2:
        return None

    parts = rel.parts
    if len(parts) >= 3 and parts[-2] in ("day", "night"):
        pair = ROOT.joinpath(*parts[:-2])
        name = parts[-1]
        if parts[0] in MONTHLY:
            name = MONTHLY[parts[0]].format(month=now.strftime("%m"))
        candidate = pair / mode_period / name
        return candidate if candidate.is_file() else None

    folder = ROOT.joinpath(*parts[:-1])
    schedule = folder / ".schedule.json"
    if schedule.is_file():
        candidate = scheduled(folder, schedule, now)
        return candidate if candidate is not None and candidate.is_file() else None
    return None


def connectors():
    found = []
    for status in sorted(Path("/sys/class/drm").glob("card*-*/status")):
        try:
            if status.read_text().strip() != "connected":
                continue
        except OSError:
            continue
        found.append(status.parent.name.split("-", 1)[1])
    return found


def sync():
    now = datetime.now()
    mode_period = None
    # O padrão e, por cima, cada monitor conectado: um wallpaper por monitor
    # ([wallpaper.monitors.<conector>] no estado da Noctalia) vence o padrão.
    for target in [[]] + [[c] for c in connectors()]:
        current = msg("wallpaper-get", *target)
        if not current or current.startswith("color:"):
            continue
        if mode_period is None:
            mode_period = period()
        wanted = target_for(current, now, mode_period)
        if wanted is not None and str(wanted) != current:
            msg("wallpaper-set", *target, str(wanted))


def main():
    # Hooks (início, modo, wallpaper_changed) e o timer podem coincidir, e o
    # próprio wallpaper-set dispara wallpaper_changed: uma execução por vez
    # (a seguinte já encontra a imagem certa e não muda nada).
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    with open(Path(runtime) / "noctalia-dynamic-wallpaper.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        sync()


if __name__ == "__main__":
    main()
