#!/usr/bin/env python3
"""quadro.py <fabrica.json> --pipeline-board <pasta do plugin> [--saida DIR] [--dados dados.json] [--sem-fotos]

Coleta PRs e issues no GitHub (somente leitura, via `gh`) e gera board-artifact.html:
aba "Painel" (o que passou, o que está preso, quem decide) e uma aba de fluxo por fábrica (pipeline-board).
Falha de consulta INTERROMPE: quadro com zero falso é pior que quadro nenhum."""
import argparse, base64, datetime as dt, html, json, pathlib, statistics as st, subprocess as sp, sys, time, urllib.request

AQUI = pathlib.Path(__file__).resolve().parent

def api(p):
    for tentativa in range(3):  # rede instável derruba consulta paginada
        r = sp.run(["gh", "api", p, "--paginate", "--slurp"], capture_output=True, text=True, timeout=180)
        if not r.returncode:
            break
        time.sleep(5 * (tentativa + 1))
    if r.returncode:
        sys.exit(f"consulta falhou, quadro não gerado: {p}: {r.stderr[:200]}")
    out = []
    for pg in json.loads(r.stdout):
        out += pg if isinstance(pg, list) else [pg]
    return out

T = lambda s: dt.datetime.fromisoformat(s.replace("Z", "+00:00"))

def coletar(cfg):
    agora = dt.datetime.now(dt.timezone.utc)
    d = {"prs": [], "issues": [], "pedidos": [], "em": dt.datetime.now().strftime("%d/%m %H:%M")}
    autores = [p["login"] for p in cfg["pessoas"] if not p.get("aprova")]
    for r in cfg["repos"]:
        repo = r["repo"]
        for p in api(f"repos/{repo}/pulls?state=all&per_page=100"):
            ramo = p["head"]["ref"]
            # só PR de branch fabrica/issue-N do próprio repositório (fork não conta)
            if not ramo.startswith("fabrica/issue-") or (p["head"].get("repo") or {}).get("full_name", "").lower() != repo.lower():
                continue
            fim = ramo.split("-")[-1]
            iss = int(fim) if fim.isdigit() else None
            x = {"repo": repo, "pr": p["number"], "issue": iss, "titulo": p["title"][:90],
                 "estado": "aceito" if p["merged_at"] else "aberto" if p["state"] == "open" else "fechado",
                 "h_ate_decisao": (T(p["merged_at"] or p["closed_at"]) - T(p["created_at"])).total_seconds() / 3600 if p["closed_at"] else None,
                 "h_aberto": (agora - T(p["created_at"])).total_seconds() / 3600 if p["state"] == "open" else None,
                 "min_liberar_ate_pr": None}
            if iss:
                lab = [e["created_at"] for e in api(f"repos/{repo}/issues/{iss}/events?per_page=100")
                       if e["event"] == "labeled" and e["label"]["name"] == "agente" and e["created_at"] <= p["created_at"]]
                if lab:
                    x["min_liberar_ate_pr"] = (T(p["created_at"]) - T(lab[-1])).total_seconds() / 60
            d["prs"].append(x)
        for i in api(f"repos/{repo}/issues?state=open&per_page=100"):
            if "pull_request" not in i:
                d["issues"].append({"repo": repo, "n": i["number"], "labels": [l["name"] for l in i["labels"]], "titulo": i["title"][:80]})
        for a in autores:
            for i in api(f"repos/{repo}/issues?state=all&creator={a}&per_page=100"):
                if "pull_request" not in i:
                    d["pedidos"].append({"autor": a, "repo": repo, "n": i["number"], "estado": i["state"], "titulo": i["title"][:90],
                                         "labels": [l["name"] for l in i["labels"]]})
    return d

def foto(p, sem_rede):
    if not sem_rede:
        try:
            with urllib.request.urlopen(f"https://github.com/{p['login']}.png?size=96", timeout=20) as r:
                return f"data:{r.headers.get_content_type()};base64," + base64.b64encode(r.read()).decode()
        except OSError as e:
            print(f"aviso: sem foto de {p['login']} ({e}); uso a inicial", file=sys.stderr)
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96"><rect width="96" height="96" fill="#dfe2ea"/><text x="48" y="62" font-size="42" text-anchor="middle" font-family="sans-serif" fill="#14161c">{html.escape(p["nome"][:1])}</text></svg>'
    return "data:image/svg+xml;base64," + base64.b64encode(svg.encode()).decode()

