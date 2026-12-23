"""Mantém wallpapers dinâmicos na Noctalia, que só conhece imagens fixas.

O wallpaper atual de cada monitor (e o padrão) diz o conjunto ativo; basta
escolher qualquer imagem do conjunto no painel de wallpapers:

  <Wallpapers>/<conjunto>/day|night/<imagem>
      par diurno/noturno: a imagem de mesmo nome em day/ do nascer ao pôr
      do sol e em night/ no resto. No bluefin, a do mês (MM-bluefin.jpg).
  <Wallpapers>/.../<conjunto>/<imagem> com .schedule.json na pasta
      wallpaper do GNOME por horário do dia (gnome-xml-to-schedule.py).

Os dois seguem a mesma regra: um dia solar. As agendas do GNOME supõem o sol
nascendo às 06:00 e se pondo às 18:00 (o par day/night é a agenda mais
simples: day das 06:00 às 18:00, night das 18:00 às 06:00), e o horário
real é esticado para elas: do nascer ao pôr do sol de hoje no lugar das
06:00–18:00, e a noite, entre um pôr e o nascer seguinte, no das 18:00–06:00.
Nascer e pôr do sol vêm da localização da Noctalia (location.json no cache
dela, a mesma do modo automático claro/escuro e da luz noturna); sem ela, ou
em dias sem nascer ou pôr do sol (perto dos polos), vale o relógio.
Agendas com ciclo diferente de um dia (animações) seguem sempre o relógio.

Imagens fora desses formatos são fixas e ficam como estão.

Ambiente: NOCTALIA (o binário) e WALLPAPERS_DIR.
"""

import fcntl
import json
import math
import os
import subprocess
from datetime import datetime, time, timedelta, timezone
from pathlib import Path

NOCTALIA = os.environ["NOCTALIA"]
ROOT = Path(os.environ["WALLPAPERS_DIR"])
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
LOCATION = CACHE / "noctalia" / "location.json"
MONTHLY = {"bluefin": "{month}-bluefin.jpg"}

DAY = timedelta(days=1)
NOMINAL_SUNRISE = timedelta(hours=6)
NOMINAL_SUNSET = timedelta(hours=18)


