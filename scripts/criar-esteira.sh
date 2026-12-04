#!/usr/bin/env bash
# Cria UMA esteira (automação do Orca), desligada. Rodar no host da fábrica como o usuário dos agentes:
#   criar-esteira.sh <dono/repo> <caminho-do-clone> <cron> <arquivo-do-prompt> [modelo]
set -euo pipefail
[ $# -ge 4 ] || { sed -n 2,3p "$0"; exit 1; }
R=$1; DIR=$2; CRON=$3; PROMPT=$4; MODELO=${5:-claude-opus-5-5}
ORCA=${ORCA:-/opt/orca-server/bin/orca-ide}
[ -s "$PROMPT" ] || { echo "prompt vazio ou inexistente"; exit 1; }
grep -q '{{' "$PROMPT" && { echo "o prompt ainda tem {{marcadores}} por preencher"; exit 1; }
# As etiquetas da fábrica (agente, em-andamento, needs-human, risco:*) nascem junto com a esteira: sem elas a fila e o
# classificador de risco falham em silêncio num repo novo. Usa o gh de quem roda (o `agents`). Falha NÃO impede criar a
# esteira (ela nasce desligada), mas é dita alto: o `fabrica-auditar-github.sh` mostra o que ficou faltando.
ETIQ="$(dirname "$0")/fabrica-etiquetas.sh"
if [ -x "$ETIQ" ] || [ -f "$ETIQ" ]; then
  bash "$ETIQ" --aplicar "$R" || echo "AVISO: não consegui criar todas as etiquetas de $R (o token do gh pode não poder). Rode: fabrica-etiquetas.sh --aplicar $R" >&2
else
  echo "AVISO: fabrica-etiquetas.sh não está ao lado deste script; crie as etiquetas à mão" >&2
fi
# O precheck NÃO pode engolir o erro da fila: `fabrica-fila | grep -q .` devolve 1 tanto para "fila vazia" quanto
# para "o GitHub recusou" (o pipe perde a saída 2/3 da fila), e a fábrica ficou parada dias sem aviso. Aqui uma falha
# da fila sai com 3 e imprime FILA COM ERRO, que o `fabrica-rodadas` mostra como "fila com erro".
PRECHECK="maquina-livre && { f=\$(fabrica-fila $R) || { echo \"FILA COM ERRO: fabrica-fila saiu com \$?\"; exit 3; }; [ -n \"\$f\" ]; }"
"$ORCA" automations create --name "fabrica-${R#*/}" --trigger "$CRON" --timezone "${TZ_FABRICA:-America/Sao_Paulo}" \
  --provider claude --extra-agent-args="--model $MODELO" \
  --precheck "$PRECHECK" --precheck-timeout 60 \
  --repo "path:$DIR" --workspace-mode new-per-run --base-branch main --setup skip \
  --missed-run-grace-minutes 720 --disabled --prompt "$(cat "$PROMPT")" --json
