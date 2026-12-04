"""A trava `maquina-livre` contra um /proc, um cgroup e transcripts falsos.

No Linux (CI) roda com bash 5, como no host. No macOS roda com bash 3.2, que não tem `declare -A` e avisa
no stderr; as chaves do vetor são PIDs (números), então o vetor comum se comporta igual. Quem vale é o CI.
"""
import datetime as dt
import json
import pathlib
import re
import tempfile
import unittest

import apoio

# nproc, pgrep e sleep falsos. O sleep é a janela da amostra de CPU: é nele que os ticks "andam".
PGREP = r'''#!/usr/bin/env bash
case "$*" in
  "-u agents -x claude") f="$FALSO/pids" ;;
  "-P "*) f="$FALSO/filhos/$2" ;;
  "-fc "*) cat "$FALSO/pesado" 2>/dev/null || { echo 0; exit 1; }; exit 0 ;;
  *) echo "pgrep falso: chamada inesperada: $*" >&2; exit 99 ;;
esac
[ -s "$f" ] && cat "$f" || exit 1
'''
SLEEP = r'''#!/usr/bin/env bash
for f in "$FALSO"/depois/*; do [ -e "$f" ] && cp "$f" "$FALSO/proc/$(basename "$f")/stat"; done
exit 0
'''


def stat(ticks):
    campos = ["1", "(claude)", "S"] + ["0"] * 10 + [str(ticks), "0"] + ["0"] * 10
    return " ".join(campos) + "\n"


