# fabrica-orca

Monta e opera uma fábrica de software com o [Orca](https://orca.dev): uma pessoa libera uma issue,
um agente num host próprio entrega um PR, outra esteira revisa, **uma pessoa faz o merge**.

| Skill | Para quê |
|---|---|
| `/fabrica-orca:guia` | Entender a arquitetura, as decisões e os riscos |
| `/fabrica-orca:montar` | Montar a fábrica do zero, fase por fase, com portão em cada uma |
| `/fabrica-orca:adicionar-repo` | Colocar um repositório (ou um projeto novo) na fábrica |
| `/fabrica-orca:auditar` | Conferir as travas de segurança no host e no GitHub |
| `/fabrica-orca:diagnosticar` | Descobrir por que a fábrica parou, travou ou entrou em laço |
| `/fabrica-orca:quadro` | Gerar o quadro (painel + fluxo por fábrica) |

## Instalar

    /plugin marketplace add lucianfialho/fabrica-orca
    /plugin install fabrica-orca@fabrica-orca

## Requisitos
- Host Linux x86_64 sempre ligado, com Orca Server, `gh`, `git`, Python 3, systemd e cron.
- Os scripts assumem o usuário `agents` e o Orca em `/opt/orca-server`.
- Claude Code no host. Opcionais: Kimi Code com `bubblewrap` (segundo revisor), `claude-dev-pipeline` (esteira de revisão).
- Para o quadro: plugin `pipeline-board` (github.com/lucianfialho/pipeline-board), testado com a 0.5.0.

## O que foi testado
- Os scripts de `scripts/` (menos os citados abaixo) são cópias dos que rodam numa fábrica real, com o nome do host trocado.
- **Alterados para este plugin e não instalados num host:** `fabrica-multirepo.sh` (lista de liberadores em arquivo) e `maquina-livre.sh` (processo pesado configurável).
- **Novos e não rodados num host:** `criar-esteira.sh`, `fabrica-auditar.sh`, `fabrica-revisao.sh` e `templates/revisao.prompt.md`. A fila de revisão passou num teste com `gh` falso.
- `fabrica-auditar-github.sh`: rodado contra repositórios reais.
- `quadro.py`: testado com dados falsos no Chrome headless (os 16 cards clicáveis abriram).
- **Orca Bots: não testado.** Só documentação.

Antes de confiar numa instalação nova, faça a fase de prova de `montar`.
