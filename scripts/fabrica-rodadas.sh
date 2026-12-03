#!/usr/bin/env bash
# Instala /usr/local/sbin/fabrica-rodadas no host da fábrica (rodar como root, depois do fabrica-saude.sh):
#   ssh root@HOST 'bash -s' < scripts/fabrica-rodadas.sh
# O fabrica-saude é uma foto do agora. Este é o livro de rodadas: uma linha por rodada de automação, com o que ela pegou,
# como terminou, quanto durou e custou e o que aconteceu com o PR. Lê o que já está guardado no host (as conversas de cada
# rodada em ~agents/.claude/projects, o diário do vigia) e o GitHub; não muda nada da fábrica.
# Grava em /var/lib/fabrica-painel: rodadas.jsonl (o livro, acumulativo: a linha fica mesmo depois de a conversa ser apagada)
# rodadas-resumo.json (agregados por esteira, por dia e por PR, que é o que as análises leem) e execucoes.jsonl (cada avaliação
# de esteira pelo Orca, 30 dias: rodou, fila vazia ou máquina ocupada).
# "Custo" é o custo equivalente de API que o Claude Code registra na conversa; na assinatura não é cobrança, é medida de esforço.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }
install -d -m 755 /var/lib/fabrica-painel

cat > /usr/local/sbin/fabrica-rodadas <<'RODADAS'
#!/usr/bin/env python3
"""fabrica-rodadas [--formato]: atualiza o livro de rodadas e o resumo. Só leitura da fábrica."""
import collections, datetime as dt, glob, json, os, re, shlex, statistics, subprocess, sys, time

P = "/home/agents/.claude/projects"
D = "/var/lib/fabrica-painel"
LIVRO, RESUMO, EXEC = D + "/rodadas.jsonl", D + "/rodadas-resumo.json", D + "/execucoes.jsonl"
ORCA = "/opt/orca-server/bin/orca-ide"
V = 2            # versão da leitura: mudou a forma de ler a conversa, relê tudo o que ainda existe
PAUSA = 15 * 60  # intervalo maior que isso entre duas mensagens não conta como trabalho
os.environ["PATH"] = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
if os.geteuid() != 0:
    sys.exit("rode como root")


def sh(args, t=60):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=t).stdout
    except Exception:
        return ""


def ag(cmd, t=90):
    return sh(["runuser", "-l", "agents", "-c", "export PATH=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin; " + cmd], t)


def js(txt, padrao):
    try:
        return json.loads(txt)
    except Exception:
        return padrao


def iso(ts):
    return dt.datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()


def texto_de(conteudo):
    if isinstance(conteudo, str):
        return conteudo
    if isinstance(conteudo, list):
        return " ".join(texto_de(b.get("content") if b.get("type") == "tool_result" else b.get("text", "")) for b in conteudo if isinstance(b, dict))
    return ""


