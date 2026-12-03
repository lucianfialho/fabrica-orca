"""O precheck que `criar-esteira.sh` grava na esteira: falha da fila NÃO pode virar "fila vazia".

Roda a expressão de verdade (bash) com `maquina-livre` e `fabrica-fila` falsos no PATH. Nada sai para a rede.
"""
import os
import pathlib
import re
import stat
import subprocess
import tempfile
import unittest

import apoio


def precheck(repo="o/r"):
    """A expressão do PRECHECK como o bash a monta, com $R trocado (sem rodar o criar-esteira, que chama o orca)."""
    texto = (apoio.SCRIPTS / "criar-esteira.sh").read_text(encoding="utf-8")
    m = re.search(r'^PRECHECK="(.*)"$', texto, re.M)
    assert m, "criar-esteira.sh não define mais PRECHECK: atualize o teste"
    out = subprocess.run([apoio.BASH, "-c", f'R={repo}; printf %s "{m.group(1)}"'], capture_output=True, text=True, check=True)
    return out.stdout


def roda(livre, fila_saida, fila_rc):
    with tempfile.TemporaryDirectory() as d:
        for nome, corpo in (("maquina-livre", f"echo 'livre (teste)'; exit {0 if livre else 1}"),
                            ("fabrica-fila", f"printf %s '{fila_saida}'; exit {fila_rc}")):
            p = pathlib.Path(d, nome)
            p.write_text("#!/bin/sh\n" + corpo + "\n")
            p.chmod(p.stat().st_mode | stat.S_IXUSR)
        env = dict(os.environ, PATH=d + os.pathsep + os.environ["PATH"])
        r = subprocess.run(["sh", "-c", precheck()], capture_output=True, text=True, env=env)
        return r.returncode, r.stdout


class PrecheckTest(unittest.TestCase):
    def test_fila_com_issue_deixa_rodar(self):
        self.assertEqual(roda(True, "42\n", 0)[0], 0)

    def test_fila_vazia_pula_sem_alarme(self):
        rc, out = roda(True, "", 0)
        self.assertEqual(rc, 1)
        self.assertNotIn("FILA COM ERRO", out)

    def test_falha_da_fila_nao_e_fila_vazia(self):
        for rc_fila in (2, 3):
            rc, out = roda(True, "", rc_fila)
            self.assertEqual(rc, 3, "falha da fila precisa sair diferente de 'vazia' (1)")
            self.assertIn("FILA COM ERRO", out)

    def test_maquina_ocupada_nem_consulta_a_fila(self):
        rc, out = roda(False, "42\n", 0)
        self.assertEqual(rc, 1)
        self.assertNotIn("FILA COM ERRO", out)


if __name__ == "__main__":
    unittest.main()
