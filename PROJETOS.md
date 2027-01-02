# Projetos futuros

## Bloquear a home LUKS junto com a tela

Em 29/12/2026, o Umbriel confirmou o bloqueio da tela às 22h34min10s. Ao executar `homectl lock`, o systemd-homed congelou a `user-1000.slice`, incluindo Noctalia e Umbriel, e suspendeu o volume LUKS. O sistema continuou executando tarefas, mas a interface que receberia a credencial ficou congelada.

Investigar uma tela de autenticação independente da sessão congelada e da home, com acesso ao vídeo e à entrada. Manter a tela protegida até a reativação da home. Validar em VM com canal externo de recuperação antes de testar em hardware.

O teste em `modules/flake/tests.nix` usa `pamtester` fora da sessão. Complementá-lo com um teste gráfico que confirme a interação durante o bloqueio, a rejeição de credenciais inválidas e o retorno à mesma sessão com senha ou FIDO2, sem intervenção externa.

## Trocar a Noctalia pelo Pollen Desktop

O [Pollen](https://github.com/noctalia-dev/pollen) sucede a Noctalia num só repositório: Umbriel, portal, Luciole, shell (`desktop/`), Configurações (`settings/`), login e bloqueio (`greeter/`) e pinentry. Ainda sem release (versão 1.3.1 no `main` em 01/01/2027). As configurações da Noctalia não são herdadas.

Preparado:

- Fork [lbssousa/pollen](https://github.com/lbssousa/pollen), branch `nix-config`, com um commit por patch portado. O clone local é `../pollen`.
- O noctalia-nix compila o fork e o publica no Cachix `lbssousa-noctalia` (`pollen-all`, `overlays.pollen`).
- `my.pollen.enable` (`modules/nixos/desktop/pollen.nix`) põe a sessão Pollen ao lado da atual, para experimentar.

### O que portar

Situação conferida no código do Pollen em 01/01/2027 (`9eb1a0bc`). Os históricos não têm base em comum: cada item é reaplicado à mão, um commit por patch.

| Origem | Personalização | No Pollen | Onde entra |
|---|---|---|---|
| umbriel | regra `default_windowed_fullscreen` (web apps) | **portada** no fork (`feat/default-windowed-fullscreen`) | – |
| greeter [#214](https://github.com/noctalia-dev/noctalia-greeter/pull/214) | contas do userdb (homed) na lista | **portada** no fork (`403ca731`), com prioridade para contas locais. Falta validar o login em VM | `greeter/src/login/userdb.cpp` |
| greeter | nomes completos | falta (mostra o nome de usuário) | `greeter/src/login/sessions.cpp` |
| greeter [#241](https://github.com/noctalia-dev/noctalia-greeter/pull/241) | cadeado das sessões abertas, digital e chave para destrancá-las | falta | `greeter/src/login`, `greeter/src/prompt`; depende do `greetd-switch` |
| greeter | suspender e sair autenticado | falta | `greeter/src/prompt` |
| greeter | prompts PAM extras, senha expirada, layout e Caps Lock, VT em modo gráfico | já tem implementação própria; testar antes de portar | – |
| greeter | último usuário | lembra a sessão por conta; conferir o usuário | `greeter/src/login/session_preferences.cpp` |
| noctalia [#5960](https://github.com/noctalia-dev/noctalia/pull/5960) | digital ao lado da senha no bloqueio | já tem, pela pilha `pollen-unlock-fingerprint` (ligada em `pollen.nix`) | – |
| noctalia | PIN da chave FIDO2 no bloqueio (`noctalia-lock-key`) | **portado** no fork (`f0a5d564`). Alternância manual entre senha e chave. Falta testar com chave física | `greeter/src/auth`, `greeter/src/prompt` |
| noctalia | bloqueio da home do homed ao bloquear a tela | adiado. A digital exige a home ativa antes e depois da leitura | `modules/nixos/desktop/pollen.nix` |
| noctalia [#5961](https://github.com/noctalia-dev/noctalia/pull/5961) | Trocar usuário | falta | `desktop/shell/session` |
| noctalia [#5559](https://github.com/noctalia-dev/noctalia/pull/5559), [#5531](https://github.com/noctalia-dev/noctalia/pull/5531) | página Segurança: digitais, chaves FIDO2, OpenPGP e SSH | falta | `settings/src/features` |
| noctalia [#5898](https://github.com/noctalia-dev/noctalia/pull/5898) | cabeçalho comum dos prompts, "Usar senha", PIN e olho no polkit | falta; o agente agora é um processo à parte | `desktop/polkit`, `toolkit/ui` |
| noctalia [#5909](https://github.com/noctalia-dev/noctalia/pull/5909) | pedido encadeado do polkit | o agente novo tem fila própria; reproduzir antes | `desktop/polkit/agent.cpp` |
| noctalia [#5911](https://github.com/noctalia-dev/noctalia/pull/5911) | fundo modal escurecido | falta | `desktop/polkit`, `pinentry` |
| noctalia [#5899](https://github.com/noctalia-dev/noctalia/pull/5899) | pinentry | já tem (`pinentry-pollen`) | – |
| noctalia [#5899](https://github.com/noctalia-dev/noctalia/pull/5899) | SSH_ASKPASS | falta | novo programa, ao lado de `pinentry/` |
| noctalia [#5906](https://github.com/noctalia-dev/noctalia/pull/5906) | frases-senha no chaveiro | falta | `pinentry/` |
| noctalia | tradução pt-BR | desktop, settings e greeter só têm `en.json` | `*/assets/translations` |

O `noctalia-nix` da branch `pollen` ainda fixa o Pollen em `16331197`. Até incorporar os dois commits do greeter, `modules/nixos/desktop/pollen-greeter.patch` os aplica ao pacote. Remover o patch e o `overrideAttrs` correspondente ao atualizar essa revisão.

### PRs no upstream

O Pollen não aceita PR direto de quem é de fora: primeiro uma [Discussion](https://github.com/noctalia-dev/pollen/discussions), depois uma tarefa atribuída pela equipe e citada com `Fixes #N`; sem isso o CI fecha o PR. Também não admite ferramentas de IA em `Co-authored-by`, e o Pollen precisa funcionar sem systemd (o que for de homed e logind tem de ser opcional).

### Antes de trocar de vez

- Reescrever `home/desktop/noctalia.nix` (barra, dock, plugins, paletas, hooks de cursor e wallpaper) para `~/.config/pollen`.
- Portar os plugins próprios (controle parental) e conferir os da comunidade.
- Testar em VM: login, bloqueio, homed e "Trocar usuário".
