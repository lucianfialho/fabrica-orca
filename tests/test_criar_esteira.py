"""criar-esteira.sh cria as etiquetas do repo junto com a esteira. `orca-ide` e `gh` falsos; nada sai para a rede."""
import json
import os
import pathlib
import stat
import subprocess
import tempfile
import unittest

import apoio

GH = r'''#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
log = open(os.environ["LOG"], "a")
if a[:2] == ["label", "list"]:
    if os.environ.get("GH_FALHA") == "1":
        sys.stderr.write("gh falso: 403\n"); sys.exit(1)
    print("bug")
elif a[:2] == ["label", "create"]:
    log.write("label " + a[2] + "\n")
else:
    sys.exit("gh falso: " + " ".join(a))
'''
ORCA = '#!/bin/sh\necho "orca $*" >> "$LOG"\necho \'{"ok":true}\'\n'


def roda(gh_falha=False):
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        for nome, corpo in (("gh", GH), ("orca-ide", ORCA)):
            (d / nome).write_text(corpo)
            (d / nome).chmod(0o755)
        (d / "prompt.md").write_text("faça o trabalho\n")
        log = d / "log"
        env = dict(os.environ, PATH=f"{d}{os.pathsep}{os.environ['PATH']}", ORCA=str(d / "orca-ide"), LOG=str(log),
                   GH_FALHA="1" if gh_falha else "0")
        r = subprocess.run([apoio.BASH, str(apoio.SCRIPTS / "criar-esteira.sh"), "o/r", str(d), "0 * * * *", str(d / "prompt.md")],
                           capture_output=True, text=True, env=env)
        return r, log.read_text().splitlines() if log.exists() else []


class CriarEsteiraTest(unittest.TestCase):
    def test_cria_as_etiquetas_antes_da_esteira(self):
        r, linhas = roda()
        self.assertEqual(r.returncode, 0, r.stderr)
        etiq = [l.split()[1] for l in linhas if l.startswith("label ")]
        self.assertEqual(sorted(etiq), sorted(["agente", "em-andamento", "needs-human", "risco:alto", "risco:baixo"]))
        idx_orca = next(i for i, l in enumerate(linhas) if l.startswith("orca "))
        self.assertTrue(all(i < idx_orca for i, l in enumerate(linhas) if l.startswith("label ")), "etiquetas depois da esteira")

    def test_falha_nas_etiquetas_avisa_mas_cria_a_esteira(self):
        r, linhas = roda(gh_falha=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("AVISO", r.stderr)
        self.assertTrue(any(l.startswith("orca ") for l in linhas), "a esteira não foi criada")


if __name__ == "__main__":
    unittest.main()
