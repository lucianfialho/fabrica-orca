---
name: adicionar-repo
description: Use quando a pessoa quiser colocar um repositório na fábrica, ligar uma nova esteira, ou preparar um projeto novo (specs e issues) para a fábrica construir.
---

# Adicionar um repositório

Confirme antes de: dar push, fazer merge, mudar proteção de branch ou ligar a automação.

1. **O repo está pronto?** Precisa de verificação que falhe de verdade (testes). Sem isso, a primeira issue é criar os testes. Tem `CLAUDE.md`/`AGENTS.md`?
2. **O que é produção?** Scripts, rotas de cron, envio de e-mail ou mensagem, banco real, build que consulta produção. Tudo vai para a linha de proibidos do prompt.
3. **CI e risco:** adapte `${CLAUDE_PLUGIN_ROOT}/templates/ci.yml` e `risk.yml` (são para Node e Next.js). Quem adiciona é uma pessoa: o token da fábrica não mexe em `.github/`.
4. **Main:** proteção ou ruleset exigindo PR. Se o plano não permitir, registre a decisão.
5. **Etiquetas:** `agente`, `em-andamento`, `needs-human`, `risco:alto`, `risco:baixo`. Rode `scripts/fabrica-etiquetas.sh dono/repo`
   (só mostra o que falta). Com o ok da pessoa, repita com `--aplicar`: ele cria só as que faltam. Sem `risco:alto` e `risco:baixo` o workflow de risco falha.
5b. **Captura (opcional):** para o repo ter caixa de entrada, rode `scripts/fabrica-etiquetas.sh --aplicar --captura dono/repo` (cria `inbox`, `investigando`, `rascunho`, `decisao`, `estacionamento`) e crie `.fabrica/projeto.md` a partir de `${CLAUDE_PLUGIN_ROOT}/templates/projeto.md` (repositórios, fontes de leitura, marcos, regras). A skill `captura` lê esse arquivo.
6. **Token:** inclua o repo no token do dono. Editar o token não muda o valor.
7. **Liberadores:** ajuste o arquivo no host.
8. **Host:** `fabrica-add-repo dono/repo` como `agents`. Fixe as versões de ferramentas iguais às do CI.
9. **Prompt:** preencha todos os `{{...}}` de `templates/esteira.prompt.md`.
10. **Esteira:** `scripts/criar-esteira.sh dono/repo <clone> '<cron>' <prompt>` (nasce desligada). Escalone os minutos entre repos.
11. Rode `scripts/fabrica-auditar-github.sh dono/repo`, faça uma rodada observada e só então ligue.

## Projeto novo do zero
Escreva specs versionadas em `docs/specs/` (produto, arquitetura, regras e, se houver, migração) e uma pessoa aprova cada uma.
Quebre em issues pelo modelo `templates/issue.md`, cada uma citando a seção da spec, com critérios verificáveis,
"Fora do escopo" e **Depende de**. Crie sem `agente`; libere em ondas, respeitando dependências.
O que exige `.github/` fica fora da issue e é feito por uma pessoa. Antes de importar código antigo, procure segredo no histórico.
