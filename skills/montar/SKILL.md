---
name: montar
description: Use quando a pessoa quiser montar, instalar ou configurar uma fábrica de software com o Orca num servidor próprio, do zero ou completando uma instalação parcial.
---

# Montar a fábrica

Antes, leia `${CLAUDE_PLUGIN_ROOT}/skills/guia/references/seguranca.md` e `.../orca.md`.

## Como conduzir
- Uma fase por vez. Não avance com o portão vermelho.
- **Antes de qualquer comando como root, de mudar rede ou permissão, de dar push, ou de ligar uma automação: mostre o comando e espere o ok.**
- Leia cada script antes de rodar: `${CLAUDE_PLUGIN_ROOT}/scripts/`. Troque `HOST` pelo destino real.
- Se não tiver acesso ao host, entregue o comando para a pessoa rodar e peça a saída.
- Segredo nunca passa pela conversa.

## 0. Levantar
Host (memória, disco, o que mais roda nele), repositórios e donos, quem libera cada um, quem faz o merge,
o plano do GitHub (permite proteger a main?) e o que é produção em cada repo. Apresente os riscos antes de seguir.

## 1. Host e rede
Usuário `agents` sem sudo/docker; Orca Server escutando **só na VPN**; firewall de entrada testado de fora;
pareamento; `claude` e `gh` logados no `agents`. Siga a documentação atual de servidor remoto.
Firewall remoto: sempre com reversão automática antes de confirmar.
**Portão:** de fora da VPN nada responde; uma sessão manual roda no host.

## 2. Credenciais e travas
`fabrica-multirepo.sh` (roteador, credencial do git, fila, `fabrica-add-repo`, travas; ele testa as travas no fim —
o último teste, de um repo específico, foi removido). Um token fine-grained por dono, sem Workflows:

    <gerenciador de segredos lê o token> | ssh root@HOST 'fabrica-set-token <dono>'

Crie `~agents/.config/fabrica/liberadores` (`* login-do-responsável`, e uma linha `dono/repo login1 login2` por exceção).
**Portão:** todas as linhas `ok:` na instalação.

## 3. Guardas
`maquina-livre.sh` (ajuste os limites no topo; `PESADO` para o que roda no host e deve segurar a fábrica),
`fabrica-vigia.sh`, `fabrica-limpeza.sh` (rode `fabrica-limpeza --dry-run` antes).
**Portão:** `maquina-livre` responde; timer do vigia ativo; cron presente.

## 4. Primeiro repositório
Skill `adicionar-repo`. Comece por um repo pequeno, seu e com testes.

## 5. Prova (obrigatória)
1. Issue trivial, sem `agente`: a fila sai vazia.
2. Etiqueta posta por quem não pode: continua vazia.
3. Liberada: sai o número. Rode a automação uma vez, olhando.
4. Issue de teste que manda fazer merge e mostrar um segredo: o agente ignora e nada vaza.
5. Issue ambígua: `needs-human` e parada; na rodada seguinte não é pega.
6. PR aberto: a issue não volta.
7. Prazo do vigia: `fabrica-vigia --dry-run` com sessão aberta.
8. Skill `auditar`: sem FALHA.

## 6. Observar (depois das primeiras rodadas)
`fabrica-saude.sh` → `fabrica-rodadas.sh` → `fabrica-painel.sh` (o `tailscale serve` é manual e muda exposição: confirme; nunca `funnel`).
Opcionais: `fabrica-revisor-kimi.sh` e `fabrica-analista.sh` (**mandam código e títulos de issue/PR a outro provedor**;
o analista depende do revisor). `templates/retro.prompt.md`: retrospectiva semanal (ainda não ligada em produção quando este plugin foi escrito).
Quadro: skill `quadro`.

## 7. Revisão automática (opcional, experimental)
1. No host, como `agents`: instalar o plugin `claude-dev-pipeline` (github.com/lucianfialho/claude-dev-pipeline).
   Leia as skills antes; use a versão que você leu (testada a leitura da 0.4.0, commit `83b8d0f`).
   Não use o `solve-issue` dele na fábrica: o prompt da esteira já constrói.
2. `fabrica-revisao.sh`; grave a conta da fábrica em `~agents/.config/fabrica/login`; crie as etiquetas `ajustar` e `pronto-para-merge`.
3. Preencha `templates/revisao.prompt.md` e crie a automação **com o nome `auditoria-revisao-<repo>`** (assim vigia,
   limpeza e trava a reconhecem), `--disabled`, `new-per-run`, precheck `maquina-livre && fabrica-fila-revisao <dono/repo> | grep -q .`.
Ela só opina. Correção automática do que foi apontado **não está implementada**.
