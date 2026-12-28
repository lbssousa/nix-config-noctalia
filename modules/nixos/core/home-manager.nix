# home-manager: todo usuário de config.my.users recebe todos os módulos HM
# (flake.modules.homeManager.*) e, por cima, o seu próprio módulo
# (my.users.<u>.home), que vence os valores lib.mkDefault da base. Features
# opcionais ficam atrás de opções my.<feature>.enable.
#
# Dois modos, por usuário (my.users.<u>.standaloneHome):
#   - módulo NixOS (padrão): o nixos-rebuild ativa o home-manager do usuário;
#   - standalone: o NixOS só avalia a configuração (mesmo pkgs, osConfig =
#     config do host) e a publica em homeConfigurations."<u>@<host>"; quem a
#     ativa é o próprio usuário, sem run0 (`just home switch`, alias hms).
#     No primeiro boot (instalação nova, sem perfil do home-manager), um
#     serviço do sistema faz a primeira ativação antes do greeter.
# Contas do systemd-homed (my.users.<u>.homed, security/homed.nix) são sempre
# standalone: o home só existe montado durante a sessão, e o serviço do modo
# módulo NixOS escreveria no ponto de montagem vazio a cada switch. Pelo mesmo
# motivo, ficam sem o serviço de primeira ativação (a receita de criação da
# conta a faz com o home aberto).
# my.homes reúne a configuração HM de todos, nos dois modos, para os módulos
# NixOS que consultam opções dos usuários (ex.: my.sshTpm.enable, em nixos/security/tpm2.nix).
{ config, inputs, ... }:
let
  inherit (config.my) users;
  hmModules = builtins.attrValues config.flake.modules.homeManager;
in
{
  flake = {
    modules.homeManager.standalone =
      { lib, ... }:
      {
        options.my = {
          standaloneHome = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Este perfil é ativado pelo home-manager standalone (homeConfigurations).";
          };
          homed = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "O dono deste perfil é uma conta do systemd-homed (my.users.<u>.homed).";
          };
        };
      };

    modules.nixos.home-manager =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        sharedModules = [
          inputs.sops-nix.homeManagerModules.sops
          inputs.nixvim.homeModules.nixvim
        ]
        ++ hmModules;
        nixosUsers = lib.filterAttrs (_: u: !u.standaloneHome) users;
        standaloneUsers = lib.filterAttrs (_: u: u.standaloneHome) users;
      in
      {
        imports = [ inputs.home-manager.nixosModules.home-manager ];

        options.my = {
          homeConfigurations = lib.mkOption {
            type = lib.types.lazyAttrsOf lib.types.raw;
            readOnly = true;
            internal = true;
            description = "Configurações home-manager standalone deste host, por usuário.";
          };
          homes = lib.mkOption {
            type = lib.types.lazyAttrsOf lib.types.raw;
            readOnly = true;
            internal = true;
            description = "Configuração HM (config) de cada usuário, standalone ou não.";
          };
        };

        config = {
          assertions = lib.mapAttrsToList (name: u: {
            assertion = u.homed -> u.standaloneHome;
            message = "my.users.${name}: contas do homed precisam de standaloneHome = true.";
          }) users;

          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "bkp";
            extraSpecialArgs = { inherit inputs; };
            inherit sharedModules;
            users = lib.mapAttrs (_: u: u.home) nixosUsers;
          };

          my.homeConfigurations = lib.mapAttrs (
            name: u:
            inputs.home-manager.lib.homeManagerConfiguration {
              inherit pkgs;
              extraSpecialArgs = {
                inherit inputs;
                osConfig = config;
              };
              modules = sharedModules ++ [
                u.home
                {
                  home.username = name;
                  # Contas do homed não estão em users.users; o homed usa
                  # /home/<usuário> como ponto de montagem.
                  home.homeDirectory = if u.homed then "/home/${name}" else config.users.users.${name}.home;
                  my.standaloneHome = true;
                  my.homed = u.homed;
                  # O comando home-manager da mesma revisão do input.
                  programs.home-manager.enable = true;
                }
              ];
            }
          ) standaloneUsers;

          my.homes = config.home-manager.users // lib.mapAttrs (_: h: h.config) config.my.homeConfigurations;

          systemd.services = lib.mkMerge [
            # O home-manager ordena a ativação de cada usuário antes do
            # systemd-user-sessions, o que segurava o greeter (~2,7 s no boot).
            # Aqui ela segura só o login do próprio usuário: o pam_systemd
            # espera pelo user@<uid>.service, que passa a vir depois dela. O
            # drop-in (asDropin) vale para a instância sem substituir o template
            # user@.service.
            (lib.mapAttrs' (
              name: _:
              lib.nameValuePair "home-manager-${name}" {
                before = lib.mkForce [ ];
              }
            ) nixosUsers)
            (lib.mapAttrs' (
              name: _:
              lib.nameValuePair "user@${toString config.users.users.${name}.uid}" {
                overrideStrategy = "asDropin";
                after = [ "home-manager-${name}.service" ];
              }
            ) nixosUsers)
            # Primeira ativação dos usuários standalone, só enquanto não há perfil
            # do home-manager (instalação nova): a sessão gráfica depende dos
            # arquivos do HM (Umbriel, Noctalia). Depois, quem ativa é o usuário.
            (lib.mapAttrs' (
              name: hc:
              lib.nameValuePair "home-manager-bootstrap-${name}" {
                description = "Primeira ativação do home-manager standalone de ${name}";
                wantedBy = [ "multi-user.target" ];
                before = [ "display-manager.service" ];
                wants = [ "nix-daemon.socket" ];
                after = [ "nix-daemon.socket" ];
                unitConfig.ConditionPathExists = "!${hc.config.home.homeDirectory}/.local/state/nix/profiles/home-manager";
                # O activate chama nix-build/nix-env para instalar o perfil.
                path = [ config.nix.package ];
                environment.HOME_MANAGER_BACKUP_EXT = "bkp";
                serviceConfig = {
                  Type = "oneshot";
                  User = name;
                  ExecStart = "${hc.activationPackage}/activate";
                };
              }
            ) (lib.filterAttrs (name: _: !users.${name}.homed) config.my.homeConfigurations))
          ];
        };
      };

    # homeConfigurations."<usuário>@<host>": o nome que `home-manager switch
    # --flake` procura primeiro.
    homeConfigurations = builtins.foldl' (
      acc: host:
      let
        homes = config.flake.nixosConfigurations.${host}.config.my.homeConfigurations or { };
      in
      acc
      // builtins.listToAttrs (
        map (u: {
          name = "${u}@${host}";
          value = homes.${u};
        }) (builtins.attrNames homes)
      )
    ) { } (builtins.attrNames config.flake.nixosConfigurations);
  };
}
