# Perfil do projeto para a fábrica (`.fabrica/projeto.md`)

Fica na raiz do repositório do projeto. A skill `captura` lê este arquivo; o que é genérico mora no plugin, o que é deste projeto mora aqui.
Preencha só o que existir; deixe o resto em branco.

## Repositórios
Quais repositórios a investigação pode alcançar, e qual é o principal (onde as issues rascunho nascem).
- principal: `dono/repo`
- outros: 

## Fontes de leitura
De onde o investigador pode tirar evidência, **só leitura**. Escreva o nome e como consultar (comando ou ferramenta).
- código: o próprio repositório
- métricas / analytics: 
- logs / erros: 
- documentação: 

## Marcos
Datas que mudam a prioridade. Uma etiqueta por marco (ex.: `marco-AAAA-MM-DD`), criada pela pessoa.
- 

## Regras do projeto
O que o investigador nunca pode fazer ou ler neste projeto (dado de cliente, segredos, áreas sensíveis, pastas fora do escopo).
- 

## Homologação
O que é deste projeto para a fila de PRs (`fabrica-homologacao.py`). Padrões separados por vírgula; **somam** aos padrões do plugin (`.github/`, migrations,
pastas de segurança e de dados pessoais, lockfiles; telas `.tsx`/`.css`).
- sensível: 
- interface: 
- fora do github: 

## Limites
- investigações por dia: 5
- tempo por investigação: 
