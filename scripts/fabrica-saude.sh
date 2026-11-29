#!/usr/bin/env bash
# Instala /usr/local/sbin/fabrica-saude no host da fábrica (rodar como root):
#   ssh root@HOST 'bash -s' < scripts/fabrica-saude.sh
# Uso, do Mac:  ssh root@HOST fabrica-saude            (relatório em texto)
#               ssh root@HOST fabrica-saude --json     (os mesmos dados em JSON)
#               fabrica-saude --publicar                         (grava o JSON do painel; ver fabrica-painel.sh)
# Só leitura: junta o que está espalhado (máquina, trava, sessões, vigia, esteiras do Orca, GitHub)
# e termina com a lista do que pede atenção. Não mata, não apaga, não edita nada da fábrica.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "rode como root"; exit 1; }

cat > /usr/local/sbin/fabrica-saude <<'SAUDE'
#!/usr/bin/env python3
"""fabrica-saude [--json | --publicar]: a fábrica está rodando? Só leitura."""
import concurrent.futures, datetime as dt, glob, json, os, re, shutil, subprocess, sys, time

ORCA = "/opt/orca-server/bin/orca-ide"
CG = "/sys/fs/cgroup/system.slice/orca-server.service"
WS = "/home/agents/orca/workspaces"
PAINEL = "/var/lib/fabrica-painel/saude.json"
LACO = 6          # rodadas da mesma esteira em 24 h a partir das quais desconfiar de laço
PRAZO_MIN = 95    # sessão de automação viva além disso passou pelo vigia
os.environ["PATH"] = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
if os.geteuid() != 0:
    sys.exit("rode como root")
inicio = time.time()


def sh(args, t=30):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=t).stdout
    except Exception:
        return ""


def ag(cmd, t=90):
    return sh(["runuser", "-l", "agents", "-c", "export PATH=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin; " + cmd], t)


def ler(caminho):
    try:
        return open(caminho).read()
    except OSError:
        return ""


def js(txt, padrao):
    try:
        return json.loads(txt)
    except Exception:
        return padrao


atencao = []


def aponta(nivel, texto):   # nivel: critico | aviso
    atencao.append({"nivel": nivel, "texto": texto})


