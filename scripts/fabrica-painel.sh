#!/usr/bin/env bash
# Instala o painel da fábrica no host da fábrica (rodar como root, depois do fabrica-saude.sh):
#   ssh root@HOST 'bash -s' < scripts/fabrica-painel.sh
# - /var/lib/fabrica-painel/index.html : a página, de desenho fixo, que lê saude.json e rodadas-resumo.json; a IA (fabrica-analista.sh)
#                                        escreve só o bloco "Leitura" (ia/leitura.json), e sem ele a página funciona igual;
# - fabrica-painel.timer               : a cada 10 min roda `fabrica-saude --publicar` (saude.json, saude.txt, histórico) e `fabrica-rodadas`;
# - fabrica-painel-web.service         : servidor de arquivos em 127.0.0.1:8377, usuário sem privilégio, só leitura.
# O servidor escuta SÓ no localhost. Quem publica na tailnet é o `tailscale serve`, que este instalador
# NÃO roda (muda a exposição de rede): o comando aparece no fim.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }
[ -x /usr/local/sbin/fabrica-saude ] || { echo "instale antes o fabrica-saude.sh"; exit 1; }
D=/var/lib/fabrica-painel
# porta: a que o painel já usa, se ele já está no ar; senão a primeira livre a partir de 8377
PORTA=""; systemctl is-active -q fabrica-painel-web 2>/dev/null && PORTA=$(sed -n 's/.*http.server \([0-9]*\) .*/\1/p' /etc/systemd/system/fabrica-painel-web.service 2>/dev/null | head -1)
if [ -z "$PORTA" ]; then
  for p in $(seq 8377 8399); do ss -ltn 2>/dev/null | grep -q ":$p " || { PORTA=$p; break; }; done
  [ -n "$PORTA" ] || { echo "nenhuma porta livre entre 8377 e 8399; nada ligado"; exit 1; }
  [ "$PORTA" = 8377 ] || echo "a porta 8377 está em uso por: $(ss -ltnp 2>/dev/null | grep ':8377 ' | sed 's/.*users:(("\([^"]*\)".*/\1/' | head -1); o painel vai usar a $PORTA"
fi
install -d -m 755 "$D"

cat > "$D/index.html" <<'PAGINA'
<!doctype html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Fábrica · host</title>
<style>
/* Desenho fixo, alimentado por saude.json e rodadas-resumo.json. A IA (fabrica-analista) só escreve o bloco "Leitura".
   Cor por papel, igual em todos os gráficos: azul = produziu, laranja = perdeu ou travou, cinza = parado sem trabalho. */
:root{
  --fundo:#fafafa;--sup:#fff;--sup2:#f4f4f3;--borda:#e6e6e3;--eixo:#cfcfca;
  --tx:#111;--tx2:#55544e;--tx3:#8a8983;
  --azul:#2a78d6;--laranja:#eb6834;--cinza:#cfcfca;
  --bom:#008300;--aviso:#a66f00;--avisof:#fab219;--critico:#d03b3b;
  --seq0:#eef0f2;--seq1:#b7d3f6;--seq2:#6da7ec;--seq3:#2a78d6;--seq4:#104281;
}
@media (prefers-color-scheme:dark){:root{
  --fundo:#0a0a0a;--sup:#111110;--sup2:#191918;--borda:#262625;--eixo:#3a3a37;
  --tx:#ededeb;--tx2:#b4b3ab;--tx3:#7d7c75;
  --azul:#3987e5;--laranja:#e0632d;--cinza:#3d3d3a;
  --bom:#2fbf4a;--aviso:#fab219;--avisof:#fab219;--critico:#f0605a;
  --seq0:#1a1a19;--seq1:#0d366b;--seq2:#1c5cab;--seq3:#3987e5;--seq4:#9ec5f4;
}}
*{box-sizing:border-box}
body{margin:0;background:var(--fundo);color:var(--tx);font:14px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;-webkit-text-size-adjust:100%}
a{color:inherit}
main{max-width:1120px;margin:0 auto;padding:14px 14px 48px}
.topo{display:flex;justify-content:space-between;align-items:center;gap:10px;font-size:13px;color:var(--tx3);padding-bottom:12px;border-bottom:1px solid var(--borda)}
.marca{font-weight:650;color:var(--tx)}
.marca span{font-weight:400;color:var(--tx3)}
.selo{display:inline-flex;align-items:center;gap:6px;padding:2px 9px;border-radius:99px;font-size:12px;font-weight:550;white-space:nowrap;background:color-mix(in srgb,var(--tx3) 15%,transparent);color:var(--tx2)}
.selo::before{content:"";width:6px;height:6px;border-radius:50%;background:currentColor}
.selo.bom{background:color-mix(in srgb,var(--bom) 15%,transparent);color:var(--bom)}
.selo.aviso{background:color-mix(in srgb,var(--avisof) 18%,transparent);color:var(--aviso)}
.selo.critico{background:color-mix(in srgb,var(--critico) 15%,transparent);color:var(--critico)}
.selo.azul{background:color-mix(in srgb,var(--azul) 16%,transparent);color:var(--azul)}
.selo.laranja{background:color-mix(in srgb,var(--laranja) 16%,transparent);color:var(--laranja)}
h1{font-size:24px;line-height:1.2;letter-spacing:-.02em;margin:18px 0 6px;font-weight:650;text-wrap:balance;max-width:26em}
.sub{color:var(--tx3);font-size:13px;margin:0 0 14px;display:flex;flex-wrap:wrap;gap:6px 8px;align-items:center}
.sub .selo{font-weight:450;white-space:normal;border-radius:8px}
.sub .selo::before{display:none}
.caixa{background:var(--sup);border:1px solid var(--borda);border-radius:10px;min-width:0}
.kpis{display:grid;grid-template-columns:repeat(2,1fr);margin-bottom:14px;overflow:hidden}
.kpi{padding:13px 14px 12px;border-top:1px solid var(--borda);border-left:1px solid var(--borda);margin:-1px 0 0 -1px;min-width:0;display:flex;flex-direction:column}
@media(min-width:760px){.kpis{grid-template-columns:repeat(4,1fr)}}
.kpi .r{font-size:12.5px;color:var(--tx3)}
.kpi .n{font-size:30px;line-height:1.15;font-weight:650;letter-spacing:-.025em;margin:4px 0 2px;font-variant-numeric:tabular-nums;white-space:nowrap}
.kpi .n small{font-size:14px;font-weight:450;color:var(--tx3);letter-spacing:0}
.kpi .d{font-size:12.5px;color:var(--tx2)}
.mini{display:flex;align-items:flex-end;gap:3px;height:26px;margin-top:auto;padding-top:10px}
.mini span{flex:1;min-height:2px;border-radius:2px 2px 0 0;background:var(--cinza)}
.mini span.c{background:var(--azul)}.mini span.l{background:var(--laranja)}
.grade{display:grid;gap:14px;margin-bottom:14px}
@media(min-width:900px){.g2{grid-template-columns:3fr 2fr}.g11{grid-template-columns:1fr 1fr}}
.cab{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:11px 14px;border-bottom:1px solid var(--borda)}
h2{font-size:13.5px;font-weight:620;margin:0}
.cab .aux{font-size:12.5px;color:var(--tx3);text-align:right}
.item{display:grid;grid-template-columns:52px 1fr;gap:12px;align-items:center;padding:10px 14px;border-top:1px solid var(--borda);text-decoration:none}
.item:first-child{border-top:0}
a.item:hover,.tab tr:hover td{background:var(--sup2)}
.idade{font-size:14px;font-weight:620;text-align:center;font-variant-numeric:tabular-nums;border-radius:6px;padding:5px 0;background:var(--sup2);color:var(--tx2)}
.idade.velho{background:color-mix(in srgb,var(--avisof) 20%,transparent);color:var(--aviso)}
.idade.resp{font-size:11px;background:color-mix(in srgb,var(--critico) 15%,transparent);color:var(--critico)}
.item .t{font-weight:540;line-height:1.3;overflow-wrap:anywhere}
.item .m{font-size:12.5px;color:var(--tx3);margin-top:2px}
.vazio{padding:16px 14px;color:var(--tx3)}
.outros{border-top:1px solid var(--borda)}
.outros summary{display:flex;justify-content:space-between;gap:12px;align-items:baseline;padding:11px 14px;cursor:pointer;list-style-position:inside}
.outros summary:hover{background:var(--sup2)}
.outros summary::-webkit-details-marker{display:none}
.outros summary::before{content:'▸';color:var(--tx3);width:10px}
.outros[open] summary::before{content:'▾'}
.outros summary .t{font-weight:540;flex:1}
.outros summary .m{font-size:12.5px;color:var(--tx3)}
.outros .item:first-of-type{border-top:1px solid var(--borda)}
.outros .item .t{font-weight:460}
.leitura{padding:4px 14px 6px}
.leitura p{margin:10px 0;color:var(--tx2)}
.leitura p b{display:block;color:var(--tx);font-weight:600;font-size:12.5px;margin-bottom:1px}
.assin{font-size:12px;color:var(--tx3);padding:9px 14px;border-top:1px solid var(--borda)}
.legenda{display:flex;flex-wrap:wrap;gap:3px 12px;font-size:12px;color:var(--tx3)}
.legenda i{display:inline-block;width:8px;height:8px;border-radius:2px;margin-right:5px}
.est{display:grid;grid-template-columns:1fr auto;grid-template-areas:"nome fim" "barra barra" "cont res";gap:6px 12px;align-items:center;padding:10px 14px;border-top:1px solid var(--borda)}
.est .nome{grid-area:nome}.est .fim{grid-area:fim;text-align:right}.est .barra{grid-area:barra}.est .cont{grid-area:cont}.est .res{grid-area:res}
.est:first-child{border-top:0}
.est .nome{font-weight:580}
.est .res{font-size:12.5px;color:var(--tx3);font-variant-numeric:tabular-nums}
.est .cont{font-size:12px;color:var(--tx3);font-variant-numeric:tabular-nums}
@media(min-width:760px){.est{grid-template-columns:150px 1fr 96px 140px 170px;grid-template-areas:"nome barra cont res fim"}.est .cont{text-align:right}.est .fim{text-align:right}}
.barra{display:flex;gap:2px;height:10px}
.barra span{display:block;min-width:3px;height:100%}
.barra span:first-child{border-radius:3px 0 0 3px}.barra span:last-child{border-radius:0 3px 3px 0}.barra span:only-child{border-radius:3px}
.nota{font-size:12px;color:var(--tx3);padding:9px 14px;border-top:1px solid var(--borda)}
.dias{display:grid;grid-auto-flow:column;grid-auto-columns:1fr;gap:8px;align-items:end;height:150px;margin:14px 14px 0;border-bottom:1px solid var(--eixo)}
.dia{display:flex;flex-direction:column;justify-content:flex-end;align-items:center;height:100%;min-width:0}
.dia .tot{font-size:12px;color:var(--tx2);font-variant-numeric:tabular-nums;margin-bottom:3px}
.dia .pilha{display:flex;flex-direction:column-reverse;gap:2px;width:min(100%,34px)}
.dia .pilha span{display:block;min-height:3px}
.dia .pilha span:last-child{border-radius:3px 3px 0 0}
.rot{display:grid;grid-auto-flow:column;grid-auto-columns:1fr;gap:8px;margin:0 14px;padding:5px 0 12px;font-size:12px;color:var(--tx3);text-align:center}
.maq{display:grid;grid-template-columns:repeat(2,1fr);gap:14px 18px;padding:14px}
.med .r{font-size:12.5px;color:var(--tx3)}
.med .v{font-size:18px;font-weight:620;font-variant-numeric:tabular-nums;margin:1px 0 5px}
.med .v small{font-size:12px;font-weight:450;color:var(--tx3)}
.trilho{height:4px;border-radius:2px;background:var(--sup2);overflow:hidden}
.trilho span{display:block;height:100%;border-radius:2px;background:var(--tx2)}
.trilho span.aviso{background:var(--avisof)}.trilho span.critico{background:var(--critico)}
.horas{padding:11px 14px 12px;border-top:1px solid var(--borda)}
.horas .tit{font-size:12.5px;color:var(--tx3);margin-bottom:7px}
.calor{display:grid;grid-template-columns:repeat(24,1fr);gap:2px}
.calor span{height:18px;border-radius:2px}
.eixoh{display:grid;grid-template-columns:repeat(24,1fr);gap:2px;font-size:10.5px;color:var(--tx3);margin-top:3px}
.rolagem{overflow-x:auto}
.tab{width:100%;border-collapse:collapse;font-size:13px}
.tab th{font-weight:450;font-size:12px;color:var(--tx3);text-align:left;padding:8px 14px;border-bottom:1px solid var(--borda);white-space:nowrap}
.tab td{padding:8px 14px;border-bottom:1px solid var(--borda);white-space:nowrap;vertical-align:middle}
.tab tr:last-child td{border-bottom:0}
.tab .num{text-align:right;font-variant-numeric:tabular-nums}
.tab .fraco{color:var(--tx3)}
.tab.compacta th,.tab.compacta td{padding:8px 9px}.tab.compacta th:first-child,.tab.compacta td:first-child{padding-left:14px}.tab.compacta th:last-child,.tab.compacta td:last-child{padding-right:14px}
.tab.compacta td:first-child{white-space:normal;overflow-wrap:anywhere}
.rodape{font-size:12px;color:var(--tx3);display:flex;flex-wrap:wrap;gap:4px 14px}
#bruto{white-space:pre-wrap;font:12px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;padding:12px;overflow-x:auto;display:none;margin-top:10px}
</style>
</head>
<body>
<main>
<div class="topo"><span class="marca">Fábrica <span>/ host</span></span><span id="estado" class="selo">carregando…</span></div>
<h1 id="titulo">&nbsp;</h1>
<div class="sub" id="sub"></div>
<div class="caixa kpis" id="kpis"></div>
<div class="grade g2">
  <div class="caixa"><div class="cab"><h2>Esperando você</h2><span class="aux" id="esp-aux"></span></div><div id="esperando"></div></div>
  <div class="caixa" id="sec-leitura" hidden><div class="cab"><h2>Leitura</h2><span class="aux">escrita por IA</span></div><div class="leitura" id="leitura"></div><div class="assin" id="assin"></div></div>
</div>
<div class="grade" id="sec-est" hidden><div class="caixa"><div class="cab"><h2>Esteiras, 7 dias</h2>
  <div class="legenda"><span><i style="background:var(--azul)"></i>rodou</span><span><i style="background:var(--cinza)"></i>sem issue liberada</span><span><i style="background:var(--laranja)"></i>máquina ocupada</span></div></div>
  <div id="esteiras"></div><div class="nota" id="est-nota"></div></div></div>
<div class="grade g11">
  <div class="caixa" id="sec-dias" hidden><div class="cab"><h2>Rodadas por dia</h2>
    <div class="legenda"><span><i style="background:var(--azul)"></i>abriu PR</span><span><i style="background:var(--laranja)"></i>perdida</span><span><i style="background:var(--cinza)"></i>fila vazia</span></div></div>
    <div class="dias" id="dias"></div><div class="rot" id="dias-rot"></div></div>
  <div class="caixa"><div class="cab"><h2>Máquina</h2><span class="aux" id="maq-aux"></span></div><div class="maq" id="maquina"></div><div class="horas" id="horas" hidden></div></div>
</div>
<div class="grade g11" id="sec-custo" hidden>
  <div class="caixa"><div class="cab"><h2>Custo por dia</h2>
    <div class="legenda"><span><i style="background:var(--azul)"></i>virou PR</span><span><i style="background:var(--laranja)"></i>não virou PR</span></div></div>
    <div class="dias" id="custo-dias"></div><div class="rot" id="custo-rot"></div><div class="nota" id="custo-nota"></div></div>
  <div class="caixa"><div class="cab"><h2>Custo por esteira</h2><span class="aux" id="custo-aux"></span></div>
    <div class="rolagem"><table class="tab compacta"><thead><tr><th>Esteira</th><th class="num">Rodadas</th><th class="num">PRs</th><th class="num">Custo</th><th class="num">Sem PR</th><th class="num">Por PR</th></tr></thead><tbody id="custo-est"></tbody></table></div></div>
</div>
<div class="grade" id="sec-rod" hidden><div class="caixa"><div class="cab"><h2>Últimas rodadas</h2><span class="aux" id="rod-aux"></span></div>
  <div class="rolagem"><table class="tab"><thead><tr><th>Desfecho</th><th>Esteira</th><th>Issue</th><th>PR</th><th class="num">Trabalho</th><th class="num">Custo</th><th class="num">Quando</th></tr></thead><tbody id="rodadas"></tbody></table></div></div></div>
<div class="rodape"><span>Custo é o custo equivalente de API registrado pelo Claude Code: medida de esforço, não cobrança.</span><a href="#" id="alterna">ver dados brutos</a></div>
<pre id="bruto" class="caixa"></pre>
</main>
<script>
const $ = id => document.getElementById(id);
const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
const num = (v, casas = 0) => v == null ? '–' : Number(v).toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const ha = s => { const m = Math.round((Date.now() / 1000 - s) / 60); return m < 1 ? 'agora' : m < 60 ? `há ${m} min` : m < 2880 ? `há ${Math.floor(m / 60)} h` : `há ${Math.floor(m / 1440)} dias`; };
const idade = h => h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} d`;
const busca = async (u, tipo) => { const r = await fetch(u, { cache: 'no-store' }); if (!r.ok) throw new Error(`${u}: HTTP ${r.status}`); return r[tipo](); };
const curto = repo => (repo || '').split('/').pop().replace(/\.com\.br$/, '');
const PERDIDA = ['olhou a issue e não pegou', 'devolveu a issue', 'sem resultado', 'estourou o prazo'];
const TOM = { 'abriu PR': 'azul', 'abriu issue': 'azul', 'sem trabalho': '', 'terminou sem abrir issue': '' };
let mostraBruto = false;
$('alterna').onclick = e => { e.preventDefault(); mostraBruto = !mostraBruto; $('bruto').style.display = mostraBruto ? 'block' : 'none'; $('alterna').textContent = mostraBruto ? 'esconder dados brutos' : 'ver dados brutos'; };

function kpi(rotulo, n, unidade, detalhe, serie, cor) {
  const k = el('div', 'kpi'); k.append(el('div', 'r', rotulo));
  const v = el('div', 'n', n); if (unidade) { v.append(' '); v.append(el('small', '', unidade)); } k.append(v, el('div', 'd', detalhe));
  if (serie && serie.length > 1) {
    const mx = Math.max(...serie.map(x => x[1]), 0), m = el('div', 'mini');
    for (const [dia, val, rot] of serie) { const s = el('span', val ? cor : ''); s.style.height = (mx ? Math.max(2, 16 * val / mx) : 2) + 'px'; s.title = `${dia}: ${rot}`; m.append(s); }
    k.append(m);
  }
  return k;
}
function barra(partes, total) {
  const b = el('div', 'barra');
  for (const [n, cor, rot] of partes) if (n > 0) { const s = el('span'); s.style.flex = `${n} 0 0`; s.style.background = `var(--${cor})`; s.title = `${rot}: ${n} de ${total}`; b.append(s); }
  return b;
}

function desenha(S, R, L) {
  const agora = Date.now() / 1000, m = S.maquina, vivas = S.sessoes.automacao.length;
  const prs = [], perguntas = [];
  for (const r of S.repos) {
    for (const p of r.prs) prs.push({ h: (agora - Date.parse(p.createdAt) / 1000) / 3600, t: p.title, repo: r.repo, n: p.number, pr: true });
    for (const i of r.humano) perguntas.push({ t: i.title, repo: r.repo, n: i.number });
  }
  prs.sort((a, b) => b.h - a.h);
  const detalhe = {}; for (const p of (R ? R.prs.abertos : [])) detalhe[p.repo + '#' + p.pr] = p;
  const fila = S.repos.reduce((a, r) => a + r.fila.length, 0);

  // ---- topo
  const critico = S.atencao.some(a => a.nivel === 'critico');
  $('estado').className = 'selo ' + (critico ? 'critico' : vivas ? 'azul' : S.trava.livre ? 'bom' : 'aviso');
  $('estado').textContent = vivas ? `${vivas} ${vivas > 1 ? 'esteiras trabalhando' : 'esteira trabalhando'}` : S.trava.livre ? 'parada, máquina livre' : 'máquina ocupada';
  $('estado').title = S.trava.motivos.join('; ');
  const partes = [];
  if (prs.length) partes.push(`${prs.length} ${prs.length > 1 ? 'PRs' : 'PR'}`);
  if (perguntas.length) partes.push(`${perguntas.length} ${perguntas.length > 1 ? 'issues devolvidas' : 'issue devolvida'}`);
  const nEsp = prs.length + perguntas.length;
  $('titulo').textContent = nEsp ? `${partes.join(' e ')} ${nEsp > 1 ? 'esperam' : 'espera'} você` + (fila ? `, ${fila} na fila` : ', fila vazia') : fila ? `${fila} ${fila > 1 ? 'issues' : 'issue'} na fila, nada esperando você` : 'Nada na fila e nada esperando você';
  const leituraValida = L && L.ok && agora - L.gerado_em < 3 * 3600;
  const sub = [el('span', '', `Dados de ${ha(S.gerado_em)}`)];
  if (agora - S.gerado_em > 25 * 60) sub.push(el('span', 'selo critico', 'coleta parada há mais de 25 min'));
  if (!R) sub.push(el('span', 'selo critico', 'sem livro de rodadas'));
  for (const a of S.atencao) sub.push(el('span', 'selo ' + (a.nivel === 'critico' ? 'critico' : 'aviso'), a.texto));
  $('sub').replaceChildren(...sub);

  // ---- números
  const T = R && R.total, k = $('kpis'); k.replaceChildren();
  const dias = R ? Object.entries(R.por_dia).slice(-10).map(([d, g]) => {
    const pr = g.desfechos['abriu PR'] || 0, perd = PERDIDA.reduce((a, x) => a + (g.desfechos[x] || 0), 0), vz = g.desfechos['sem trabalho'] || 0;
    return { d, pr, perd, vz, tot: pr + perd + vz, aceitos: g.prs_aceitos, custo: g.custo_usd, sem: g.custo_sem_pr_usd || 0 };
  }) : [];
  const esperando = prs.length + perguntas.length;
  k.append(kpi('Esperando você', String(esperando), esperando === 1 ? 'item' : 'itens', prs.length ? `PR mais antigo há ${idade(prs[0].h)}` : perguntas.length ? 'issue esperando resposta' : 'nada parado'));
  if (T) {
    const perdidas = PERDIDA.reduce((a, d) => a + (T.desfechos[d] || 0), 0), nPrs = R.prs.aceitos.length + R.prs.abertos.length + R.prs.fechados_sem_aceite.length;
    k.append(kpi('PRs aceitos', String(R.prs.aceitos.length), `de ${nPrs}`, R.prs.horas_ate_aceite_mediana != null ? `mediana de ${num(R.prs.horas_ate_aceite_mediana, 1)} h até aceitar` : 'nenhum aceito ainda',
      dias.map(x => [x.d, x.aceitos, `${x.aceitos} aceitos dos abertos neste dia`]), 'c'));
    k.append(kpi('Rodadas que viraram PR', String(T.prs_abertos_pela_fabrica), `de ${T.rodadas}`, `${perdidas} perdidas em ${R.periodo.dias} dias`, dias.map(x => [x.d, x.pr, `${x.pr} PRs abertos`]), 'c'));
    k.append(kpi('Custo por PR', T.custo_por_pr_usd != null ? 'US$ ' + num(T.custo_por_pr_usd, 2) : '–', '', `US$ ${num(T.custo_sem_pr_usd, 2)} sem virar PR`, dias.map(x => [x.d, x.custo, `US$ ${num(x.custo, 2)}`]), 'l'));
  } else k.append(kpi('Na fila', String(fila), fila === 1 ? 'issue' : 'issues', 'liberadas para a fábrica'));

  // ---- esperando você
  $('esp-aux').textContent = esperando ? 'do mais antigo para o mais novo' : '';
  const lista = $('esperando'); lista.replaceChildren();
  for (const x of [...perguntas, ...prs]) {
    const a = el('a', 'item'); a.href = `https://github.com/${x.repo}/${x.pr ? 'pull' : 'issues'}/${x.n}`; a.target = '_blank'; a.rel = 'noopener';
    const d = detalhe[x.repo + '#' + x.n], corpo = el('div');
    corpo.append(el('div', 't', x.t), el('div', 'm', `${curto(x.repo)} #${x.n}` + (x.pr ? '' : ' · a fábrica devolveu a issue') + (d ? ` · +${num(d.linhas_mais)} −${num(d.linhas_menos)} · ${d.arquivos} arquivo${d.arquivos > 1 ? 's' : ''}` : '')));
    a.append(el('div', 'idade' + (x.pr ? (x.h >= 24 ? ' velho' : '') : ' resp'), x.pr ? idade(x.h) : 'responder'), corpo); lista.append(a);
  }
  if (!lista.children.length) lista.append(el('div', 'vazio', 'Nada esperando você.'));
  const outros = [];
  for (const r of S.repos) for (const p of (r.outros_prs || [])) outros.push({ h: (agora - Date.parse(p.createdAt) / 1000) / 3600, t: p.title, repo: r.repo, n: p.number, ramo: p.headRefName || '' });
  outros.sort((a, b) => b.h - a.h);
  if (outros.length) {
    const det = el('details', 'outros'), su = el('summary');
    su.append(el('span', 't', `${outros.length} ${outros.length > 1 ? 'PRs abertos' : 'PR aberto'} fora da fábrica`), el('span', 'm', `o mais antigo há ${idade(outros[0].h)}`));
    det.append(su);
    for (const x of outros) {
      const a = el('a', 'item'); a.href = `https://github.com/${x.repo}/pull/${x.n}`; a.target = '_blank'; a.rel = 'noopener';
      const corpo = el('div'); corpo.append(el('div', 't', x.t), el('div', 'm', `${curto(x.repo)} #${x.n} · ${x.ramo}`));
      a.append(el('div', 'idade', idade(x.h)), corpo); det.append(a);
    }
    lista.append(det);
  }

  // ---- leitura da IA
  $('sec-leitura').hidden = !(leituraValida && L.leituras && L.leituras.length);
  if (!$('sec-leitura').hidden) {
    $('leitura').replaceChildren(...L.leituras.map(x => { const p = el('p'); p.append(el('b', '', x.rotulo.replace(/:$/, '')), x.texto); return p; }));
    $('assin').textContent = `${L.modelo}, ${ha(L.gerado_em)}. Pode errar: confira nos números da página.`;
  }

  // ---- esteiras
  const E = R && R.execucoes_do_orca, ligadas = S.esteiras.filter(e => e.ligada && e.nome.startsWith('fabrica-'));
  $('sec-est').hidden = !E;
  if (E) {
    const c = $('esteiras'); c.replaceChildren();
    const linhas = ligadas.map(e => {
      const x = E.por_esteira_7d[e.nome] || {}, oc = x['máquina ocupada'] || 0, vz = x['fila vazia'] || 0, tot = Object.values(x).reduce((a, b) => a + b, 0);
      return { e, oc, vz, tot, rodou: tot - oc - vz, g: R.por_esteira[e.nome], fila: (S.repos.find(r => r.repo === e.repo) || { fila: [] }).fila.length };
    }).sort((a, b) => (b.g ? b.g.rodadas : 0) - (a.g ? a.g.rodadas : 0));
    for (const l of linhas) {
      const d = el('div', 'est'), maq = l.tot && l.oc / l.tot > .5 && l.fila > 0, fim = el('div', 'fim');
      fim.append(el('span', 'selo ' + (l.e.viva ? 'azul' : maq ? 'laranja' : l.fila ? 'azul' : ''), l.e.viva ? 'rodando' : maq ? `falta máquina, ${l.fila} na fila` : l.fila ? `${l.fila} na fila` : 'fila vazia'));
      d.append(el('div', 'nome', l.e.nome.replace('fabrica-', '')), el('div', 'res', l.g ? `${l.g.rodadas} ${l.g.rodadas > 1 ? 'rodadas' : 'rodada'} → ${l.g.prs_abertos_pela_fabrica} PR${l.g.prs_abertos_pela_fabrica === 1 ? '' : 's'}` : 'nenhuma rodada'));
      d.insertBefore(l.tot ? barra([[l.rodou, 'azul', 'rodou'], [l.vz, 'cinza', 'sem issue liberada'], [l.oc, 'laranja', 'máquina ocupada']], l.tot) : el('div', 'barra'), d.children[1]);
      d.insertBefore(el('div', 'cont', `${l.rodou} · ${l.vz} · ${l.oc}`), d.children[2]); d.append(fim);
      d.children[2].title = 'rodou · sem issue liberada · máquina ocupada';
      c.append(d);
    }
    const desl = S.esteiras.filter(e => !e.ligada).map(e => e.nome.replace('fabrica-', ''));
    $('est-nota').textContent = `Cada avaliação do Orca desde ${E.desde}. ` + (desl.length ? `Desligadas: ${desl.join(', ')}. ` : '') + (E.ultimos_motivos_da_trava.length ? `Último motivo da trava: ${E.ultimos_motivos_da_trava.at(-1).replace(/^ocupada: /, '')}.` : '');
  }

  // ---- rodadas por dia
  $('sec-dias').hidden = !R;
  if (R) {
    const max = Math.max(1, ...dias.map(x => x.tot)), alt = 112;
    $('dias').replaceChildren(...dias.map(x => {
      const c = el('div', 'dia'), p = el('div', 'pilha'); c.append(el('div', 'tot', x.tot ? String(x.tot) : ''));
      for (const [n, cor, rot] of [[x.pr, 'azul', 'abriu PR'], [x.perd, 'laranja', 'perdidas'], [x.vz, 'cinza', 'fila vazia']]) if (n) { const s = el('span'); s.style.height = Math.max(3, n / max * alt) + 'px'; s.style.background = `var(--${cor})`; s.title = `${x.d}: ${n} ${rot}`; p.append(s); }
      c.append(p); return c;
    }));
    $('dias-rot').replaceChildren(...dias.map(x => el('span', '', x.d)));
  }

  // ---- custo
  $('sec-custo').hidden = !(R && T && T.custo_usd > 0);
  if (!$('sec-custo').hidden) {
    const us = v => 'US$ ' + num(v, 2), max = Math.max(0.01, ...dias.map(x => x.custo)), alt = 112;
    $('custo-dias').replaceChildren(...dias.map(x => {
      const c = el('div', 'dia'), p = el('div', 'pilha'); c.append(el('div', 'tot', x.custo >= 0.5 ? num(x.custo) : ''));
      for (const [v, cor, rot] of [[x.custo - x.sem, 'azul', 'em rodadas que viraram PR'], [x.sem, 'laranja', 'em rodadas sem PR']]) if (v > 0.004) { const sp = el('span'); sp.style.height = Math.max(3, v / max * alt) + 'px'; sp.style.background = `var(--${cor})`; sp.title = `${x.d}: ${us(v)} ${rot}`; p.append(sp); }
      c.append(p); return c;
    }));
    $('custo-rot').replaceChildren(...dias.map(x => el('span', '', x.d)));
    const todas = Object.values(R.por_esteira).reduce((a, g) => a + (g.custo_usd || 0), 0), pctSem = T.custo_usd ? 100 * T.custo_sem_pr_usd / T.custo_usd : 0;
    $('custo-nota').textContent = `${us(T.custo_usd)} em ${R.periodo.dias} dias nas esteiras de fábrica, ${us(T.custo_usd / Math.max(1, R.periodo.dias))} por dia. ${num(pctSem)}% foi em rodadas que não viraram PR.`;
    $('custo-aux').textContent = `em US$ · ${num(todas, 2)} com auditorias`;
    const linhas = Object.entries(R.por_esteira).filter(([, g]) => g.rodadas).sort((a, b) => (b[1].custo_usd || 0) - (a[1].custo_usd || 0));
    $('custo-est').replaceChildren(...linhas.map(([nome, g]) => {
      const tr = el('tr'), td = (txt, cls) => { const c = el('td', cls, txt); tr.append(c); return c; }, fab = nome.startsWith('fabrica-');
      td(nome.replace('fabrica-', '')); td(num(g.rodadas), 'num'); td(fab ? num(g.prs_abertos_pela_fabrica) : '–', 'num' + (fab ? '' : ' fraco'));
      td(num(g.custo_usd, 2), 'num'); td(g.custo_sem_pr_usd ? num(g.custo_sem_pr_usd, 2) : '–', 'num' + (g.custo_sem_pr_usd ? '' : ' fraco')); td(g.custo_por_pr_usd != null ? num(g.custo_por_pr_usd, 2) : '–', 'num' + (g.custo_por_pr_usd != null ? '' : ' fraco')); return tr;
    }));
  }

  // ---- máquina
  $('maq-aux').textContent = `${m.oom_24h ? m.oom_24h + ' morte(s) por memória em 24 h' : 'sem mortes por memória'} · Orca ${m.orca_ativo ? 'ativo' : 'PARADO'}`;
  const med = (rot, v, un, pct, limA, limC) => { const d = el('div', 'med'); d.append(el('div', 'r', rot)); const vv = el('div', 'v', v + ' '); vv.append(el('small', '', un)); const t = el('div', 'trilho'), s = el('span', pct >= limC ? 'critico' : pct >= limA ? 'aviso' : ''); s.style.width = Math.min(100, Math.max(2, pct)) + '%'; t.append(s); d.append(vv, t); return d; };
  const memUso = m.mem_total_gb - m.mem_livre_gb;
  $('maquina').replaceChildren(
    med('Memória em uso', num(memUso, 1), `de ${num(m.mem_total_gb, 1)} GB`, 100 * memUso / m.mem_total_gb, 80, 92),
    med('Disco', m.disco_pct + '%', `${num(m.disco_livre_gb)} GB livres`, m.disco_pct, 85, 92),
    med('Swap', num(m.swap_usado_mb / 1024, 1), `de ${num(m.swap_total_mb / 1024, 1)} GB`, 100 * m.swap_usado_mb / Math.max(1, m.swap_total_mb), 75, 95),
    med('Carga', num(100 * m.carga[0] / m.threads) + '%', `${num(m.carga[0], 2)} em ${m.threads} threads`, 100 * m.carga[0] / m.threads, 75, 95));
  const H = E && E.maquina_ocupada_por_hora_do_dia_7d;
  $('horas').hidden = !(H && Object.keys(H).length);
  if (!$('horas').hidden) {
    const vals = [...Array(24)].map((_, h) => H[String(h).padStart(2, '0') + 'h'] || 0), mx = Math.max(...vals), calor = el('div', 'calor'), eixo = el('div', 'eixoh');
    vals.forEach((v, h) => { const s = el('span'); s.style.background = `var(--seq${v ? Math.min(4, 1 + Math.floor(3.999 * v / mx)) : 0})`; s.title = `${h}h: máquina ocupada em ${v} avaliações`; calor.append(s); eixo.append(el('span', '', h % 6 === 0 ? h + 'h' : '')); });
    $('horas').replaceChildren(el('div', 'tit', `Trava ocupada por hora do dia, 7 dias. Pico às ${vals.indexOf(mx)}h (${mx} bloqueios).`), calor, eixo);
  }

  // ---- últimas rodadas
  const ult = R ? R.ultimas_rodadas.slice(-12).reverse() : [];
  $('sec-rod').hidden = !ult.length;
  if (ult.length) {
    $('rod-aux').textContent = `${R.total.rodadas} rodadas de fábrica desde ${R.periodo.primeira_rodada}`;
    $('rodadas').replaceChildren(...ult.map(r => {
      const tr = el('tr'), td = (txt, cls) => { const c = el('td', cls, txt); tr.append(c); return c; };
      const q = /(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)$/.exec(r.id), t = q ? Date.UTC(q[1], q[2] - 1, q[3], q[4], q[5]) / 1000 : null;
      const viva = !r.pr && S.sessoes.automacao.some(s => s.nome === r.id);
      td().append(el('span', 'selo ' + (viva ? 'azul' : r.desfecho in TOM ? TOM[r.desfecho] : 'laranja'), viva ? 'rodando' : r.desfecho));
      td(r.esteira.replace('fabrica-', '')); td(r.issue ? '#' + r.issue : '–', r.issue ? '' : 'fraco'); td(r.pr ? '#' + r.pr + (r.pr_estado === 'MERGED' ? ' aceito' : r.pr_estado === 'OPEN' ? ' aberto' : '') : '–', r.pr ? '' : 'fraco');
      td(num(r.trabalho_min, 1) + ' min', 'num'); td('US$ ' + num(r.custo_usd, 2), 'num'); td(t ? ha(t) : '', 'num fraco'); return tr;
    }));
  }
}

