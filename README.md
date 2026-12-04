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
| `/fabrica-orca:atualizar` | Atualizar o Orca (cliente e host), o plugin e o que ele instalou no host |
| `/fabrica-orca:quadro` | Gerar o quadro (painel + fluxo por fábrica) |
| `/fabrica-orca:homologar` | A fila do que só anda com a pessoa: PRs abertos separados por tipo de ação (mesclar, ler, testar, esperar o CI), só leitura |
| `/fabrica-orca:captura` | Caixa de entrada: triar e investigar (só leitura) o que a pessoa despeja e deixar issue rascunho |

## Instalar

    /plugin marketplace add lucianfialho/fabrica-orca
    /plugin install fabrica-orca@fabrica-orca

## Onde cada coisa roda

| Papel | Máquina | O que fica nela |
|---|---|---|
| **Cliente** | A de quem monta e opera (ex.: o Mac) | Este plugin, o app Orca pareado com o host, `ssh` e `gh` |
| **Host** | O servidor Linux sempre ligado | Orca Server, automações e seus prompts, scripts `fabrica-*`, tokens, clones |

O plugin roda no cliente. Os arquivos de `scripts/*.sh` são **instaladores do host**, enviados por `ssh`.
Atualizar o plugin **não** muda o host: use a skill `atualizar`.
Quem só pede mudanças não precisa deste plugin: bastam o GitHub e a etiqueta `agente`.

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
