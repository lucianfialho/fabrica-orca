#!/usr/bin/env bash
# fabrica-auditar: confere as travas no HOST da fábrica. Não muda configuração (o teste de push usa um repo temporário local).
#   ssh root@HOST 'bash -s' < scripts/fabrica-auditar.sh
# Saída 0 = nenhuma FALHA. AVISO não derruba, mas precisa de decisão de alguém.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 2; }
U=${FABRICA_USUARIO:-agents}; H=/home/$U; ORCA=${ORCA:-/opt/orca-server/bin/orca-ide}; PORTA=${ORCA_PORTA:-6768}
F=0; ok(){ echo "  ok     $*"; }; falha(){ echo "  FALHA  $*"; F=1; }; aviso(){ echo "  AVISO  $*"; }
como(){ runuser -u "$U" -- env HOME="$H" PATH="$H/.local/bin:/usr/local/bin:/usr/bin:/bin" bash -c "$1"; }

echo "== usuário"
id "$U" >/dev/null 2>&1 || { echo "  FALHA  usuário $U não existe"; exit 1; }
g=$(id -nG "$U" | tr ' ' '\n' | grep -xE 'sudo|wheel|docker|admin' | tr '\n' ' ')
[ -z "$g" ] && ok "$U fora de sudo/wheel/docker" || falha "$U está em: $g(equivale a root)"

echo "== travas locais"
[ "$(como 'command -v gh')" = "$H/.local/bin/gh" ] && ok "gh passa pelo roteador" || falha "gh não passa pelo roteador"
como 'gh pr merge --help' 2>&1 | grep -q 'bloqueado' && ok "gh pr merge bloqueado" || falha "gh pr merge liberado"
r=$(como 't=$(mktemp -d) && cd "$t" && /usr/bin/git init -q --bare r.git && /usr/bin/git clone -q r.git w 2>/dev/null && cd w && /usr/bin/git -c user.email=a@a -c user.name=a commit -q --allow-empty -m x && /usr/bin/git branch -M main
  git push -q origin main >/dev/null 2>&1 && echo PASSOU_MAIN; git push -q origin HEAD:refs/heads/main >/dev/null 2>&1 && echo PASSOU_HEAD; git push -q origin main:teste >/dev/null 2>&1 && echo BRANCH_OK; rm -rf "$t"')
case "$r" in BRANCH_OK) ok "push na main bloqueado, push em branch liberado";; *) falha "trava de push: resultado '${r//$'\n'/ }'";; esac

echo "== credenciais"
TK=$H/.config/fabrica/tokens
if [ -d "$TK" ]; then
  [ "$(stat -c %a:%U "$TK")" = "700:$U" ] && ok "pasta de tokens 700" || falha "pasta de tokens: $(stat -c %a:%U "$TK")"
  for f in "$TK"/*; do [ -e "$f" ] || continue
    [ "$(stat -c %a:%U "$f")" = "600:$U" ] && ok "token $(basename "$f") 600" || falha "token $(basename "$f"): $(stat -c %a:%U "$f")"
    case "$(head -c 11 "$f")" in github_pat_) ;; *) falha "token $(basename "$f") não é fine-grained";; esac; done
else falha "sem pasta de tokens"; fi
[ -s "$H/.config/fabrica/liberadores" ] && ok "lista de liberadores existe" || aviso "sem ~/.config/fabrica/liberadores: a fila sai vazia"
[ -w "$H/.config/fabrica/liberadores" ] && aviso "o próprio agente pode editar a lista de liberadores e os wrappers (mesmo usuário)"

echo "== rede"
l=$(ss -ltnH "( sport = :$PORTA )" | awk '{print $4}')
if [ -z "$l" ]; then aviso "nada escutando na porta $PORTA (Orca)"
elif echo "$l" | grep -qE '^(0\.0\.0\.0|\*|\[::\]):'; then falha "Orca escutando em todas as interfaces: $l"
else ok "Orca escutando só em: $(echo "$l" | tr '\n' ' ')"; fi
aviso "firewall de entrada: não é verificado aqui; confira de outra máquina, fora da VPN"

echo "== guardas"
for b in maquina-livre fabrica-fila; do command -v $b >/dev/null || [ -x /usr/local/bin/$b ] && ok "$b instalado" || falha "$b ausente"; done
systemctl is-active -q fabrica-vigia.timer && ok "vigia ativo" || falha "vigia parado: sessão pendurada não tem prazo"
crontab -u "$U" -l 2>/dev/null | grep -q fabrica-limpeza && ok "limpeza agendada" || falha "limpeza não agendada"
d=$(df --output=pcent / | tail -1 | tr -dc 0-9); [ "$d" -lt 85 ] && ok "disco em ${d}%" || aviso "disco em ${d}%"

echo "== esteiras"
j=$(como "$ORCA automations list --json" 2>/dev/null)
echo "$j" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin); d = d.get("result", d); A = d["automations"] if isinstance(d, dict) else d
except Exception as e:
    print("  FALHA  não consegui listar as automações:", e); sys.exit(1)
ruim = 0
fab = [a for a in A if a.get("name", "").startswith("fabrica-")]
if not fab: print("  AVISO  nenhuma automação fabrica-*")
for a in fab:
    p, pre = a.get("prompt", ""), a.get("precheck") or ""
    pre = pre if isinstance(pre, str) else json.dumps(pre)
    faltas = [m for c, m in [("maquina-livre" in pre, "precheck sem maquina-livre"), ("fabrica-fila" in pre, "precheck sem fabrica-fila"),
        (a.get("workspaceMode") in ("new-per-run", "new_per_run"), "não usa worktree novo por rodada"),
        ("NUNCA faça merge" in p, "prompt sem proibição de merge"), ("DADO" in p, "prompt sem a regra de que a issue é dado, não ordem"),
        ("needs-human" in p, "prompt sem saída needs-human"), ("{{" not in p, "prompt com {{marcador}} não preenchido")] if not c]
    ruim |= bool(faltas)
    print("  %s %s%s%s" % ("FALHA " if faltas else "ok    ", a["name"], "" if a.get("enabled") else " (desligada)", ": " + "; ".join(faltas) if faltas else ""))
sys.exit(ruim)' || F=1

echo
echo "LIMITES: os wrappers são defesa local. Um agente autônomo no mesmo usuário alcança /usr/bin/git, /usr/bin/gh e os arquivos de token."
echo "A barreira de verdade é no GitHub (ruleset/proteção da main): rode fabrica-auditar-github.sh."
exit $F
