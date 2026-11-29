#!/usr/bin/env python3
"""Compara o que o plugin instalaria com o que está no host. Só leitura.
Roda no CLIENTE e gera um programa que roda no HOST:
  python3 scripts/fabrica-comparar.py | ssh root@HOST python3 -
"""
import pathlib, re

PASTA = pathlib.Path(__file__).resolve().parent
BLOCO = re.compile(r"""^[ \t]*cat > "?([^\s"]+)"? <<(['"]?)(\w+)\2[ \t]*\n(.*?)^\3$""", re.M | re.S)

arquivos, fora = {}, []
for script in sorted(PASTA.glob("*.sh")):
    texto = script.read_text()
    variaveis = dict(re.findall(r"""(?:^|; )(\w+)=["']?(/[\w./-]+)["']?(?=[\s;]|$)""", texto, re.M))
    variaveis.setdefault("H", "/home/agents")
    for destino, aspas, _, corpo in BLOCO.findall(texto):
        caminho = re.sub(r"\$\{?(\w+)\}?", lambda m: variaveis.get(m.group(1), m.group(0)), destino)
        if not aspas or "$" in caminho or not caminho.startswith("/"):
            fora.append(f"{script.name}: {destino}")
        else:
            arquivos[caminho] = (script.name, corpo)

print(f"ARQUIVOS = {arquivos!r}\nFORA = {fora!r}")
print(r'''
import difflib
iguais = 0
for caminho, (origem, esperado) in sorted(ARQUIVOS.items()):
    try:
        atual = open(caminho).read()
    except FileNotFoundError:
        print(f"AUSENTE    {caminho}  ({origem})"); continue
    except OSError as e:
        print(f"SEM LER    {caminho}  ({e.strerror})"); continue
    if atual == esperado:
        iguais += 1; continue
    print(f"DIFERENTE  {caminho}  ({origem}); '-' é o host, '+' é o plugin")
    for linha in difflib.unified_diff(atual.splitlines(), esperado.splitlines(), "host", "plugin", lineterm="", n=1):
        print("    " + linha)
print(f"\niguais: {iguais} de {len(ARQUIVOS)}")
if FORA:
    print("não comparados (conteúdo ou caminho montado na instalação):")
    print("\n".join("  " + f for f in FORA))
''')
