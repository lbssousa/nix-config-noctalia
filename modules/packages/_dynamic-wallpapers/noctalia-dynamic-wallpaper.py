"""Mantém wallpapers dinâmicos na Noctalia, que só conhece imagens fixas.

O wallpaper atual de cada monitor (e o padrão) diz o conjunto ativo; basta
escolher qualquer imagem do conjunto no painel de wallpapers:

  <Wallpapers>/<conjunto>/day|night/<imagem>
      par diurno/noturno: a imagem de mesmo nome em day/ do nascer ao pôr
      do sol e em night/ no resto. No bluefin, a do mês (MM-bluefin.jpg).
  <Wallpapers>/.../<conjunto>/<imagem> com .schedule.json na pasta
      wallpaper do GNOME por horário do dia (gnome-xml-to-schedule.py).

Os dois seguem a mesma regra: um dia solar. Em cada agenda, a troca de imagem
mais próxima das 18:00 é o pôr do sol e a mais próxima das 06:00, o nascer
(o par day/night é a agenda mais simples: day das 06:00 às 18:00, night das
18:00 às 06:00), e o horário real é esticado para elas: do nascer ao pôr do
sol de hoje no lugar do dia da agenda, e a noite, entre um pôr e o nascer
seguinte, no da noite. Assim a imagem noturna entra no pôr do sol, junto com
o modo escuro automático da Noctalia (que também roda este script na troca,
e cujo modo vale nos minutos em volta dela).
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
# Até onde, antes ou depois do nascer e do pôr do sol, vale o modo da shell.
SNAP = timedelta(minutes=15)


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


def sun_events(now):
    """Nascer e pôr do sol em volta de `now`: (pôr de ontem, nascer, pôr,
    nascer de amanhã); None sem localização ou sem nascer e pôr hoje."""
    loc = location()
    if loc is None:
        return None
    today = now.date()
    rise, set_ = sun_event(today, *loc, True), sun_event(today, *loc, False)
    prev_set = sun_event(today - DAY, *loc, False)
    next_rise = sun_event(today + DAY, *loc, True)
    if None in (prev_set, rise, set_, next_rise) or not prev_set < rise < set_ < next_rise:
        return None
    return prev_set, rise, set_, next_rise


def follow_shell(now, sun, mode):
    """`now` ajustado ao modo claro/escuro resolvido pela Noctalia.

    No modo automático, a shell troca no nascer e no pôr do sol pelo cálculo
    dela, que pode diferir do daqui por alguns segundos: perto desses
    instantes, vale o lado em que a shell está (o hook theme_mode_changed
    roda este script logo depois da troca).
    """
    if mode not in ("light", "dark"):
        return now
    _, rise, set_, _ = sun
    for event, after in ((rise, "light"), (set_, "dark")):
        if event - SNAP <= now < event and mode == after:
            return event + timedelta(seconds=1)
        if event <= now < event + SNAP and mode != after:
            return event - timedelta(seconds=1)
    return now


def solar_clock(now, sun, rise_nom, set_nom):
    """O horário da agenda para `now`, com o nascer em `rise_nom` e o pôr do
    sol em `set_nom` (horas do dia na agenda)."""
    prev_set, rise, set_, next_rise = sun
    midnight = datetime.combine(now.date(), time())
    night = DAY - set_nom + rise_nom
    if rise <= now < set_:
        nominal = rise_nom + (now - rise) / (set_ - rise) * (set_nom - rise_nom)
    elif now >= set_:
        nominal = set_nom + (now - set_) / (next_rise - set_) * night
    else:
        nominal = set_nom - DAY + (now - prev_set) / (rise - prev_set) * night
    return midnight + nominal


def switches(sched):
    """Horas do dia (na agenda) em que a imagem mostrada muda."""
    start = datetime.fromisoformat(sched["start"])
    t = timedelta(hours=start.hour, minutes=start.minute, seconds=start.second)
    shown = []
    for slot in sched["slots"]:
        dur = timedelta(seconds=slot["duration"])
        if "file" in slot:
            shown.append((t, slot["file"]))
        else:
            # Transição: a imagem de destino entra na metade (como em scheduled).
            shown.append((t, slot["from"]))
            shown.append((t + dur / 2, slot["to"]))
        t += dur
    return [
        when % DAY
        for (when, file), (_, before) in zip(shown, shown[-1:] + shown[:-1])
        if file != before
    ]


def anchors(sched):
    """Nascer e pôr do sol da agenda: as trocas de imagem mais próximas das
    06:00 e das 18:00, que caem no nascer e no pôr do sol reais. Num par de
    imagens, são a troca para a noturna e a volta para a diurna."""

    def nearest(points, target):
        return min(points, key=lambda p: min(abs(p - target), DAY - abs(p - target)))

    points = switches(sched)
    if len(points) >= 2:
        set_nom = nearest(points, NOMINAL_SUNSET)
        rise_nom = nearest([p for p in points if p != set_nom], NOMINAL_SUNRISE)
        if rise_nom < set_nom:
            return rise_nom, set_nom
    return NOMINAL_SUNRISE, NOMINAL_SUNSET


def scheduled(folder, sched, now, sun):
    start = datetime.fromisoformat(sched["start"])
    clock = now
    if sched["cycle"] == DAY.total_seconds() and sun is not None:
        clock = solar_clock(now, sun, *anchors(sched))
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


def target_for(current, now, sun):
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
    candidate = scheduled(folder, sched, now, sun)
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


def shell_mode():
    """Modo resolvido da Noctalia, se ela o escolhe pelo horário (auto)."""
    configured = os.environ.get("NOCTALIA_THEME_MODE_CONFIGURED") or msg("config-get", "theme.mode")
    if configured is None or configured.strip("'\"") != "auto":
        return None
    return os.environ.get("NOCTALIA_THEME_MODE") or msg("theme-mode-get")


def sync():
    now = datetime.now()
    sun = False
    # O padrão e, por cima, cada monitor conectado: um wallpaper por monitor
    # ([wallpaper.monitors.<conector>] no estado da Noctalia) vence o padrão.
    for target in [[]] + [[c] for c in connectors()]:
        current = msg("wallpaper-get", *target)
        if not current or current.startswith("color:"):
            continue
        if sun is False:
            sun = sun_events(now)
            if sun is not None:
                now = follow_shell(now, sun, shell_mode())
        wanted = target_for(current, now, sun)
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
