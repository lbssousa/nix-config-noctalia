# Cliente SSH e ssh-agent de todos os usuários. As chaves do cofre do
# KeePassXC entram no agente quando o cofre é aberto e saem quando ele é
# travado (integração SSHAgent, home/security/keepassxc.nix). O ssh não
# adiciona chaves ao agente por conta própria.
#
# Com my.sshTpm.enable (home/security/ssh-tpm.nix), o SSH_AUTH_SOCK passa a
# ser o do ssh-tpm-agent, que oferece as chaves do TPM e repassa a este
# ssh-agent a busca das demais (as do KeePassXC).
#
# SSH_AUTH_SOCK nos shells (pelo módulo do agente) e no environment.d do
# systemd --user: o Umbriel, a Noctalia, o KeePassXC e tudo o que eles abrem o
# herdam.
#
# Sem ControlMaster no sistema instalado: ele fica só na config SSH da
# instalação (scripts/import-ssh-yubikey.sh, usada pelo install.sh).
#
# Chaves SSH residentes da YubiKey: instaladas à mão em Configurações >
# Segurança da Noctalia, que também escreve ~/.ssh/config.d/<host>.conf para os
# hosts git (IdentitiesOnly, sem agente, reuso de conexão opcional).
#
# Override local: ~/.ssh/config.d/*.conf, incluído ANTES dos blocos gerados
# (no ssh, vale o primeiro valor encontrado para cada opção).
{
  flake.modules.homeManager.ssh =
    { config, ... }:
    {
      services.ssh-agent.enable = true;
      systemd.user.sessionVariables.SSH_AUTH_SOCK = "\${XDG_RUNTIME_DIR}/${config.services.ssh-agent.socket}";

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
