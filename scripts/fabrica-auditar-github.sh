#!/usr/bin/env bash
# fabrica-auditar-github.sh <dono/repo>... : o que o GitHub garante em cada repo. Só leitura, com o seu gh.
set -uo pipefail
[ $# -ge 1 ] || { sed -n 2p "$0"; exit 2; }
F=0
for R in "$@"; do
  echo "== $R"
  info=$(gh api "repos/$R" --jq '.default_branch+" "+(.private|tostring)') || { echo "  FALHA  não consegui ler o repo"; F=1; continue; }
  b=${info% *}
  prot=$(gh api "repos/$R/branches/$b" --jq .protected) || { echo "  FALHA  não consegui ler a branch"; F=1; continue; }
  pr=$(gh api "repos/$R/rules/branches/$b" --jq '[.[]|select(.type=="pull_request")]|length' 2>/dev/null) || pr='?'
  if [ "$prot" = true ]; then echo "  ok     $b protegida (confira nas configurações se exige PR e quem pode burlar)"
  elif [[ "$pr" =~ ^[1-9] ]]; then echo "  ok     ruleset exige PR na $b"
  else echo "  FALHA  $b sem proteção: quem tem escrita publica direto (repo privado em plano Free pode não ter o recurso)"; F=1; fi
  w=$(gh api "repos/$R/contents/.github/workflows" --jq '[.[].name]|join(" ")' 2>/dev/null) || w=""
  echo "$w" | grep -qw ci.yml && echo "  ok     ci.yml" || echo "  AVISO  sem ci.yml (workflows: ${w:-nenhum visível})"
  echo "$w" | grep -qw risk.yml && echo "  ok     risk.yml" || echo "  AVISO  sem classificação de risco"
  faltam=""
  for l in agente em-andamento needs-human risco:alto risco:baixo; do
    gh api "repos/$R/labels/$l" --jq .name >/dev/null 2>&1 || faltam="$faltam $l"
  done
  [ -z "$faltam" ] || echo "  AVISO  faltam etiquetas:$faltam. Para ver e criar: fabrica-etiquetas.sh --aplicar $R"
done
exit $F
