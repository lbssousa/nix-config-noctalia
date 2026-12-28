# Cliente SSH de todos os usuários, sem ssh-agent próprio: o agente é o do
# Bitwarden (SSH_AUTH_SOCK em home/security/bitwarden.nix), que só oferece as
# chaves do cofre e não aceita `ssh-add`. O ssh não adiciona chaves ao agente
# por conta própria.
#
# Com my.sshTpm.enable (home/security/ssh-tpm.nix), o SSH_AUTH_SOCK passa a
# ser o do ssh-tpm-agent, que oferece as chaves do TPM e repassa ao Bitwarden a
# busca das demais.
#
# Sem ControlMaster no sistema instalado: ele fica só na config SSH da
# instalação (scripts/import-ssh-yubikey.sh, usada pelo install.sh).
#
# Chaves SSH residentes da YubiKey: instaladas em Configurações > Segurança da
# Noctalia, que escreve ~/.ssh/config.d/<host>.conf para os hosts git. Deixe-as
# sem agente (o padrão; IdentityAgent none): o ssh usa a cópia em ~/.ssh e pede
# o PIN e o toque a cada conexão. As opções que carregam a chave no agente não
# funcionam com o do Bitwarden.
#
# Override local: ~/.ssh/config.d/*.conf, incluído ANTES dos blocos gerados
# (no ssh, vale o primeiro valor encontrado para cada opção).
{
  flake.modules.homeManager.ssh = {
    services.ssh-agent.enable = false;

    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      includes = [ "~/.ssh/config.d/*.conf" ];
      settings."*" = {
        AddKeysToAgent = "no";
        ServerAliveInterval = 60;
        ServerAliveCountMax = 3;
      };
    };

    home.file.".ssh/config.d/.keep".text = "";
  };
}
