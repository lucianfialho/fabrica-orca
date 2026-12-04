"""A fila `fabrica-fila` com um `gh` falso. Nada sai para a rede.

O falso aplica os filtros de etiqueta que o script PEDE (`-l`, `--search -label:x`): se o script deixar de
pedir um filtro, a issue aparece e o teste falha. As expressões `--jq` são conferidas ao pé da letra e
imitadas em Python; se mudarem, o falso recusa e o teste precisa ser revisto. O `jq` real e a busca real
do GitHub não são exercitados.
"""
import json
import pathlib
import tempfile
import unittest

import apoio

GH = r'''
import json, os, re, sys
d = json.load(open(os.environ["GH_DADOS"]))
a = sys.argv[1:]
def opcao(n): return a[a.index(n) + 1]
def exige_jq(esperado):
    if opcao("--jq") != esperado:
        sys.exit("gh falso: --jq inesperado: " + opcao("--jq"))
def talvez_falha(chave):
    if chave in d.get("falhas", []):
        sys.stderr.write("gh falso: HTTP 502\n"); sys.exit(1)

if a[:2] == ["issue", "list"]:
    talvez_falha("lista")
    exige_jq("sort_by(.number)[].number")
    if opcao("-R") != d["repo"]: sys.exit("gh falso: repo errado")
    busca = opcao("--search") if "--search" in a else ""
    sem = re.findall(r"-label:(\S+)", busca)
    if re.sub(r"-label:\S+", "", busca).strip(): sys.exit("gh falso: busca inesperada: " + busca)
    quero = [a[i + 1] for i, x in enumerate(a) if x in ("-l", "--label")]
    estado = opcao("--state") if "--state" in a else "open"
    for n, i in sorted(d["issues"].items(), key=lambda p: int(p[0])):
        if (estado == "all" or i["state"] == estado) and all(l in i["labels"] for l in quero) and not set(sem) & set(i["labels"]):
            print(n)
elif a[0] == "api":
    m = re.fullmatch(r"repos/" + re.escape(d["repo"]) + r"/issues/(\d+)/events", a[1])
    if not m: sys.exit("gh falso: api inesperada: " + a[1])
    talvez_falha("eventos:" + m.group(1))
    exige_jq('[.[] | select(.event=="labeled" and .label.name=="agente")] | last | .actor.login')
    quem = [login for etiqueta, login in d["issues"][m.group(1)]["eventos"] if etiqueta == "agente"]
    print(quem[-1] if quem else "")
elif a[:2] == ["issue", "view"]:
    talvez_falha("refs:" + a[2])
    for repo, n in d["issues"][a[2]].get("prs", []):
        print(f"{repo}#{n}")
elif a[:2] == ["pr", "view"]:
    ref = f"{opcao('-R')}#{a[2]}"
    talvez_falha("pr:" + ref)
    print(d["prs"][ref])
else:
    sys.exit("gh falso: chamada inesperada: " + " ".join(a))
'''

R = "owner/repo"


def issue(quem="alice", etiquetas=("agente",), prs=(), estado="open", eventos=None):
    return {"state": estado, "labels": list(etiquetas), "prs": [list(p) for p in prs],
            "eventos": eventos if eventos is not None else [["agente", quem]]}


