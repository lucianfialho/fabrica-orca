#!/usr/bin/env bash
# Atualiza o Orca server do host para uma versão fixa (rodar como root).
#   só olhar:   ssh root@HOST 'bash -s' < scripts/orca-server-atualiza.sh
#   atualizar:  ssh root@HOST 'bash -s -- --aplicar' < scripts/orca-server-atualiza.sh
# Segue a documentação do Orca (remote-servers, "Install only the server on Linux"): parar o serviço,
# trocar /opt/orca-server pela versão nova e ligar de novo. A versão anterior fica em /opt/orca-server.anterior.
# Parar o serviço derruba as sessões de agente que estiverem rodando nos terminais do Orca.
set -euo pipefail
VERSAO=1.4.267
SHA=83451859396bec9c8e0fb8647d2af2274b88fda2ac851e080b6e366515f6129b   # orca-server-linux-x64.tar.gz da v1.4.267
URL="https://github.com/stablyai/orca/releases/download/v$VERSAO/orca-server-linux-x64.tar.gz"
D=/opt/orca-server; ANT=/opt/orca-server.anterior; NOVO=/opt/orca-server.novo
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }
[ "$(uname -m)" = x86_64 ] || { echo "este script só conhece x86_64"; exit 1; }
versao() { runuser -u agents -- "$1/bin/orca-ide" --version 2>/dev/null | head -1 || echo "?"; }

echo "== agora"
echo "instalada: $(versao $D)   alvo: $VERSAO"
echo "serviço: $(systemctl is-active orca-server 2>/dev/null || true), desde $(systemctl show -p ActiveEnterTimestamp --value orca-server 2>/dev/null)"
echo "dono de $D: $(stat -c '%U:%G' $D)"
systemctl cat orca-server 2>/dev/null | grep -E '^(ExecStart|User|Environment=ORCA|Restart)' | cut -c1-200 || true
echo "sessões de agente abertas (usuário agents): $(pgrep -u agents -x claude | wc -l) claude, $(pgrep -u agents -x codex | wc -l) codex, $(pgrep -u agents -x kimi | wc -l) kimi"
for q in $(pgrep -u agents -x claude); do
  c=$(readlink "/proc/$q/cwd" 2>/dev/null || true); m=$(( $(ps -o etimes= -p "$q" | tr -d ' ') / 60 ))
  echo "  claude há $m min em ${c:-?}"
done | sort | head -20
echo "trava: $(runuser -u agents -- /usr/local/bin/maquina-livre 2>/dev/null | head -1 || true)"
[ -d $ANT ] && echo "cópia anterior guardada: $(versao $ANT)"
df -h /opt | tail -1

if [ "${1:-}" != "--aplicar" ]; then
  echo; echo "nada foi alterado. Para atualizar, rode de novo com --aplicar."; exit 0
fi

echo; echo "== baixando $VERSAO"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
curl -fsSL --retry 3 -o "$T/s.tar.gz" "$URL"
echo "$SHA  $T/s.tar.gz" | sha256sum --check --quiet || { echo "checksum não confere: nada foi alterado"; exit 1; }
rm -rf $NOVO; mkdir -p $NOVO
tar -xzf "$T/s.tar.gz" -C $NOVO --strip-components=1
[ -x $NOVO/bin/orca-ide ] || { echo "pacote sem bin/orca-ide: nada foi alterado"; rm -rf $NOVO; exit 1; }
chown -R --reference=$D $NOVO
echo "pacote conferido: $(versao $NOVO)"

echo "== trocando"
systemctl stop orca-server
rm -rf $ANT
mv $D $ANT
mv $NOVO $D
systemctl start orca-server
for i in $(seq 1 30); do systemctl is-active -q orca-server && ss -ltn 2>/dev/null | grep -q ':6768 ' && break; sleep 2; done

echo "== depois"
echo "instalada: $(versao $D)"
echo "serviço: $(systemctl is-active orca-server || true); porta 6768: $(ss -ltn | grep -c ':6768 ' || true) escuta(s)"
runuser -l agents -c "$D/bin/orca-ide automations list --json" 2>/dev/null | python3 -c '
import json,sys
def acha(o):
    if isinstance(o, dict):
        if "name" in o and "enabled" in o: yield o
        else:
            for v in o.values(): yield from acha(v)
    elif isinstance(o, list):
        for v in o: yield from acha(v)
try:
    a = {x.get("id", x["name"]): x for x in acha(json.load(sys.stdin))}.values()
    print("automações:", len(a), "ligadas:", sum(1 for x in a if x.get("enabled")))
except Exception as e: print("não consegui listar as automações:", e)' || true
journalctl -u orca-server --since "-2 min" --no-pager 2>/dev/null | tail -8 | cut -c1-200
echo
echo "para voltar à versão anterior:"
echo "  systemctl stop orca-server && mv $D /opt/orca-server.falhou && mv $ANT $D && systemctl start orca-server"
