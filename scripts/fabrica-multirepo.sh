#!/usr/bin/env bash
# Fábrica com vários donos de repo no host da fábrica (rodar como root):
#   ssh root@HOST 'bash -s' < scripts/fabrica-multirepo.sh
# Instala:
#   - roteador de token por dono para `gh` e `git` do usuário agents
#   - fabrica-set-token <dono>   (lê o token do stdin; nunca imprime)
#   - fabrica-fila <dono/repo>   (issues liberadas: etiqueta `agente` posta por quem pode liberar o repo, sem `em-andamento` nem `needs-human`)
#   - fabrica-add-repo <dono/repo> (clona como agents e registra no Orca)
#   - pnpm (corepack do Node 24)
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }
U=agents; H=/home/$U; TK=$H/.config/fabrica/tokens
install -d -o $U -g $U -m 700 "$H/.config/fabrica" "$TK" "$H/.local/bin"

echo "1/6 fabrica-set-token"
cat > /usr/local/sbin/fabrica-set-token <<'EOF'
#!/usr/bin/env bash
# uso: <token no stdin> | fabrica-set-token <dono>
set -euo pipefail
d="${1:?dono}"; [[ "$d" =~ ^[A-Za-z0-9-]+$ ]] || { echo "dono inválido"; exit 1; }
t=$(head -c 400 | tr -d '\r\n '); [ -n "$t" ] || { echo "token vazio"; exit 1; }
printf '%s' "$t" | install -m 600 -o agents -g agents /dev/stdin "/home/agents/.config/fabrica/tokens/$d"
echo "token de $d gravado (${#t} caracteres)"
EOF
chmod 700 /usr/local/sbin/fabrica-set-token

echo "2/6 roteador do gh (~agents/.local/bin/gh) e credencial do git"
cat > "$H/.local/bin/gh" <<'EOF'
#!/usr/bin/env bash
# Escolhe o token pelo dono do repo: -R/--repo, "repos/<dono>/" em `gh api`, URL, ou o origin do diretório atual.
TK="$HOME/.config/fabrica/tokens"; dono=""
args=("$@")
for ((i=0;i<${#args[@]};i++)); do
  a="${args[$i]}"
  case "$a" in
    -R|--repo) dono="${args[$((i+1))]%%/*}";;
    --repo=*)  v="${a#--repo=}"; dono="${v%%/*}";;
    repos/*/*|/repos/*/*) v="${a#/}"; v="${v#repos/}"; dono="${v%%/*}";;
    https://github.com/*/*) v="${a#https://github.com/}"; dono="${v%%/*}";;
  esac
  [ -n "$dono" ] && break
done
if [ -z "$dono" ]; then
  url=$(git remote get-url origin 2>/dev/null || true)
  url="${url#git@github.com:}"; url="${url#https://github.com/}"; dono="${url%%/*}"
fi
# Dono identificado sem token: recusa em vez de cair no login padrão (outra credencial).
# Dono não identificado (gh auth status, graphql solto): segue com o login padrão.
if [ -n "$dono" ]; then
  [ -r "$TK/$dono" ] || { echo "fábrica: sem token para '$dono' (root: fabrica-set-token $dono)" >&2; exit 1; }
  export GH_TOKEN="$(cat "$TK/$dono")"
fi
# Trava: a fábrica nunca faz merge (repo Free não tem proteção de branch; isto é a defesa local).
case "$1 ${2:-}" in "pr merge") echo "fábrica: gh pr merge bloqueado (merge é humano)" >&2; exit 1;; esac
if [ "${1:-}" = api ]; then
  for a in "$@"; do case "$a" in */pulls/*/merge|*/merges|*git/refs/heads/main|*git/refs/heads/master)
    echo "fábrica: gh api $a bloqueado (merge/escrita na main é humano)" >&2; exit 1;; esac; done