class Fila(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)
        self.env = apoio.ambiente(self.tmp, GH_DADOS=str(self.tmp / "gh.json"))
        apoio.python_falso(self.tmp / "bin/gh", GH)
        self.conf = self.tmp / "home/.config/fabrica/liberadores"
        self.conf.parent.mkdir(parents=True)
        self.conf.write_text("* alice\n")
        self.script = apoio.grava_executavel(self.tmp / "fabrica-fila",
                                             apoio.embutido("fabrica-multirepo.sh", "/usr/local/bin/fabrica-fila"))

    def fila(self, issues, prs=None, falhas=()):
        (self.tmp / "gh.json").write_text(json.dumps({"repo": R, "issues": {str(k): v for k, v in issues.items()},
                                                      "prs": prs or {}, "falhas": list(falhas)}))
        r = apoio.roda(self.script, R, env=self.env)
        self.assertNotRegex(r.stderr, r"gh falso: (--jq|busca|api|chamada|repo)")
        return r

    def confere(self, r, numeros, codigo=0):
        self.assertEqual((r.stdout.split(), r.returncode), ([str(n) for n in numeros], codigo), r.stderr)

    # ---- quem libera
    def test_liberada_mais_antiga_primeiro(self):
        self.confere(self.fila({12: issue(), 7: issue()}), [7, 12])

    def test_etiqueta_de_estranho_nao_libera(self):
        self.confere(self.fila({1: issue("mallory"), 2: issue()}), [2])

    def test_nome_parcial_nao_libera(self):
        self.confere(self.fila({1: issue("ali"), 2: issue("alice2")}), [])

    def test_vale_o_ultimo_que_etiquetou(self):
        recolocada = issue(eventos=[["agente", "alice"], ["agente", "mallory"]])
        aprovada = issue(eventos=[["agente", "mallory"], ["agente", "alice"], ["outra", "mallory"]])
        self.confere(self.fila({1: recolocada, 2: aprovada}), [2])

    def test_sem_evento_de_etiqueta_nao_libera(self):
        self.confere(self.fila({1: issue(eventos=[])}), [])

    def test_linha_do_repo_substitui_o_padrao(self):
        self.conf.write_text(f"* alice\n{R} bob carol\n")
        self.confere(self.fila({1: issue("alice"), 2: issue("bob"), 3: issue("carol")}), [2, 3])

    def test_sem_arquivo_de_liberadores(self):
        self.conf.unlink()
        r = self.fila({1: issue()})
        self.confere(r, [], 3)
        self.assertIn("ninguém configurado", r.stderr)

    def test_linha_do_repo_vazia_nao_cai_no_padrao(self):
        self.conf.write_text(f"* alice\n{R}\n")
        self.confere(self.fila({1: issue()}), [], 3)

    # ---- estados excluídos
    def test_sem_etiqueta_agente(self):
        self.confere(self.fila({1: issue(etiquetas=())}), [])

    def test_needs_human_e_em_andamento_ficam_fora(self):
        self.confere(self.fila({1: issue(etiquetas=("agente", "needs-human")),
                                2: issue(etiquetas=("agente", "em-andamento")),
                                3: issue()}), [3])

    def test_fechada_fica_fora(self):
        self.confere(self.fila({1: issue(estado="closed")}), [])

    def test_pr_aberto_exclui(self):
        r = self.fila({1: issue(prs=[(R, 50)]), 2: issue()}, prs={f"{R}#50": "OPEN"})
        self.confere(r, [2])

    def test_pr_encerrado_nao_exclui(self):
        r = self.fila({1: issue(prs=[(R, 50), (R, 51)])}, prs={f"{R}#50": "CLOSED", f"{R}#51": "MERGED"})
        self.confere(r, [1])

    def test_um_aberto_entre_encerrados_exclui(self):
        r = self.fila({1: issue(prs=[(R, 50), ("owner/outro", 9)])}, prs={f"{R}#50": "CLOSED", "owner/outro#9": "OPEN"})
        self.confere(r, [])

    # ---- erro nunca é fila vazia
    def test_fila_vazia_de_verdade(self):
        r = self.fila({})
        self.confere(r, [], 0)
        self.assertEqual(r.stderr, "")

    def test_erro_ao_listar(self):
        r = self.fila({1: issue()}, falhas=["lista"])
        self.confere(r, [], 2)
        self.assertIn("falha ao listar", r.stderr)

    def test_erro_em_quem_liberou(self):
        r = self.fila({1: issue(), 2: issue()}, falhas=["eventos:1"])
        self.confere(r, [2], 2)
        self.assertIn("#1 ficou de fora", r.stderr)

    def test_erro_nos_prs_da_issue(self):
        r = self.fila({1: issue()}, falhas=["refs:1"])
        self.confere(r, [], 2)
        self.assertIn("os PRs da issue", r.stderr)

    def test_erro_no_estado_do_pr(self):
        r = self.fila({1: issue(prs=[(R, 50)])}, prs={f"{R}#50": "MERGED"}, falhas=[f"pr:{R}#50"])
        self.confere(r, [], 2)
        self.assertIn("falha ao consultar o PR", r.stderr)


if __name__ == "__main__":
    unittest.main()
