# Regras da eval pass^k

Lidas por `hooks/codex-eval.sh` e passadas ao Codex. Edite este arquivo para mudar como a eval julga; o número de execuções (k) vem de `ORCHESTRA_EVAL_K` (padrão 3).

## Critérios

- Os critérios são os comportamentos que a issue vinculada ao PR pede (lista de "Comportamento esperado", "Critérios de aceite" ou equivalente), na ordem em que aparecem.
- Se a issue tem um comentário de plano (começa com `<!-- orchestra:plano -->`, gerado pelo `/planejar`), os critérios são os da seção "Critérios de aceite" dele, copiados literalmente (um item do plano, um critério, sem reescrever: o resultado guardado casa pelo texto); a lista do corpo da issue não entra à parte. O script entrega o plano vigente (último comentário desse tipo de cada issue vinculada) num arquivo à parte; falha ao lê-lo aborta a eval.
- Sem issue vinculada, use o que a descrição do PR promete.
- Só ignore itens marcados explicitamente como fora de escopo (ex.: "fora de escopo", "não faz parte", TODO). Um item que depende de algo ainda a definir vira critério sobre o que o PR entregou para ele.
- Um critério por item, reescrito como uma frase verificável.

## Reaproveitar a eval guardada

- Se o checkout já tem `evals/pr-<n>.json`, os critérios dele valem: o Codex não extrai outros.
- O campo `ultima` (`k`, `criterios`, `ok`, `antes`) guarda o resultado da última eval, casado com cada critério pelo texto. Na próxima, só rodam os critérios que não passaram no pass^k, os novos ou reescritos; os que passaram mantêm o resultado e são marcados como reaproveitados no comentário. Se `k` mudou, ou o arquivo não tem `ultima` (eval antiga), rodam todos.
- Sem critério falho, nada executa (nem regressão) e o comentário diz isso; o JSON não é regravado (salvo se o plano da issue mudou: aí grava o novo `plano_sha`).
- Se o plano vigente da issue é novo, mudou ou foi removido desde a eval guardada (`plano_sha` no JSON), os critérios guardados não valem: o Codex extrai de novo (pelo plano, ou pela issue se não há mais plano). Critério com texto igual mantém o resultado guardado; novo ou reescrito roda.
- Se o PR mudou o cenário, edite o JSON: adicione ou reescreva o critério: ele roda e os demais seguem reaproveitados (o Codex não extrai a diferença sozinho). Apague `ultima` para rodar todos.

## Julgamento

- Cada execução julga, de forma independente, se o código do PR (diff + código ao redor no repositório) atende cada critério.
- `passou` só é verdadeiro se a implementação cobre o critério por completo, inclusive casos de borda óbvios. Parcial, ausente ou com bug que quebra o comportamento = falhou.
- O `motivo` cita onde (arquivo:linha) o critério é atendido ou o que falta, em no máximo 2 frases curtas.

## Antes da implementação

- Além do PR, k execuções julgam os mesmos critérios no código anterior ao PR (merge-base com a base), sem o diff.
- Serve de referência: mostra o que a implementação mudou. Não entra no veredito.

## Regressão

- As evals dos PRs anteriores ficam em `evals/*.json` (`id`, `titulo`, `arquivos`, `criterios`), versionadas com o código; edite um JSON para ajustar os critérios dela, ou crie um à mão com `id` próprio.
- As evals guardadas são lidas do commit de antes do PR (merge-base), então o PR não as altera para esconder regressão. Antes de julgar, o Codex escolhe as relacionadas ao que o PR mexe: mesmos arquivos ou áreas, mesma funcionalidade ou dependências diretas.
- Os critérios delas são julgados nas mesmas execuções, antes e depois. Quebrou = passou nas k do antes e falhou em alguma do depois. Quem já falhava antes não conta.
- O comentário traz a seção "Regressão" com o resumo no topo; só detalha (eval, critério, ponto da quebra e mudança do PR que causou) quando algo quebra.
- Regressão não muda o veredito da eval do PR.
- Os critérios da eval do PR são gravados (passando ou não) em `evals/pr-<n>.json`; faça commit e push.

## Agregação

- Um critério passa no pass^k só se passou nas k execuções.
- A eval passa só se todos os critérios passam no pass^k.
