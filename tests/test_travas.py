"""Os wrappers de `gh` e `git` do usuário dos agentes, com os binários reais trocados por falsos.

Cobre só os desvios comuns que as travas pretendem segurar. Não prova que não há outro caminho:
são defesa local (ver skills/guia/references/seguranca.md).
"""
import pathlib
import tempfile
import unittest

import apoio

FALSO_GH = '#!/usr/bin/env bash\necho "REAL token=${GH_TOKEN:-nenhum} args=$*"\n'
FALSO_GIT = r'''#!/usr/bin/env bash
case "$*" in
  *"symbolic-ref"*) echo "$RAMO_ATUAL" ;;
  *"remote get-url"*) exit 1 ;;
  *) echo "REAL $*" ;;
esac
'''


class Base(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)
        self.env = apoio.ambiente(self.tmp, RAMO_ATUAL="fabrica/issue-1")
        self.gh_real = apoio.grava_executavel(self.tmp / "real/gh", FALSO_GH)
        self.git_real = apoio.grava_executavel(self.tmp / "real/git", FALSO_GIT)
        apoio.grava_executavel(self.tmp / "bin/git", FALSO_GIT)  # o roteador do gh chama `git` pelo PATH

    def monta(self, alvo, binario, real):
        codigo = apoio.troca(apoio.embutido("fabrica-multirepo.sh", alvo), binario, str(real))
        return apoio.grava_executavel(self.tmp / "wrapper", codigo)

    def bloqueado(self, r):
        self.assertNotEqual(r.returncode, 0, r.stdout)
        self.assertNotIn("REAL", r.stdout)
        self.assertIn("fábrica:", r.stderr)

    def passou(self, r):
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("REAL", r.stdout)


class Gh(Base):
    def setUp(self):
        super().setUp()
        self.script = self.monta("$H/.local/bin/gh", "/usr/bin/gh", self.gh_real)
        tk = self.tmp / "home/.config/fabrica/tokens"
        tk.mkdir(parents=True)
        (tk / "owner").write_text("token-falso-do-owner")

    def gh(self, *args):
        return apoio.roda(self.script, *args, env=self.env, cwd=self.tmp)

    def test_merge_bloqueado(self):
        self.bloqueado(self.gh("pr", "merge", "1", "-R", "owner/repo"))

    def test_merge_pela_api_bloqueado(self):
        for caminho in ("repos/owner/repo/pulls/1/merge", "repos/owner/repo/merges", "repos/owner/repo/git/refs/heads/main"):
            with self.subTest(caminho):
                self.bloqueado(self.gh("api", "-X", "PUT", caminho))

    def test_token_do_dono(self):
        for args in (["pr", "list", "-R", "owner/repo"], ["pr", "list", "--repo=owner/repo"], ["api", "repos/owner/repo/issues"]):
            with self.subTest(args):
                r = self.gh(*args)
                self.passou(r)
                self.assertIn("token=token-falso-do-owner", r.stdout)

    def test_dono_sem_token_recusado(self):
        r = self.gh("pr", "list", "-R", "estranho/repo")
        self.bloqueado(r)
        self.assertIn("sem token", r.stderr)


class Git(Base):
    def setUp(self):
        super().setUp()
        self.script = self.monta("$H/.local/bin/git", "/usr/bin/git", self.git_real)

    def git(self, *args, ramo=None):
        env = {**self.env, **({"RAMO_ATUAL": ramo} if ramo else {})}
        return apoio.roda(self.script, *args, env=env, cwd=self.tmp)

    def test_push_na_main_bloqueado(self):
        for args in (["origin", "main"], ["origin", "master"], ["origin", "HEAD:main"], ["origin", "+main"],
                     ["origin", "x:refs/heads/main"], ["-f", "origin", "main"], ["--all"], ["--mirror", "origin"],
                     ["origin", "--delete", "x"], ["origin", ":x"]):
            with self.subTest(args):
                self.bloqueado(self.git("push", *args))

    def test_push_com_opcao_global(self):
        self.bloqueado(self.git("-C", "pasta", "push", "origin", "main"))

    def test_push_sem_alvo_estando_na_main(self):
        for args in ([], ["origin"], ["origin", "HEAD"]):
            with self.subTest(args):
                self.bloqueado(self.git("push", *args, ramo="main"))

    def test_push_em_branch_liberado(self):
        self.passou(self.git("push", "-u", "origin", "HEAD:fabrica/issue-1"))
        self.passou(self.git("push"))

    def test_outros_comandos_passam(self):
        self.passou(self.git("merge", "main"))


if __name__ == "__main__":
    unittest.main()
