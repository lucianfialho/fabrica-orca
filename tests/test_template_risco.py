"""templates/risk.yml cria as etiquetas de risco antes de usá-las (repo novo na fábrica não pede passo manual)."""
import re
import unittest

import apoio


class TemplateRiscoTest(unittest.TestCase):
    def test_cria_as_duas_etiquetas_antes_de_etiquetar_o_pr(self):
        t = (apoio.RAIZ / "templates" / "risk.yml").read_text(encoding="utf-8")
        edit = t.index("gh pr edit")
        for nome in ("risco:alto", "risco:baixo"):
            m = re.search(r'gh label create ' + re.escape(nome) + r'\b', t)
            self.assertTrue(m, f"o template não cria a etiqueta {nome}")
            self.assertLess(m.start(), edit, f"{nome} precisa ser criada ANTES do gh pr edit")

    def test_criar_etiqueta_que_ja_existe_nao_derruba_o_job(self):
        t = (apoio.RAIZ / "templates" / "risk.yml").read_text(encoding="utf-8")
        for linha in (l for l in t.splitlines() if "gh label create" in l):
            self.assertIn("|| true", linha)


if __name__ == "__main__":
    unittest.main()
