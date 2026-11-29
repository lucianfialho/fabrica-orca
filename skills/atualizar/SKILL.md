---
name: atualizar
description: Use quando a pessoa quiser saber se o Orca ou a fábrica estão desatualizados, atualizar o Orca no cliente ou no host, trazer uma versão nova deste plugin para o host, ou antes de usar um recurso novo do Orca (como Bots).
---

# Atualizar

São quatro coisas independentes. Diga sempre em qual está mexendo e em qual máquina.

| O quê | Onde | Muda sozinho? |
|---|---|---|
| App Orca | cliente | Só com **Settings → General → About → Automatic updates** ligado (vem desligado) |
| Orca Server | host | Não, nesta montagem (tarball em `/opt/orca-server`) |
| Este plugin | cliente | Só com o auto-update do marketplace ligado (`/plugin` → Marketplaces) |
| Scripts e prompts instalados | host | Nunca |

## 1. Levantar (só leitura)
- Estável publicada: `gh release view -R stablyai/orca --json tagName,publishedAt`
- Cliente (macOS): `defaults read /Applications/Orca.app/Contents/Info.plist CFBundleShortVersionString`
- Host: `ssh root@HOST 'runuser -u agents -- /opt/orca-server/bin/orca-ide --version'`
  (o `fabrica-saude` já mostra a versão do host e aponta atraso)

Mostre as três lado a lado. Se uma consulta falhar, diga "não sei", nunca "em dia".
Leia as notas das versões no intervalo (`gh release view <tag> -R stablyai/orca`) e aponte o que mexe em
automações, CLI, protocolo entre cliente e host e permissões. A documentação pede o Orca atualizado nos dois
lados, mas **não publica quais pares de versão são compatíveis**: atualize cliente e host na mesma janela.

## 2. Cliente
Pela própria interface do Orca (ou `brew upgrade --cask orca`, se foi instalado assim). A pessoa faz.

## 3. Orca Server no host
A documentação lida em 29/11/2026 não descreve como atualizar um servidor sem interface; este é o caminho do plugin.
1. Em `scripts/orca-server-atualiza.sh`, ponha `VERSAO` e `SHA` da versão escolhida. O SHA está em
   `gh release view v<versão> -R stablyai/orca --json assets --jq '.assets[]|select(.name=="orca-server-linux-x64.tar.gz")|.digest'`.
   Ele garante que o arquivo é o publicado naquele release, não que a versão é boa.
2. Rode sem `--aplicar` e mostre a saída. **Sessões abertas caem no restart**: espere a trava livre.
3. Com o ok, rode com `--aplicar`. A versão anterior fica guardada e o script mostra como voltar.
4. Confira: serviço ativo, mesma contagem de automações ligadas, cliente conectando, e uma rodada observada.
   `orca-ide automations --help` pode ter mudado: confira antes de editar esteiras.

## 4. Scripts do plugin no host
1. Atualize o plugin no cliente e leia o que mudou (`git log`).
2. Compare: `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/fabrica-comparar.py | ssh root@HOST python3 -`
3. **Diferença não é só atraso**: pode ser ajuste da pessoa (limites do `maquina-livre`, liberadores, nomes).
   Mostre cada uma e decida junto. Reinstalar sobrescreve o arquivo inteiro.
4. Antes do `fabrica-multirepo.sh`: o host precisa ter `~agents/.config/fabrica/liberadores`.
   Instalações antigas guardavam a lista dentro do `fabrica-fila`; passe-a para o arquivo **antes**.
5. Copie no host o que vai ser trocado, mostre o comando, espere o ok, reinstale um script por vez e prove
   (`fabrica-fila dono/repo; echo $?` como `agents`, `fabrica-saude`).

## 5. Prompts das automações
O comparador não os cobre. Liste com `orca-ide automations list --json` e compare cada `prompt` com
`templates/esteira.prompt.md` preenchido para o repo; confira também se o `precheck` cita o mesmo `dono/repo`.
Mostre a diferença, guarde cópia, use `automations edit <id> --prompt ...` com ok, releia e confira que
ativação, agenda e precheck não mudaram.

## Recurso novo do Orca (ex.: Bots, beta)
A documentação não informa versão mínima para Bots; pede a mais recente. Atualize os dois lados primeiro e
siga "Antes de adotar" em `${CLAUDE_PLUGIN_ROOT}/skills/guia/references/orca.md`. A permissão padrão de um
bot novo é "Full access".
