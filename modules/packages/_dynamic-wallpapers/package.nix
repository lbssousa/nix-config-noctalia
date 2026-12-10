# Wallpapers dinâmicos do GNOME (troca por horário do dia), do repositório
# Chillsmeit/linux-dynamic-wallpapers. Ele é um fork de
# saint-13/Linux_Dynamic_Wallpapers que traz todos os conjuntos de lá (o
# Blobs com a segunda imagem corrigida) e mais 40.
#
# Cada conjunto vira $out/share/backgrounds/dynamic/<Nome>/ com as imagens e
# um .schedule.json (gnome-xml-to-schedule.py) que o
# noctalia-dynamic-wallpaper segue. Nomes com espaço ganham hífen, e SVG vira
# PNG.
#
# `sets`: lista de nomes (como no repositório) para instalar só esses; null
# instala todos (~1,6 GB). O repositório não tem licença: fica só no store
# local, fora de caches públicos (allowSubstitutes = false).
{
  lib,
  fetchFromGitHub,
  librsvg,
  python3,
  runCommand,
  sets ? null,
}:
let
  src = fetchFromGitHub {
    owner = "Chillsmeit";
    repo = "linux-dynamic-wallpapers";
    rev = "20c77b3e10923def967bc29ebf958f7f885d67eb";
    sparseCheckout = [ "dynamic-wallpapers" ];
    hash = "sha256-ca++mo1pSC7uK7PGlVvRbi2+J+H19pUaAuF0zh/Sfss=";
  };
in
runCommand "dynamic-wallpapers-2024-08-06"
  {
    nativeBuildInputs = [
      librsvg
      python3
    ];
    selected = if sets == null then "" else lib.concatStringsSep "\n" sets;
    allowSubstitutes = false;
    preferLocalBuild = true;
    passthru = { inherit src; };
    meta = {
      description = "Wallpapers dinâmicos do GNOME (por horário do dia)";
      homepage = "https://github.com/Chillsmeit/linux-dynamic-wallpapers";
      license = lib.licenses.unfreeRedistributable;
      platforms = lib.platforms.all;
    };
  }
  ''
    root=${src}/dynamic-wallpapers
    out_dir=$out/share/backgrounds/dynamic
    mkdir -p "$out_dir"

    if [ -n "$selected" ]; then
      mapfile -t names <<<"$selected"
    else
      names=()
      for xml in "$root"/*.xml; do
        n=''${xml##*/}
        names+=("''${n%.xml}")
      done
    fi

    for name in "''${names[@]}"; do
      if [ ! -f "$root/$name.xml" ] || [ ! -d "$root/$name" ]; then
        echo "conjunto desconhecido: $name" >&2
        exit 1
      fi
      dest="$out_dir/''${name// /-}"
      mkdir -p "$dest"
      cp -r --reflink=auto "$root/$name"/. "$dest"/
      chmod -R u+w "$dest"
      # A Noctalia não abre SVG (Blobs, BlobsAnimated, Drool): PNG em 4K. A
      # agenda acha o PNG pelo nome sem extensão.
      for svg in "$dest"/*.svg; do
        [ -e "$svg" ] || continue
        rsvg-convert --width=3840 --keep-aspect-ratio -o "''${svg%.svg}.png" "$svg"
        rm "$svg"
      done
      python3 ${./gnome-xml-to-schedule.py} "$root/$name.xml" "$dest" "$dest/.schedule.json"
    done
  ''