# ---- máquina
mi = dict(l.split(":") for l in ler("/proc/meminfo").splitlines() if ":" in l)
kb = lambda k: int(mi.get(k, "0 kB").split()[0])
du = shutil.disk_usage("/")
oom = sum("Out of memory" in l for l in sh(["journalctl", "-k", "--since", "-24h", "--no-pager"]).splitlines())
maquina = {
    "mem_livre_gb": round(kb("MemAvailable") / 1048576, 1),
    "mem_total_gb": round(kb("MemTotal") / 1048576, 1),
    "swap_usado_mb": (kb("SwapTotal") - kb("SwapFree")) // 1024,
    "swap_total_mb": kb("SwapTotal") // 1024,
    "carga": [float(x) for x in ler("/proc/loadavg").split()[:3]],
    "threads": os.cpu_count(),
    "disco_pct": -(-du.used * 100 // (du.used + du.free)),   # igual ao Use% do df: desconta a reserva do root
    "disco_livre_gb": round(du.free / 1e9),
    "oom_24h": oom,
    "orca_ativo": sh(["systemctl", "is-active", "orca-server"]).strip() == "active",
    "orca_mem_gb": round(int(ler(CG + "/memory.current") or 0) / 1e9, 1),
    "orca_reinicios": int(sh(["systemctl", "show", "orca-server", "-p", "NRestarts", "--value"]).strip() or 0),
}
if oom:
    aponta("aviso", f"{oom} processo(s) morto(s) por falta de memória nas últimas 24 h")
if maquina["disco_pct"] >= 90:
    aponta("critico", f"disco em {maquina['disco_pct']}%")
if not maquina["orca_ativo"]:
    aponta("critico", "orca-server não está ativo")

# ---- trava
t = js(ag("/usr/local/bin/maquina-livre --json", 60), None)
trava = {"livre": bool(t and t.get("livre")), "motivos": (t or {}).get("motivos", ["maquina-livre não respondeu"] if t is None else [])}

# ---- sessões
automacao, manuais, velha = [], 0, 0
cwds = []
for pid in sh(["pgrep", "-u", "agents", "-x", "claude"]).split():
    try:
        cwd = os.readlink(f"/proc/{pid}/cwd")
        minutos = int(sh(["ps", "-o", "etimes=", "-p", pid]).strip() or 0) // 60
    except OSError:
        continue
    cwds.append(cwd)
    if "/auto-" in cwd:
        automacao.append({"nome": os.path.basename(cwd), "min": minutos})
        if minutos > PRAZO_MIN:
            aponta("aviso", f"sessão {os.path.basename(cwd)} viva há {minutos} min, acima do prazo do vigia")
    else:
        manuais += 1
        velha = max(velha, minutos)
automacao.sort(key=lambda s: -s["min"])
sessoes = {"automacao": automacao, "manuais": manuais, "manual_mais_antiga_h": velha // 60}

# ---- vigia e limpeza
linhas = []
for l in sh(["journalctl", "-t", "fabrica-vigia", "--since", "-24h", "--no-pager", "-o", "short-iso"]).splitlines():
    m = re.match(r"(\S+) \S+ fabrica-vigia\[\d+\]: (.*)", l)
    if m:
        linhas.append((m.group(1), m.group(2)))
conta = lambda trecho: sum(trecho in msg for _, msg in linhas)
vigia = {
    "timer_ativo": sh(["systemctl", "is-active", "fabrica-vigia.timer"]).strip() == "active",
    "ultimo_resultado": sh(["systemctl", "show", "fabrica-vigia.service", "-p", "Result", "--value"]).strip(),
    "com_pr": conta("aberto e sessão parada"),
    "sem_pr": conta("terminou sem PR"),
    "prazo": conta("(prazo "),
    "alertas_memoria": conta("ALERTA"),
    "eventos": [{"quando": q, "texto": msg} for q, msg in linhas if msg.startswith("encerrando")][-12:],
    "limpeza_cron": "fabrica-limpeza" in sh(["crontab", "-u", "agents", "-l"]),
}
if not vigia["timer_ativo"]:
    aponta("critico", "timer do fabrica-vigia parado")
if not vigia["limpeza_cron"]:
    aponta("aviso", "cron da fabrica-limpeza ausente")
if vigia["prazo"] >= 3:
    aponta("aviso", f"{vigia['prazo']} sessões estouraram o prazo em 24 h")

# ---- esteiras do Orca
def achar(o):
    if isinstance(o, dict):
        if isinstance(o.get("name"), str) and isinstance(o.get("id"), str) and "rrule" in o:
            yield o
        for v in o.values():
            yield from achar(v)
    elif isinstance(o, list):
        for v in o:
            yield from achar(v)


bruto = js(ag(f"{ORCA} automations list --json", 60), None)
esteiras, vistos = [], set()
if bruto is None:
    aponta("critico", "o Orca não respondeu à lista de automações")
for a in sorted(achar(bruto or {}), key=lambda a: a["name"]):
    if a["id"] in vistos:
        continue
    vistos.add(a["id"])
    pi = (a.get("sourceContext") or {}).get("providerIdentity") or {}
    nome = a["name"]
    rod = sum(time.time() - os.path.getmtime(d) < 86400 for d in glob.glob(f"{WS}/*/auto-{nome}-run-*"))
    esteiras.append({
        "nome": nome, "ligada": bool(a.get("enabled")), "agenda": a.get("rrule", ""),
        "ultima_checagem": a.get("lastRunAt"), "repo": f"{pi.get('owner', '')}/{pi.get('repo', '')}",
        "rodadas_24h": rod, "viva": any(f"/auto-{nome}-run-" in c for c in cwds),
    })
    if rod >= LACO:
        aponta("aviso", f"{nome} abriu {rod} rodadas em 24 h: pode estar em laço na mesma issue")

# ---- GitHub, só das esteiras fabrica-* ligadas
def consulta_fila(r):
    saida = ag(f"timeout 90 /usr/local/bin/fabrica-fila {r} 2>/dev/null; echo rc=$?", 100).split()
    rc = saida.pop()[3:] if saida and saida[-1].startswith("rc=") else "sem resposta"
    return [int(n) for n in saida if n.isdigit()], None if rc == "0" else rc


def versao_orca():
    """Compara o Orca do host com o último release estável. Falha na consulta não vira "em dia"."""
    num = lambda s: tuple(map(int, m.group().split("."))) if (m := re.search(r"\d+\.\d+\.\d+", s or "")) else None
    instalada = num(ag("/opt/orca-server/bin/orca-ide --version", 30))
    rel = js(sh(["curl", "-fsS", "-m", "20", "https://api.github.com/repos/stablyai/orca/releases/latest"], 25), {})
    ultima = num((rel or {}).get("tag_name"))
    txt = lambda v: ".".join(map(str, v)) if v else None
    return {"instalada": txt(instalada), "ultima": txt(ultima),
            "atrasado": instalada < ultima if instalada and ultima else None}


def repo_info(r):
    lista = lambda cmd: js(ag(f"timeout 60 gh {cmd} -R {r}", 75), [])
    fila, fila_erro = consulta_fila(r)
    return {
        "repo": r,
        "fila": fila,
        "fila_erro": fila_erro,
        "andamento": lista("issue list -l em-andamento --state open --json number,title"),
        "humano": lista("issue list -l needs-human --state open --json number,title"),
        "prs": lista("pr list --state open --search 'head:fabrica' --json number,title,createdAt"),
        # PRs abertos que não são da fábrica (pipeline antigo, sessões manuais): também esperam revisão
        "outros_prs": [x for x in lista("pr list --state open --limit 80 --json number,title,createdAt,headRefName")
                       if not x.get("headRefName", "").startswith("fabrica")],
        # PRs da fábrica já aceitos, últimos 7 dias: é a entrega de verdade
        "entregues": [x for x in lista("pr list --state merged --search 'head:fabrica' --limit 40 --json number,title,mergedAt")
                      if x.get("mergedAt", "") >= (dt.datetime.utcnow() - dt.timedelta(days=7)).strftime("%Y-%m-%dT%H:%M:%SZ")],
    }


alvo = sorted({e["repo"] for e in esteiras if e["ligada"] and e["nome"].startswith("fabrica-") and re.fullmatch(r"[\w.-]+/[\w.-]+", e["repo"])})
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    repos = list(pool.map(repo_info, alvo))
for r in repos:
    nome = r["repo"].split("/")[1]
    viva = any(f"/{nome}/auto-fabrica-" in c for c in cwds)
    if r["fila_erro"]:
        aponta("critico", f"{r['repo']}: a consulta da fila falhou (saída {r['fila_erro']}); rode fabrica-fila {r['repo']} como agents para ver o erro")
    if r["andamento"] and not r["prs"] and not viva:
        aponta("aviso", f"{r['repo']}: issue " + ", ".join(f"#{i['number']}" for i in r["andamento"]) + " em andamento sem sessão viva e sem PR (etiqueta presa)")
    if r["humano"]:
        aponta("aviso", f"{r['repo']}: " + ", ".join(f"#{i['number']}" for i in r["humano"]) + " esperando resposta sua")

orca = versao_orca()
if orca["atrasado"]:
    aponta("aviso", f"Orca do host na {orca['instalada']}; a estável é {orca['ultima']} (skill atualizar)")
elif orca["atrasado"] is None:
    aponta("aviso", "não consegui comparar a versão do Orca do host com o último release")

dados = {
    "orca": orca,
    "gerado_em": int(time.time()), "levou_s": round(time.time() - inicio), "host": os.uname().nodename,
    "maquina": maquina, "trava": trava, "sessoes": sessoes, "vigia": vigia,
    "esteiras": esteiras, "repos": repos, "atencao": atencao,
}

def relatorio():
    m = maquina
    print(f"== máquina ({dt.datetime.now():%d/%m %H:%M})")
    print(f"memória livre {m['mem_livre_gb']} de {m['mem_total_gb']} GB; swap {m['swap_usado_mb']} de {m['swap_total_mb']} MB; "
          f"carga {' '.join(map(str, m['carga']))}; disco {m['disco_pct']}% ({m['disco_livre_gb']} GB livres)")
    print(f"orca-server: {'ativo' if m['orca_ativo'] else 'PARADO'}, {m['orca_mem_gb']} GB, reinícios {m['orca_reinicios']}; mortes por falta de memória em 24 h: {m['oom_24h']}")
    print(f"versão do Orca no host: {orca['instalada'] or '?'}; estável publicada: {orca['ultima'] or '?'}")
    print("\n== trava agora\n" + ("livre" if trava["livre"] else "ocupada: " + "; ".join(trava["motivos"])))
    print("\n== sessões do claude")
    for s in automacao:
        print(f"  automação {s['min']:4d} min  {s['nome']}")
    print(f"  abertas à mão: {manuais} (a mais antiga há {velha // 60} h)")
    print("\n== vigia em 24 h")
    print(f"timer {'ativo' if vigia['timer_ativo'] else 'PARADO'}; {vigia['com_pr']} encerrada(s) com PR pronto; {vigia['sem_pr']} que terminaram sem PR; "
          f"{vigia['prazo']} por estourar o prazo; {vigia['alertas_memoria']} alerta(s) de memória")
    print("\n== esteiras do Orca")
    for e in esteiras:
        ult = dt.datetime.fromtimestamp(e["ultima_checagem"] / 1000).strftime("%d/%m %H:%M") if e["ultima_checagem"] else "nunca"
        print(f"  {e['nome']:30} {'ligada' if e['ligada'] else 'DESLIGADA':10} {e['agenda']:14} checada {ult}; rodadas em 24 h: {e['rodadas_24h']}{'; sessão viva' if e['viva'] else ''}")
    print("\n== GitHub, esteiras ligadas")
    nums = lambda itens: ", ".join(f"#{i['number']}" for i in itens) or "nenhuma"
    for r in repos:
        fila = ", ".join("#%d" % n for n in r["fila"]) or ("ERRO ao consultar" if r["fila_erro"] else "vazia")
        if r["fila"] and r["fila_erro"]:
            fila += " (consulta incompleta)"
        print(f"  {r['repo']}\n      fila: {fila} | em andamento: {nums(r['andamento'])} | "
              f"esperando você: {nums(r['humano'])} | PRs abertos: {nums(r['prs'])} | aceitos em 7 dias: {len(r['entregues'])}")
    print("\n== atenção")
    print("\n".join(f"  - {a['texto']}" for a in atencao) or "nada a apontar")
    print(f"\n(levou {dados['levou_s']} s)")


if "--json" in sys.argv:
    print(json.dumps(dados, ensure_ascii=False, indent=1))
elif "--publicar" in sys.argv:
    os.makedirs(os.path.dirname(PAINEL), exist_ok=True)
    tmp = PAINEL + ".tmp"
    with open(tmp, "w") as f:
        json.dump(dados, f, ensure_ascii=False)
    os.chmod(tmp, 0o644)
    os.replace(tmp, PAINEL)
    # o mesmo relatório em texto, para a página mostrar como "dados brutos"
    import contextlib, io
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        relatorio()
    with open(PAINEL[:-5] + ".txt.tmp", "w") as f:
        f.write(buf.getvalue())
    os.chmod(PAINEL[:-5] + ".txt.tmp", 0o644)
    os.replace(PAINEL[:-5] + ".txt.tmp", PAINEL[:-5] + ".txt")
    # histórico compacto para as análises: uma linha por coleta, 8 dias no máximo
    hist = os.path.dirname(PAINEL) + "/historico.jsonl"
    ponto = {"t": dados["gerado_em"], "mem": maquina["mem_livre_gb"], "carga": maquina["carga"][0], "disco": maquina["disco_pct"],
             "swap": maquina["swap_usado_mb"], "oom": maquina["oom_24h"], "livre": trava["livre"], "vivas": len(automacao),
             "fila": sum(len(r["fila"]) for r in repos), "prs": sum(len(r["prs"]) for r in repos),
             "humano": sum(len(r["humano"]) for r in repos), "atencao": len(atencao)}
    linhas_h = [l for l in ler(hist).splitlines() if l.strip()][-1151:] + [json.dumps(ponto)]
    with open(hist + ".tmp", "w") as f:
        f.write("\n".join(linhas_h) + "\n")
    os.chmod(hist + ".tmp", 0o644)
    os.replace(hist + ".tmp", hist)
else:
    relatorio()
SAUDE
chmod 755 /usr/local/sbin/fabrica-saude
python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' /usr/local/sbin/fabrica-saude
echo "instalado: /usr/local/sbin/fabrica-saude"; echo
/usr/local/sbin/fabrica-saude
