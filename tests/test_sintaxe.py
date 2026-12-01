"""Sintaxe de tudo: shell (inclusive o embutido em heredoc), Python (inclusive o embutido), JSON e skills."""
import json
import pathlib
import re
import subprocess
import sys
import unittest

from apoio import BASH, RAIZ, SCRIPTS, destino, heredocs

# Se o extrator parar de achar um destes, o teste falha: sem isso a checagem poderia passar sem olhar nada.
BASH_ESPERADOS = {
    "/usr/local/bin/maquina-livre", "/usr/local/bin/fabrica-fila", "/usr/local/bin/fabrica-fila-revisao",
    "/usr/local/bin/fabrica-add-repo", "/usr/local/bin/fabrica-git-cred", "/usr/local/bin/fabrica-limpeza",
    "/usr/local/bin/fabrica-revisor-kimi", "/usr/local/lib/fabrica/kimi-caixa", "/usr/local/sbin/fabrica-set-token",
    "/usr/local/sbin/fabrica-vigia", "$H/.local/bin/gh", "$H/.local/bin/git",
}
PYTHON_ESPERADOS = {
    "/usr/local/bin/fabrica-analista", "/usr/local/sbin/fabrica-saude", "/usr/local/sbin/fabrica-rodadas",
}
PYTHON_C = re.compile(r"python3 (?:-I )?-c '([^']*)'")


def arquivos(padrao):
    return sorted(p for p in RAIZ.rglob(padrao) if ".git" not in p.relative_to(RAIZ).parts)


def embutidos(texto, origem):
    """(linguagem, nome, destino, código) de todo script embutido, em qualquer profundidade."""
    for abertura, corpo in heredocs(texto):
        primeira = corpo.split("\n", 1)[0]
        if primeira.startswith("#!"):
            linguagem = "python" if "python" in primeira else "bash" if "sh" in primeira else "desconhecida"
        elif re.search(r"\bpython3 -(\s|$)", abertura):
            linguagem = "python"
        else:
            continue  # dado: unidade do systemd, HTML, perfil de agente, texto de prompt
        nome = f"{origem} > {abertura.strip()[:70]}"
        yield linguagem, nome, destino(abertura), corpo
        if linguagem == "bash":
            yield from embutidos(corpo, nome)


def todos_embutidos():
    for s in sorted(SCRIPTS.glob("*.sh")):
        yield from embutidos(s.read_text(encoding="utf-8"), s.name)


class Shell(unittest.TestCase):
    def bash_n(self, codigo, nome):
        r = subprocess.run([BASH, "-n"], input=codigo, capture_output=True, text=True, encoding="utf-8")
        # heredoc sem fim só gera aviso no `bash -n`, com saída 0: por isso o stderr também reprova
        self.assertEqual((r.returncode, r.stderr), (0, ""), f"{nome}: {r.stderr}")

    def test_arquivos_sh(self):
        lista = arquivos("*.sh")
        self.assertGreaterEqual(len(lista), 12)
        for p in lista:
            with self.subTest(p.name):
                self.bash_n(p.read_text(encoding="utf-8"), p.name)

    def test_shell_embutido(self):
        achados = [e for e in todos_embutidos() if e[0] == "bash"]
        self.assertEqual(BASH_ESPERADOS - {d for _, _, d, _ in achados}, set(), "scripts embutidos não encontrados")
        for _, nome, _, codigo in achados:
            with self.subTest(nome):
                self.bash_n(codigo, nome)

    def test_linguagem_conhecida(self):
        self.assertEqual([n for l, n, _, _ in todos_embutidos() if l == "desconhecida"], [])


class Python(unittest.TestCase):
    def compila(self, codigo, nome):
        try:
            compile(codigo, nome, "exec")
        except SyntaxError as e:
            self.fail(f"{nome}: linha {e.lineno}: {e.msg}")

    def test_arquivos_py(self):
        lista = arquivos("*.py")
        self.assertIn("quadro.py", [p.name for p in lista])
        for p in lista:
            with self.subTest(p.name):
                self.compila(p.read_text(encoding="utf-8"), p.name)

    def test_python_em_heredoc(self):
        achados = [e for e in todos_embutidos() if e[0] == "python"]
        self.assertEqual(PYTHON_ESPERADOS - {d for _, _, d, _ in achados}, set(), "scripts embutidos não encontrados")
        self.assertTrue(any("<<'PY'" in n for _, n, _, _ in achados), "o Python do vigia (aninhado) sumiu")
        for _, nome, _, codigo in achados:
            with self.subTest(nome):
                self.compila(codigo, nome)

    def test_python_c(self):
        total = 0
        for s in sorted(SCRIPTS.glob("*.sh")):
            texto = s.read_text(encoding="utf-8")
            trechos = PYTHON_C.findall(texto)
            # todo `python3 -c` precisa estar entre aspas simples, senão ficaria sem checagem
            self.assertEqual(len(trechos), len(re.findall(r"python3 (?:-I )?-c\b", texto)), f"{s.name}: python3 -c não extraído")
            for i, codigo in enumerate(trechos):
                total += 1
                with self.subTest(f"{s.name} #{i + 1}"):
                    self.compila(codigo, f"{s.name} python3 -c #{i + 1}")
        self.assertGreaterEqual(total, 5)

    def test_programa_gerado_pelo_comparador(self):
        # fabrica-comparar.py só lê os scripts e imprime um programa; o programa NÃO é executado aqui
        r = subprocess.run([sys.executable, "-I", "-B", str(SCRIPTS / "fabrica-comparar.py")],
                           capture_output=True, text=True, encoding="utf-8", timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("/usr/local/bin/maquina-livre", r.stdout)
        self.compila(r.stdout, "saída do fabrica-comparar.py")


class Dados(unittest.TestCase):
    def test_json(self):
        lista = arquivos("*.json")
        nomes = {p.relative_to(RAIZ).as_posix() for p in lista}
        for obrigatorio in (".claude-plugin/plugin.json", ".claude-plugin/marketplace.json",
                            "skills/quadro/assets/fabrica.exemplo.json"):
            self.assertIn(obrigatorio, nomes)
        for p in lista:
            with self.subTest(str(p.relative_to(RAIZ))):
                json.loads(p.read_text(encoding="utf-8"))

    def test_skills_tem_frontmatter(self):
        pastas = sorted(p for p in (RAIZ / "skills").iterdir() if p.is_dir())
        self.assertGreaterEqual(len(pastas), 7)
        for pasta in pastas:
            with self.subTest(pasta.name):
                arquivo = pasta / "SKILL.md"
                self.assertTrue(arquivo.is_file(), "sem SKILL.md")
                m = re.match(r"---\n(.*?)\n---\n", arquivo.read_text(encoding="utf-8"), re.S)
                self.assertIsNotNone(m, "sem frontmatter")
                campos = dict(re.findall(r"^([\w-]+):[ \t]*(.*)$", m.group(1), re.M))
                self.assertEqual(campos.get("name", "").strip(), pasta.name)
                self.assertTrue(campos.get("description", "").strip(), "sem description")


if __name__ == "__main__":
    unittest.main()
