"""O classificador de .github/workflows/risco.yml, rodado com um `gh` falso, e regras dos workflows."""
import json
import pathlib
import re
import tempfile
import textwrap
import unittest

import apoio

WORKFLOWS = apoio.RAIZ / ".github/workflows"

GH = r'''
import json, os, sys
d = json.load(open(os.environ["GH_DADOS"]))
a = sys.argv[1:]
if a[:2] == ["pr", "edit"]:
    if d["falha_etiqueta"]: sys.exit(1)
    open(os.environ["GH_ETIQUETA"], "w").write(a[a.index("--add-label") + 1])
elif a[0] == "api":
    if d["falha_api"]: sys.exit(1)
    jq = a[a.index("--jq") + 1]
    if jq == ".changed_files":
        print(d["total"])
    elif jq in (".[] | .filename, (.previous_filename // empty) | @json", ".[].filename | @json"):
        if "--paginate" not in a: sys.exit("gh falso: sem --paginate")
        for nome, antigo in d["arquivos"]:
            print(json.dumps(nome))
            if antigo and "previous_filename" in jq: print(json.dumps(antigo))
    else:
        sys.exit("gh falso: --jq inesperado: " + jq)
else:
    sys.exit("gh falso: chamada inesperada")
'''


class Classificador(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)
        texto = (WORKFLOWS / "risco.yml").read_text(encoding="utf-8")
        bloco = textwrap.dedent(texto.split("\n        run: |\n", 1)[1])
        self.assertNotIn("${{", bloco, "expressão do Actions dentro do shell abre injeção")
        self.script = apoio.grava_executavel(self.tmp / "risco.sh", bloco)
        apoio.python_falso(self.tmp / "bin/gh", GH)

    def classifica(self, *arquivos, total=None, falha_api=False, falha_etiqueta=False, fork=False):
        lista = [a if isinstance(a, tuple) else (a, None) for a in arquivos]
        (self.tmp / "gh.json").write_text(json.dumps({"arquivos": lista, "total": len(lista) if total is None else total,
                                                      "falha_api": falha_api, "falha_etiqueta": falha_etiqueta}))
        marca = self.tmp / "etiqueta"
        marca.unlink(missing_ok=True)
        env = apoio.ambiente(self.tmp, GH_DADOS=str(self.tmp / "gh.json"), GH_ETIQUETA=str(marca), PR="1",
                             REPO="owner/repo", FORK=str(fork).lower(), GITHUB_STEP_SUMMARY=str(self.tmp / "resumo"))
        r = apoio.roda(self.script, env=env, cwd=self.tmp)
        self.assertNotIn("gh falso", r.stderr)
        return r, marca.read_text() if marca.exists() else None

    def espera(self, etiqueta, *arquivos, **kw):
        r, posta = self.classifica(*arquivos, **kw)
        self.assertEqual((r.returncode, posta), (0, etiqueta), f"{arquivos}: {r.stdout}{r.stderr}")

    def test_documento_simples_e_baixo(self):
        self.espera("risco:baixo", "README.md", "LICENSE")

    def test_resto_e_alto(self):
        for nome in ("scripts/maquina-livre.sh", "templates/issue.md", "skills/guia/references/orca.md",
                     ".github/workflows/ci.yml", ".claude-plugin/plugin.json", "tests/run.sh", "CLAUDE.md",
                     ".gitignore", "novo.sh", "scripts/README.md", "README.md\nLICENSE", "READMEXmd"):
            with self.subTest(nome):
                self.espera("risco:alto", "README.md", nome)

    def test_rename_a_partir_de_script_e_alto(self):
        self.espera("risco:alto", ("README.md", "scripts/fabrica-vigia.sh"))

    def test_lista_incompleta_e_alto(self):
        self.espera("risco:alto", "README.md", total=2)
        self.espera("risco:alto", total=0)

    def test_erro_da_api_falha_sem_etiquetar(self):
        r, posta = self.classifica("README.md", falha_api=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertIsNone(posta)

    def test_erro_ao_etiquetar(self):
        r, _ = self.classifica("scripts/x.sh", falha_etiqueta=True)
        self.assertEqual(r.returncode, 1)
        r, _ = self.classifica("scripts/x.sh", falha_etiqueta=True, fork=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("::warning::", r.stdout)
        self.assertIn("risco:alto", (self.tmp / "resumo").read_text())


class Workflows(unittest.TestCase):
    def test_regras_de_repo_publico(self):
        lista = sorted(WORKFLOWS.glob("*.yml"))
        self.assertEqual([p.name for p in lista], ["ci.yml", "risco.yml"], "workflow novo: revise este teste")
        for p in lista:
            with self.subTest(p.name):
                codigo = "\n".join(l for l in p.read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("#"))
                for proibido in ("pull_request_target", "workflow_run", "secrets.", "contents: write", "write-all",
                                 "pr merge", "--auto", "self-hosted"):
                    self.assertNotIn(proibido, codigo)
                self.assertRegex(codigo, r"(?m)^permissions:\n  contents: read$")
                for acao in re.findall(r"uses:\s*(\S+)", codigo):
                    self.assertRegex(acao, r"^actions/[\w-]+@[0-9a-f]{40}$")

    def test_classificador_nao_baixa_codigo(self):
        self.assertNotIn("uses:", (WORKFLOWS / "risco.yml").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
