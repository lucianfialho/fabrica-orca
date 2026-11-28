# Segurança: camadas e limites

| Camada | Como | O que segura | O que **não** segura |
|---|---|---|---|
| Usuário próprio | `agents`, sem sudo/docker | resto do host | tudo que o `agents` lê |
| Token por dono | fine-grained, só os repos da fábrica, **sem permissão de Workflows**, com validade | outros repos; mudança em CI | o que o token permite nos repos listados |
| Roteador do `gh` | escolhe o token pelo dono; dono sem token é recusado | cair numa credencial mais forte | chamar `/usr/bin/gh` direto |
| Wrappers de `gh` e `git` | bloqueiam `pr merge`, API de merge, push na main, `--all`, `--mirror`, `--delete` | erro e desvio comum | agente que chama o binário real, usa `curl` com o token ou edita o wrapper (mesmo usuário) |
| Fila | etiqueta posta por liberador, sem PR aberto; erro de consulta = não pega | issue de estranho, repetição | liberador que libera sem ler; **issue editada depois de liberada** |
| Prompt | issue é dado; regras fixas | parte das injeções | não é barreira |
| CI e risco | regra fixa no PR | sinaliza onde olhar | `risco:alto` não bloqueia sozinho |
| Revisor isolado | Kimi em `bwrap`, sistema só leitura, sem `/home`, só Read | diff malicioso levando o revisor a ler segredo | o conteúdo vai para o provedor do modelo |
| Rede | Orca escutando só na VPN; firewall de entrada | acesso de fora | processos do próprio host |
| **GitHub** | ruleset/proteção da main exigindo PR | **a única barreira que o agente não contorna do host** | ver abaixo |

## Decisões que precisam de uma pessoa
- **As automações rodam sem aprovação interativa.** A contenção é o ambiente (tabela acima), não o modo
  de permissão. A documentação diz que `--extra-agent-args` não aceita flags de permissão: o modo vem
  da configuração do Orca no host. Confira o que está ligado.
- **Repo privado em plano Free** pode não permitir proteção de branch. Aí só restam as defesas locais:
  pague o plano ou aceite o risco por escrito.
- **Se a fábrica usa o token de uma pessoa**, o PR sai como essa pessoa, e o GitHub não deixa o autor
  aprovar o próprio PR. Exigir aprovação pede uma conta ou GitHub App só da fábrica.
- Deploy automático na main significa que **quem tem escrita publica**.

## Segredos
Só pelo gerenciador de segredos, direto para o stdin de `fabrica-set-token`. Nunca em argumento,
log, prompt ou repositório. `.env.example` só com referências.
