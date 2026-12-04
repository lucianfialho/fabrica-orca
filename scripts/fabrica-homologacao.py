#!/usr/bin/env python3
"""fabrica-homologacao: a fila do que só anda com a pessoa. Lê os PRs abertos (gh, só leitura) e separa pelo TIPO de ação.

  fabrica-homologacao.py [--projeto .fabrica/projeto.md] [--json] [dono/repo ...]

Sem repositório no argumento, usa a linha `principal:` do perfil do projeto. NUNCA mescla, comenta nem etiqueta: só lê e imprime.
A classificação é por regra (caminho dos arquivos, tamanho, checks, estado de mesclagem), não por julgamento; o motivo de cada PR aparece na linha.
O que é específico de um projeto (caminhos sensíveis, de interface, ações fora do GitHub) vem de `## Homologação` no perfil do projeto.
"""
import argparse
import datetime as dt
import json
import pathlib
import re
import subprocess
import sys
import unicodedata

CAMPOS = ("number,title,isDraft,mergeStateStatus,mergeable,baseRefName,headRefName,additions,deletions,changedFiles,"
          "labels,createdAt,author,body,statusCheckRollup,files")

# Padrões (globs) que valem para qualquer projeto; o perfil do projeto acrescenta os dele.
PADRAO = {
    "sensivel": [".github/**", "**/migrations/**", "**/auth*", "**/*secret*", "**/*credential*", "**/pii/**", "**/security/**",
                 "package-lock.json", "Cargo.lock", "pnpm-lock.yaml", "yarn.lock"],
    "interface": ["**/*.tsx", "**/*.jsx", "**/*.css", "**/*.vue", "**/*.svelte"],
    "fora": ["**/migrations/**"],
}
GRANDE = 400  # linhas alteradas (somadas) a partir das quais o PR pede leitura atenta

SECOES = [
    ("A", "Só mesclar", "verde, sem arquivo sensível, pequeno ou só documentação/teste"),
    ("B", "Ler o diff com atenção", "mexe em área sensível, é grande ou tem risco alto"),
    ("C", "Testar de verdade", "interface: só se prova usando o produto"),
    ("F", "Aguardando o CI", "falhando, cancelado ou ainda rodando: não mexa ainda"),
    ("E", "Decidir, fechar ou ignorar", "rascunho ou em conflito"),
]


def sem_acento(s):
    return unicodedata.normalize("NFD", s).encode("ascii", "ignore").decode().lower()


def glob_regex(g):
    """`**` atravessa pastas, `*` não. `**/x` casa também `x` na raiz."""
    i, out = 0, ""
    while i < len(g):
        if g.startswith("**/", i):
            out += "(?:.*/)?"; i += 3
        elif g.startswith("**", i):
            out += ".*"; i += 2
        elif g[i] == "*":
            out += "[^/]*"; i += 1
        elif g[i] == "?":
            out += "[^/]"; i += 1
        else:
            out += re.escape(g[i]); i += 1
    return re.compile("^" + out + "$")


def casa(path, globs):
    return any(glob_regex(g).match(path) for g in globs)


def le_perfil(texto):
    """Extrai de `## Homologação` as linhas `- sensível: a, b` / `- interface: ...` / `- fora do github: ...`; devolve também o `principal:`."""
    cfg = {k: list(v) for k, v in PADRAO.items()}
    principal = None
    m = re.search(r"principal:\s*`?([\w.-]+/[\w.-]+)`?", texto)
    if m:
        principal = m.group(1)
    bloco = re.search(r"^##\s+Homologa[cç][aã]o\s*\n(.*?)(?=^##\s|\Z)", texto, re.M | re.S)
    if bloco:
        for linha in bloco.group(1).splitlines():
            m = re.match(r"\s*[-*]\s*([^:]+):\s*(.+)$", linha)
            if not m:
                continue
            chave = sem_acento(m.group(1)).strip()
            valores = [v.strip().strip("`").strip() for v in m.group(2).split(",") if v.strip().strip("`").strip()]
            alvo = {"sensivel": "sensivel", "interface": "interface", "fora do github": "fora", "fora": "fora"}.get(chave)
            if alvo and valores:
                cfg[alvo] += valores
    return cfg, principal