fi
exec /usr/bin/gh "$@"
EOF
chmod 755 "$H/.local/bin/gh"; chown $U:$U "$H/.local/bin/gh"
cat > /usr/local/bin/fabrica-git-cred <<'EOF'
#!/usr/bin/env bash
# git credential helper: token pelo primeiro segmento do path (dono). Só responde a "get".
[ "${1:-}" = get ] || exit 0
path=""; host=""
while IFS='=' read -r k v; do [ -z "$k" ] && break; [ "$k" = path ] && path="$v"; [ "$k" = host ] && host="$v"; done
[ "$host" = github.com ] || exit 0
f="$HOME/.config/fabrica/tokens/${path%%/*}"; [ -r "$f" ] || exit 0
echo "username=x-access-token"; echo "password=$(cat "$f")"
EOF
chmod 755 /usr/local/bin/fabrica-git-cred
runuser -u $U -- git config --global --unset-all credential.https://github.com.helper 2>/dev/null || true
runuser -u $U -- git config --global --unset-all credential.https://gist.github.com.helper 2>/dev/null || true
runuser -u $U -- git config --global credential.https://github.com.useHttpPath true
runuser -u $U -- git config --global credential.https://github.com.helper /usr/local/bin/fabrica-git-cred

echo "3/6 fabrica-fila"
cat > /usr/local/bin/fabrica-fila <<'EOF'
#!/usr/bin/env bash
# fabrica-fila <dono/repo>: números das issues liberadas, mais antiga primeiro.
# Quem libera: ~/.config/fabrica/liberadores, uma linha por repo: `dono/repo login1 login2`; a linha `* login` é o padrão.
# Saída 0: consulta completa (sem número = fila vazia). Saída 2: o GitHub falhou. Saída 3: ninguém configurado para liberar.
# Falha nunca é fila vazia: a mensagem vai para o stderr.
# Liberada = aberta, etiqueta `agente`, sem `em-andamento` e sem `needs-human` (a fábrica marcou que depende de você), o ÚLTIMO "labeled agente" foi feito por um liberador do repo,
# e sem PR aberto que a feche (erro na consulta = não pega).
R="${1:?dono/repo}"
CONF="$HOME/.config/fabrica/liberadores"
PADRAO=$(awk -v r="$R" '$1==r{$1="";print;f=1;exit} $1=="*"{$1="";d=$0} END{if(!f)print d}' "$CONF" 2>/dev/null)
LIBERADORES="${FABRICA_LIBERADOR:-$PADRAO}"
[[ -n "${LIBERADORES// /}" ]] || { echo "fabrica-fila: ninguém configurado para liberar $R (confira $CONF)" >&2; exit 3; }
lista=$(gh issue list -R "$R" -l agente --state open --search '-label:em-andamento -label:needs-human' --json number --jq 'sort_by(.number)[].number') \
  || { echo "fabrica-fila: falha ao listar as issues de $R" >&2; exit 2; }
falha=0
falhou() { echo "fabrica-fila: falha ao consultar $1; a issue #$n ficou de fora" >&2; falha=2; }
for n in $lista; do
  quem=$(gh api "repos/$R/issues/$n/events" --paginate --jq '[.[] | select(.event=="labeled" and .label.name=="agente")] | last | .actor.login') \
    || { falhou "quem liberou"; continue; }
  [[ -n "$quem" && " $LIBERADORES " == *" $quem "* ]] || continue
  # já tem PR aberto que fecha a issue? então não é trabalho novo
  refs=$(gh issue view "$n" -R "$R" --json closedByPullRequestsReferences --jq '.closedByPullRequestsReferences[]|"\(.repository.owner.login)/\(.repository.name)#\(.number)"') \
    || { falhou "os PRs da issue"; continue; }
  aberto=0
  for ref in $refs; do
    st=$(gh pr view "${ref##*#}" -R "${ref%#*}" --json state --jq .state) || { falhou "o PR $ref"; aberto=1; continue; }
    [ "$st" = MERGED ] || [ "$st" = CLOSED ] || aberto=1; done
  if [ "$aberto" = 0 ]; then echo "$n"; fi
done
exit "$falha"
EOF
chmod 755 /usr/local/bin/fabrica-fila

