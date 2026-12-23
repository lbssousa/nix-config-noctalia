"""chrome-webapps: abre os PWAs do Chrome instalados pela política.

  chrome-webapps launch <id>  abre o PWA (ou, se ainda não estiver instalado,
                              o site numa janela de app)
  chrome-webapps list         web apps declarados e o app id de cada um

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
PROFILE_DIR = os.path.join(CONFIG["userDataDir"], PROFILE)
REGISTRY = os.path.join(PROFILE_DIR, "Sync Data", "LevelDB")
APPS_DIR = os.path.join(xdg("XDG_DATA_HOME", ".local/share"), "applications")
CACHE = os.path.join(xdg("XDG_CACHE_HOME", ".cache"), "chrome-webapps.json")
# Chave de cada web app no registro: o prefixo e o app id (32 letras a-p).
PREFIX = b"web_apps-dt-"
APP_ID_LEN = 32


def log(msg):
    print(f"chrome-webapps: {msg}", file=sys.stderr)


def installed(app_id):
    """O PWA tem o lançador que o Chrome cria em ~/.local/share/applications."""
    return os.path.exists(os.path.join(APPS_DIR, f"chrome-{app_id}-{PROFILE}.desktop"))


def registry():
    """app id → registro (protobuf) de cada web app do perfil.

    O Chrome mantém a LevelDB travada enquanto roda: lê uma cópia.
    """
    if not os.path.isdir(REGISTRY):
        return {}
    with tempfile.TemporaryDirectory(prefix="chrome-webapps-") as tmp:
        copy = os.path.join(tmp, "db")
        shutil.copytree(REGISTRY, copy, ignore=shutil.ignore_patterns("LOCK"))
        db = plyvel.DB(copy)
        try:
            return {key[len(PREFIX):].decode(): value
                    for key, value in db.iterator(prefix=PREFIX)
                    if len(key) == len(PREFIX) + APP_ID_LEN}
        finally:
            db.close()


def find(url, apps):
    """O app id do PWA instalado por `url`.

    A URL de instalação fica no registro como string do protobuf, com o
    tamanho (varint) logo antes. Se houver mais de um (o atalho de antes do
    login e o PWA de verdade, até o Chrome tirar o atalho), vale o de registro
    maior, o que tem o manifest.
    """
    raw = url.encode()
    size, n = bytearray(), len(raw)
    while True:
        size.append((n & 0x7F) | (0x80 if n > 0x7F else 0))
        n >>= 7
        if not n:
            break
    needle = bytes(size) + raw
    found = sorted(((len(v), a) for a, v in apps.items() if needle in v and installed(a)),
                   reverse=True)
    return found[0][1] if found else None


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
    elif cmd == "list" and not args:
        for webapp, app_id in resolve(list(CONFIG["webapps"])).items():
            print(f"{webapp}\t{app_id or '(não instalado)'}\t{CONFIG['webapps'][webapp]['url']}")
    else:
        print(__doc__, file=sys.stderr)
        print(f"ids: {' '.join(CONFIG['webapps'])}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
