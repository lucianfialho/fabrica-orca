#!/usr/bin/env bash
# Instala /usr/local/bin/maquina-livre no host da fábrica (rodar como root):
#   ssh root@HOST 'bash -s' < scripts/maquina-livre.sh
# Gate da fábrica: a automação do Orca chama `maquina-livre` antes de pegar uma issue.
#   exit 0 = livre, 1 = ocupada (motivo no stdout). `--json` para máquina.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }

cat > /usr/local/bin/maquina-livre <<'GATE'
#!/usr/bin/env bash
# maquina-livre: a fábrica pode começar uma tarefa agora?
# Ajuste os limites aqui.
MIN_MEM_GB=3          # RAM disponível mínima
MAX_LOAD_PCT=75       # carga de 1 min em % dos threads
MAX_AGENTES=2         # sessões do claude TRABALHANDO ao mesmo tempo (usuário agents, inclui as suas no Orca)
MAX_AUTOMACOES=1      # dessas, quantas podem ser automações (auto-fabrica-*/auto-auditoria-*)
MAX_MEM_PRESSAO=40    # % do último minuto em que o Orca ficou esperando memória (PSI avg60)
MIN_TICKS=15          # CPU (claude + filhos) em 3s para contar como trabalhando (15 ticks = 5% de um núcleo)
JANELA_MIN=10         # ou: última mensagem (sua ou do agente) na sessão nos últimos N minutos
PESADO=''             # regex (pgrep -f) de um processo pesado do host que segura a fábrica; vazio = nenhum

mem_kb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)
mem_gb=$(awk -v k="$mem_kb" 'BEGIN{printf "%.1f", k/1048576}')
threads=$(nproc)
load=$(cut -d' ' -f1 /proc/loadavg)
load_pct=$(awk -v l="$load" -v t="$threads" 'BEGIN{printf "%d", l*100/t}')
pesado=0; [ -n "$PESADO" ] && pesado=$(pgrep -fc "$PESADO" || true)
pressao=$(awk '/^some/{split($3,a,"="); printf "%d", a[2]}' /sys/fs/cgroup/system.slice/orca-server.service/memory.pressure 2>/dev/null || echo 0)
# Sessão do Claude aberta e parada no Orca não conta. Conta só a que gastou CPU (ela ou um filho,
# p.ex. build/teste) na amostra de 3s, ou cujo transcript foi gravado na janela.
ticks() { local t c; t=$(awk '{print $14+$15}' "/proc/$1/stat" 2>/dev/null || echo 0)
  for c in $(pgrep -P "$1"); do t=$((t + $(ticks "$c"))); done; echo "$t"; }
ultima_msg() {  # minutos desde a última mensagem user/assistant no transcript mais novo da pasta
  local f; f=$(ls -t "$1"/*.jsonl 2>/dev/null | head -1); [ -n "$f" ] || { echo 99999; return; }
  tail -n 400 "$f" | python3 -c '
import sys, json, datetime as d
t = None
for l in sys.stdin:
    try: j = json.loads(l)
    except Exception: continue
    if j.get("type") in ("user", "assistant") and j.get("timestamp"): t = j["timestamp"]
print(99999 if not t else int((d.datetime.now(d.timezone.utc) - d.datetime.fromisoformat(t.replace("Z", "+00:00"))).total_seconds() // 60))'; }
pids=$(pgrep -u agents -x claude || true); declare -A t0
for p in $pids; do t0[$p]=$(ticks "$p"); done
[ -n "$pids" ] && sleep 3
agentes=0; parados=0; automacoes=0
for p in $pids; do
  [ -d "/proc/$p" ] || continue
  d=$(( $(ticks "$p") - ${t0[$p]} ))
  proj=/home/agents/.claude/projects/$(readlink "/proc/$p/cwd" 2>/dev/null | sed 's/[^A-Za-z0-9]/-/g')
  # o Claude Code regrava metadados no transcript mesmo com a sessão parada: vale a hora da última mensagem (sua ou do agente)
  if [ "$d" -ge "$MIN_TICKS" ] || [ "$(ultima_msg "$proj")" -lt "$JANELA_MIN" ]; then agentes=$((agentes+1))
    case "$(readlink "/proc/$p/cwd" 2>/dev/null)" in */auto-fabrica-*|*/auto-auditoria-*) automacoes=$((automacoes+1));; esac
  else parados=$((parados+1)); fi
done

motivos=()
awk -v m="$mem_gb" -v x="$MIN_MEM_GB" 'BEGIN{exit !(m < x)}' && motivos+=("memória ${mem_gb}GB < ${MIN_MEM_GB}GB")
[ "$load_pct" -ge "$MAX_LOAD_PCT" ] && motivos+=("carga ${load_pct}% >= ${MAX_LOAD_PCT}%")
[ "${pesado:-0}" -gt 0 ] && motivos+=("processo pesado do host rodando")
[ "${pressao:-0}" -ge "$MAX_MEM_PRESSAO" ] && motivos+=("Orca esperando memória ${pressao}% do último minuto (máx ${MAX_MEM_PRESSAO}%)")
[ "$automacoes" -ge "$MAX_AUTOMACOES" ] && motivos+=("${automacoes} automação(ões) já rodando (máx ${MAX_AUTOMACOES})")
[ "$agentes" -ge "$MAX_AGENTES" ] && motivos+=("${agentes} agentes trabalhando (máx ${MAX_AGENTES}; ${parados} parados não contam)")

if [ "${1:-}" = "--json" ]; then
  printf '{"livre":%s,"mem_gb":%s,"load_pct":%s,"mem_pressao":%s,"pesado":%s,"agentes":%s,"automacoes":%s,"parados":%s,"motivos":[%s]}\n' \
    "$([ ${#motivos[@]} -eq 0 ] && echo true || echo false)" "$mem_gb" "$load_pct" "${pressao:-0}" "${pesado:-0}" "$agentes" "$automacoes" "$parados" \
    "$([ ${#motivos[@]} -gt 0 ] && printf '"%s",' "${motivos[@]}" | sed 's/,$//')"
else
  if [ ${#motivos[@]} -eq 0 ]; then
    echo "livre (mem ${mem_gb}GB, carga ${load_pct}%, agentes ${agentes}/${MAX_AGENTES}, sessões paradas ${parados})"
  else
    echo "ocupada: $(IFS='; '; echo "${motivos[*]}")"
  fi
fi
[ ${#motivos[@]} -eq 0 ]
GATE
chmod 755 /usr/local/bin/maquina-livre
echo "instalado. Teste como agents:"
runuser -u agents -- /usr/local/bin/maquina-livre && echo "exit=0" || echo "exit=$?"
runuser -u agents -- /usr/local/bin/maquina-livre --json || true
