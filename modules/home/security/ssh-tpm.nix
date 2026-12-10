# Chaves SSH guardadas no TPM (my.sshTpm.enable), pelo ssh-tpm-agent
# (github.com/Foxboron/ssh-tpm-agent, services.ssh-tpm-agent do home-manager).
#
# A chave privada é criada dentro do TPM e nunca sai dele: o arquivo
# ~/.ssh/<nome>.tpm só guarda o blob cifrado pela chave raiz do TPM, que só
# este TPM abre. Não dá para copiá-la para outra máquina nem extraí-la, e um
# "Clear TPM" no firmware a perde para sempre: mantenha outra chave cadastrada
# nos servidores (ex.: a residente da YubiKey).
#
#   ssh-tpm-keygen -C "$USER@$(hostname)"        # ~/.ssh/id_ecdsa.tpm e .pub
#   ssh-tpm-add ~/.ssh/id_ecdsa.tpm              # carrega sem reiniciar o agente
#   ssh-tpm-keygen --import ~/.ssh/id_ed25519    # leva uma chave existente (só RSA/ECDSA)
#
# O agente carrega sozinho todo ~/.ssh/*.tpm quando sobe (por socket, no
# primeiro uso). Uma chave com senha (-N) a pede pelo SSH_ASKPASS da Noctalia
# (security/secret-prompts.nix) e a guarda em cache; o TPM limita as
# tentativas erradas (proteção contra dicionário).
#
# O SSH_AUTH_SOCK passa a ser o do ssh-tpm-agent, nos shells (sshAuthSock do
# home-manager) e no environment.d do systemd --user, como o Bitwarden faz com
# o dele. Por isso a opção não convive com my.bitwarden.enable: o agente só
# repassaria ao do Bitwarden um socket aberto ao subir, e cai se o Bitwarden
# ainda não estiver aberto (assertion abaixo).
#
# O usuário entra no grupo tss (security/tpm2.nix) para acessar /dev/tpmrm0;
# vale a partir do login seguinte.
{
  flake.modules.homeManager.ssh-tpm =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    let
      cfg = config.my.sshTpm;
    in
    {
      options.my.sshTpm.enable = lib.mkEnableOption "chaves SSH guardadas no TPM (ssh-tpm-agent)";

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !config.my.bitwarden.enable;
            message = ''
              my.sshTpm.enable e my.bitwarden.enable querem o SSH_AUTH_SOCK ao mesmo
              tempo: o agente SSH passaria a ser o do TPM e o do Bitwarden ficaria de
              fora. Desligue um dos dois para ${config.home.username}.
            '';
          }
          {
            # O home-manager só confere isto no modo módulo NixOS; aqui vale também
            # para os perfis standalone (osConfig é o host nos dois modos).
            assertion = osConfig.security.tpm2.enable or false;
            message = "my.sshTpm.enable precisa do TPM2 no host (security/tpm2.nix).";
          }
        ];

        services.ssh-tpm-agent.enable = true;

        # O agente lê o SSH_ASKPASS do próprio ambiente: o do sistema
        # (programs.ssh.askPassword) só chega aos shells. WAYLAND_DISPLAY vem do
        # Umbriel, que o importa para o systemd --user.
        systemd.user.services.ssh-tpm-agent.Service.Environment = [
          "SSH_ASKPASS=${osConfig.programs.ssh.askPassword}"
          "SSH_ASKPASS_REQUIRE=prefer"
        ];

        # Sessão gráfica e serviços do usuário (environment.d), antes de qualquer
        # shell; os shells recebem o mesmo valor do sshAuthSock.
        systemd.user.sessionVariables.SSH_AUTH_SOCK = "\${XDG_RUNTIME_DIR}/ssh-tpm-agent.sock";
      };
    };
}
