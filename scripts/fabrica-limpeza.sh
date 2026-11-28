#!/usr/bin/env bash
# Instala a limpeza diária dos worktrees da fábrica no host da fábrica (rodar como root):
#   ssh root@HOST 'bash -s' < scripts/fabrica-limpeza.sh
# De hora em hora, remove (via Orca, para o estado dele ficar consistente) os worktrees `auto-fabrica-*` e `auto-auditoria-*`
# cujo PR já foi MERGED ou CLOSED, ou que não têm PR nem commits nem alterações há mais de 1 dia
# (execução que não achou issue). PR aberto, ou trabalho não publicado: mantém e só reporta.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }

cat > /usr/local/bin/fabrica-limpeza <<'LIMPA'
#!/usr/bin/env bash
# fabrica-limpeza [--dry-run]: remove worktrees auto-fabrica-*/auto-auditoria-* com PR encerrado ou sem trabalho.
set -uo pipefail
# ~/.local/bin primeiro: lá está o gh que escolhe o token pelo dono do repo (sem ele, repos de org davam "PR ERRO")
export PATH=/home/agents/.local/bin:/usr/local/bin:/usr/bin:/bin
ORCA=/opt/orca-server/bin/orca-ide
DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
echo "== $(date -Is) fabrica-limpeza$([ $DRY = 1 ] && echo ' (dry-run)')"
# enxuga <nome> <pasta>: num worktree mantido (PR aberto) e parado há mais de 1 h, apaga só dependências e build
# que o git ignora (node_modules, target, .next...). O código e o que não foi commitado ficam; para rodar à mão
# depois, é reinstalar as dependências.
enxuga() {
  [ -d "$2" ] && [ "$(find "$2" -maxdepth 0 -mmin +60 2>/dev/null | wc -l)" -eq 1 ] || return 0
  git -C "$2" ls-files -oi --exclude-standard --directory 2>/dev/null |
    grep -E '(^|/)(node_modules|target|\.next|\.turbo|\.venv|dist|build)/$' |
    while IFS= read -r rel; do
      alvo="$2/${rel%/}"
      case "$alvo" in "$2"/*) ;; *) continue;; esac
      [ -d "$alvo" ] && [ ! -L "$alvo" ] || continue
      kb=$(du -sxk "$alvo" 2>/dev/null | cut -f1)
      [ "${kb:-0}" -ge 10240 ] || continue
      if [ $DRY = 1 ]; then echo "    ~ $1: $rel ($((kb / 1024)) MB) seria apagado"
      else rm -rf -- "$alvo" && echo "    ~ $1: $rel ($((kb / 1024)) MB) apagado"; fi
    done
}

"$ORCA" worktree list --json 2>/dev/null | python3 -c '
import json,sys
for w in json.load(sys.stdin)["result"]["worktrees"]:
    n=(w.get("displayName") or "")
    if w.get("isMainWorktree") or not n.startswith(("auto-fabrica-","auto-auditoria-")): continue
    print("\t".join([w["id"], n, (w.get("branch") or "").replace("refs/heads/",""), w["path"]]))
' | while IFS=$'\t' read -r id nome branch path; do
  # sessão ainda viva nesse worktree: não mexe (o prazo é com o fabrica-vigia)
  for q in $(pgrep -u agents -x claude); do [ "$(readlink /proc/$q/cwd 2>/dev/null)" = "$path" ] && { echo "  = $nome: sessão rodando: mantido"; continue 2; }; done
  # o Orca cria a branch local como fabrica-issue-N-rXXX rastreando origin/fabrica/issue-N: o PR está na do upstream
  up=$(git -C "$path" rev-parse --abbrev-ref '@{u}' 2>/dev/null || true); case "$up" in origin/?*) branch=${up#origin/};; esac
  if [ ! -d "$path" ]; then echo "  ? $nome: pasta sumiu ($path), removendo só do Orca"; estado=GONE
  else
    repo=$(git -C "$path" remote get-url origin 2>/dev/null | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')
    estado=$(gh pr list -R "$repo" --head "$branch" --state all --json state --jq '.[0].state // "SEM_PR"' 2>/dev/null || echo ERRO)
    sujo=$(git -C "$path" status --porcelain 2>/dev/null | wc -l)
  fi
  case "$estado" in
    MERGED|CLOSED|GONE)
      if [ "${sujo:-0}" -gt 0 ] && [ "$estado" != GONE ]; then echo "  = $nome: PR $estado mas $sujo arquivo(s) alterado(s): mantido"; enxuga "$nome" "$path"; continue; fi
      if [ $DRY = 1 ]; then echo "  - $nome ($branch): PR $estado: seria removido"
      else "$ORCA" worktree rm --worktree "id:$id" --delete-branch --json >/dev/null 2>&1 \
             && echo "  - $nome ($branch): PR $estado: removido" \
             || echo "  ! $nome: falha ao remover (verificar no Orca)"; fi ;;
    SEM_PR)
      novos=$(git -C "$path" rev-list --count origin/main..HEAD 2>/dev/null || echo 1)
      velho=$(find "$path" -maxdepth 0 -mmin +1440 2>/dev/null | wc -l)
      if [ "${sujo:-0}" -eq 0 ] && [ "$novos" -eq 0 ] && [ "$velho" -eq 1 ]; then
        if [ $DRY = 1 ]; then echo "  - $nome: sem PR, sem commits, >1 dia: seria removido"
        else "$ORCA" worktree rm --worktree "id:$id" --delete-branch --json >/dev/null 2>&1 \
               && echo "  - $nome: sem PR, sem commits, >1 dia: removido" \
               || echo "  ! $nome: falha ao remover (verificar no Orca)"; fi
      else echo "  = $nome ($branch): sem PR (commits:$novos, alterados:${sujo:-0}, >1dia:$velho): mantido"
        [ "$velho" -eq 1 ] && enxuga "$nome" "$path"; fi ;;
    OPEN) echo "  = $nome ($branch): PR $estado: mantido"; enxuga "$nome" "$path" ;;
    *) echo "  = $nome ($branch): PR $estado: mantido" ;;
  esac
done

# Build do Rust nos clones base (~/code): cresce a cada compilação e ninguém limpa. Passou do teto e não há
# cargo/rustc do agents rodando: apaga o target inteiro (a próxima compilação ali parte do zero).
TETO_KB=$(( ${FABRICA_TARGET_TETO_GB:-8} * 1048576 ))
if pgrep -u agents -x 'cargo|rustc' >/dev/null 2>&1; then echo "  = target dos clones base: há compilação rodando, não mexo"
else
  find /home/agents/code -maxdepth 5 -type d -name target -not -path '*/node_modules/*' 2>/dev/null | while IFS= read -r t; do
    [ -f "$t/CACHEDIR.TAG" ] || [ -f "$(dirname "$t")/Cargo.toml" ] || continue
    [ -L "$t" ] && continue
    kb=$(du -sxk "$t" 2>/dev/null | cut -f1)
    [ "${kb:-0}" -ge "$TETO_KB" ] || continue
    if [ $DRY = 1 ]; then echo "  ~ $t ($((kb / 1048576)) GB): seria apagado"
    else rm -rf -- "$t" && echo "  ~ $t ($((kb / 1048576)) GB): apagado"; fi
  done
fi

# Versões antigas do Claude Code: fica a que o atalho ~/.local/bin/claude aponta e as que têm processo rodando.
V=/home/agents/.local/share/claude/versions
if [ -d "$V" ]; then
  atual=$(readlink -f /home/agents/.local/bin/claude 2>/dev/null || true)
  emuso=$(for q in $(pgrep -u agents -x claude); do readlink "/proc/$q/exe" 2>/dev/null | sed 's/ (deleted)$//'; done | sort -u)
  case "$atual" in "$V"/*)
    for f in "$V"/*; do
      [ -e "$f" ] && [ ! -L "$f" ] || continue
      [ "$f" = "$atual" ] && continue
      printf '%s\n' "$emuso" | grep -qxF -- "$f" && continue
      [ "$(find "$f" -maxdepth 0 -mmin +1440 2>/dev/null | wc -l)" -eq 1 ] || continue
      mb=$(( $(du -sxk "$f" 2>/dev/null | cut -f1) / 1024 ))
      if [ $DRY = 1 ]; then echo "  ~ claude $(basename "$f") ($mb MB): seria apagado"
      else rm -rf -- "$f" && echo "  ~ claude $(basename "$f") ($mb MB): apagado"; fi
    done ;;
  *) echo "  = versões do claude: o atalho não aponta para $V, não mexo" ;;
  esac
fi
LIMPA
chmod 755 /usr/local/bin/fabrica-limpeza

# cron de hora em hora, como agents (dono dos worktrees e do gh)
mkdir -p /home/agents/logs && chown agents:agents /home/agents/logs
atual=$(crontab -u agents -l 2>/dev/null || true)   # agents pode não ter crontab ainda
{ printf '%s\n' "$atual" | grep -v -e 'fabrica-limpeza' -e '^$' || true
  echo '40 * * * * /usr/local/bin/fabrica-limpeza >> /home/agents/logs/fabrica-limpeza.log 2>&1'; } | crontab -u agents -
echo "instalado. Cron do agents:"; crontab -u agents -l | grep fabrica-limpeza
echo; echo "Dry-run agora:"; runuser -l agents -c '/usr/local/bin/fabrica-limpeza --dry-run'
