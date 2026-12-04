# Captura, investigação e homologação

O caminho de uma ideia até o release, em camadas, para **qualquer projeto** da fábrica. O que é específico de um projeto fica no perfil dele
(`.fabrica/projeto.md`, modelo em `templates/projeto.md`); o resto mora aqui.

## Problema
Quem usa o produto o dia inteiro tem observação o tempo todo (bug, ideia, dúvida, jornada a testar). Se isso cai na conversa de trabalho, derruba o
fio do que está em andamento. Faltam um lugar para só despejar e uma camada que **investigue sem executar** e devolva resultado para a pessoa decidir.
A execução continua sendo da fábrica, que só pega issue liberada.

## O caminho de um item
`captura` → `investigando` → `relatório pronto` → **decisão da pessoa** → `issue liberada (agente)` → `PR` → `homologação` → `release`

## Papéis e permissões
| Papel | Lê | Escreve | Nunca faz |
|---|---|---|---|
| **Investigador** (skill `captura`) | repositórios e fontes do perfil | issue rascunho e comentário | push, etiqueta `agente`, merge, alterar código |
| **Fábrica** | a issue liberada | branch `fabrica/*` e PR | merge, `.github/`, outro repositório |
| **Homologador** (skill `homologar`, `scripts/fabrica-homologacao.py`) | PR, CI, evals | nada (só imprime a fila) | mesclar, comentar, etiquetar |
| **A pessoa** | tudo | `agente`, merge | |

**Limite conhecido:** "o investigador nunca faz push nem `agente`" é **instrução**, não permissão técnica. Impor de verdade depende de o Orca
permitir restringir um bot ("não verificado" no `orca.md`). O investigador age com o acesso de quem o abriu.

## Onde mora
A **issue do GitHub é o artefato**; o relatório vai no corpo ou num comentário. Etiquetas (criadas por `scripts/fabrica-etiquetas.sh --aplicar --captura`):
`inbox`, `investigando`, `rascunho`, `decisao`, `estacionamento`. `agente` só a pessoa põe.

## O relatório
1. **Pergunta** (uma linha) · 2. **Provado**, cada item com a fonte (comando, consulta, `arquivo:linha`) · 3. **Suposição** (não verificado) ·
4. **Opções**, com custo e risco · 5. **Recomendação** · 6. **Critérios de aceite propostos** · 7. **Pronta para a fábrica?**

**Pronta =** um só repositório · critérios verificáveis · sem `.github/` · sem decisão de produto em aberto · "fora do escopo" escrito ·
"o que o PR não pode afirmar" escrito · risco classificado.

## Tipos de item
Bug (reproduz lendo código e telemetria, dá a causa provável e o teste) · funcionalidade (rascunho de spec com opções) · decisão (resumo com dados,
opções, recomendação e prazo) · dúvida (resposta curta) · ideia (estaciona com data) · observabilidade (consulta as fontes do perfil, só agregados).

## Ritmos e limites
Despejo contínuo; **resumo diário** em três colunas (pedem decisão · prontos para liberar · estacionados); teto de investigações por dia (padrão 5);
revisão semanal do estacionamento.

## Regras que não se negociam
- Separar **provado** de **suposição**, com fonte. Afirmar sem verificar foi o erro mais frequente das sessões em que isto nasceu.
- **Dado de cliente fica de fora**: estes agentes não passam pela fronteira de dados pessoais do produto; só código, documentação e métricas agregadas.
- Procurar duplicata antes de criar issue. Nunca dizer que algo "funciona" sem ter rodado.

## Fases
0. Skill `captura` numa sessão (sem Orca): acerta o formato. 1. O mesmo prompt vira um bot do Orca, trocando só o canal de entrada (antes, provar o que
está marcado como não testado em `orca.md`). 2. Bot de homologação e camada de eval.
