#!/usr/bin/env bash
# Verificação única do repo: sem root, sem rede, só bash e python3. Nenhum instalador é executado.
set -euo pipefail
aqui=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" != 0 ] || { echo "não rode os testes como root" >&2; exit 2; }
echo "bash: $(bash -c 'echo $BASH_VERSION') | $(python3 --version) | $(uname -s)"
exec python3 -I -B -m unittest discover -s "$aqui" -t "$aqui" -v
