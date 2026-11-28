# Incidentes reais e o que mudou

| Aconteceu | Causa | Trava |
|---|---|---|
| Máquina sufocada, Orca "desconectado", sessão de 30 min virando horas | o Orca não fechava sessão terminada; testes de navegador abriam um Chromium por worker | vigia com prazo; no prompt, no máximo 2 workers; só no CI o que é pesado |
| 31 rodadas na mesma issue sem produzir | a issue pedia mudança em `.github/` (proibido); a fila ignorava `needs-human` | fila exclui `needs-human`; o vigia, no estouro, tira `agente` |
| Issue com PR aberto rodando de novo | a fila não olhava PR | fila pula issue com PR aberto que a feche |
| Fábrica parada com a máquina ociosa | sessões abertas à mão e paradas contavam como agente | a trava conta só quem gastou CPU ou trocou mensagem há pouco |
| Disco cheio | dependências e builds em worktrees; caches | limpeza de hora em hora; observar o disco |
| `gh` usando credencial errada para um dono sem token | roteador caía no login padrão | dono identificado sem token é recusado |
| Revisor de outra família leu arquivo fora do repo | as regras `deny` da ferramenta não seguravam a leitura | caixa `bwrap`: contenção fora da ferramenta, testada com canário |
| pnpm novo regravaria o lockfile | host com versão diferente do CI | fixar no host a versão do CI |
| Restart do Orca com a máquina ocupada | comando encadeado com `;` | `&&`, e olhar as sessões antes |

Lição: "canário ok" pode ser só o modelo obedecendo ao prompt. Teste a trava **mandando o agente violá-la**.
