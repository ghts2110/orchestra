#!/usr/bin/env bash
# Eval pass^k do Codex sobre um PR (issue #6): mede se a implementação atende,
# de forma consistente, o que a issue pede. Opcional: o /avaliar-review só
# dispara se o usuário pedir, ao fim do ciclo de review.
#
# Uso: codex-eval.sh <pr_url>
#
# 1. O Codex extrai os critérios da issue/PR (uma vez), seguindo hooks/eval-rules.md.
# 2. k execuções independentes do Codex (em paralelo) julgam cada critério.
# 3. Critério passa no pass^k só se passou nas k; a eval passa se todos passam.
# O resultado é registrado como comentário no PR e a URL dele vai pro stdout.
#
# k = ORCHESTRA_EVAL_K (padrão 3). O Codex roda sem rede e somente leitura.
# Código de saída: 0 = eval registrada (passando ou não), 1 = erro.

set -uo pipefail
pr_url="${1:?uso: codex-eval.sh <pr_url>}"
[[ "$pr_url" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+$ ]] || { echo "uso: codex-eval.sh https://github.com/<dono>/<repo>/pull/<n>" >&2; exit 1; }
k="${ORCHESTRA_EVAL_K:-3}"
[[ "$k" =~ ^[1-9][0-9]*$ ]] || { echo "ORCHESTRA_EVAL_K inválido ('$k'): use um inteiro positivo" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq não encontrado no PATH" >&2; exit 1; }
command -v codex >/dev/null || { echo "codex não encontrado no PATH" >&2; exit 1; }
command -v gh >/dev/null || { echo "gh não encontrado no PATH" >&2; exit 1; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rules="$here/eval-rules.md"
pr_num="${pr_url##*/}"
dir="${TMPDIR:-/tmp}/orchestra-codex-review"
mkdir -p "$dir"
base="$dir/eval-pr-$pr_num-$(date +%Y%m%d-%H%M%S)"
ctx="$base.md"

sha="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)" && [[ -n "$sha" ]] || { echo "não consegui obter o commit do PR $pr_url" >&2; exit 1; }
# O Codex lê o código do checkout atual: ele precisa estar no commit avaliado.
root="$(git rev-parse --show-toplevel 2>/dev/null)" && [[ "$(git rev-parse HEAD)" == "$sha" ]] \
  || { echo "rode dentro do checkout do PR, no head dele (${sha:0:7}): git pull ou gh pr checkout $pr_num" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "há alterações locais não commitadas: o Codex julgaria código fora do PR. Faça commit/push ou stash antes" >&2; exit 1; }
cd "$root" || exit 1
"$here/codex-pr-context.sh" "$pr_url" --strict >"$ctx" || exit 1
now="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)"
[[ "$now" == "$sha" ]] || { echo "o PR mudou durante a coleta (${sha:0:7} → ${now:0:7}); atualize o checkout e rode de novo" >&2; exit 1; }

codex_json() { # <schema> <saída> <prompt>
  codex -a never -s read-only exec --output-schema "$1" -o "$2" "$3" </dev/null >"$2.log" 2>&1 && jq -e . "$2" >/dev/null 2>&1
}

# 1. Critérios (extraídos uma vez, para as k execuções julgarem a mesma lista).
echo "Codex extraindo os critérios do PR $pr_num..." >&2
crit="$base-criterios.json"
codex_json "$here/eval-criteria-schema.json" "$crit" "Leia as regras da eval em $rules e o contexto do PR $pr_url em $ctx (não rode gh nem acesse a rede). Extraia os critérios conforme a seção 'Critérios' das regras. Responda só no formato JSON pedido, com os critérios em pt-br. Não altere arquivos." \
  || { tail -n 20 "$crit.log" >&2; echo "Codex falhou ao extrair os critérios" >&2; exit 1; }
n="$(jq '.criterios | length' "$crit")"
(( n > 0 )) || { echo "nenhum critério encontrado na issue/PR; eval não registrada" >&2; exit 1; }
lista="$(jq -r '.criterios | to_entries[] | "\(.key + 1). \(.value | gsub("\\s*\n\\s*"; " "))"' "$crit")"

# 2. k julgamentos independentes, em paralelo.
echo "Codex julgando $n critério(s) em $k execuções..." >&2
prompt="Avalie o PR $pr_url. Leia as regras da eval em $rules (seção 'Julgamento') e o contexto do PR em $ctx (não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. Julgue cada critério abaixo e responda só no formato JSON pedido: um item em 'resultados' por critério, com 'criterio' (o número), 'passou' e 'motivo' (pt-br). Apenas avalie: não altere arquivos, não faça commit e não poste nada.

Critérios:
$lista"
pids=() runs=()
for i in $(seq "$k"); do
  runs+=("$base-run$i.json")
  codex_json "$here/eval-schema.json" "$base-run$i.json" "$prompt" & pids+=($!)
done
for i in $(seq "$k"); do
  wait "${pids[$((i-1))]}" || { kill "${pids[@]}" 2>/dev/null; tail -n 20 "$base-run$i.json.log" >&2; echo "execução $i do Codex falhou; eval não registrada" >&2; exit 1; }
done

# 3. Agregação: critério não julgado (ou julgado mais de uma vez) numa execução conta como falha nela.
res="$(jq -s --slurpfile c "$crit" '
  ($c[0].criterios) as $crit | length as $k |
  [range(0; $crit | length) as $j | ($j + 1) as $num |
    [.[] | [.resultados[] | select(.criterio == $num)] | if length == 1 then .[0]
      elif length == 0 then {passou: false, motivo: "não julgado nesta execução"}
      else {passou: false, motivo: "julgado \(length) vezes na mesma execução"} end] as $r |
    {num: $num, criterio: $crit[$j], ok: ([$r[] | select(.passou == true)] | length), falhas: [$r | to_entries[] | select(.value.passou != true) | "execução \(.key + 1): \(.value.motivo)"]}]
  | {k: $k, criterios: ., passou: all(.[]; .ok == $k)}' "${runs[@]}")" \
  || { echo "falha ao agregar os resultados; eval não registrada" >&2; exit 1; }

cel='gsub("\\s*\n\\s*"; " ") | gsub("\\|"; "\\|")'
body="$(jq -r --arg sha "${sha:0:7}" "
  .k as \$k |
  ([.criterios[] | select(.ok == \$k)] | length) as \$pass |
  \"🧪 **Eval pass^k do Codex** — \(if .passou then \"passou ✅\" else \"falhou ❌\" end): \(\$pass)/\(.criterios | length) critérios em k=\(\$k) execuções (commit \`\(\$sha)\`).\",
  \"\",
  \"| # | Critério | Execuções ok | pass^k |\",
  \"|---|---|---|---|\",
  (.criterios[] | \"| \(.num) | \(.criterio | $cel) | \(.ok)/\(\$k) | \(if .ok == \$k then \"✅\" else \"❌\" end) |\"),
  (if .passou then empty else
    \"\", \"**Falhas**\", \"\",
    (.criterios[] | select(.ok < \$k) | \"- **\(.num)** — \(.falhas | map($cel) | join(\"; \"))\")
  end),
  \"\",
  \"_Regras em \`hooks/eval-rules.md\`. Critério passa no pass^k só se passou nas k execuções._\"
" <<<"$res")" || { echo "falha ao montar o comentário; eval não registrada" >&2; exit 1; }

url="$(gh pr comment "$pr_url" --body-file - <<<"$body")" || { echo "falha ao registrar a eval no PR" >&2; exit 1; }
jq -r '.k as $k | (.criterios[] | "\(if .ok == $k then "✅" else "❌" end) \(.num). \(.criterio) (\(.ok)/\($k))"), "", "eval \(if .passou then "passou" else "falhou" end)"' <<<"$res" >&2
echo "$url"