class MaquinaLivre(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name).resolve()
        self.falso = self.tmp / "falso"
        for d in ("proc", "cgroup", "projetos", "filhos", "depois"):
            (self.falso / d).mkdir(parents=True)
        self.env = apoio.ambiente(self.tmp, FALSO=str(self.falso))
        apoio.grava_executavel(self.tmp / "bin/nproc", "#!/usr/bin/env bash\necho 8\n")
        apoio.grava_executavel(self.tmp / "bin/pgrep", PGREP)
        apoio.grava_executavel(self.tmp / "bin/sleep", SLEEP)
        self.pids = []
        self.memoria(8)
        self.carga("1.00")
        self.pressao("0.00")

    # ---- cenário
    def memoria(self, gb):
        (self.falso / "proc/meminfo").write_text(f"MemTotal:       32000000 kB\nMemAvailable:   {int(gb * 1048576)} kB\n")

    def carga(self, um_minuto):
        (self.falso / "proc/loadavg").write_text(f"{um_minuto} 1.00 1.00 1/100 1\n")

    def pressao(self, avg60):
        (self.falso / "cgroup/memory.pressure").write_text(
            f"some avg10=0.00 avg60={avg60} avg300=0.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n")

    def processo(self, pid, cpu=0):
        (self.falso / f"proc/{pid}").mkdir()
        (self.falso / f"proc/{pid}/stat").write_text(stat(100))
        (self.falso / f"depois/{pid}").write_text(stat(100 + cpu))

    def sessao(self, pid, pasta, cpu=0, mensagem_ha=None):
        """Uma sessão do claude: `cpu` são os ticks gastos na amostra; `mensagem_ha`, minutos."""
        self.processo(pid, cpu)
        cwd = f"/ws/repo/{pasta}"
        (self.falso / f"proc/{pid}/cwd").symlink_to(cwd)
        self.pids.append(pid)
        (self.falso / "pids").write_text("".join(f"{p}\n" for p in self.pids))
        if mensagem_ha is not None:
            projeto = self.falso / "projetos" / re.sub(r"[^A-Za-z0-9]", "-", cwd)
            projeto.mkdir()
            quando = lambda m: (dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
            # a segunda linha é metadado regravado agora: não pode contar como atividade
            (projeto / "s.jsonl").write_text(json.dumps({"type": "assistant", "timestamp": quando(mensagem_ha)}) + "\n"
                                             + json.dumps({"type": "cost-state", "timestamp": quando(0)}) + "\nlixo\n")

    def trava(self, pesado=None, *args):
        codigo = apoio.embutido("maquina-livre.sh", "/usr/local/bin/maquina-livre")
        codigo = apoio.troca(codigo, "/proc/", f"{self.falso}/proc/")
        codigo = apoio.troca(codigo, "/sys/fs/cgroup/system.slice/orca-server.service/", f"{self.falso}/cgroup/")
        codigo = apoio.troca(codigo, "/home/agents/.claude/projects/", f"{self.falso}/projetos/")
        if pesado is not None:
            codigo = apoio.troca(codigo, "PESADO=''", f"PESADO='{pesado}'")
        script = apoio.grava_executavel(self.tmp / "maquina-livre", codigo)
        r = apoio.roda(script, *args, env=self.env)
        self.assertNotIn("falso: chamada inesperada", r.stderr)
        return r

    def livre(self, r):
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue(r.stdout.startswith("livre ("), r.stdout)

    def ocupada(self, r, *trechos):
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertTrue(r.stdout.startswith("ocupada: "), r.stdout)
        for t in trechos:
            self.assertIn(t, r.stdout)

    # ---- recursos
    def test_livre_sem_sessoes(self):
        self.livre(self.trava())

    def test_pouca_memoria(self):
        self.memoria(2.5)
        self.ocupada(self.trava(), "memória 2.5GB < 3GB")

    def test_memoria_no_limite_libera(self):
        self.memoria(3)
        self.livre(self.trava())

    def test_carga_no_limite_ocupa(self):
        self.carga("6.00")  # 75% de 8 threads
        self.ocupada(self.trava(), "carga 75% >= 75%")

    def test_carga_abaixo_do_limite(self):
        self.carga("5.90")
        self.livre(self.trava())

    def test_pressao_de_memoria_no_limite_ocupa(self):
        self.pressao("40.00")
        self.ocupada(self.trava(), "Orca esperando memória 40%")

    def test_pressao_abaixo_do_limite(self):
        self.pressao("39.90")
        self.livre(self.trava())

    def test_processo_pesado(self):
        (self.falso / "pesado").write_text("1\n")
        self.ocupada(self.trava("renderizador"), "processo pesado do host rodando")

    def test_processo_pesado_desligado_por_padrao(self):
        (self.falso / "pesado").write_text("1\n")
        self.livre(self.trava())

    # ---- sessões
    def test_duas_sessoes_gastando_cpu(self):
        self.sessao(101, "manual-a", cpu=15)
        self.sessao(102, "manual-b", cpu=40)
        self.ocupada(self.trava(), "2 agentes trabalhando (máx 2")

    def test_uma_sessao_manual_trabalhando_libera(self):
        self.sessao(101, "manual-a", cpu=50)
        r = self.trava()
        self.livre(r)
        self.assertIn("agentes 1/2", r.stdout)

    def test_sessoes_paradas_nao_contam(self):
        for pid in (101, 102, 103):
            self.sessao(pid, f"manual-{pid}", cpu=14, mensagem_ha=60)  # 14 ticks: abaixo do mínimo
        r = self.trava()
        self.livre(r)
        self.assertIn("agentes 0/2, sessões paradas 3", r.stdout)

    def test_mensagem_recente_conta_sem_cpu(self):
        self.sessao(101, "manual-a", mensagem_ha=2)
        self.sessao(102, "manual-b", mensagem_ha=3)
        self.ocupada(self.trava(), "2 agentes trabalhando")

    def test_cpu_de_processo_filho_conta(self):
        self.sessao(101, "auto-fabrica-repo-run-1-20260101T0000")
        self.processo(201, cpu=80)
        (self.falso / "filhos/101").write_text("201\n")
        self.ocupada(self.trava(), "1 automação(ões) já rodando")

    def test_automacao_de_fabrica_segura_a_fila(self):
        self.sessao(101, "auto-fabrica-repo-run-1-20260101T0000", cpu=30)
        self.ocupada(self.trava(), "1 automação(ões) já rodando (máx 1)")

    def test_automacao_de_auditoria_segura_a_fila(self):
        self.sessao(101, "auto-auditoria-repo-run-1-20260101T0000", mensagem_ha=1)
        self.ocupada(self.trava(), "1 automação(ões) já rodando")

    def test_automacao_parada_nao_segura(self):
        self.sessao(101, "auto-fabrica-repo-run-1-20260101T0000", mensagem_ha=45)
        self.livre(self.trava())

    # ---- JSON
    def test_json_livre(self):
        r = self.trava(None, "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)
        self.assertEqual((d["livre"], d["motivos"], d["mem_gb"], d["agentes"]), (True, [], 8.0, 0))

    def test_json_ocupada_com_dois_motivos(self):
        self.memoria(1)
        self.carga("16.00")
        r = self.trava(None, "--json")
        self.assertEqual(r.returncode, 1, r.stderr)
        d = json.loads(r.stdout)
        self.assertFalse(d["livre"])
        self.assertEqual(len(d["motivos"]), 2, d)
        self.assertEqual(d["load_pct"], 200)


if __name__ == "__main__":
    unittest.main()
