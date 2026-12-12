# Inventário de hosts e usuários, e a geração de nixosConfigurations.
#
# Cada host declara em modules/hosts/<host>/ os módulos NixOS que compõe;
# cada usuário declara em modules/users/<usuario>.nix seu UID, sudo e o módulo
# home-manager próprio. Nenhuma lista central precisa ser editada: o
# import-tree carrega os arquivos novos automaticamente.
{
  config,
  inputs,
  lib,
  self,
  ...
}:
let
  inherit (lib) mkOption types;
in
{
  options.my = {
    hosts = mkOption {
      description = "Hosts NixOS gerados como nixosConfigurations.<nome>.";
      default = { };
      type = types.attrsOf (
        types.submodule {
          options = {
            system = mkOption {
              type = types.str;
              default = "x86_64-linux";
            };
            modules = mkOption {
              type = types.listOf types.deferredModule;
              default = [ ];
              description = "Módulos NixOS do host (features + hardware).";
            };
          };
        }
      );
    };

    users = mkOption {
      description = "Usuários criados em todos os hosts, com home-manager.";
      default = { };
      type = types.attrsOf (
        types.submodule {
          options = {
            uid = mkOption {
              type = types.int;
              description = "UID fixo (evita reatribuição ao adicionar/remover usuários).";
            };
            sudo = mkOption {
              type = types.bool;
              default = false;
              description = "Membro do grupo wheel.";
            };
            standaloneHome = mkOption {
              type = types.bool;
              default = false;
              description = ''
                home-manager standalone (homeConfigurations."<usuário>@<host>"),
                ativado pelo próprio usuário com `just home switch`, em vez de
                módulo NixOS ativado pelo nixos-rebuild.
              '';
            };
            homed = mkOption {
              type = types.bool;
              default = false;
              description = ''
                Conta do systemd-homed (security/homed.nix): o home é uma
                imagem LUKS própria, destrancada pela senha ou pela chave FIDO2
                no login. Fica fora de users.users (o registro da conta mora no
                próprio home) e exige standaloneHome.
              '';
            };
            diskWeight = mkOption {
              type = types.ints.between 1 10000;
              default = 100;
              description = ''
                Peso da conta homed na redistribuição do espaço livre do disco
                (homectl --rebalance-weight): entre os homes abertos, um peso
                300 recebe o triplo do espaço livre de um peso 100. Fechado, o
                home encolhe ao mínimo (auto-resize-mode shrink-and-grow).
              '';
            };
            home = mkOption {
              type = types.deferredModule;
              default = { };
              description = "Overrides home-manager declarativos deste usuário.";
            };
          };
        }
      );
    };
  };

  config.flake.nixosConfigurations = lib.mapAttrs (
    name: host:
    inputs.nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs self; };
      modules = [
        {
          networking.hostName = name;
          nixpkgs.hostPlatform = host.system;
          # Revisão do flake em cada geração (`nixos-version
          # --configuration-revision`); "-dirty" marca um switch feito com
          # alterações ainda não commitadas no clone.
          system.configurationRevision = self.rev or self.dirtyRev or null;
        }
      ]
      ++ host.modules;
    }
  ) config.my.hosts;
}