med = lambda v: st.median(v) if v else None

def tempo(h):
    if h is None: return "sem dado"
    return f"{h*60:.0f} min" if h < 1 else f"{h:.1f} h" if h < 48 else f"{h/24:.1f} dias"

def numeros(d, repo):
    q = [p for p in d["prs"] if p["repo"] == repo]
    com = {p["issue"] for p in q if p["estado"] == "aberto"}
    I = [i for i in d["issues"] if i["repo"] == repo and i["n"] not in com]
    abertos = [p for p in q if p["estado"] == "aberto"]
    return {"sem": sum(not {"agente", "em-andamento", "needs-human"} & set(i["labels"]) for i in I),
            "fila": sum("agente" in i["labels"] and not {"needs-human", "em-andamento"} & set(i["labels"]) for i in I),
            "and": sum("em-andamento" in i["labels"] and "needs-human" not in i["labels"] for i in I),
            "humano": sum("needs-human" in i["labels"] for i in I),
            "prs": len(q), "aceitos": sum(p["estado"] == "aceito" for p in q), "abertos": len(abertos),
            "idade": med([p["h_aberto"] for p in abertos]), "velhos": sum(p["h_aberto"] > 24 for p in abertos),
            # inclui espera na fila + sessão: o GitHub não separa as duas
            "ate_pr": med([p["min_liberar_ate_pr"] / 60 for p in q if p["min_liberar_ate_pr"] is not None]),
            "decisao": med([p["h_ate_decisao"] for p in q if p["estado"] == "aceito"])}

def montar_painel(cfg, d, sem_fotos):
    item = lambda repo, tipo, n, titulo, h=None: {"n": n, "t": titulo, "h": h, "k": "PR" if tipo == "pr" else "Issue",
        "u": f"https://github.com/{repo}/{'pull' if tipo == 'pr' else 'issues'}/{n}"}
    F = []
    for r in cfg["repos"]:
        repo = r["repo"]
        prs = [p for p in d["prs"] if p["repo"] == repo]
        abertos = [p for p in prs if p["estado"] == "aberto"]
        com = {p["issue"] for p in abertos}
        iss = [i for i in d["issues"] if i["repo"] == repo and i["n"] not in com]  # issue com PR aberto conta só na decisão
        pega = lambda f: [item(repo, "i", i["n"], i["titulo"]) for i in iss if f(set(i["labels"]))]
        n = numeros(d, repo)
        F.append({"nome": r["nome"], "repo": repo, "quem": r.get("liberam", []), "ligada": r.get("ligada", False), "minutos": r.get("minutos", []),
                  "backlog": n["sem"], "ajuda": pega(lambda l: "needs-human" in l),
                  "agente": pega(lambda l: "em-andamento" in l and "needs-human" not in l),
                  "fila": pega(lambda l: "agente" in l and not {"em-andamento", "needs-human"} & l),
                  "decidir": [item(repo, "pr", p["pr"], p["titulo"], p["h_aberto"]) for p in abertos],
                  "passaram": [item(repo, "pr", p["pr"], p["titulo"]) for p in prs if p["estado"] == "aceito"],
                  # o GitHub não separa fila de sessão: o total vai em "sessao" e "espera" fica sem dado
                  "tempos": {"espera": None, "sessao": n["ate_pr"], "decisao": n["decisao"]}})
    ped = []
    for c in d["pedidos"]:
        l = set(c["labels"])
        tem_pr = any(p["repo"] == c["repo"] and p["issue"] == c["n"] and p["estado"] == "aberto" for p in d["prs"])
        s = "PR para decidir" if tem_pr else "fechada" if c["estado"] == "closed" else "esperando pessoa" if "needs-human" in l else \
            "com o agente" if "em-andamento" in l else "na fila" if "agente" in l else "ainda não liberada"
        ped.append({"autor": c["autor"], "n": c["n"], "t": c["titulo"], "repo": c["repo"].split("/")[1], "s": s,
                    "u": f"https://github.com/{c['repo']}/issues/{c['n']}"})
    dados = {"f": F, "pedidos": ped, "em": d["em"], "desde": cfg.get("desde", "o início"), "pessoas": cfg["pessoas"],
             "foto": {p["login"]: foto(p, sem_fotos) for p in cfg["pessoas"]}}
    pag = (AQUI / "painel.html").read_text()
    pag = pag.replace("Fábricas de software", html.escape(cfg.get("titulo", "Fábricas de software")))
    pag = pag.replace('"espera na fila"', '"fila (não medida)"').replace('"agente até o PR"', '"liberar até o PR"')
    return pag.replace("__DADOS__", json.dumps(dados, ensure_ascii=False).replace("<", "\\u003c"))

