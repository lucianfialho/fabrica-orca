"""A skill `captura` e o que a cerca são GENÉRICOS (servem a qualquer projeto da fábrica). Este teste existe porque a primeira versão nasceu dentro do
repositório de um produto, com o nome dele: o que é de um projeto mora no perfil dele (`.fabrica/projeto.md`), não no plugin."""
import re
import unittest

import apoio

RAIZ = apoio.RAIZ
GENERICOS = [RAIZ / "skills/captura/SKILL.md", RAIZ / "skills/guia/references/captura.md", RAIZ / "templates/projeto.md",
            RAIZ / "skills/homologar/SKILL.md"]
# Nomes de produtos, ferramentas e eventos de um projeto específico.
PROIBIDO = re.compile(r"analytics.?copilot|summit|posthog|hubspot|metricasboss|vtex|opencode", re.I)


class CapturaGenerica(unittest.TestCase):
    def test_arquivos_existem(self):
        for f in GENERICOS:
            with self.subTest(f.name):
                self.assertTrue(f.is_file(), f"falta {f.relative_to(RAIZ)}")

    def test_nenhum_nome_de_produto_nos_arquivos_genericos(self):
        for f in GENERICOS:
            with self.subTest(f.name):
                achados = sorted(set(m.group(0).lower() for m in PROIBIDO.finditer(f.read_text(encoding="utf-8"))))
                self.assertEqual(achados, [], "isto é de um projeto: ponha no perfil dele (.fabrica/projeto.md), não no plugin")

    def test_a_skill_le_o_perfil_e_nunca_libera_para_a_fabrica(self):
        t = (RAIZ / "skills/captura/SKILL.md").read_text(encoding="utf-8")
        self.assertIn(".fabrica/projeto.md", t)
        self.assertRegex(t, r"NUNCA implementa")
        self.assertRegex(t, r"não ponha a etiqueta `agente`")
        self.assertRegex(t, r"PROVADO de SUPOSIÇÃO")

    def test_modelo_do_perfil_tem_as_secoes(self):
        t = (RAIZ / "templates/projeto.md").read_text(encoding="utf-8")
        for secao in ("## Repositórios", "## Fontes de leitura", "## Marcos", "## Regras do projeto", "## Homologação", "## Limites"):
            self.assertIn(secao, t)

    def test_a_captura_esta_ligada_ao_resto_do_plugin(self):
        self.assertIn("references/captura.md", (RAIZ / "skills/guia/SKILL.md").read_text(encoding="utf-8"))
        self.assertIn("/fabrica-orca:captura", (RAIZ / "README.md").read_text(encoding="utf-8"))
        self.assertIn("--captura", (RAIZ / "skills/adicionar-repo/SKILL.md").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