def le_rodada(pasta, nome):
    """Uma pasta de conversa -> uma linha do livro."""
    m = re.match(r"auto-(.+)-run-(\d+)-(\d{8}T\d{4})$", nome)
    r = {"id": nome, "esteira": m.group(1), "n": int(m.group(2)),
         "agendada": dt.datetime.strptime(m.group(3), "%Y%m%dT%H%M").replace(tzinfo=dt.timezone.utc).timestamp()}
    t0 = t1 = t_pr = None
    marcas = []
    custo = linhas_mais = linhas_menos = api_ms = 0
    tokens, modelos, comandos = collections.Counter(), collections.Counter(), []
    prs, turnos, fila_vazia, ultima_fala = set(), 0, None, ""
    arquivos = glob.glob(pasta + "/*.jsonl")
    for f in arquivos:
        ultimo_custo = None
        for l in open(f, errors="replace"):
            try:
                j = json.loads(l)
            except Exception:
                continue
            tipo = j.get("type")
            if tipo == "cost-state":
                ultimo_custo = j
            elif tipo == "pr-link" and j.get("prNumber"):
                prs.add((j.get("prRepository") or "", int(j["prNumber"])))
            if tipo not in ("user", "assistant"):
                continue
            ts = j.get("timestamp")
            if ts:
                t0, t1 = min(t0 or ts, ts), max(t1 or ts, ts)
                marcas.append(iso(ts))
            msg = j.get("message") if isinstance(j.get("message"), dict) else {}
            if tipo == "assistant":
                turnos += 1
                if msg.get("model"):
                    modelos[msg["model"]] += 1
                for k, v in (msg.get("usage") or {}).items():
                    if isinstance(v, (int, float)):
                        tokens[k] += v
                for b in msg.get("content") if isinstance(msg.get("content"), list) else []:
                    if b.get("type") == "tool_use" and b.get("name") == "Bash":
                        comandos.append(str((b.get("input") or {}).get("command", "")))
                        if ts and "gh pr create" in comandos[-1]:
                            t_pr = min(t_pr or iso(ts), iso(ts))
                    elif b.get("type") == "text" and b.get("text", "").strip() and not j.get("isSidechain"):
                        ultima_fala = b["text"].strip()
            else:
                for b in msg.get("content") if isinstance(msg.get("content"), list) else []:
                    if isinstance(b, dict) and b.get("type") == "tool_result" and fila_vazia is None and comandos and "fabrica-fila" in comandos[-1]:
                        fila_vazia = not re.search(r"\d", texto_de(b.get("content")))
        if ultimo_custo:
            custo += ultimo_custo.get("totalCostUSD") or 0
            api_ms += ultimo_custo.get("totalAPIDuration") or 0
            linhas_mais += ultimo_custo.get("totalLinesAdded") or 0
            linhas_menos += ultimo_custo.get("totalLinesRemoved") or 0
    todos = "\n".join(comandos)
    marcas.sort()
    ativo = lambda ate: sum(b - a for a, b in zip(marcas, marcas[1:]) if b - a <= PAUSA and b <= ate)
    issue = re.search(r"gh issue edit (\d+)[^\n]*--add-label em-andamento", todos)
    vista = re.search(r"gh issue view (\d+)", todos)
    pr_criado = re.search(r"gh pr create", todos)
    r.update({
        "inicio": iso(t0) if t0 else None, "fim": iso(t1) if t1 else None,
        "duracao_min": round((iso(t1) - iso(t0)) / 60, 1) if t0 and t1 else 0,   # do primeiro ao último recado, com as pausas
        "trabalho_min": round(ativo(float("inf")) / 60, 1),                       # só o tempo em que houve conversa
        "ate_pr_min": round(ativo(t_pr) / 60, 1) if t_pr else None,
        "turnos": turnos, "sessoes": len(arquivos), "modelos": dict(modelos),
        "tokens_saida": tokens.get("output_tokens", 0),
        "tokens_entrada": tokens.get("input_tokens", 0) + tokens.get("cache_creation_input_tokens", 0) + tokens.get("cache_read_input_tokens", 0),
        "custo_usd": round(custo, 2), "api_min": round(api_ms / 60000, 1), "linhas_mais": linhas_mais, "linhas_menos": linhas_menos,
        "issue": int(issue.group(1)) if issue else int(vista.group(1)) if vista else None,
        "pegou": bool(issue), "issues_criadas": len(re.findall(r"gh issue create", todos)), "v": V,
        "pr": sorted(prs)[-1][1] if prs else None, "pr_repo": sorted(prs)[-1][0] if prs else None,
        "tentou_pr": bool(pr_criado), "devolveu": bool(re.search(r"--remove-label em-andamento", todos)) and not prs,
        "marcou_needs_human": bool(re.search(r"--add-label[^\n]*needs-human", todos)),
        "revisor": "kimi" if "fabrica-revisor-kimi" in todos else "gemini" if "fabrica-revisor-gemini" in todos else None,
        "workers": len(re.findall(r"orchestration worker-start", todos)),
        "fila_vazia": bool(fila_vazia), "ultima_fala": " ".join(ultima_fala.split())[:400], "visto_em": time.time(),
    })
    return r


