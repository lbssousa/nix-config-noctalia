# Quem pede autenticação e com o quê.
#
#   login (TTY e greetd, que inclui o login)  só a senha
#   sudo, run0, polkit-1                      digital → FIDO2 → senha
#   tela de bloqueio                          digital ao lado da senha; com uma
#                                             chave FIDO2, o PIN dela ou a senha
#
# Digital: pam_fprintd com até 3 tentativas de 10 s cada; um timeout encerra a
# etapa e passa à seguinte. FIDO2 (security.fido2Auth): o pam_u2f só pede o
# toque se uma chave cadastrada para o usuário estiver conectada; sem ela,
# falha na hora e segue para a senha. Os dois são "sufficient": nenhum deles
# tranca a conta, a senha sempre fica no fim.
#
# PIN da chave: com "Pedir o PIN junto com o toque" (página Segurança da
# Noctalia, que põe +pin nas chaves do u2f_keys do usuário; ver
# security/yubikey.nix), o pam_u2f pede o PIN antes do toque. No terminal é o
# prompt "Please enter the PIN:"; no painel do polkit, um campo de PIN com o
# "Usar senha" ao lado.
#
# Na tela de bloqueio da Noctalia (branch nix-config, ver
# modules/flake/packages.nix), a digital escuta ao lado do campo de senha e
# qualquer uma destranca. A própria Noctalia fala com o fprintd pelo D-Bus (3
# leituras por bloqueio), por isso não há pam_fprintd no "noctalia-lock", a
# pilha da senha (o padrão seria o "login"). O nome vem da compilação da
# Noctalia (-Dpam_service, em flake/packages.nix): o noctalia-pam-helper não
# aceita serviço vindo da configuração do usuário.
#
# Com uma chave cadastrada conectada, o campo passa a pedir o PIN dela, com um
# botão para alternar para a senha (e de volta); uma chave sem PIN destranca
# só com o toque, ao lado da senha. O PIN vai para outra pilha, a
# "noctalia-lock-key" (-Dpam_service_security_key), que só atende chaves:
# pam_u2f e, nas contas do homed, pam_systemd_home. Assim, uma senha nunca é
# tentada como PIN (gastaria uma das poucas tentativas da chave), nem o PIN
# como senha. Sem a chave, o pam_systemd_home pede a senha também aqui; é o
# helper da Noctalia que só responde a pedidos de PIN nesta pilha. A tela
# fica então na senha.
#
# Contas do systemd-homed (security/homed.nix): o NixOS põe o
# pam_systemd_home, "sufficient", logo antes do pam_unix de cada pilha. Ele
# destranca o home com a senha ou com a chave FIDO2 cadastrada no homed (PIN e
# toque); para as contas locais responde "usuário desconhecido" e a pilha
# segue. No sudo, run0 e polkit a digital e o pam_u2f continuam antes dele.
# A digital fica disponível enquanto o home está ativo.
# Com uma chave cadastrada, o pam_systemd_home
# pede o PIN antes da senha, mesmo sem a chave conectada; por isso, no
# "noctalia-lock", um pam_unix "optional" vem antes dele só para pedir a
# senha, que o pam_systemd_home então usa direto.
#
# No painel do polkit da Noctalia, o botão "Usar senha" cria o sinalizador
# /run/user/<uid>/noctalia-polkit-use-password e reinicia a sessão: um
# pam_exec antes da digital vê o sinalizador (do próprio usuário, com menos de
# 60 s) e pula a digital e o pam_u2f. Sem ele o pam_exec falha (uma linha no
# journal por autenticação) e a pilha segue normal; com ele, a senha continua
# obrigatória (pam_unix e depois pam_deny).
{
  flake.modules.nixos.pam-policy =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      polkit = config.security.pam.services."polkit-1";

      # Sai com 0 (pula) só se o sinalizador for um arquivo do usuário, recente.
      polkitUsePassword = pkgs.writeShellScript "polkit-use-password" ''
        uid=$(${pkgs.coreutils}/bin/id -u -- "$PAM_USER") || exit 1
        flag="/run/user/$uid/noctalia-polkit-use-password"
        [ -f "$flag" ] && [ ! -L "$flag" ] || exit 1
        read -r owner mtime < <(${pkgs.coreutils}/bin/stat -c '%u %Y' -- "$flag") || exit 1
        [ "$owner" = "$uid" ] && [ $(($(${pkgs.coreutils}/bin/date +%s) - mtime)) -lt 60 ]
      '';
      # Quantos módulos o pam_exec pula: a digital e o pam_u2f, se houver.
      polkitSkip = lib.count lib.id [
        polkit.fprintAuth
        polkit.u2f.enable
      ];

      homed = config.services.homed.enable;
      homeReady = import ./_home-ready.nix { inherit config lib pkgs; };
      lockAuth = config.security.pam.services.noctalia-lock.rules.auth;

      fprintdSettings = {
        max-tries = 3;
        timeout = 10;
      };

    in
    {
      security.pam.services = {
        login = {
          fprintAuth = false;
          u2f.enable = false;
        };
        greetd = {
          fprintAuth = false;
          u2f.enable = false;
        };

        # fprintd antes do yubikey-notify (10850) e do pam_u2f (10900); no run0,
        # depois do pam_timestamp (400).
        sudo.rules.auth.fprintd = {
          order = lib.mkForce 10700;
          settings = fprintdSettings;
        };
        run0.rules.auth.fprintd = {
          order = lib.mkForce 500;
          settings = fprintdSettings;
        };
        "polkit-1".rules.auth = {
          fprintd = {
            order = lib.mkForce 10700;
            settings = fprintdSettings;
          };
          usePassword = {
            enable = polkitSkip > 0;
            control = "[success=${toString polkitSkip} default=ignore]";
            modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
            args = [
              "quiet"
              "${polkitUsePassword}"
            ];
            order = 10600;
          };
        };

        noctalia-lock = {
          fprintAuth = false;
          u2f.enable = false;
          rules.auth.password-first = lib.mkIf homed {
            control = "optional";
            modulePath = config.security.pam.pam_unixModulePath;
            order = lockAuth.systemd_home.order - 10;
          };
        };

        # Só chaves: o pam_u2f vem do padrão (security.pam.u2f) e o
        # pam_systemd_home, com o homed ligado, do NixOS. Sem nenhum dos dois,
        # sobra o pam_deny.
        noctalia-lock-key = {
          fprintAuth = false;
          unixAuth = false;
          # Com o volume fechado, pule o u2f_keys e use a chave do homed.
          rules.auth.skip-local-key =
            lib.mkIf (config.security.pam.u2f.enable && (config.my.homedUsers or { }) != { })
              {
                order = 10890;
                control = "[success=ignore default=1]";
                modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
                args = [
                  "quiet"
                  "${homeReady}"
                ];
              };
        };
      };
    };
}
