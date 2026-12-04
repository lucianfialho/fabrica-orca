---
name: homologar
description: Use quando a pessoa pedir a fila do que depende dela (PRs a revisar, mesclar ou testar), "o que eu preciso homologar", "o que falta mesclar" ou antes de uma release. Roda o script de homologação (só leitura) e apresenta por tipo de ação, sem mesclar nada.
---

# Homologar: a fila do que só anda com a pessoa

A fila separa os PRs abertos pelo **tipo de ação** que a pessoa precisa fazer, para ela parar de olhar tudo igual.

## Como rodar

Na raiz do repositório do projeto:

    python3 ${CLAUDE_PLUGIN_ROOT}/scripts/fabrica-homologacao.py            # usa o `principal:` de .fabrica/projeto.md
    python3 ${CLAUDE_PLUGIN_ROOT}/scripts/fabrica-homologacao.py dono/repo  # ou um repositório explícito (pode repetir)
    ... --json                                                               # para outra ferramenta

O script **só lê** (`gh pr list`): nunca mescla, comenta nem etiqueta. Se o `gh` falhar, ele **para com erro**: falha de consulta nunca vira "fila vazia".

## O que cada seção significa

| Seção | Quando entra | O que a pessoa faz |
|---|---|---|
| **A. Só mesclar** | verde, sem área sensível, pequeno ou só documentação/teste | mescla |
| **B. Ler o diff com atenção** | área sensível, risco alto ou grande | lê o diff |
| **C. Testar de verdade** | interface | usa a mudança no produto |
| **F. Aguardando o CI** | falhando, cancelado ou rodando | espera (ou reexecuta o cancelado) |
| **E. Decidir, fechar ou ignorar** | rascunho ou em conflito | decide |
| **Ações fora do GitHub** | migration e afins | aplica por conta própria |

## Como apresentar

1. Mostre a fila **como saiu**, sem reescrever a classificação.
2. **Diga o que você NÃO fez:** a classificação é por regra (caminho dos arquivos, tamanho, checks), **não por ter lido o diff**. Se não leu, diga.
3. Destaque o `⚠ o autor diz não ter verificado`: é para onde o olho da pessoa deve ir.
4. PRs **empilhados** (a base não é a principal) só mesclam depois do que está embaixo: dê a ordem.
5. Termine com a **única coisa** que mais merece a atenção agora.
6. Se a pessoa pedir, **leia os diffs** da seção B por área e resuma o que mudou e o que pode quebrar.

## Regras

- **Nunca mescle, feche ou etiquete** a partir daqui. A decisão é da pessoa.
- A etiqueta de risco do projeto **não destrava** área sensível: o que manda é o caminho. Um PR "risco baixo" que mexe em dados pessoais cai em B.
- O que é específico do projeto (caminhos sensíveis, de interface, ações fora do GitHub) vem de `## Homologação` em `.fabrica/projeto.md`. Se faltar, o script usa os padrões genéricos e você avisa.