def mapa(cfg, d, r):
    """Spec do pipeline-board para uma fábrica: o que é HUMANO e o que é AUTO."""
    n = numeros(d, r["repo"]); k = "".join(c if c.isalnum() else "-" for c in r["nome"])
    nomes = {p["login"]: p["nome"] for p in cfg["pessoas"]}
    quem = " ou ".join(nomes.get(x, x) for x in r.get("liberam", [])) or "ninguém configurado"
    dono = next((p["nome"] for p in cfg["pessoas"] if p.get("aprova")), cfg["pessoas"][0]["nome"])
    gargalo = n["velhos"] > 0
    def card(cid, titulo, col, humano, resumo, faz, por, atencao):
        trava = gargalo and cid == "decisao"
        return {"id": f"{k}-{cid}", "title": ("▲ GARGALO · " if trava else "") + titulo, "col": col, "row": 0 if humano else 1, "width": 290,
                "tone": "warn" if trava else "", "summary": resumo,
                "steps": [{"id": f"{k}-{cid}-s", "name": titulo, "meta": resumo,
                           "case": {"name": titulo, "rows": [["O que acontece", faz], ["Quem faz", por], ["Atenção", atencao]]}}]}
    C = [card("liberar", "HUMANO · Liberar", 0, True, f"{n['sem']} sem agente · {n['humano']} needs-human", "Escolhe a issue, confere se está clara e põe a etiqueta agente.", quem, "A fila ignora etiqueta posta por quem não está na lista de liberadores."),
         card("fila", "AUTO · Fila", 1, False, f"{n['fila']} na fila", "Confere a máquina e a fila e pega a issue liberada mais antiga.", "Script no host", "Máquina ocupada pula a rodada."),
         card("sessao", "AUTO · Agente", 2, False, f"{n['and']} em andamento · liberar→PR {tempo(n['ate_pr'])}", "Entende, constrói, verifica, abre o PR e revisa.", "Agente no host", "A etiqueta em-andamento não prova que há sessão viva."),
         card("pr", "AUTO · PR e CI", 3, False, f"{n['prs']} PRs da fábrica", "CI e classificação de risco rodam no PR.", "Agente e GitHub Actions", "O tempo de CI não é medido aqui."),
         card("decisao", "HUMANO · Decidir", 4, True, f"{n['abertos']} abertos · {n['aceitos']} aceitos", "Confere, pede ajuste ou faz o merge.", dono, f"Idade mediana dos abertos: {tempo(n['idade'])}. Comentário no PR não faz a fila pegar de novo.")]
    ids = [c["id"] for c in C]
    return {"title": f"Fábrica {r['nome']}", "subtitle": r["repo"], "generated": dt.date.today().isoformat(), "lang": "pt", "ask": False,
            "cards": C, "edges": [[a, b, "", "fail" if gargalo and b.endswith("decisao") else ""] for a, b in zip(ids, ids[1:])], "labels": {"case": "Como funciona"}}

