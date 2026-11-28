# Orca: o que uma fábrica usa

Índice oficial: https://orca.dev/llms.txt (os links apontam para onorca.dev e redirecionam para orca.dev).
O índice **não lista** todas as páginas abaixo. Resumo lido em 28/11/2026: confira na fonte antes de agir.

- Automações: https://orca.dev/docs/cli/automations
- Orquestração (experimental): https://orca.dev/docs/cli/orchestration
- Servidor remoto (beta): https://orca.dev/docs/remote-servers
- Skills da CLI: https://orca.dev/docs/cli/skills
- Bots: https://orca.dev/docs/bots · /bots/use-cases · /bots/connectors · /bots/security

## Automações (o que testamos)
Agenda (preset, cron ou RRULE) + `--timezone`; `--precheck` com saída diferente de 0 pula a rodada;
`--workspace-mode new-per-run --base-branch main`; crie com `--disabled` e ligue depois de revisar.
`--extra-agent-args` aceita só modelo, esforço e (Claude) `--add-dir`.
Não documentados: concorrência entre rodadas, diretório e ambiente do precheck, janela de rodada perdida.

Visto na prática (versões 1.4.256–1.4.267):
- A sessão **continua aberta** depois que a tarefa acaba e segura memória e a trava: precisa de vigia.
- Cada rodada cria um worktree que fica no disco: precisa de limpeza.
- `edit` com ID abreviado falhou para pausar uma automação; com o ID completo funcionou.
- Com o host sufocado, o Orca fica lento a ponto de parecer desconectado.
- O servidor instalado à mão precisou de atualização manual (`scripts/orca-server-atualiza.sh`, versão e sha fixos).
- Servidor com bind fixo no IP da VPN: o `pair` falhou. Contorno: parar o serviço, rodar
  `serve --bind <ip> --pairing-address <ip>` à mão, copiar o link e religar o serviço.

Gatilho por evento do GitHub **não** existe nas automações documentadas: por isso a fila é consultada por agenda.

## Orquestração
Usada dentro da rodada para revisores em paralelo. Marcada como experimental (Settings → Experimental).
No prompt, mande carregar o guia com `orca-ide skills get orchestration`.

## Orca Bots — NÃO TESTADO por nós
Da documentação:
- Um bot tem propósito, memória, pasta e automações, e vive num computador (ou servidor remoto pareado), com o seu Claude Code ou Codex.
- Gatilhos: chat, agenda, Slack, Linear, webhook e **GitHub** (issues, PRs, comentários, reviews, labels, CI, merges e outros).
- Slack, GitHub, Linear e webhooks passam pela Orca Cloud; o computador conecta para fora. Pedidos esperam até um dia.
- Ações suas no GitHub (comentários, reviews, pushes) não iniciam o bot; mudanças reportadas pelo GitHub (CI, merges) disparam mesmo causadas por você. Como etiqueta posta por você se comporta: **testar**.
- **A permissão padrão de um bot novo é "Full access".**
- Quem tiver permissão para pedir age com o **seu** acesso. O limite de não aprovar nem fazer merge é instrução ao bot; a documentação diz que o Orca não obriga.
- Não encontrado: preço, status beta/GA, uso sem tela, concorrência, repetição em erro e um modelo "issue etiquetada → PR".

### Onde pode ajudar
Revisar quando um PR abre ou recebe commit; reagir a CI vermelho; avisar no Slack o que espera decisão.
São justamente os pontos que a agenda não cobre.

### Antes de adotar
Num repo descartável: troque a permissão para pedir aprovação; confira que as travas do host valem para
o bot (usuário, wrappers, token); teste se etiqueta e comentário disparam; tente uma injeção num comentário;
teste dois eventos juntos e o computador desligado. Os guardas daqui só reconhecem `auto-fabrica-*` e
`auto-auditoria-*`: **sessões de bot ficariam sem prazo e sem limpeza**. Não troque a fila por um bot sem isso.
