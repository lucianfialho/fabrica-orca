#!/usr/bin/env bash
# Instala /usr/local/bin/fabrica-fila-revisao no host (como root, depois do fabrica-multirepo.sh):
#   ssh root@HOST 'bash -s' < scripts/fabrica-revisao.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }
cat > /usr/local/bin/fabrica-fila-revisao <<'FILA'
#!/usr/bin/env bash
# fabrica-fila-revisao <dono/repo>: PRs da fábrica cujo commit atual ainda não foi revisado.
# Entra: aberto, não rascunho, branch fabrica/issue-N do PRÓPRIO repo (fork não entra), sem comentário
# `<!-- fabrica-review:<sha> -->` escrito pela conta que a fábrica usa (marcador de terceiro não vale).
# Erro de consulta: não devolve o PR e sai com código diferente de 0 se nem a lista veio.
set -uo pipefail
R="${1:?dono/repo}"
# conta da fábrica: FABRICA_LOGIN, ou ~/.config/fabrica/login, ou o login padrão do gh
EU="${FABRICA_LOGIN:-$(cat "$HOME/.config/fabrica/login" 2>/dev/null || gh api user --jq .login)}"
[ -n "$EU" ] || { echo "não sei qual é a conta da fábrica" >&2; exit 1; }
lista=$(gh pr list -R "$R" --state open --limit 100 --json number,headRefName,headRefOid,isCrossRepository,isDraft \
  --jq '.[]|select((.isDraft|not) and (.isCrossRepository|not) and (.headRefName|test("^fabrica/issue-[0-9]+$")))|"\(.number) \(.headRefOid)"') || exit 1
[ -n "$lista" ] || exit 0
echo "$lista" | sort -n | while read -r n sha; do
  autores=$(gh api "repos/$R/issues/$n/comments" --paginate --jq ".[]|select(.body|contains(\"<!-- fabrica-review:$sha -->\"))|.user.login") || continue
  grep -qxF -- "$EU" <<<"$autores" || echo "$n $sha"
done
FILA
chmod 755 /usr/local/bin/fabrica-fila-revisao
echo "instalado. Teste: fabrica-fila-revisao dono/repo"
