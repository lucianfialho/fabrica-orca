---
name: auditar
description: Use quando a pessoa quiser conferir a segurança ou a consistência da fábrica, antes de ligar uma esteira, depois de atualizar o Orca ou os scripts, ou periodicamente.
---

# Auditar

Os dois auditores só leem (o teste de push usa um repositório temporário local).

    ssh root@HOST 'bash -s' < ${CLAUDE_PLUGIN_ROOT}/scripts/fabrica-auditar.sh
    ${CLAUDE_PLUGIN_ROOT}/scripts/fabrica-auditar-github.sh dono/repo1 dono/repo2

`fabrica-auditar.sh` é novo e ainda não rodou num host real: se um item falhar, confira se é o host ou o script.

Confira também, à mão:
- firewall, **de outra máquina fora da VPN**;
- validade, repositórios e permissões de cada token no GitHub (sem Workflows);
- modo de permissão dos agentes no Orca e se há Orca Bots ligados (o padrão de um bot é Full access);
- quem tem escrita em cada repo e quem pode burlar a proteção;
- quem tem acesso ao quadro publicado.

Relate: FALHA, AVISO e **o que não foi verificado**. Não corrija sem confirmar.
Limites das travas: `${CLAUDE_PLUGIN_ROOT}/skills/guia/references/seguranca.md`.