def desfecho(r):
    if r.get("pr"):
        return "abriu PR"
    prazo = r.get("vigia") == "prazo" and r.get("duracao_min", r.get("trabalho_min", 0)) > 30
    if not r["esteira"].startswith("fabrica-"):   # auditoria, deps, scout: não abrem PR
        return "abriu issue" if r.get("issues_criadas") else "estourou o prazo" if prazo else "terminou sem abrir issue"
    if r.get("devolveu") or r.get("marcou_needs_human"):
        return "devolveu a issue"
    if prazo:
        return "estourou o prazo"
    if r.get("fila_vazia"):
        return "sem trabalho"
    if r.get("issue") and not r.get("pegou"):
        return "olhou a issue e não pegou"
    if not r.get("issue") and r.get("turnos", 0) <= 6:
        return "sem trabalho"
    return "sem resultado"


# ---- livro atual
livro = collections.OrderedDict()
try:
    for l in open(LIVRO):
        try:
            x = json.loads(l)
            livro[x["id"]] = x
        except Exception:
            pass
except OSError:
    pass

# ---- conversas: relê só as pastas mexidas desde a última visita
for pasta in sorted(glob.glob(P + "/*auto-*-run-*")):
    m = re.search(r"(auto-[A-Za-z0-9.-]+-run-\d+-\d{8}T\d{4})$", pasta)
    if not m:
        continue
    nome = m.group(1)
    mexida = max([os.path.getmtime(f) for f in glob.glob(pasta + "/*.jsonl")] or [0])
    if nome in livro and livro[nome].get("visto_em", 0) > mexida and livro[nome].get("v") == V:
        continue
    velho = livro.get(nome, {})
    livro[nome] = {**{k: velho[k] for k in ("vigia", "vigia_quando") if k in velho}, **le_rodada(pasta, nome)}

# ---- vigia: o que ele fez com cada rodada
for l in sh(["journalctl", "-t", "fabrica-vigia", "--no-pager", "-o", "short-iso"]).splitlines():
    m = re.match(r"(\S+) \S+ fabrica-vigia\[\d+\]: encerrando \w+ (auto-\S+?): (.*)", l)
    if m and m.group(2) in livro:
        livro[m.group(2)]["vigia"] = "prazo" if "(prazo" in m.group(3) else "com PR" if "PR #" in m.group(3) else "sem PR"
        livro[m.group(2)]["vigia_quando"] = m.group(1)

# ---- repositório de cada esteira (do saude.json) e PRs no GitHub
saude = js(open(D + "/saude.json").read() if os.path.exists(D + "/saude.json") else "", {})
repo_de = {e["nome"]: e["repo"] for e in saude.get("esteiras", [])}
prs = {}
for repo in sorted({v for k, v in repo_de.items() if k.startswith("fabrica-") and re.fullmatch(r"[\w.-]+/[\w.-]+", v)}):
    for pr in js(ag(f"timeout 80 gh pr list -R {repo} --state all --search 'head:fabrica' --limit 300 --json number,title,state,createdAt,mergedAt,closedAt,additions,deletions,changedFiles,reviewDecision,comments,reviews,headRefName"), []):
        fim = pr.get("mergedAt") or pr.get("closedAt")
        im = re.search(r"issue-(\d+)", pr.get("headRefName", ""))
        prs[(repo, pr["number"])] = {
            "repo": repo, "pr": pr["number"], "titulo": pr.get("title", "")[:120], "estado": pr["state"], "issue": int(im.group(1)) if im else None,
            "aberto_em": iso(pr["createdAt"]), "fechado_em": iso(fim) if fim else None,
            "horas_ate_fechar": round((iso(fim) - iso(pr["createdAt"])) / 3600, 1) if fim else None,
            "horas_aberto": None if fim else round((time.time() - iso(pr["createdAt"])) / 3600, 1),
            "linhas_mais": pr.get("additions"), "linhas_menos": pr.get("deletions"), "arquivos": pr.get("changedFiles"),
            "comentarios": len(pr.get("comments") or []), "revisoes": len(pr.get("reviews") or []), "decisao": pr.get("reviewDecision") or None,
        }
