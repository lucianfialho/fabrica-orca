#!/usr/bin/env bash
# fabrica-etiquetas.sh [--aplicar] [--captura] <dono/repo>... : as etiquetas que a fábrica usa. Sem --aplicar só mostra o que falta; com --aplicar cria. Com --captura inclui as da caixa de entrada (skill captura). Usa o seu gh.
set -uo pipefail
APLICAR=0; CAPTURA=0
while [ $# -gt 0 ]; do
  case "$1" in
    --aplicar) APLICAR=1; shift ;;
    --captura) CAPTURA=1; shift ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || { sed -n 2p "$0"; exit 2; }
# nome|cor|descrição. A mesma lista que o fabrica-auditar-github.sh confere.
ETIQUETAS=(
  "agente|1D76DB|Issue liberada por uma pessoa para a fábrica construir"
  "em-andamento|FBCA04|A fábrica está trabalhando nesta issue"
  "needs-human|D93F0B|A fábrica parou e precisa de uma pessoa"
  "risco:alto|D93F0B|Pela regra fixa, exige revisão humana atenta"
  "risco:baixo|0E8A16|Pela regra fixa, mudança de baixo risco"
)
# Caixa de entrada (skill captura): só com --captura, porque nem todo repo usa. `agente` continua sendo só da pessoa.
CAPTURA_ETIQUETAS=(
  "inbox|BFD4F2|Jogado na caixa de entrada, ainda sem triagem"
  "investigando|FBCA04|O investigador está levantando evidências"
  "rascunho|C5DEF5|Issue rascunho do investigador: ainda NÃO liberada para a fábrica"
  "decisao|D93F0B|Pede uma decisão da pessoa (opções e recomendação no corpo)"
  "estacionamento|EDEDED|Guardado com data para rever; fora do foco agora"
)
[ "$CAPTURA" = 1 ] && ETIQUETAS+=("${CAPTURA_ETIQUETAS[@]}")
F=0
for R in "$@"; do
  echo "== $R"
  # falha de consulta nunca vira "nada a fazer"
  existentes=$(gh label list -R "$R" --limit 500 --json name --jq '.[].name') || { echo "  FALHA  não consegui listar as etiquetas"; F=1; continue; }
  faltam=0
  for item in "${ETIQUETAS[@]}"; do
    IFS='|' read -r nome cor desc <<< "$item"
    if printf '%s\n' "$existentes" | grep -qxF -- "$nome"; then
      echo "  ok     $nome"
    elif [ "$APLICAR" = 1 ]; then
      if gh label create "$nome" -R "$R" --color "$cor" --description "$desc" >/dev/null; then
        echo "  criada $nome"
      else
        echo "  FALHA  não consegui criar $nome"; F=1
      fi
    else
      echo "  falta  $nome"; faltam=1
    fi
  done
  [ "$faltam" = 0 ] || echo "  nada foi alterado. Para criar as que faltam: fabrica-etiquetas.sh --aplicar$([ "$CAPTURA" = 1 ] && echo " --captura") $R"
done
exit $F
