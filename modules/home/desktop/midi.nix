# Reprodutor de arquivos MIDI: o Audacious, cujo plugin AMIDI-Plug toca .mid
# pelo FluidSynth (os plugins já vêm no pacote do nixpkgs). É o único app
# instalado que declara audio/midi, então abre esses arquivos por padrão.
#
# O FluidSynth precisa de uma SoundFont, que o plugin não procura sozinho: sem
# ela, o arquivo toca em silêncio. A FluidR3 (soundfont-fluid) entra no perfil
# do usuário, e o caminho estável dela no perfil (não o do /nix/store, que o
# GC apaga) vai para ~/.config/audacious/config. O Audacious regrava esse
# arquivo ao sair, então a chave só é escrita na ativação, com o app fechado,
# e só quando está vazia ou aponta para um arquivo que não existe mais: uma
# SoundFont escolhida na interface (Configurações > Plugins > AMIDI-Plug)
# continua valendo.
{
  flake.modules.homeManager.midi =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      soundfont = "${config.home.profileDirectory}/share/soundfonts/FluidR3_GM2-2.sf2";

      setSoundfont = pkgs.writers.writePython3Bin "audacious-midi-soundfont" { } ''
        import configparser
        import os
        import sys

        path = os.path.join(
            os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"),
            "audacious", "config")
        ini = configparser.RawConfigParser(strict=False)
        ini.optionxform = str
        ini.read(path, encoding="utf-8")
        current = ini.get("amidiplug", "fsyn_soundfont_file", fallback="")
        if current and all(os.path.exists(f) for f in current.split(";")):
            sys.exit(0)
        if not ini.has_section("amidiplug"):
            ini.add_section("amidiplug")
        ini.set("amidiplug", "fsyn_soundfont_file", sys.argv[1])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + ".nix-tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            ini.write(f, space_around_delimiters=False)
        os.replace(tmp, path)
      '';
    in
    {
      home.packages = with pkgs; [
        audacious
        soundfont-fluid
      ];

      home.activation.audaciousMidiSoundfont = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if ! ${pkgs.procps}/bin/pgrep -u "$(id -u)" -x audacious >/dev/null; then
          run ${lib.getExe setSoundfont} ${lib.escapeShellArg soundfont}
        fi
      '';
    };
}