def checks(pr):
    """(estado, resumo): ok | falhando | cancelado | rodando | sem."""
    itens = pr.get("statusCheckRollup") or []
    if not itens:
        return "sem", "sem checks"
    cont = {"ok": 0, "falhando": 0, "cancelado": 0, "rodando": 0}
    for c in itens:
        if c.get("__typename") == "StatusContext":
            estado, concl = "COMPLETED", (c.get("state") or "").upper()
            if concl == "PENDING":
                estado = "IN_PROGRESS"
        else:
            estado, concl = (c.get("status") or "").upper(), (c.get("conclusion") or "").upper()
        if estado != "COMPLETED" or not concl:
            cont["rodando"] += 1
        elif concl in ("SUCCESS", "NEUTRAL", "SKIPPED"):
            cont["ok"] += 1
        elif concl == "CANCELLED":
            cont["cancelado"] += 1
        else:
            cont["falhando"] += 1
    resumo = ", ".join(f"{n} {k}" for k, n in cont.items() if n)
    for k in ("falhando", "cancelado", "rodando"):
        if cont[k]:
            return k, resumo
    return "ok", resumo


def nao_verificado(body):
    """O trecho do corpo do PR em que o autor diz o que NÃO verificou (é para onde o olho da pessoa deve ir)."""
    if not body:
        return None
    m = re.search(r"(?im)^[#*\s>-]*(?:\*\*)?n[aã]o verificad[oa]s?\b[^\n]*", body)
    if not m:
        return None
    i = m.start()
    trecho = body[i:].split("\n\n", 1)[0]
    trecho = re.sub(r"\s+", " ", re.sub(r"[*`#>]", "", trecho)).strip()  # não tira `_`: apagaria o de identificadores (list_stores)
    return trecho[:320] + ("…" if len(trecho) > 320 else "")


def idade(criado, agora):
    try:
        d = agora - dt.datetime.fromisoformat(criado.replace("Z", "+00:00"))
    except Exception:
        return "?"
    h = d.total_seconds() / 3600
    return f"{int(h)}h" if h < 48 else f"{int(h // 24)}d"


def classifica(pr, cfg, agora=None):
    agora = agora or dt.datetime.now(dt.timezone.utc)
    arquivos = [f["path"] for f in pr.get("files") or []]
    linhas = (pr.get("additions") or 0) + (pr.get("deletions") or 0)
    rotulos = [l["name"] for l in pr.get("labels") or []]
    risco = next((r for r in rotulos if r.startswith("risco:")), None)
    est, resumo_checks = checks(pr)
    sens = [p for p in arquivos if casa(p, cfg["sensivel"])]
    ui = [p for p in arquivos if casa(p, cfg["interface"]) and not re.search(r"(\.test\.|\.spec\.|__tests__/)", p)]
    fora = [p for p in arquivos if casa(p, cfg["fora"])]
    so_doc = bool(arquivos) and all(re.search(r"\.(md|mdx|txt)$", p) or p.startswith("docs/") or p.startswith(".fabrica/") for p in arquivos)
    so_teste = bool(arquivos) and all(re.search(r"(\.test\.|\.spec\.|__tests__/|(^|/)tests?/)", p) for p in arquivos)
    empilhado = pr.get("baseRefName") not in (None, "main", "master")
    base = f" (empilhado em {pr['baseRefName']})" if empilhado else ""
    mesclagem = (pr.get("mergeStateStatus") or "").upper()
    conflito = mesclagem == "DIRTY" or (pr.get("mergeable") or "").upper() == "CONFLICTING"

    if pr.get("isDraft"):
        secao, motivo, acao = "E", "rascunho", "só sai de rascunho quando você decidir"
    elif conflito:
        secao, motivo, acao = "E", "em conflito com a base" + base, "fechar ou devolver para refazer a partir da base atual"
    elif est in ("falhando", "cancelado", "rodando"):
        texto = {"falhando": "CI falhando", "cancelado": "CI cancelado (rode de novo)", "rodando": "CI ainda rodando"}[est]
        secao, motivo, acao = "F", texto + f" ({resumo_checks})", {"falhando": "não mescle; ver o log do check que falhou",
                                                                   "cancelado": "reexecutar o check cancelado",
                                                                   "rodando": "esperar o CI terminar"}[est]
    elif sens or risco == "risco:alto" or linhas > GRANDE:
        partes = []
        if sens:
            partes.append("área sensível: " + ", ".join(sens[:3]) + ("…" if len(sens) > 3 else ""))
        if risco == "risco:alto":
            partes.append("risco alto")
        if linhas > GRANDE:
            partes.append(f"grande ({linhas} linhas)")
        secao, motivo, acao = "B", "; ".join(partes) + base, "ler o diff antes de mesclar"
    elif ui:
        secao, motivo, acao = "C", f"interface ({len(ui)} arquivo(s))" + base, "usar a mudança no produto antes de mesclar"
    elif so_doc:
        secao, motivo, acao = "A", "só documentação" + base, "mesclar"
    elif so_teste:
        secao, motivo, acao = "A", "só testes" + base, "mesclar"
    else:
        secao, motivo, acao = "A", f"mudança pequena ({linhas} linhas), sem área sensível nem interface" + base, "mesclar"

    return {
        "numero": pr["number"], "titulo": pr["title"], "secao": secao, "motivo": motivo, "acao": acao, "risco": risco or "-",
        "linhas": linhas, "idade": idade(pr.get("createdAt", ""), agora), "checks": resumo_checks, "base": pr.get("baseRefName"),
        "nao_verificado": nao_verificado(pr.get("body") or ""), "acao_fora": ("aplicar/rodar fora do GitHub: " + ", ".join(fora[:2])) if fora else None,
        "da_fabrica": (pr.get("headRefName") or "").startswith("fabrica/"),
    }


