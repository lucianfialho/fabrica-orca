---
name: diagnosticar
description: Use quando a fábrica parou, não pega issue, está lenta, repete a mesma issue, o Orca parece desconectado, o disco encheu, ou perguntarem como está a saúde dela.
---

# Diagnosticar

Comece só lendo. Não mate sessão, apague nem reinicie sem confirmar.
Se instalado: `fabrica-saude` (agora) e `fabrica-rodadas --mostra` (histórico).

| Sintoma | Conferir, nesta ordem |
|---|---|
| Não pega a issue | `fabrica-fila dono/repo` (etiqueta, quem pôs, `needs-human`, `em-andamento`, PR aberto) → `maquina-livre` → automação ligada → token alcança o repo |
| Lento ou "desconectado" | memória do serviço do Orca, `memory.pressure`, sessões vivas, testes pesados |
| Mesma issue repetindo | a fila exclui o estado em que a rodada deixa a issue? a issue pede algo proibido? |
| `em-andamento` preso sem PR | existe sessão viva? o que diz `journalctl -t fabrica-vigia` |
| Muitas rodadas sem PR | ler o fim das conversas: não era tarefa, pedia o proibido, já resolvido, sem critério, ambiente |
| Disco cheio | worktrees, `node_modules`, `target`, caches, imagens |
| PR acumulando | o gargalo é a decisão humana: não adianta liberar mais |

"Máquina ocupada" só prova falta de capacidade se havia issue na fila naquele momento.
Incidentes parecidos: `${CLAUDE_PLUGIN_ROOT}/skills/guia/references/incidentes.md`.
Antes de reiniciar o Orca, veja as sessões abertas: o restart as derruba.