for r in livro.values():
    r["repo"] = repo_de.get(r["esteira"]) or r.get("pr_repo") or r.get("repo")
    r["desfecho"] = desfecho(r)
    p = prs.get((r["repo"], r.get("pr"))) if r.get("pr") else None
    if p:
        r["pr_estado"], r["pr_horas_ate_fechar"] = p["estado"], p["horas_ate_fechar"]
        p["custo_usd"], p["trabalho_min"], p["ate_pr_min"], p["rodada"] = r["custo_usd"], r["trabalho_min"], r.get("ate_pr_min"), r["id"]

with open(LIVRO + ".tmp", "w") as f:
    for r in sorted(livro.values(), key=lambda r: r["agendada"]):
        f.write(json.dumps(r, ensure_ascii=False) + "\n")
os.chmod(LIVRO + ".tmp", 0o644)
os.replace(LIVRO + ".tmp", LIVRO)

# ---- execuções do Orca: toda vez que uma esteira foi avaliada, e por que não rodou
execs, chaves_orca = collections.OrderedDict(), []
try:
    for l in open(EXEC):
        try:
            x = json.loads(l)
            execs[x["id"]] = x
        except Exception:
            pass
except OSError:
    pass
cursor = None
for _ in range(1 if execs else 30):   # na primeira vez busca o histórico inteiro; depois, só a página mais nova
    d = js(ag(f"{ORCA} automations runs --limit 200 --json" + (f" --cursor {shlex.quote(cursor)}" if cursor else "")), {})
    res = d.get("result") if isinstance(d.get("result"), dict) else {}
    chaves_orca = sorted(res.keys())
    runs = res.get("runs") or []
    for x in runs:
        pre = x.get("precheckResult") or {}
        linha = ((pre.get("stdout") or "").strip().splitlines() or [""])[0][:160]
        motivo = None
        if x.get("status") == "skipped_precheck":
            motivo = ("fila com erro" if "FILA COM ERRO" in (pre.get("stdout") or "") else
                      "fila vazia" if linha.startswith("livre") else "precheck passou do prazo" if pre.get("timedOut")
                      else "máquina ocupada" if linha else "precheck falhou")
        execs[x["id"]] = {"id": x["id"], "esteira": re.sub(r" run \d+$", "", x.get("title") or ""), "n": x.get("runNumber"),
                          "quando": (x.get("scheduledFor") or x.get("createdAt") or 0) / 1000, "status": x.get("status"),
                          "motivo": motivo, "trava": linha, "gatilho": x.get("trigger")}
    cursor = next((v for k, v in res.items() if k != "runs" and isinstance(v, str) and v), None)
    if not runs or not cursor:
        break
ex = sorted((x for x in execs.values() if x["quando"] > time.time() - 30 * 86400), key=lambda x: x["quando"])
with open(EXEC + ".tmp", "w") as f:
    for x in ex:
        f.write(json.dumps(x, ensure_ascii=False) + "\n")
os.chmod(EXEC + ".tmp", 0o644)
os.replace(EXEC + ".tmp", EXEC)

# ---- resumo para as análises
rod = sorted(livro.values(), key=lambda r: r["agendada"])
dia = lambda t: dt.datetime.fromtimestamp(t).strftime("%d/%m")
med = lambda xs: round(statistics.median(xs), 1) if xs else None


def grupo(itens):
    com_pr = [r for r in itens if r["desfecho"] == "abriu PR"]
    custo = round(sum(r["custo_usd"] for r in itens), 2)
    return {
        "rodadas": len(itens), "desfechos": dict(collections.Counter(r["desfecho"] for r in itens)),
        "prs_abertos_pela_fabrica": len(com_pr), "prs_aceitos": sum(r.get("pr_estado") == "MERGED" for r in com_pr),
        "custo_usd": custo, "custo_sem_pr_usd": round(sum(r["custo_usd"] for r in itens if r["desfecho"] != "abriu PR"), 2),
        "custo_por_pr_usd": round(custo / len(com_pr), 2) if com_pr else None,
        "minutos_ate_pr_mediana": med([r.get("ate_pr_min") or r["trabalho_min"] for r in com_pr]),
        "tokens_saida": sum(r["tokens_saida"] for r in itens),
    }