def formata(repo, itens):
    L = [f"# Fila de homologação: {repo}", f"{len(itens)} PR(s) aberto(s).", ""]
    for chave, titulo, desc in SECOES:
        grupo = sorted((i for i in itens if i["secao"] == chave), key=lambda i: i["numero"])
        if not grupo:
            continue
        L += [f"## {titulo} ({len(grupo)}): {desc}"]
        for i in grupo:
            origem = " · da fábrica" if i["da_fabrica"] else ""
            L.append(f"- **#{i['numero']}** {i['titulo'][:78]} — {i['risco']} · {i['linhas']} linhas · {i['idade']}{origem}")
            L.append(f"    motivo: {i['motivo']} → **{i['acao']}**")
            if i["nao_verificado"]:
                L.append(f"    ⚠ o autor diz não ter verificado: {i['nao_verificado']}")
        L.append("")
    fora = [i for i in itens if i["acao_fora"]]
    if fora:
        L += [f"## Ações suas fora do GitHub ({len(fora)})"] + [f"- **#{i['numero']}**: {i['acao_fora']}" for i in sorted(fora, key=lambda i: i["numero"])] + [""]
    foco = next((i for chave in ("B", "C", "A") for i in sorted(itens, key=lambda i: i["numero"]) if i["secao"] == chave), None)
    if foco:
        L.append(f"Por onde começar: **#{foco['numero']}** ({foco['motivo']}).")
    return "\n".join(L).rstrip() + "\n"


def gh_prs(repo):
    r = subprocess.run(["gh", "pr", "list", "-R", repo, "--state", "open", "--limit", "100", "--json", CAMPOS], capture_output=True, text=True)
    if r.returncode != 0:
        # Falha de consulta NUNCA vira "fila vazia".
        raise SystemExit(f"fabrica-homologacao: não consegui listar os PRs de {repo}: {r.stderr.strip()[:200]}")
    return json.loads(r.stdout)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("repos", nargs="*", help="dono/repo (padrão: o `principal:` do perfil)")
    ap.add_argument("--projeto", default=".fabrica/projeto.md")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    perfil = pathlib.Path(a.projeto)
    cfg, principal = le_perfil(perfil.read_text(encoding="utf-8")) if perfil.is_file() else ({k: list(v) for k, v in PADRAO.items()}, None)
    repos = a.repos or ([principal] if principal else [])
    if not repos:
        raise SystemExit("fabrica-homologacao: passe dono/repo ou tenha `principal:` em .fabrica/projeto.md")
    saida = []
    for repo in repos:
        itens = [classifica(pr, cfg) for pr in gh_prs(repo)]
        saida.append((repo, itens))
    if a.json:
        print(json.dumps({r: i for r, i in saida}, ensure_ascii=False, indent=1))
    else:
        print("\n".join(formata(r, i) for r, i in saida), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
