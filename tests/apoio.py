"""Apoio dos testes: extrai os scripts embutidos nos instaladores e os roda numa pasta temporária.

Os instaladores de scripts/ NUNCA são executados. Só o miolo (o heredoc) é copiado, os caminhos
absolutos do host são trocados na CÓPIA por caminhos temporários, e os comandos externos são falsos.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys

RAIZ = pathlib.Path(__file__).resolve().parent.parent
SCRIPTS = RAIZ / "scripts"
BASH = shutil.which("bash")

# `<<TAG`, `<<'TAG'`, `<<"TAG"`, `<<-TAG`; não casa com `<<<`.
ABRE = re.compile(r"""(?<!<)<<(-?)[ \t]*(['"]?)([A-Za-z_]\w*)\2""")


def heredocs(texto):
    """Heredocs do nível de cima, como (linha_de_abertura, corpo). Os de dentro saem por recursão."""
    linhas = texto.split("\n")
    i = 0
    while i < len(linhas):
        abertura = linhas[i]
        m = None if abertura.lstrip().startswith("#") else ABRE.search(abertura)
        i += 1
        if not m:
            continue
        corpo = []
        while i < len(linhas):
            fim = linhas[i].lstrip("\t") if m.group(1) else linhas[i]
            if fim == m.group(3):
                break
            corpo.append(linhas[i])
            i += 1
        else:
            raise AssertionError(f"heredoc sem fim: {abertura.strip()}")
        i += 1
        yield abertura, "\n".join(corpo) + "\n"


def destino(abertura):
    m = re.search(r"""\bcat > "?([^\s"]+)"? <<""", abertura)
    return m.group(1) if m else None


def embutido(instalador, alvo):
    """O corpo que o instalador gravaria em `alvo` (o texto como está depois do `cat > `)."""
    achados = [c for a, c in heredocs((SCRIPTS / instalador).read_text(encoding="utf-8")) if destino(a) == alvo]
    if len(achados) != 1:
        raise AssertionError(f"{instalador}: esperava 1 heredoc para {alvo}, achei {len(achados)}")
    return achados[0]


def troca(texto, antigo, novo):
    """Troca obrigatória: se o trecho sumiu do script, o teste falha em vez de ler o host de verdade."""
    if antigo not in texto:
        raise AssertionError(f"o script não contém mais {antigo!r}: atualize o teste")
    return texto.replace(antigo, novo)


def grava_executavel(caminho, texto):
    caminho.parent.mkdir(parents=True, exist_ok=True)
    caminho.write_text(texto, encoding="utf-8")
    caminho.chmod(0o755)
    return caminho


def python_falso(caminho, codigo):
    return grava_executavel(caminho, f"#!{sys.executable}\n{codigo}")


def ambiente(tmp, **extra):
    """Ambiente limpo: nada da sessão que chamou os testes (tokens, FABRICA_*) passa para dentro."""
    (tmp / "home").mkdir(exist_ok=True)
    bin_ = tmp / "bin"
    bin_.mkdir(exist_ok=True)
    if not (bin_ / "python3").exists():
        (bin_ / "python3").symlink_to(sys.executable)
    return {"PATH": f"{bin_}:/usr/bin:/bin", "HOME": str(tmp / "home"), "LANG": "C.UTF-8", **extra}


def roda(script, *args, env, cwd=None):
    return subprocess.run([BASH, str(script), *args], env=env, cwd=cwd, capture_output=True,
                          text=True, encoding="utf-8", errors="replace", timeout=60)
