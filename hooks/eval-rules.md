# Regras da eval pass^k

Lidas por `hooks/codex-eval.sh` e passadas ao Codex. Edite este arquivo para mudar como a eval julga; o número de execuções (k) vem de `ORCHESTRA_EVAL_K` (padrão 3).

## Critérios

- Os critérios são os comportamentos que a issue vinculada ao PR pede (lista de "Comportamento esperado", "Critérios de aceite" ou equivalente), na ordem em que aparecem.
- Sem issue vinculada, use o que a descrição do PR promete.
- Ignore itens marcados como pendentes ou a definir; eles não viram critério.
- Um critério por item, reescrito como uma frase verificável.

## Julgamento

- Cada execução julga, de forma independente, se o código do PR (diff + código ao redor no repositório) atende cada critério.
- `passou` só é verdadeiro se a implementação cobre o critério por completo, inclusive casos de borda óbvios. Parcial, ausente ou com bug que quebra o comportamento = falhou.
- O `motivo` cita onde (arquivo:linha) o critério é atendido ou o que falta, em no máximo 2 frases curtas.

## Agregação

- Um critério passa no pass^k só se passou nas k execuções.
- A eval passa só se todos os critérios passam no pass^k.