echo "4/6 fabrica-add-repo"
cat > /usr/local/bin/fabrica-add-repo <<'EOF'
#!/usr/bin/env bash
# fabrica-add-repo <dono/repo>: clona em ~/code/<nome>/<nome> (como agents) e registra no Orca.
set -euo pipefail
R="${1:?dono/repo}"; n="${R#*/}"; dir="$HOME/code/$n/$n"
[ -d "$dir/.git" ] || { mkdir -p "$HOME/code/$n"; git clone -q "https://github.com/$R.git" "$dir"; }
echo "clonado: $dir ($(git -C "$dir" log -1 --format=%h))"
/opt/orca-server/bin/orca-ide repo add --path "$dir" --json >/dev/null && echo "registrado no Orca"
EOF
chmod 755 /usr/local/bin/fabrica-add-repo

echo "5/6 pnpm"
NODE_BIN=$(dirname "$(readlink -f /usr/local/bin/node)")
if [ -x "$NODE_BIN/corepack" ]; then "$NODE_BIN/corepack" enable --install-directory /usr/local/bin pnpm
else "$NODE_BIN/npm" install -g --silent pnpm@9 && ln -sfn "$NODE_BIN/pnpm" /usr/local/bin/pnpm; fi
runuser -l $U -c 'COREPACK_ENABLE_DOWNLOAD_PROMPT=0 pnpm --version' | sed 's/^/   pnpm /'

echo "6/6 trava de push na main (~agents/.local/bin/git)"
# Repos privados em conta Free não têm proteção de branch. Este wrapper recusa
# push para main/master, --all, --mirror e --delete. Defesa local, não substitui o GitHub.
cat > "$H/.local/bin/git" <<'EOF'
#!/usr/bin/env bash
g=(); i=1
while [ $i -le $# ]; do a="${!i}"
  case "$a" in -C|-c|--git-dir|--work-tree) n=$((i+1)); g+=("$a" "${!n}"); i=$((i+2)); continue;;
               -*) g+=("$a"); i=$((i+1)); continue;; esac
  break
done
[ "${!i:-}" = push ] || exec /usr/bin/git "$@"
pos=(); bloq=""
for a in "${@:$((i+1))}"; do case "$a" in
  --all|--mirror|--delete|-d|--prune) bloq="$a";; -*) ;; *) pos+=("$a");; esac; done
cur=$(/usr/bin/git "${g[@]}" symbolic-ref --short -q HEAD)
alvos=("${pos[@]:1}"); [ ${#alvos[@]} -eq 0 ] && alvos=("$cur")
for r in "${alvos[@]}"; do d="${r##*:}"; d="${d#+}"; d="${d#refs/heads/}"; [ "$d" = HEAD ] && d="$cur"
  [ "${r:0:1}" = ":" ] && bloq="delete $r"
  case "$d" in main|master) bloq="push para $d";; esac; done
[ -n "$bloq" ] && { echo "fábrica: git push bloqueado ($bloq). Abra um PR a partir de outra branch." >&2; exit 1; }
exec /usr/bin/git "$@"
EOF
chmod 755 "$H/.local/bin/git"; chown $U:$U "$H/.local/bin/git"
t=$(mktemp -d); chown $U:$U "$t"
runuser -u $U -- bash -c "cd $t && /usr/bin/git init -q --bare r.git && /usr/bin/git clone -q r.git w 2>/dev/null && cd w && /usr/bin/git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x && /usr/bin/git branch -M main
  export PATH=$H/.local/bin:\$PATH
  git push -q origin main 2>/dev/null && echo '   FALHOU: push na main passou' || echo '   ok: push na main bloqueado'
  git push -q origin HEAD:refs/heads/main 2>/dev/null && echo '   FALHOU: HEAD:main passou' || echo '   ok: HEAD:main bloqueado'
  git -C . push -q origin main:fix-x 2>/dev/null && echo '   ok: push em branch passou' || echo '   FALHOU: push em branch bloqueado'
  gh pr merge 1 2>/dev/null && echo '   FALHOU: gh pr merge' || echo '   ok: gh pr merge bloqueado'
  gh repo view -R dono-sem-token-xyz/r 2>&1 | grep -q 'sem token' && echo '   ok: dono sem token recusado' || echo '   FALHOU: dono sem token passou'
  true"
rm -rf "$t"

echo; echo "ok. Agora, do Mac, grave um token por dono com fabrica-set-token e preencha ~agents/.config/fabrica/liberadores."
