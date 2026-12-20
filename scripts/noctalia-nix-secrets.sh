#!/usr/bin/env bash
# noctalia-nix-secrets.sh — grava os segredos do CI do lbssousa/noctalia-nix
# (o flake agregador da família Noctalia) a partir do SecretSpec.kdbx no
# Dropbox ou do Bitwarden, pelo secretspec (scripts/lib/vault.sh, perfil
# default de secretspec.toml: entradas secretspec/lbssousa-nixos/default/<CHAVE>):
#
#   CACHIX_AUTH_TOKEN  token de escrita do Cachix lbssousa-noctalia
#   FORKS_TOKEN        PAT fine-grained (Contents: read and write em
#                      lbssousa/noctalia, noctalia-greeter, umbriel e
#                      nix-config-noctalia; Workflows: read and write no
#                      noctalia-greeter): rebase dos forks e o
#                      repository_dispatch para este repositório
#
# Um token que ainda não esteja no cofre é pedido uma vez (sem eco) e
# guardado lá antes. Os valores nunca vão para a linha de comando nem para
# arquivos: passam por pipes até o secretspec e o `gh secret set`.
#
# Rode no terminal (o desbloqueio do cofre é interativo):
#   bash scripts/noctalia-nix-secrets.sh [--repo dono/repo] [--provider kdbx|bitwarden]
#                                        [--database arquivo.kdbx] [--email conta]
# Sem --provider (nem VAULT_PROVIDER), --database escolhe o kdbx; senão, um
# diálogo pergunta.
set -euo pipefail

repo=lbssousa/noctalia-nix
while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) repo=$2; shift 2 ;;
    --provider) export VAULT_PROVIDER=$2; shift 2 ;;
    --database) export VAULT_KDBX=$2; shift 2 ;;
    --email) export BW_EMAIL=$2; shift 2 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 1 ;;
  esac
done
keys=(CACHIX_AUTH_TOKEN FORKS_TOKEN)

for tool in secretspec gh; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Falta '$tool'. Use 'nix develop' neste repositório." >&2
    exit 1
  }
done

VAULT_PROFILE=default
# shellcheck source-path=SCRIPTDIR source=lib/vault.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/vault.sh"
vault_choose_provider
for tool in $(vault_required_cmds); do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Falta '$tool'. Use 'nix develop' neste repositório." >&2
    exit 1
  }
done
vault_open
trap vault_close EXIT

for key in "${keys[@]}"; do
  if ! value=$(vault_get "$key" 2>/dev/null) || [[ -z $value ]]; then
    read -rsp "$key não está no cofre; cole o valor (sem eco): " value
    echo
    [[ -n $value ]] || { echo "Valor vazio para $key." >&2; exit 1; }
    printf '%s' "$value" | vault_set "$key" -
    echo "  $key guardado em $(vault_describe)."
  fi
  printf '%s' "$value" | gh secret set "$key" -R "$repo"
  echo "  $key gravado em $repo."
  unset value
done

echo "Pronto. Segredos de $repo:"
gh secret list -R "$repo"
