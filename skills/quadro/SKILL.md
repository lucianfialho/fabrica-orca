---
name: quadro
description: Use quando a pessoa quiser ver, desenhar, atualizar ou publicar o quadro ou painel das fábricas de software (o que passou, o que está preso, quem decide, gargalos e o fluxo de cada fábrica).
---

# Quadro das fábricas

Painel (demandas como bolinhas, cartões por pessoa, detalhe ao clicar, contagem até a próxima checagem)
mais uma aba de fluxo **humano × automático** por fábrica, desenhada pelo `pipeline-board`.

1. Requer o plugin `pipeline-board` instalado. Ache a pasta que tem `scripts/build.py`
   (em geral em `~/.claude/plugins/cache/pipeline-board/pipeline-board/<versão>`).
2. Copie `${CLAUDE_SKILL_DIR}/assets/fabrica.exemplo.json` para o projeto e preencha: pessoas (um `"aprova": true`),
   repositórios, minutos da agenda, se está ligada e quem libera. Confira com as automações reais.
3. Gere (usa o seu `gh`, só leitura; se uma consulta falhar, não gera nada):

       python3 -I ${CLAUDE_SKILL_DIR}/assets/quadro.py fabrica.json --pipeline-board <pasta> --saida <dir fora do repo>

4. Abra `board-artifact.html` e confira os números com o GitHub.
5. **Publicar** como artefato só com o ok da pessoa. Antes, avise: o quadro mostra nomes de repos, títulos de
   issues e PRs, pessoas e fotos; títulos podem revelar falhas em aberto. Peça para conferir o menu **Share**,
   inclusive convidados de fora. Para atualizar o mesmo link, passe o `url` do artefato.

É um **retrato**: a contagem regressiva anda no relógio de quem vê, mas agenda, filas e números não se atualizam.
"liberar→PR" soma fila e sessão. Os mapas do `pipeline-board` aqui são o fluxo padrão, não leitura do seu prompt;
para um mapa feito a partir do código, use `/pipeline-board:map`.