CASCA = '''<title>__TITULO__</title>
<style>
:root{--bg:#fbfbfa;--ink:#131313;--line:#d4d4cf;--blue:#2a78d6}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#101216;--ink:#f2f2f0;--line:#3a3f48;--blue:#5a9cf0;color-scheme:dark}}
:root[data-theme="dark"]{--bg:#101216;--ink:#f2f2f0;--line:#3a3f48;--blue:#5a9cf0;color-scheme:dark}
html,body{height:100%;margin:0;overflow:hidden;background:var(--bg);color:var(--ink);font:14px system-ui,sans-serif}
body{display:flex;flex-direction:column}
nav{display:flex;gap:6px;overflow-x:auto;padding-block:8px;padding-inline:16px;border-bottom:1px solid var(--line);flex:none}
nav button{flex:none;font:inherit;color:inherit;background:transparent;border:1px solid var(--line);border-radius:8px;padding:7px 12px;cursor:pointer}
nav button[aria-selected="true"]{border-color:var(--blue);color:var(--blue);font-weight:600}
iframe{flex:1;width:100%;border:0;min-height:0}
</style>
<nav role="tablist">__ABAS__</nav>
<iframe id="quadro" title="Quadro"></iframe>
<script>
const V=__DADOS__, f=document.getElementById("quadro"), bs=[...document.querySelectorAll("nav button")];
function show(k){if(!V[k])k="painel";bs.forEach(b=>b.setAttribute("aria-selected",String(b.dataset.v===k)));f.srcdoc=V[k];}
f.addEventListener("load",()=>{try{const t=document.documentElement.dataset.theme;if(t)f.contentDocument.documentElement.dataset.theme=t;}catch(e){}});
bs.forEach(b=>b.onclick=()=>{location.hash=b.dataset.v});
addEventListener("hashchange",()=>show(location.hash.slice(1)));
show(location.hash.slice(1));
</script>
'''

def main():
    a = argparse.ArgumentParser(description=__doc__)
    a.add_argument("config"); a.add_argument("--pipeline-board", required=True, help="pasta do plugin pipeline-board (a que tem scripts/build.py)")
    a.add_argument("--saida", default="."); a.add_argument("--dados", help="usa um dados.json já coletado, sem consultar o GitHub")
    a.add_argument("--sem-fotos", action="store_true")
    o = a.parse_args()
    cfg = json.loads(pathlib.Path(o.config).read_text())
    pb = pathlib.Path(o.pipeline_board) / "scripts"
    if not (pb / "build.py").is_file():
        sys.exit(f"não achei {pb/'build.py'}: instale o plugin pipeline-board")
    sys.path.insert(0, str(pb)); import build
    saida = pathlib.Path(o.saida); saida.mkdir(parents=True, exist_ok=True)
    d = json.loads(pathlib.Path(o.dados).read_text()) if o.dados else coletar(cfg)
    if not o.dados:
        (saida / "dados.json").write_text(json.dumps(d, ensure_ascii=False, indent=1))
    paginas = {"painel": montar_painel(cfg, d, o.sem_fotos)}
    abas = [("painel", "Painel")]
    for i, r in enumerate(cfg["repos"]):
        paginas[f"f{i}"] = build.montar(mapa(cfg, d, r)); abas.append((f"f{i}", r["nome"]))
    botoes = "".join(f'<button type="button" role="tab" data-v="{k}">{html.escape(v)}</button>' for k, v in abas)
    js = json.dumps(paginas, ensure_ascii=False).replace("<", "\\u003c").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    pag = CASCA.replace("__TITULO__", html.escape(cfg.get("titulo", "Fábricas de software"))).replace("__ABAS__", botoes).replace("__DADOS__", js)
    (saida / "board-artifact.html").write_text(pag); (saida / "painel.html").write_text(paginas["painel"])
    for r in cfg["repos"]:
        n = numeros(d, r["repo"]); print(f"{r['nome']}: fila={n['fila']} andamento={n['and']} abertos={n['abertos']} (>24h {n['velhos']}) aceitos={n['aceitos']} needs-human={n['humano']}")
    print(f"{saida/'board-artifact.html'}: {len(pag)//1024} KB, {len(abas)} abas")

if __name__ == "__main__":
    main()
