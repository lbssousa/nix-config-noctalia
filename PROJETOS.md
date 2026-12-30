# Projetos futuros

## Bloquear a home LUKS junto com a tela

Em 29/12/2026, o Umbriel confirmou o bloqueio da tela às 22h34min10s. Ao executar `homectl lock`, o systemd-homed congelou a `user-1000.slice`, incluindo Noctalia e Umbriel, e suspendeu o volume LUKS. O sistema continuou executando tarefas, mas a interface que receberia a credencial ficou congelada.

Investigar uma tela de autenticação independente da sessão congelada e da home, com acesso ao vídeo e à entrada. Manter a tela protegida até a reativação da home. Validar em VM com canal externo de recuperação antes de testar em hardware.

O teste em `modules/flake/tests.nix` usa `pamtester` fora da sessão. Complementá-lo com um teste gráfico que confirme a interação durante o bloqueio, a rejeição de credenciais inválidas e o retorno à mesma sessão com senha ou FIDO2, sem intervenção externa.
