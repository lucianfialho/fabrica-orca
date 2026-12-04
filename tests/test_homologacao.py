"""fabrica-homologacao.py: classifica PRs abertos por TIPO de ação. Roda com um `gh` falso; nada sai para a rede e nada é escrito."""
import importlib.util
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

import apoio

SCRIPT = apoio.SCRIPTS / "fabrica-homologacao.py"
spec = importlib.util.spec_from_file_location("homologacao", SCRIPT)
H = importlib.util.module_from_spec(spec)
spec.loader.exec_module(H)

CFG = {k: list(v) for k, v in H.PADRAO.items()}
VERDE = [{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SUCCESS", "name": "ci"}]


def pr(n=1, arquivos=("src/a.py",), add=10, rem=2, checks=VERDE, labels=(), draft=False, merge="CLEAN", base="main", body="", head="feat/x"):
    return {"number": n, "title": f"titulo {n}", "isDraft": draft, "mergeStateStatus": merge, "mergeable": "MERGEABLE", "baseRefName": base,
            "headRefName": head, "additions": add, "deletions": rem, "changedFiles": len(arquivos), "createdAt": "2026-12-04T10:00:00Z",
            "labels": [{"name": l} for l in labels], "body": body, "statusCheckRollup": list(checks),
            "files": [{"path": p, "additions": 1, "deletions": 0} for p in arquivos], "author": {"login": "x"}}


def sec(**kw):
    return H.classifica(pr(**kw), CFG)["secao"]


class Classifica(unittest.TestCase):
    def test_so_documentacao_verde_so_mesclar(self):
        self.assertEqual(sec(arquivos=["docs/a.md"]), "A")

    def test_so_teste_verde_so_mesclar(self):
        self.assertEqual(sec(arquivos=["src/__tests__/a.test.ts"]), "A")

    def test_area_sensivel_pede_leitura_mesmo_com_risco_baixo(self):
        # a etiqueta de risco do projeto NÃO destrava: o que manda é o caminho
        self.assertEqual(sec(arquivos=["lib/pii/x.ts"], labels=["risco:baixo"]), "B")
        self.assertEqual(sec(arquivos=["sidecar/src/pii/x.ts"], labels=["risco:baixo"]), "B")
        self.assertEqual(sec(arquivos=["lib/api/x.ts"], labels=["risco:baixo"]), "A", "controle: fora da área sensível segue verde")

    def test_risco_alto_e_arquivo_grande_pedem_leitura(self):
        self.assertEqual(sec(labels=["risco:alto"]), "B")
        self.assertEqual(sec(add=300, rem=200), "B")

    def test_workflow_e_migration_sao_sensiveis(self):
        self.assertEqual(sec(arquivos=[".github/workflows/ci.yml"]), "B")
        self.assertEqual(sec(arquivos=["db/migrations/1.sql"]), "B")

    def test_migration_gera_acao_fora_do_github(self):
        c = H.classifica(pr(arquivos=["db/migrations/1.sql"]), CFG)
        self.assertIn("migrations", c["acao_fora"])

    def test_interface_pede_teste_de_verdade(self):
        self.assertEqual(sec(arquivos=["app/Tela.tsx"]), "C")
        self.assertEqual(sec(arquivos=["app/Tela.test.tsx"]), "A", "teste de interface nao e interface")

    def test_ci_falhando_cancelado_ou_rodando_nao_mexa_ainda(self):
        for c in ({"status": "COMPLETED", "conclusion": "FAILURE"}, {"status": "COMPLETED", "conclusion": "CANCELLED"},
                  {"status": "IN_PROGRESS", "conclusion": ""}):
            with self.subTest(c):
                self.assertEqual(sec(checks=VERDE + [dict(c, __typename="CheckRun")]), "F")

    def test_status_context_pendente_conta_como_rodando(self):
        self.assertEqual(sec(checks=[{"__typename": "StatusContext", "state": "PENDING"}]), "F")

    def test_rascunho_e_conflito_vao_para_decidir(self):
        self.assertEqual(sec(draft=True), "E")
        self.assertEqual(sec(merge="DIRTY"), "E")

    def test_rascunho_ganha_de_tudo(self):
        self.assertEqual(sec(draft=True, arquivos=[".github/x.yml"], labels=["risco:alto"]), "E")

    def test_empilhado_aparece_no_motivo(self):
        self.assertIn("empilhado em outra", H.classifica(pr(base="outra", arquivos=["docs/a.md"]), CFG)["motivo"])

    def test_sem_checks_nao_e_verde(self):
        e, _ = H.checks(pr(checks=[]))
        self.assertEqual(e, "sem")


class NaoVerificado(unittest.TestCase):
    def test_extrai_o_trecho_e_preserva_identificadores(self):
        corpo = "texto\n\n**Não verificado:** os nomes das tools (list_stores) e o PII.\n\noutra coisa"
        t = H.nao_verificado(corpo)
        self.assertIn("list_stores", t)
        self.assertNotIn("outra coisa", t)

    def test_sem_a_secao_devolve_none(self):
        self.assertIsNone(H.nao_verificado("tudo certo"))


class Perfil(unittest.TestCase):
    def test_secao_do_perfil_acrescenta_aos_padroes(self):
        cfg, principal = H.le_perfil("- principal: `a/b`\n\n## Homologação\n- sensível: `src/pagamento/**`, `ops/**`\n- interface: `ui/**/*.svelte2`\n- fora do github: `deploy/**`\n")
        self.assertEqual(principal, "a/b")
        self.assertIn("src/pagamento/**", cfg["sensivel"])
        self.assertIn("ops/**", cfg["sensivel"])
        self.assertIn("deploy/**", cfg["fora"])
        self.assertIn(".github/**", cfg["sensivel"], "o padrao nao some")

    def test_sem_secao_so_os_padroes(self):
        cfg, _ = H.le_perfil("# so isto")
        self.assertEqual(cfg, CFG)

    def test_glob(self):
        self.assertTrue(H.casa("supabase/migrations/1.sql", ["**/migrations/**"]))
        self.assertTrue(H.casa("a.tsx", ["**/*.tsx"]), "** casa a raiz tambem")
        self.assertFalse(H.casa("a/b.tsx", ["*.tsx"]), "* nao atravessa pasta")


class Cli(unittest.TestCase):
    GH = r'''
import json, os, sys
a = sys.argv[1:]
open(os.environ["LOG"], "a").write(" ".join(a) + "\n")
if os.environ.get("GH_FALHA") == "1":
    sys.stderr.write("gh falso: 502\n"); sys.exit(1)
if a[:2] != ["pr", "list"]:
    sys.exit("gh falso: so `pr list` e permitido: " + " ".join(a))
print(os.environ["PRS"])
'''

    def roda(self, prs, *args, falha=False, cwd=None):
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            apoio.python_falso(d / "bin/gh", self.GH)
            log = d / "log"
            env = apoio.ambiente(d, LOG=str(log), PRS=json.dumps(prs), GH_FALHA="1" if falha else "0")
            # o script é Python (apoio.roda executa com bash)
            r = subprocess.run([sys.executable, str(SCRIPT), *args], env=env, cwd=cwd or d, capture_output=True, text=True,
                               encoding="utf-8", errors="replace", timeout=60)
            return r, (log.read_text() if log.exists() else "")

    def test_imprime_as_secoes_e_so_le(self):
        r, log = self.roda([pr(1, arquivos=["docs/a.md"]), pr(2, labels=["risco:alto"])], "o/r")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("## Só mesclar (1)", r.stdout)
        self.assertIn("## Ler o diff com atenção (1)", r.stdout)
        self.assertTrue(all(l.startswith("pr list") for l in log.splitlines()), "o script chamou o gh para algo além de ler")

    def test_falha_do_gh_nunca_vira_fila_vazia(self):
        r, _ = self.roda([], "o/r", falha=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("não consegui listar", r.stderr + r.stdout)
        self.assertNotIn("0 PR", r.stdout)

    def test_sem_repo_e_sem_perfil_pede_o_repo(self):
        r, _ = self.roda([])
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("passe dono/repo", r.stderr + r.stdout)

    def test_repo_vem_do_perfil(self):
        with tempfile.TemporaryDirectory() as d:
            (pathlib.Path(d) / ".fabrica").mkdir()
            (pathlib.Path(d) / ".fabrica/projeto.md").write_text("- principal: `dono/proj`\n")
            r, log = self.roda([pr(1, arquivos=["docs/a.md"])], cwd=pathlib.Path(d))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("-R dono/proj", log)

    def test_json(self):
        r, _ = self.roda([pr(1, arquivos=["docs/a.md"])], "o/r", "--json")
        self.assertEqual(json.loads(r.stdout)["o/r"][0]["secao"], "A")


class Generico(unittest.TestCase):
    def test_o_script_nao_cita_produto_nenhum(self):
        achados = sorted(set(m.group(0).lower() for m in re.finditer(r"analytics.?copilot|summit|posthog|hubspot|metricasboss|vtex|supabase", SCRIPT.read_text(encoding="utf-8"), re.I)))
        self.assertEqual(achados, [], "especifico de projeto vai em `## Homologação` do perfil dele, nao no script")


if __name__ == "__main__":
    unittest.main()