por_esteira, por_dia = collections.OrderedDict(), collections.OrderedDict()
for r in rod:
    por_esteira.setdefault(r["esteira"], []).append(r)
    por_dia.setdefault(dia(r["agendada"]), []).append(r)
lista_prs = sorted(prs.values(), key=lambda p: p["aberto_em"])
fab = [r for r in rod if r["esteira"].startswith("fabrica-")]
o_que = lambda x: x["motivo"] or x["status"] or "?"


def conta(itens, chave):
    g = collections.OrderedDict()
    for x in itens:
        g.setdefault(chave(x), collections.Counter())[o_que(x)] += 1
    return {k: dict(v) for k, v in g.items()}


ex7 = [x for x in ex if x["quando"] > time.time() - 7 * 86400]
ocupada = [x for x in ex7 if x["motivo"] == "máquina ocupada"]
resumo = {
    "gerado_em": int(time.time()),
    "aviso": "Custo é o custo equivalente de API registrado pelo Claude Code; na assinatura é medida de esforço, não cobrança. "
             "Rodadas cuja conversa já foi apagada antes da primeira leitura não estão no livro.",
    "periodo": {"primeira_rodada": dia(rod[0]["agendada"]) if rod else None, "ultima_rodada": dia(rod[-1]["agendada"]) if rod else None, "dias": len(por_dia)},
    "total": grupo(fab),
    "total_o_que_e": "só as esteiras fabrica-* (as que implementam issue e abrem PR); auditoria, deps e scout estão em por_esteira",
    "por_esteira": {k: grupo(v) for k, v in por_esteira.items()},
    "por_dia": {k: grupo(v) for k, v in por_dia.items()},
    "prs": {
        "abertos": [p for p in lista_prs if p["estado"] == "OPEN"],
        "aceitos": [p for p in lista_prs if p["estado"] == "MERGED"],
        "fechados_sem_aceite": [p for p in lista_prs if p["estado"] == "CLOSED"],
        "horas_ate_aceite_mediana": med([p["horas_ate_fechar"] for p in lista_prs if p["estado"] == "MERGED"]),
        "horas_parado_mediana_dos_abertos": med([p["horas_aberto"] for p in lista_prs if p["estado"] == "OPEN"]),
    },
    "issues_repetidas": [{"repo": k[0], "issue": k[1], "rodadas": v, "custo_usd": round(sum(r["custo_usd"] for r in rod if (r["repo"], r["issue"]) == k), 2),
                          "ultima_rodada": dt.datetime.fromtimestamp(max(r["agendada"] for r in rod if (r["repo"], r["issue"]) == k)).strftime("%d/%m %H:%M"),
                          "horas_desde_a_ultima": round((time.time() - max(r["agendada"] for r in rod if (r["repo"], r["issue"]) == k)) / 3600, 1)}
                         for k, v in collections.Counter((r["repo"], r["issue"]) for r in rod if r["issue"]).most_common(8) if v > 1],
    "ultimas_rodadas": [{**{k: r.get(k) for k in ("id", "esteira", "repo", "issue", "desfecho", "pr", "pr_estado", "trabalho_min", "ate_pr_min", "custo_usd", "revisor", "workers", "vigia")},
                         "ultima_fala": (r.get("ultima_fala") or "")[:220]} for r in rod[-25:]],
    "execucoes_do_orca": {
        "o_que_e": "Cada vez que o Orca avaliou uma esteira nos últimos 7 dias. 'fila vazia' = máquina livre, mas nenhuma issue liberada "
                   "(ou o GitHub não respondeu); 'máquina ocupada' = a trava (maquina-livre) segurou; o resto é o status do próprio Orca.",
        "total_7d": len(ex7), "desde": dia(ex7[0]["quando"]) if ex7 else None,
        "por_esteira_7d": conta(ex7, lambda x: x["esteira"]),
        "por_dia_7d": conta(ex7, lambda x: dia(x["quando"])),
        "maquina_ocupada_por_hora_do_dia_7d": dict(sorted(collections.Counter(dt.datetime.fromtimestamp(x["quando"]).strftime("%Hh") for x in ocupada).items())),
        "ultimos_motivos_da_trava": [x["trava"] for x in ocupada[-5:]],
    },
}
with open(RESUMO + ".tmp", "w") as f:
    json.dump(resumo, f, ensure_ascii=False, indent=1)
