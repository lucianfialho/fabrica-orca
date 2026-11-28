#!/usr/bin/env bash
# Cria UMA esteira (automação do Orca), desligada. Rodar no host da fábrica como o usuário dos agentes:
#   criar-esteira.sh <dono/repo> <caminho-do-clone> <cron> <arquivo-do-prompt> [modelo]
set -euo pipefail
[ $# -ge 4 ] || { sed -n 2,3p "$0"; exit 1; }
R=$1; DIR=$2; CRON=$3; PROMPT=$4; MODELO=${5:-claude-opus-5-5}
ORCA=${ORCA:-/opt/orca-server/bin/orca-ide}
[ -s "$PROMPT" ] || { echo "prompt vazio ou inexistente"; exit 1; }
grep -q '{{' "$PROMPT" && { echo "o prompt ainda tem {{marcadores}} por preencher"; exit 1; }
"$ORCA" automations create --name "fabrica-${R#*/}" --trigger "$CRON" --timezone "${TZ_FABRICA:-America/Sao_Paulo}" \
  --provider claude --extra-agent-args="--model $MODELO" \
  --precheck "maquina-livre && fabrica-fila $R | grep -q ." --precheck-timeout 60 \
  --repo "path:$DIR" --workspace-mode new-per-run --base-branch main --setup skip \
  --missed-run-grace-minutes 720 --disabled --prompt "$(cat "$PROMPT")" --json