def msg(*args):
    try:
        r = subprocess.run([NOCTALIA, "msg", *args], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    out = r.stdout.strip()
    if r.returncode != 0 or out.startswith("error"):
        return None
    return out


def location():
    try:
        with open(LOCATION, encoding="utf-8") as f:
            loc = json.load(f)
        return float(loc["latitude"]), float(loc["longitude"])
    except (OSError, ValueError, KeyError, TypeError):
        return None


def sun_event(day, lat, lon, rising):
    """Nascer (rising) ou pôr do sol do dia, em hora local; None se não há.

    Algoritmo do Almanac for Computers (US Naval Observatory, 1990), com o
    zênite oficial (90°50'): erro de um ou dois minutos, que aqui não pesa.
    """
    rad, deg = math.radians, math.degrees
    lng_hour = lon / 15
    t = day.timetuple().tm_yday + ((6 if rising else 18) - lng_hour) / 24
    m = 0.9856 * t - 3.289
    sun_lon = (m + 1.916 * math.sin(rad(m)) + 0.020 * math.sin(rad(2 * m)) + 282.634) % 360
    ra = deg(math.atan(0.91764 * math.tan(rad(sun_lon)))) % 360
    ra = (ra + (math.floor(sun_lon / 90) - math.floor(ra / 90)) * 90) / 15
    sin_dec = 0.39782 * math.sin(rad(sun_lon))
    cos_dec = math.cos(math.asin(sin_dec))
    cos_h = (math.cos(rad(90.833)) - sin_dec * math.sin(rad(lat))) / (cos_dec * math.cos(rad(lat)))
    if not -1 <= cos_h <= 1:
        return None
    h = (360 - deg(math.acos(cos_h)) if rising else deg(math.acos(cos_h))) / 15
    ut = (h + ra - 0.06571 * t - 6.622 - lng_hour) % 24
    event = datetime.combine(day, time(), timezone.utc) + timedelta(hours=ut)
    local = event.astimezone().replace(tzinfo=None)
    # O UT pode cair no dia vizinho: o evento é o do dia pedido.
    return local + (day - local.date())


def solar_clock(now):
    """O horário da agenda nominal (sol às 06:00 e às 18:00) para `now`."""
    loc = location()
    if loc is None:
        return now
    today = now.date()

    def events(day):
        return sun_event(day, *loc, True), sun_event(day, *loc, False)

    rise, set_ = events(today)
    if rise is None or set_ is None or not rise < set_:
        return now
    midnight = datetime.combine(today, time())
    if rise <= now < set_:
        frac = (now - rise) / (set_ - rise)
        nominal = NOMINAL_SUNRISE + frac * (NOMINAL_SUNSET - NOMINAL_SUNRISE)
    elif now >= set_:
        next_rise = events(today + DAY)[0]
        if next_rise is None:
            return now
        frac = (now - set_) / (next_rise - set_)
        nominal = NOMINAL_SUNSET + frac * (DAY - NOMINAL_SUNSET + NOMINAL_SUNRISE)
    else:
        prev_set = events(today - DAY)[1]
        if prev_set is None:
            return now
        frac = (now - prev_set) / (rise - prev_set)
        nominal = NOMINAL_SUNSET - DAY + frac * (DAY - NOMINAL_SUNSET + NOMINAL_SUNRISE)
    return midnight + nominal


def scheduled(folder, sched, now, solar_now):
    start = datetime.fromisoformat(sched["start"])
    clock = solar_now if sched["cycle"] == DAY.total_seconds() else now
    offset = (clock - start).total_seconds() % sched["cycle"]
    for slot in sched["slots"]:
        if offset < slot["duration"]:
            if "file" in slot:
                return folder / slot["file"]
            # Transição (no GNOME, uma fusão): a origem na primeira metade.
            return folder / (slot["from"] if offset < slot["duration"] / 2 else slot["to"])
        offset -= slot["duration"]
    return None


def pair_schedule(name):
    half = (NOMINAL_SUNSET - NOMINAL_SUNRISE).total_seconds()
    return {
        "start": (datetime(2000, 1, 1) + NOMINAL_SUNRISE).isoformat(),
        "cycle": DAY.total_seconds(),
        "slots": [
            {"duration": half, "file": f"day/{name}"},
            {"duration": DAY.total_seconds() - half, "file": f"night/{name}"},
        ],
    }


def relative_to_root(path):
    for p in (path, Path(os.path.realpath(path))):
        for root in (ROOT, Path(os.path.realpath(ROOT))):
            try:
                return p.relative_to(root)
            except ValueError:
                pass
    return None


def target_for(current, now, solar_now):
    path = Path(current)
    rel = relative_to_root(path)
    if rel is None or len(rel.parts) < 2:
        return None

    parts = rel.parts
    if len(parts) >= 3 and parts[-2] in ("day", "night"):
        folder = ROOT.joinpath(*parts[:-2])
        name = parts[-1]
        if parts[0] in MONTHLY:
            name = MONTHLY[parts[0]].format(month=now.strftime("%m"))
        sched = pair_schedule(name)
    else:
        folder = ROOT.joinpath(*parts[:-1])
        try:
            with open(folder / ".schedule.json", encoding="utf-8") as f:
                sched = json.load(f)
        except FileNotFoundError:
            return None
    candidate = scheduled(folder, sched, now, solar_now)
    return candidate if candidate is not None and candidate.is_file() else None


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
    solar_now = None
    # O padrão e, por cima, cada monitor conectado: um wallpaper por monitor
    # ([wallpaper.monitors.<conector>] no estado da Noctalia) vence o padrão.
    for target in [[]] + [[c] for c in connectors()]:
        current = msg("wallpaper-get", *target)
        if not current or current.startswith("color:"):
            continue
        if solar_now is None:
            solar_now = solar_clock(now)
        wanted = target_for(current, now, solar_now)
        if wanted is not None and str(wanted) != current:
            msg("wallpaper-set", *target, str(wanted))


def main():
    # Hooks (início, wallpaper_changed) e o timer podem coincidir, e o
    # próprio wallpaper-set dispara wallpaper_changed: uma execução por vez
    # (a seguinte já encontra a imagem certa e não muda nada).
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    with open(Path(runtime) / "noctalia-dynamic-wallpaper.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        sync()


if __name__ == "__main__":
    main()
