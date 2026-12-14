# Ditado por voz com o Voxtype (voxtype.io), como no Omarchy: processado neste
# computador, sem conta nem licença, e digitado na janela em foco.
#
#  - atalhos no Umbriel (umbriel.nix): Alt+Espaço ou Super+Ctrl+X começa e
#    termina; segurar o Ctrl direito grava enquanto estiver apertado;
#  - microfone na barra e nível do som ao gravar: plugin gabedunn/voxtype
#    (noctalia.nix).
#
# Diferenças do default/voxtype/config.toml do Omarchy: ele dita em inglês
# (base.en); aqui é português, com o modelo multilíngue "small" (quantizado:
# 190 MB em vez de 490). Os modelos vêm do Nix store, um para todas as contas,
# em vez de um download por usuário.
#
# Medido no barbudus, 10 s de fala em português (voz sintética), na GPU Intel:
# 3 s com small-q5_1 e context_window_optimization (7 s sem ela), contra 57 s só
# na CPU. O base, do Omarchy, erra demais em português; o large-v3-turbo-q5_0
# acerta tudo, mas leva 33 s.
#
# Cada conta muda o que quiser em services.voxtype.settings. Para alternar entre
# idiomas: whisper.language = [ "pt" "en" ].
{
  flake.modules.homeManager.voxtype =
    { lib, pkgs, ... }:
    let
      whisperModel = pkgs.fetchurl {
        url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin";
        hash = "sha256-roXkqTXXpWe9EC/lWvwWu1lb22GOEbL8dZG8CBIEEbs=";
      };
      vadModel = pkgs.fetchurl {
        url = "https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v6.2.0.bin";
        hash = "sha256-KqJpt4XutTqCmDogUB3ffB2cSOM6tjpBORrGyff7aYc=";
      };
    in
    {
      services.voxtype = {
        enable = lib.mkDefault true;
        # Transcreve na GPU, como no Omarchy (voxtype setup gpu).
        package = lib.mkDefault pkgs.voxtype-vulkan;
        settings = {
          # Lido por `voxtype record toggle`, `voxtype status` e o plugin.
          state_file = "auto";
          # Os atalhos são do Umbriel.
          hotkey.enabled = false;
          # O nível do som é desenhado pelo plugin da Noctalia.
          osd.enabled = false;

          audio = {
            device = lib.mkDefault "default";
            max_duration_secs = lib.mkDefault 60;
            # Pausa a música durante a gravação.
            pause_media = lib.mkDefault true;
          };

          whisper = {
            model = lib.mkDefault "${whisperModel}";
            language = lib.mkDefault "pt";
            translate = lib.mkDefault false;
            # Falas curtas com uma janela menor. Só para os modelos pequenos: o
            # large-v3-turbo repete o texto com ela.
            context_window_optimization = lib.mkDefault true;
            # Carrega o modelo num processo à parte ao começar a gravar, que
            # termina depois de transcrever: libera a memória (com várias contas
            # abertas, cada uma teria o seu modelo na RAM) e deixa a NVIDIA do
            # barbudus voltar a dormir.
            gpu_isolation = lib.mkDefault true;
          };

          # Descarta gravações sem fala (um toque sem querer no Ctrl direito):
          # com silêncio, o Whisper inventa frases.
          vad = {
            enabled = lib.mkDefault true;
            backend = lib.mkDefault "whisper";
            model = lib.mkDefault "${vadModel}";
          };

          output = {
            mode = lib.mkDefault "type";
            fallback_to_clipboard = lib.mkDefault true;
            type_delay_ms = lib.mkDefault 1;
            notification = {
              on_recording_start = lib.mkDefault false;
              on_recording_stop = lib.mkDefault false;
              on_transcription = lib.mkDefault false;
            };
          };
        };
      };
    };
}
