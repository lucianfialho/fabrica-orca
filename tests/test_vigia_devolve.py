"""`devolve_a_issue` do vigia: sessão encerrada sem PR devolve a issue ao humano, mas só se ela ficou `em-andamento`.

Extrai a função do heredoc do instalador e a roda com `ramo`, `repo_de`, `comoagents`, `nota`, `log` e `runuser` falsos.
Nada sai para a rede e nenhum processo é morto.
"""
import pathlib
import re
import subprocess
import tempfile
import unittest

import apoio


def funcao():
    corpo = apoio.embutido("fabrica-vigia.sh", "/usr/local/sbin/fabrica-vigia")
    m = re.search(r"^devolve_a_issue\(\) \{.*?^\}\n", corpo, re.S | re.M)
    assert m, "devolve_a_issue não está mais no vigia: atualize o teste"
    return m.group(0)


def roda(branch, etiquetas, estado="OPEN", sujo=2, commit="fix(x): algo (#903)", push_ok=True):
    """Devolve (linhas de comandos que o vigia mandou o `agents` rodar, linhas de log)."""
    with tempfile.TemporaryDirectory() as d:
        log = pathlib.Path(d, "cmds")
        script = f'''
set -u
CMDS={log}
ramo() {{ echo "{branch}"; }}
repo_de() {{ echo "o/r"; }}
log() {{ echo "LOG: $*" >> $CMDS; }}
nota() {{ echo "NOTA: $2" >> $CMDS; }}
runuser() {{ shift 3; if [ "$1" = git ] && [ "$4" = status ]; then yes x | head -{sujo}; else echo '{commit}'; fi; }}
comoagents() {{
  case "$1" in
    *"--json state"*) echo "{estado}" ;;
    *"--json labels"*) echo "{etiquetas}" ;;
    *"git push"*) echo "CMD: $1" >> $CMDS; {"true" if push_ok else "false"} ;;
    *) echo "CMD: $1" >> $CMDS ;;
  esac
}}
{funcao()}
devolve_a_issue /w/auto-fabrica-x-run-1 "terminou o turno sem abrir PR"
'''
        subprocess.run([apoio.BASH, "-c", script], check=True, capture_output=True, text=True)
        return log.read_text().splitlines() if log.exists() else []


class DevolveTest(unittest.TestCase):
    def test_em_andamento_salva_o_trabalho_e_devolve(self):
        c = roda("fabrica/issue-903", "agente,em-andamento,risco:alto")
        txt = "\n".join(c)
        self.assertIn("git push -q origin 'HEAD:refs/heads/fabrica/issue-903-resgate'", txt)
        self.assertIn("--remove-label em-andamento --add-label needs-human", txt)
        self.assertIn("gh issue comment 903", txt)
        self.assertIn("fabrica/issue-903-resgate", txt)
        self.assertNotIn("--remove-label agente", txt, "tirar `agente` perderia o sinal de que foi liberada")

    def test_sessao_que_deixou_as_etiquetas_dela_nao_e_mexida(self):
        c = roda("fabrica/issue-903", "agente,needs-human")
        self.assertFalse([l for l in c if l.startswith("CMD:")], "mexeu numa issue que a sessão já tinha devolvido")
        self.assertTrue(any("não está em-andamento" in l for l in c))

    def test_issue_fechada_nao_e_mexida(self):
        c = roda("fabrica/issue-903", "agente,em-andamento", estado="CLOSED")
        self.assertFalse([l for l in c if l.startswith("CMD:")])

    def test_numero_vem_do_branch_com_sufixo_do_orca(self):
        c = roda("fabrica/issue-873-r932", "agente,em-andamento")
        self.assertIn("gh issue comment 873", "\n".join(c))

    def test_sem_branch_de_issue_usa_o_numero_do_commit(self):
        c = roda("main", "agente,em-andamento", commit="feat(shell): busca (#873)")
        self.assertIn("gh issue comment 873", "\n".join(c))

    def test_sem_numero_nenhum_nao_adivinha(self):
        c = roda("main", "agente,em-andamento", commit="chore: sem numero")
        self.assertFalse([l for l in c if l.startswith("CMD:")])

    def test_push_que_falha_e_dito_no_comentario(self):
        c = roda("fabrica/issue-903", "agente,em-andamento", push_ok=False)
        self.assertIn("push falhou", "\n".join(c))


if __name__ == "__main__":
    unittest.main()


class LigacaoTest(unittest.TestCase):
    def test_o_caminho_de_sessao_ociosa_sem_pr_chama_a_devolucao(self):
        corpo = apoio.embutido("fabrica-vigia.sh", "/usr/local/sbin/fabrica-vigia")
        trecho = corpo.split('if vez_acabou "$proj" "$SEM_PR_OCIOSO_MIN"; then', 1)[1].split("fi", 1)[0]
        self.assertIn("matar", trecho)
        self.assertIn("devolve_a_issue", trecho, "o vigia voltou a matar a sessão sem devolver a issue")