async function carrega() {
  let S, R = null, L = null;
  try { S = await busca('saude.json', 'json'); } catch (e) { $('titulo').textContent = 'Não consegui ler os dados da fábrica'; $('sub').textContent = e.message; return; }
  try { R = await busca('rodadas-resumo.json', 'json'); } catch (e) { }
  try { L = await busca('ia/leitura.json', 'json'); } catch (e) { }
  try { $('bruto').textContent = await busca('saude.txt', 'text'); } catch (e) { }
  try { desenha(S, R, L); } catch (e) { $('sub').replaceChildren(el('span', 'selo critico', 'Erro ao desenhar a página: ' + e.message)); }
}
carrega(); setInterval(carrega, 60000);
</script>
</body>
</html>
PAGINA
chmod 644 "$D/index.html"

cat > /etc/systemd/system/fabrica-painel.service <<'EOF'
[Unit]
Description=Painel da fábrica: regrava saude.json
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/fabrica-saude --publicar
# o livro de rodadas (fabrica-rodadas.sh); o "-" deixa a coleta seguir se ele falhar ou não estiver instalado
ExecStart=-/usr/local/sbin/fabrica-rodadas
TimeoutStartSec=600
EOF
cat > /etc/systemd/system/fabrica-painel.timer <<'EOF'
[Unit]
Description=Painel da fábrica: coleta a cada 10 min
[Timer]
OnBootSec=2min
OnUnitActiveSec=10min
[Install]
WantedBy=timers.target
EOF
cat > /etc/systemd/system/fabrica-painel-web.service <<EOF
[Unit]
Description=Painel da fábrica: servidor de arquivos só no localhost
After=network.target
[Service]
ExecStart=/usr/bin/python3 -m http.server $PORTA --bind 127.0.0.1 --directory $D
DynamicUser=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
echo "coletando a primeira vez (1 a 2 min)…"
systemctl start fabrica-painel.service
systemctl enable --now fabrica-painel.timer fabrica-painel-web.service >/dev/null 2>&1
systemctl restart fabrica-painel-web.service; sleep 1
echo "saude.json: $(stat -c '%s bytes, %y' $D/saude.json | cut -c1-40)"
echo "página no localhost: HTTP $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$PORTA/) ; json: HTTP $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$PORTA/saude.json)"
echo "escuta: $(ss -ltn | grep ":$PORTA " | awk '{print $4}')"
systemctl list-timers fabrica-painel.timer --no-pager | head -2 || true
echo
echo "== Tailscale (nada foi publicado ainda)"
tailscale version | head -1 || true
echo "-- o que já está publicado por este host:"; tailscale serve status 2>&1 | head -15 || true
echo "-- nome na tailnet: $(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null)"
# o tailscale serve só aceita https em 443, 8443 e 10000: sugere a primeira que este host ainda não usa
usadas=$(tailscale serve status 2>/dev/null | grep '^https://' || true); HTTPS=""
for p in 8443 10000 443; do
  case $p in 443) echo "$usadas" | grep -q 'ts\.net (' && continue;; *) echo "$usadas" | grep -q ":$p (" && continue;; esac
  HTTPS=$p; break
done
if echo "$(tailscale serve status 2>/dev/null)" | grep -q "proxy http://\(127.0.0.1\|localhost\):$PORTA\$"; then echo "-- o painel já está publicado (veja acima)"
elif [ -n "$HTTPS" ]; then echo "-- para publicar na tailnet (só você roda; muda a exposição de rede): tailscale serve --bg --https=$HTTPS http://127.0.0.1:$PORTA"
else echo "-- as três portas https do tailscale serve (443, 8443, 10000) já estão em uso neste host"; fi
