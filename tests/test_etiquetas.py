"""scripts/fabrica-etiquetas.sh, rodado com um `gh` falso: nada aqui toca num repo de verdade."""
import json
import pathlib
import re
import tempfile
import unittest

import apoio

SCRIPT = apoio.SCRIPTS / "fabrica-etiquetas.sh"
AUDITOR = apoio.SCRIPTS / "fabrica-auditar-github.sh"
TODAS = ["agente", "em-andamento", "needs-human", "risco:alto", "risco:baixo"]

GH = r'''
import json, os, sys
d = json.load(open(os.environ["GH_DADOS"]))
a = sys.argv[1:]
repo = a[a.index("-R") + 1]
if a[:2] == ["label", "list"]:
    if d["falha_lista"]: sys.exit(1)
    for nome in d["existentes"].get(repo, []): print(nome)
elif a[:2] == ["label", "create"]:
    if a[2] in d["falha_criar"]: sys.exit(1)
    with open(os.environ["GH_CRIADAS"], "a") as f:
        f.write(json.dumps([repo, a[2], a[a.index("--color") + 1]]) + "\n")
else:
    sys.exit("gh falso: chamada inesperada: " + " ".join(a))
'''


class Etiquetas(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)
        apoio.python_falso(self.tmp / "bin/gh", GH)

    def roda(self, *args, existentes=None, falha_lista=False, falha_criar=()):
        (self.tmp / "gh.json").write_text(json.dumps({"existentes": existentes or {}, "falha_lista": falha_lista,
                                                      "falha_criar": list(falha_criar)}))
        criadas = self.tmp / "criadas"
        criadas.unlink(missing_ok=True)
        env = apoio.ambiente(self.tmp, GH_DADOS=str(self.tmp / "gh.json"), GH_CRIADAS=str(criadas))
        r = apoio.roda(SCRIPT, *args, env=env, cwd=self.tmp)
        self.assertNotIn("gh falso", r.stderr)
        feitas = [json.loads(l) for l in criadas.read_text().splitlines()] if criadas.exists() else []
        return r, feitas

    def test_sem_argumento_e_erro_de_uso(self):
        r, feitas = self.roda()
        self.assertEqual((r.returncode, feitas), (2, []))

    def test_sem_aplicar_so_mostra(self):
        r, feitas = self.roda("owner/repo", existentes={"owner/repo": ["agente"]})
        self.assertEqual((r.returncode, feitas), (0, []), r.stdout + r.stderr)
        for nome in TODAS[1:]:
            self.assertRegex(r.stdout, rf"falta\s+{re.escape(nome)}")
        self.assertRegex(r.stdout, r"ok\s+agente")
        self.assertIn("--aplicar", r.stdout)

    def test_aplicar_cria_so_as_que_faltam(self):
        r, feitas = self.roda("--aplicar", "owner/repo", existentes={"owner/repo": ["agente", "needs-human", "bug"]})
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(sorted(f[1] for f in feitas), ["em-andamento", "risco:alto", "risco:baixo"])
        self.assertEqual({f[0] for f in feitas}, {"owner/repo"})
        for _, nome, cor in feitas:
            self.assertRegex(cor, r"^[0-9A-F]{6}$", nome)

    def test_tudo_presente_nao_cria_nada(self):
        r, feitas = self.roda("--aplicar", "owner/repo", existentes={"owner/repo": TODAS})
        self.assertEqual((r.returncode, feitas), (0, []), r.stdout + r.stderr)

    def test_nome_parecido_nao_conta_como_existente(self):
        r, feitas = self.roda("--aplicar", "owner/repo", existentes={"owner/repo": ["risco:alto-demais", "agente-x"]})
        self.assertEqual(sorted(f[1] for f in feitas), sorted(TODAS))

    def test_varios_repos(self):
        r, feitas = self.roda("--aplicar", "owner/a", "owner/b", existentes={"owner/a": TODAS, "owner/b": TODAS[:3]})
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(sorted((f[0], f[1]) for f in feitas), [("owner/b", "risco:alto"), ("owner/b", "risco:baixo")])

    def test_falha_ao_listar_nunca_vira_nada_a_fazer(self):
        r, feitas = self.roda("--aplicar", "owner/repo", falha_lista=True)
        self.assertEqual((r.returncode, feitas), (1, []))
        self.assertIn("FALHA", r.stdout)

    def test_falha_ao_criar_e_reportada(self):
        r, feitas = self.roda("--aplicar", "owner/repo", existentes={"owner/repo": []}, falha_criar=["risco:alto"])
        self.assertEqual(r.returncode, 1)
        self.assertRegex(r.stdout, r"FALHA.*risco:alto")
        self.assertNotIn("risco:alto", [f[1] for f in feitas])
        self.assertEqual(len(feitas), 4)

    def test_lista_igual_a_do_auditor(self):
        """As etiquetas criadas aqui e as conferidas pelo auditor não podem divergir."""
        linha = next(l for l in AUDITOR.read_text(encoding="utf-8").splitlines() if l.lstrip().startswith("for l in "))
        no_auditor = re.search(r"for l in (.*); do", linha).group(1).split()
        self.assertEqual(sorted(no_auditor), sorted(TODAS))
        # só o array PRINCIPAL: as etiquetas da captura são opcionais (--captura) e o auditor não depende delas
        principal = re.search(r"^ETIQUETAS=\(\n(.*?)\n\)", SCRIPT.read_text(encoding="utf-8"), re.M | re.S).group(1)
        self.assertEqual(sorted(re.findall(r'^\s*"([^|"]+)\|', principal, re.M)), sorted(TODAS))

    def test_auditor_aponta_o_comando_que_corrige(self):
        self.assertIn("fabrica-etiquetas.sh --aplicar", AUDITOR.read_text(encoding="utf-8"))

    def test_captura_so_entra_com_a_opcao(self):
        # sem --captura: só as 5 da fábrica (o auditor e o workflow de risco dependem só delas)
        _, feitas = self.roda("--aplicar", "owner/repo")
        self.assertEqual(sorted(f[1] for f in feitas), sorted(TODAS))
        # com --captura (em qualquer ordem dos argumentos): as 5 mais as da caixa de entrada
        _, feitas = self.roda("--captura", "--aplicar", "owner/repo")
        extras = sorted(set(f[1] for f in feitas) - set(TODAS))
        self.assertEqual(extras, ["decisao", "estacionamento", "inbox", "investigando", "rascunho"])
        self.assertNotIn("agente", extras, "a etiqueta que libera para a fábrica não pode nascer da captura")

    def test_captura_sem_aplicar_so_mostra(self):
        r, feitas = self.roda("--captura", "owner/repo")
        self.assertEqual(feitas, [])
        self.assertIn("falta  inbox", r.stdout)
        self.assertIn("--aplicar --captura owner/repo", r.stdout)

    def test_captura_nao_recria_o_que_existe(self):
        _, feitas = self.roda("--aplicar", "--captura", "owner/repo", existentes={"owner/repo": TODAS + ["inbox", "rascunho"]})
        self.assertEqual(sorted(f[1] for f in feitas), ["decisao", "estacionamento", "investigando"])


if __name__ == "__main__":
    unittest.main()
