"""O classificador de templates/risk.yml (o modelo que vai para outros repos), rodado com um `gh` falso."""
import json
import pathlib
import tempfile
import textwrap
import unittest

import apoio

MODELO = apoio.RAIZ / "templates/risk.yml"
JQ_ARQUIVOS = ".files[] | [.path, (.additions + .deletions)] | @tsv"

GH = r'''
import json, os, sys
d = json.load(open(os.environ["GH_DADOS"]))
a = sys.argv[1:]
if a[:2] == ["pr", "edit"]:
    open(os.environ["GH_ETIQUETA"], "w").write(a[a.index("--add-label") + 1])
elif a[:2] == ["pr", "view"]:
    if d["falha_api"]: sys.exit(1)
    campos = a[a.index("--json") + 1]
    jq = a[a.index("--jq") + 1]
    if campos == "changedFiles" and jq == ".changedFiles":
        print(d["total"])
    elif campos == "files" and jq == "%s":
        for nome, linhas in d["arquivos"]:
            print(f"{nome}\t{linhas}")
    else:
        sys.exit("gh falso: consulta inesperada: " + campos + " " + jq)
else:
    sys.exit("gh falso: chamada inesperada")
''' % JQ_ARQUIVOS


class ModeloDeRisco(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)
        texto = MODELO.read_text(encoding="utf-8")
        bloco = textwrap.dedent(texto.split("\n        run: |\n", 1)[1])
        self.assertNotIn("${{", bloco, "expressão do Actions dentro do shell abre injeção")
        self.script = apoio.grava_executavel(self.tmp / "risco.sh", bloco)
        apoio.python_falso(self.tmp / "bin/gh", GH)

    def classifica(self, *arquivos, total=None, falha_api=False):
        """arquivos: pares (caminho, linhas alteradas)."""
        (self.tmp / "gh.json").write_text(json.dumps({
            "arquivos": arquivos, "total": len(arquivos) if total is None else total, "falha_api": falha_api}))
        marca = self.tmp / "etiqueta"
        marca.unlink(missing_ok=True)
        env = apoio.ambiente(self.tmp, GH_DADOS=str(self.tmp / "gh.json"), GH_ETIQUETA=str(marca), PR="1",
                             REPO="owner/repo", GITHUB_STEP_SUMMARY=str(self.tmp / "resumo"))
        r = apoio.roda(self.script, env=env, cwd=self.tmp)
        self.assertNotIn("gh falso", r.stderr)
        return r, marca.read_text() if marca.exists() else None

    def espera(self, etiqueta, *arquivos, **kw):
        r, posta = self.classifica(*arquivos, **kw)
        self.assertEqual((r.returncode, posta), (0, etiqueta), f"{arquivos}: {r.stdout}{r.stderr}")

    def test_documentacao_grande_e_baixo(self):
        self.espera("risco:baixo", ("README.md", 900), ("docs/guia.md", 400))

    def test_lockfile_nao_conta_linhas(self):
        self.espera("risco:baixo", ("src/a.js", 10), ("yarn.lock", 5000))

    def test_codigo_pequeno_sem_teste_e_baixo(self):
        self.espera("risco:baixo", ("src/a.js", 39))

    def test_codigo_sem_teste_a_partir_de_40_linhas_e_alto(self):
        self.espera("risco:alto", ("src/a.js", 40))

    def test_codigo_com_teste_e_baixo(self):
        self.espera("risco:baixo", ("src/a.js", 100), ("test/a.test.js", 20))
        self.espera("risco:baixo", ("src/a.ts", 100), ("src/a.spec.ts", 20))

    def test_codigo_acima_de_200_linhas_e_alto_mesmo_com_teste(self):
        self.espera("risco:alto", ("src/a.js", 201), ("test/a.test.js", 50))

    def test_teste_nao_conta_como_codigo(self):
        self.espera("risco:baixo", ("test/a.test.js", 500))

    def test_ci_e_dependencias_sao_alto(self):
        self.espera("risco:alto", (".github/workflows/ci.yml", 3))
        self.espera("risco:alto", ("package.json", 2))
        self.espera("risco:alto", ("package-lock.json", 2))

    def test_credenciais_so_pelo_nome_do_arquivo(self):
        self.espera("risco:alto", ("src/auth-service.js", 5), ("test/a.test.js", 1))
        self.espera("risco:alto", ("lib/google-auth.js", 5), ("test/a.test.js", 1))
        self.espera("risco:alto", ("src/secrets/x.js", 5), ("test/a.test.js", 1))
        self.espera("risco:baixo", ("docs/author.md", 5))
        self.espera("risco:baixo", ("src/tokenizer.js", 5), ("test/a.test.js", 1))

    def test_regras_de_projeto_web_continuam(self):
        for nome in ("app/api/x.ts", "middleware.ts", "next.config.js", "lib/db.ts", ".env.local"):
            with self.subTest(nome):
                self.espera("risco:alto", (nome, 2), ("test/a.test.js", 1))

    def test_lista_de_arquivos_incompleta_e_alto(self):
        self.espera("risco:alto", ("README.md", 3), total=150)

    def test_erro_da_api_falha_sem_etiquetar(self):
        r, posta = self.classifica(("README.md", 3), falha_api=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertIsNone(posta)


if __name__ == "__main__":
    unittest.main()