os.chmod(RESUMO + ".tmp", 0o644)
os.replace(RESUMO + ".tmp", RESUMO)

if sys.stdout.isatty() or "--mostra" in sys.argv:
    t = resumo["total"]
    print(f"livro: {len(rod)} rodadas em {resumo['periodo']['dias']} dia(s), de {resumo['periodo']['primeira_rodada']} a {resumo['periodo']['ultima_rodada']}")
    print(f"desfechos: {t['desfechos']}")
    print(f"PRs da fábrica no GitHub: {len(resumo['prs']['abertos'])} abertos, {len(resumo['prs']['aceitos'])} aceitos, {len(resumo['prs']['fechados_sem_aceite'])} fechados sem aceite")
    print(f"custo equivalente: US$ {t['custo_usd']} no total, US$ {t['custo_sem_pr_usd']} em rodadas sem PR, US$ {t['custo_por_pr_usd']} por PR aberto")
    print("\npor esteira:")
    for k, g in resumo["por_esteira"].items():
        print(f"  {k:32} {g['rodadas']:3} rodadas  {g['prs_abertos_pela_fabrica']} PR  US$ {g['custo_usd']:7}  {g['desfechos']}")
    print("\nissues repetidas:", resumo["issues_repetidas"] or "nenhuma")
    print("\nPRs:")
    for p in lista_prs:
        print(f"  {p['repo']}#{p['pr']:<4} {p['estado']:7} issue {p['issue']}  custo US$ {p.get('custo_usd')}  {p.get('trabalho_min')} min  "
              f"{'aceito em %s h' % p['horas_ate_fechar'] if p['estado'] == 'MERGED' else 'parado há %s h' % p['horas_aberto'] if p['estado'] == 'OPEN' else 'fechado'}")
    print("\núltimas 6 rodadas:")
    for r in rod[-6:]:
        print(f"  {r['id'][5:]:55} {r['desfecho']:26} issue {r['issue']}  {r['trabalho_min']} min  US$ {r['custo_usd']}  revisor {r['revisor']}")
    print("\ncomo terminaram as rodadas de fábrica sem PR (última fala do agente, para conferir a classificação):")
    for (d_, fala), n in collections.Counter((r["desfecho"], (r.get("ultima_fala") or "(sem fala)")[:150]) for r in fab if r["desfecho"] != "abriu PR").most_common(10):
        print(f"  {n:3}x [{d_}] {fala}")
    e = resumo["execucoes_do_orca"]
    print(f"\nexecuções do Orca: {len(ex)} guardadas, {e['total_7d']} em 7 dias (desde {e['desde']}); chaves do resultado: {chaves_orca}")
    for k, v in e["por_esteira_7d"].items():
        print(f"  {k:32} {v}")
    print("  máquina ocupada por hora do dia:", e["maquina_ocupada_por_hora_do_dia_7d"] or "nunca")
    for t in e["ultimos_motivos_da_trava"]:
        print("   ", t)
RODADAS
chmod 755 /usr/local/sbin/fabrica-rodadas
python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' /usr/local/sbin/fabrica-rodadas
echo "instalado: /usr/local/sbin/fabrica-rodadas"; echo
[ -s /var/lib/fabrica-painel/saude.json ] || { echo "gerando saude.json antes (1 a 2 min)…"; /usr/local/sbin/fabrica-saude --publicar; }
/usr/local/sbin/fabrica-rodadas --mostra

