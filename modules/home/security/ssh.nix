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
# Askpass do agente: o mesmo painel da Noctalia dos shells
# (security/secret-prompts.nix). O agente só pergunta algo pelas chaves que
# guarda: a confirmação das adicionadas com `ssh-add -c` (o "Require user
# confirmation" do KeePassXC) e, nas FIDO, o aviso de toque e o PIN das
# criadas com verify-required.
#
# Chaves SSH residentes da YubiKey, de dois jeitos:
#  - Sem agente (o padrão): instaladas em Configurações > Segurança da
#    Noctalia, que escreve ~/.ssh/config.d/<host>.conf para os hosts git
#    (IdentitiesOnly, IdentityAgent none, reuso de conexão opcional). O ssh
#    pede o PIN e o toque a cada conexão.
#  - No agente, sob demanda: `ssh-add -K` carrega as residentes (o PIN,
#    pelo painel) e cada uso pede o toque, avisado pelo painel. Nas chaves
#    criadas com verify-required, o agente pede o PIN de novo a cada uso, e o
#    aviso de toque vem no próprio pedido de PIN (o OpenSSH não mostra outro
#    depois). Serve ao encaminhamento do agente e a programas sem terminal;
#    `ssh-add -D` as tira. Não é automático: exige a YubiKey e o PIN no login.
#    Os hosts com IdentityAgent none continuam sem agente.
#
# Override local: ~/.ssh/config.d/*.conf, incluído ANTES dos blocos gerados
# (no ssh, vale o primeiro valor encontrado para cada opção).
{
  flake.modules.homeManager.ssh =
    { config, osConfig, ... }:
    {
      services.ssh-agent = {
        enable = true;
        askpassword = {
          enable = true;
          program = osConfig.programs.ssh.askPassword;
        };
      };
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
