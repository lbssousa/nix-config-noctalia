"""chrome-webapps: abre os PWAs do Chrome instalados pela política.

  chrome-webapps launch <id>  abre o PWA (ou, se ainda não estiver instalado,
                              o site numa janela de app)
  chrome-webapps list         web apps declarados e o app id de cada um
  chrome-webapps hide         oculta do menu os PWAs da política nos outros
                              perfis (a política vale para todos, e o Chrome
                              não deixa desinstalá-los); com "hideMain",
                              também no principal

Os PWAs vêm da política WebAppInstallForceList (nixos/desktop/chrome.nix). O
app id que o Chrome dá a cada um sai do manifest do site (que muda com o
login: antes dele, Fotos e Contatos são só atalhos), então não é fixo: fica
no registro de web apps do perfil (a LevelDB em "Sync Data"), junto da URL de
instalação. O id achado fica em cache enquanto o lançador do PWA existir.

A configuração (Chrome, perfil e web apps) vem do JSON em
$CHROME_WEBAPPS_CONFIG, gerado pelo home-manager.
"""
import json
import os
import shutil
import sys
import tempfile

import plyvel

CONFIG = json.load(open(os.environ["CHROME_WEBAPPS_CONFIG"]))
HOME = os.path.expanduser("~")


def xdg(var, default):
    return os.environ.get(var) or os.path.join(HOME, default)


PROFILE = CONFIG["profile"]
APPS_DIR = os.path.join(xdg("XDG_DATA_HOME", ".local/share"), "applications")
CACHE = os.path.join(xdg("XDG_CACHE_HOME", ".cache"), "chrome-webapps.json")
# Chave de cada web app no registro: o prefixo e o app id (32 letras a-p).
PREFIX = b"web_apps-dt-"
APP_ID_LEN = 32


def log(msg):
    print(f"chrome-webapps: {msg}", file=sys.stderr)


def launcher(app_id, profile=PROFILE):
    """O lançador que o Chrome cria em ~/.local/share/applications."""
    return os.path.join(APPS_DIR, f"chrome-{app_id}-{profile.replace(' ', '_')}.desktop")


def installed(app_id, profile=PROFILE):
    return os.path.exists(launcher(app_id, profile))


def registry(profile=PROFILE):
    """app id → registro (protobuf) de cada web app do perfil.

    O Chrome mantém a LevelDB travada enquanto roda: lê uma cópia.
    """
    path = os.path.join(CONFIG["userDataDir"], profile, "Sync Data", "LevelDB")
    if not os.path.isdir(path):
        return {}
    with tempfile.TemporaryDirectory(prefix="chrome-webapps-") as tmp:
        copy = os.path.join(tmp, "db")
        shutil.copytree(path, copy, ignore=shutil.ignore_patterns("LOCK"))
        db = plyvel.DB(copy)
        try:
            return {key[len(PREFIX):].decode(): value
                    for key, value in db.iterator(prefix=PREFIX)
                    if len(key) == len(PREFIX) + APP_ID_LEN}
        finally:
            db.close()


def matches(url, apps, profile=PROFILE):
    """Os app ids dos PWAs instalados por `url` no perfil, do registro maior
    (o que tem o manifest) para o menor."""

    # A URL de instalação fica no registro como string do protobuf, com o
    # tamanho (varint) logo antes. Pode haver mais de um: o atalho de antes do
    # login e o PWA de verdade, até o Chrome tirar o atalho.
    raw = url.encode()
    size, n = bytearray(), len(raw)
    while True:
        size.append((n & 0x7F) | (0x80 if n > 0x7F else 0))
        n >>= 7
        if not n:
            break
    needle = bytes(size) + raw
    found = sorted(((len(v), a) for a, v in apps.items() if needle in v and installed(a, profile)),
                   reverse=True)
    return [a for _, a in found]


def find(url, apps):
    """O app id do PWA instalado por `url` no perfil principal."""
    found = matches(url, apps)
    return found[0] if found else None


def other_profiles():
    """Os outros perfis do diretório de dados (os que têm registro de web apps)."""
    try:
        entries = os.listdir(CONFIG["userDataDir"])
    except OSError:
        return []
    return [e for e in entries if e != PROFILE and os.path.isdir(
        os.path.join(CONFIG["userDataDir"], e, "Sync Data", "LevelDB"))]


def hide():
    """NoDisplay=true nos lançadores dos PWAs da política dos outros perfis.

    Com "hideMain" (os web apps do usuário são os do Firefox), também nos do
    perfil principal, que apareceriam repetidos no menu.

    Só grava o que muda: o path unit que chama isto olha o mesmo diretório.
    """
    for profile in other_profiles() + ([PROFILE] if CONFIG["hideMain"] else []):
        apps = registry(profile)
        for app in CONFIG["webapps"].values():
            for app_id in matches(app["url"], apps, profile):
                path = launcher(app_id, profile)
                with open(path) as f:
                    lines = f.read().splitlines()
                if "NoDisplay=true" in lines:
                    continue
                lines = [line for line in lines if not line.startswith("NoDisplay=")]
                # Logo depois do cabeçalho [Desktop Entry], antes das ações.
                at = lines.index("[Desktop Entry]") + 1 if "[Desktop Entry]" in lines else 0
                lines.insert(at, "NoDisplay=true")
                tmp = path + ".chrome-webapps"
                with open(tmp, "w") as f:
                    f.write("\n".join(lines) + "\n")
                os.replace(tmp, path)
                log(f"oculto: {os.path.basename(path)}")


def read_cache():
    try:
        with open(CACHE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def resolve(ids):
    """app id de cada web app de `ids` (None: não instalado)."""
    cache = read_cache()
    result = {i: cache.get(CONFIG["webapps"][i]["url"]) for i in ids}
    missing = [i for i, a in result.items() if not (a and installed(a))]
    if missing:
        apps = registry()
        for i in missing:
            result[i] = find(CONFIG["webapps"][i]["url"], apps)
        cache.update({CONFIG["webapps"][i]["url"]: a for i, a in result.items() if a})
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        with open(CACHE + ".tmp", "w") as f:
            json.dump(cache, f, indent=2, sort_keys=True)
        os.replace(CACHE + ".tmp", CACHE)
    return result


def launch(webapp):
    app_id = resolve([webapp])[webapp]
    chrome = CONFIG["chrome"]
    if app_id:
        args = [chrome, f"--profile-directory={PROFILE}", f"--app-id={app_id}"]
    else:
        # O Chrome instala os PWAs da política ao iniciar; até lá, o site numa
        # janela de app.
        log(f"{webapp}: PWA ainda não instalado; abrindo o site numa janela de app.")
        args = [chrome, f"--profile-directory={PROFILE}",
                f"--app={CONFIG['webapps'][webapp]['url']}"]
    os.execv(chrome, args)


def main():
    cmd, args = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ("", [])
    if cmd == "launch" and len(args) == 1 and args[0] in CONFIG["webapps"]:
        launch(args[0])
    elif cmd == "hide" and not args:
        hide()
    elif cmd == "list" and not args:
        for webapp, app_id in resolve(list(CONFIG["webapps"])).items():
            print(f"{webapp}\t{app_id or '(não instalado)'}\t{CONFIG['webapps'][webapp]['url']}")
    else:
        print(__doc__, file=sys.stderr)
        print(f"ids: {' '.join(CONFIG['webapps'])}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
