# Usuário surubi. Overrides home-manager declarativos vão em `home`;
# ajustes locais (não versionados) ficam nos arquivos *.local / local.* do
# próprio usuário — ver README, "Camadas de configuração".
{
  my.users.surubi = {
    uid = 1001;
    # Home cifrado pelo systemd-homed (security/homed.nix), criado com a senha
    # provisória pelo homed-firstboot e trocada no primeiro login; o
    # home-manager é atualizado a cada login (home-manager-sync).
    standaloneHome = true;
    homed = true;
    home = { };
  };
}
