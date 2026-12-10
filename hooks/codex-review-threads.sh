#!/usr/bin/env bash
# Lista os comentários inline do review mais recente do Codex num PR.
#
# Uso: codex-review-threads.sh <pr_url|número> [dono/repo] [url-ou-id-do-review]
# Sem o 3º argumento usa o review mais recente do Codex; com ele, esse review específico
# (a URL vem do .ready da execução disparada).
# Saída: JSON com {review_url, commit_id, round, max_rounds, summary, inline_fallback, comments:[{id, path, line, body, replied}]}.
# round = posição desse review entre os do Codex no PR (1, 2...); max_rounds = ORCHESTRA_MAX_ROUNDS (padrão 2).
# O ciclo para quando round >= max_rounds: o Claude avalia esse último review, mas não devolve ao Codex.
# inline_fallback=true: o GitHub recusou os inline e os apontamentos estão no `summary` (texto).
# Só considera reviews cujo corpo começa com "🤖 **Review do Codex**".

set -uo pipefail
pr="${1:?uso: codex-review-threads.sh <pr_url|número> [dono/repo]}"
if [[ "$pr" =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]]; then
  repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
else
  num="$pr"; repo="${2:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
fi

reviews="$(gh api --paginate "repos/$repo/pulls/$num/reviews" | jq -s 'add // []')" || exit 1
want="${3:-}"; want="${want##*pullrequestreview-}"
review="$(jq --arg want "$want" 'map(select(.body | startswith("🤖 **Review do Codex**")) | select($want == "" or (.id | tostring) == $want)) | last // empty' <<<"$reviews")"
[[ -n "$review" ]] || { echo "nenhum review do Codex em $repo#$num" >&2; exit 1; }
rid="$(jq -r .id <<<"$review")"
round="$(jq --argjson rid "$rid" '[.[] | select(.body | startswith("🤖 **Review do Codex**"))] | map(.id) | index($rid) + 1' <<<"$reviews")"
max_rounds="${ORCHESTRA_MAX_ROUNDS:-2}"
[[ "$max_rounds" =~ ^[1-9][0-9]*$ ]] || { echo "ORCHESTRA_MAX_ROUNDS inválido ('$max_rounds'): use um inteiro positivo" >&2; exit 1; }

# O endpoint por review não traz `line`; o geral traz (e `original_line` se o commit já mudou).
gh api --paginate "repos/$repo/pulls/$num/comments" | jq -s --argjson r "$review" --argjson rid "$rid" --argjson round "$round" --argjson max "$max_rounds" '{
  review_url: $r.html_url,
  round: $round,
  max_rounds: $max,
  summary: $r.body,
  commit_id: $r.commit_id,
  inline_fallback: ($r.body | test("\n- `[^`]+:[0-9]+` — ")),
  comments: ((add // []) as $all
    | $all | map(select(.pull_request_review_id == $rid and .in_reply_to_id == null))
    | map(. as $c | {id, path, line: (.line // .original_line), body, replied: ($all | any(.in_reply_to_id == $c.id and (.body | contains("<!-- orchestra-avaliado -->"))))}))
}'
