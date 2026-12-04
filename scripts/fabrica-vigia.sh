#!/usr/bin/env bash
# Instala o vigia da fábrica no host da fábrica (rodar como root):
#   ssh root@HOST 'bash -s' < scripts/fabrica-vigia.sh
# A cada 5 min (systemd timer):
#   - encerra a fábrica que já abriu PR e está parada há 10 min (libera a trava da fila);
#   - encerra a fábrica que terminou a vez sem PR e está quieta há 20 min (e, se a issue ficou `em-andamento` sem aviso, salva o trabalho e a devolve com needs-human);
#   - encerra sessão de automação que passou do prazo (fábrica 90 min, auditoria 45 min),
#     salva o trabalho da fábrica (push da branch fabrica/issue-N), comenta na issue e tira `em-andamento`;
#   - registra no journal quando o Orca está sufocando de memória (ver: journalctl -t fabrica-vigia).
# O "teto" no prompt é só texto; este é o prazo de verdade.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }

cat > /usr/local/sbin/fabrica-vigia <<'VIGIA'
#!/usr/bin/env bash
# fabrica-vigia [--dry-run]: prazo de verdade para as automações do Orca.
FABRICA_MIN=90
AUDITORIA_MIN=45
ALERTA_PRESSAO=60        # % do último minuto com o Orca esperando memória
CG=/sys/fs/cgroup/system.slice/orca-server.service
DRY=0; [ "${1:-}" = --dry-run ] && DRY=1
PR_OCIOSO_MIN=10         # fábrica com PR aberto e sem gravar transcript há N min: terminou, encerra
SEM_PR_OCIOSO_MIN=20     # fábrica que terminou a vez sem PR (issue bloqueada, nada a fazer) e está quieta há N min: encerra
vez_acabou() {  # $1 pasta do projeto, $2 minutos: a mensagem mais nova é do agente, sem ferramenta pendente, e tem mais de N min?
  python3 - "$1" "$2" <<'PY'
import collections, datetime as d, glob, json, sys
novo = None
for f in glob.glob(sys.argv[1] + "/*.jsonl"):
    try: linhas = collections.deque(open(f, errors="replace"), maxlen=400)
    except OSError: continue
    for l in linhas:
        try: j = json.loads(l)
        except Exception: continue
        if j.get("type") in ("user", "assistant") and j.get("timestamp") and (novo is None or j["timestamp"] >= novo["timestamp"]): novo = j
if not novo or novo["type"] != "assistant": sys.exit(1)
c = novo.get("message", {}).get("content")
if isinstance(c, list) and any(b.get("type") == "tool_use" for b in c): sys.exit(1)
idade = (d.datetime.now(d.timezone.utc) - d.datetime.fromisoformat(novo["timestamp"].replace("Z", "+00:00"))).total_seconds() / 60
sys.exit(0 if idade >= int(sys.argv[2]) else 1)
PY
}
log() { logger -t fabrica-vigia "$*"; { [ -t 1 ] || [ "$DRY" = 1 ]; } && echo "$*"; true; }   # no timer, o echo duplicava a linha no journal
ramo() {  # o Orca cria a branch local como fabrica-issue-N-rXXX rastreando origin/fabrica/issue-N: usa o upstream
  local b; b=$(runuser -u agents -- git -C "$1" rev-parse --abbrev-ref '@{u}' 2>/dev/null || true); b=${b#origin/}
  [ -n "$b" ] || b=$(runuser -u agents -- git -C "$1" branch --show-current 2>/dev/null || true); echo "$b"; }
repo_de() { local u; u=$(runuser -u agents -- git -C "$1" remote get-url origin); u=${u#https://github.com/}; echo "${u%.git}"; }
matar() {  # todos os processos desse worktree (o claude, subagentes, testes)
  local g grupos; grupos=$(for q in $(pgrep -u agents); do [ "$(readlink /proc/$q/cwd 2>/dev/null)" = "$1" ] && ps -o pgid= -p $q; done | tr -d ' ' | sort -u)
  for g in $grupos; do pkill -TERM -g "$g"; done; sleep 15
  for g in $grupos; do pkill -KILL -g "$g" 2>/dev/null || true; done; }
comoagents() { runuser -l agents -c "export PATH=\$HOME/.local/bin:\$PATH; $1"; }
nota() {  # nota e status no card do Orca: $1 worktree, $2 texto (sem aspas simples), $3 status opcional
  comoagents "/opt/orca-server/bin/orca-ide worktree set --worktree 'path:$1' --comment '$2' ${3:+--workspace-status $3} --unread --json" >/dev/null 2>&1 || true; }
devolve_a_issue() {  # $1 worktree, $2 motivo (sem aspas simples). Sessão encerrada SEM PR: se a issue continua `em-andamento`, a sessão não deixou
  # nota nem etiqueta (ex.: esperava uma verificação em segundo plano e encerrou o turno). Salva o trabalho e devolve a issue ao humano.
  local cwd=$1 motivo=$2 br n repo estado etiquetas sujo salvo
  br=$(ramo "$cwd")
  n=$(printf '%s' "$br" | sed -nE 's|^(.*/)?fabrica/issue-([0-9]+).*|\2|p')
  [ -n "$n" ] || n=$(runuser -u agents -- git -C "$cwd" log -1 --format=%s 2>/dev/null | sed -nE 's|.*[(]#([0-9]+)[)][^()]*$|\1|p')
  [ -n "$n" ] || { log "${cwd##*/}: não achei o número da issue (ramo '$br'), nada a devolver"; return 0; }
  repo=$(repo_de "$cwd")
  estado=$(comoagents "gh issue view $n -R $repo --json state --jq .state" 2>/dev/null || echo ERRO)
  [ "$estado" = OPEN ] || { log "${cwd##*/}: issue $repo#$n está $estado, nada a fazer"; return 0; }
  etiquetas=$(comoagents "gh issue view $n -R $repo --json labels --jq '[.labels[].name]|join(\",\")'" 2>/dev/null || echo ERRO)
  case ",$etiquetas," in
    *,em-andamento,*) ;;
    *) log "${cwd##*/}: issue $repo#$n não está em-andamento (a sessão deixou as etiquetas dela): nada a fazer"; return 0 ;;
  esac
  sujo=$(runuser -u agents -- git -C "$cwd" status --porcelain | wc -l)
  comoagents "cd '$cwd' && git push -q origin 'HEAD:refs/heads/fabrica/issue-$n-resgate'" >/dev/null 2>&1 \
    && salvo="branch \`fabrica/issue-$n-resgate\` no GitHub" || salvo="só no worktree \`$cwd\` (push falhou)"
  # `needs-human` tira a issue da fila sem remover `agente`; `em-andamento` sai para não parecer que alguém trabalha nela
  comoagents "gh issue edit $n -R $repo --remove-label em-andamento --add-label needs-human" >/dev/null 2>&1 || true
  comoagents "gh issue comment $n -R $repo --body 'A fábrica $motivo: a sessão foi encerrada pelo vigia sem PR e sem deixar aviso. Trabalho commitado: ${salvo}. Arquivos não commitados no worktree: ${sujo}. A issue ficou com needs-human; abra o PR a partir do branch de resgate ou devolva com a etiqueta agente.'" >/dev/null 2>&1 || true
  nota "$cwd" "#$n · encerrada sem PR · devolvida (needs-human)"
  log "${cwd##*/}: issue $repo#$n devolvida; trabalho: $salvo"
}

pressao=$(awk '/^some/{split($3,a,"="); printf "%d", a[2]}' $CG/memory.pressure 2>/dev/null || echo 0)
uso=$(awk '{printf "%.1f", $1/1e9}' $CG/memory.current 2>/dev/null || echo 0)
if [ "$pressao" -ge "$ALERTA_PRESSAO" ]; then
  log "ALERTA: Orca esperando memória ${pressao}% do último minuto (usa ${uso}GB); carga $(cut -d' ' -f1 /proc/loadavg)"
  touch /run/fabrica-sufocando
else
  rm -f /run/fabrica-sufocando
fi

declare -A visto
for p in $(pgrep -u agents -x claude); do
  cwd=$(readlink "/proc/$p/cwd" 2>/dev/null) || continue
  [ -n "${visto[$cwd]:-}" ] && continue      # uma vez por worktree (pode haver mais de um claude nele)
  visto[$cwd]=1
  case "$cwd" in
    */auto-fabrica-*)   tipo=fabrica;   lim=$FABRICA_MIN ;;
    */auto-auditoria-*) tipo=auditoria; lim=$AUDITORIA_MIN ;;
    *) continue ;;                       # sessões abertas à mão no Orca: não mexe
  esac
  min=$(( $(ps -o etimes= -p "$p" | tr -d ' ') / 60 ))
  nome=${cwd##*/}
  # fábrica que já abriu PR e parou de trabalhar: o Orca mantém a sessão viva e ela segura a trava da fila
  if [ "$tipo" = fabrica ] && [ "$min" -ge "$PR_OCIOSO_MIN" ] && [ "$min" -lt "$lim" ]; then
    br=$(ramo "$cwd")
    proj=/home/agents/.claude/projects/$(echo "$cwd" | sed 's/[^A-Za-z0-9]/-/g')
    case "$br" in fabrica/issue-*)
      if [ -z "$(find "$proj" -maxdepth 1 -name '*.jsonl' -mmin "-$PR_OCIOSO_MIN" 2>/dev/null | head -1)" ]; then
        pr=$(comoagents "cd /tmp && gh pr list -R $(repo_de "$cwd") --head '$br' --state open --json number --jq '.[0].number // empty'" 2>/dev/null || true)
        if [ -n "$pr" ]; then
          log "encerrando fabrica $nome: PR #$pr aberto e sessão parada há ${PR_OCIOSO_MIN}+ min (${min} min no total)"
          [ "$DRY" = 1 ] || { matar "$cwd"; nota "$cwd" "#${br#fabrica/issue-} · PR #$pr · pronto para você (sessão encerrada)" in-review; }
          continue
        fi
      fi ;;
    esac
    # terminou a vez sem PR: o Orca mantém a sessão viva até o prazo. Se ela deixou as etiquetas e a nota (issue bloqueada), não mexe;
    # se a issue continua `em-andamento`, a sessão parou sem avisar e `devolve_a_issue` salva o trabalho e a devolve ao humano.
    if vez_acabou "$proj" "$SEM_PR_OCIOSO_MIN"; then
      log "encerrando fabrica $nome: terminou sem PR e está quieta há ${SEM_PR_OCIOSO_MIN}+ min (${min} min no total)"
      [ "$DRY" = 1 ] || { matar "$cwd"; devolve_a_issue "$cwd" "terminou o turno sem abrir PR"; }
    fi
    continue
  fi
  [ "$min" -lt "$lim" ] && continue
  log "encerrando $tipo $nome: ${min} min (prazo ${lim})"
  [ "$DRY" = 1 ] && continue
  matar "$cwd"
  nota "$cwd" "encerrada pelo vigia: passou do prazo de ${lim} min"
  [ "$tipo" = fabrica ] || continue
  # salva o trabalho e devolve a issue para a fila do humano
  br=$(ramo "$cwd")
  n=${br#fabrica/issue-}; [ "$n" != "$br" ] && [ -n "$n" ] || { log "$nome: sem branch fabrica/issue-N, nada a salvar"; continue; }
  repo=$(repo_de "$cwd")
  estado=$(comoagents "gh issue view $n -R $repo --json state --jq .state" 2>/dev/null || echo ERRO)
  [ "$estado" = OPEN ] || { log "$nome: issue $repo#$n está $estado, nada a fazer"; continue; }
  sujo=$(runuser -u agents -- git -C "$cwd" status --porcelain | wc -l)
  comoagents "cd '$cwd' && git push -q origin 'HEAD:refs/heads/$br'" >/dev/null 2>&1 && salvo="branch \`$br\` no GitHub" || salvo="só no worktree \`$cwd\` (push falhou)"
  # sem `agente` a fila não pega de novo sozinha (era o que fazia a mesma issue voltar a rodar)
  comoagents "gh issue edit $n -R $repo --remove-label em-andamento --remove-label agente" >/dev/null 2>&1 || true
  comoagents "gh issue comment $n -R $repo --body 'Fábrica encerrada pelo vigia: passou do prazo de ${lim} min (${min} min). Trabalho commitado: ${salvo}. Arquivos não commitados no worktree: ${sujo}. Sem PR. Etiqueta agente removida: revise antes de liberar de novo.'" >/dev/null 2>&1 || true
  nota "$cwd" "#$n · encerrada pelo prazo de ${lim} min · sem PR · etiqueta agente removida"
  log "$nome: issue $repo#$n comentada; trabalho: $salvo"
done
VIGIA
chmod 755 /usr/local/sbin/fabrica-vigia

cat > /etc/systemd/system/fabrica-vigia.service <<'EOF'
[Unit]
Description=Vigia da fábrica: prazo das automações do Orca e alerta de memória
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/fabrica-vigia
EOF
cat > /etc/systemd/system/fabrica-vigia.timer <<'EOF'
[Unit]
Description=Roda o vigia da fábrica a cada 5 min
[Timer]
OnBootSec=5min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now fabrica-vigia.timer >/dev/null
echo "instalado. Ensaio (não encerra nada):"
/usr/local/sbin/fabrica-vigia --dry-run || true
systemctl list-timers fabrica-vigia.timer --no-pager | head -2
