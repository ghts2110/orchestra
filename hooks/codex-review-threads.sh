#!/usr/bin/env bash
# Lista os comentários inline do review mais recente do Codex num PR.
#
# Uso: codex-review-threads.sh <pr_url|número> [repo dono/nome]
# Saída: JSON com {review_url, summary, comments:[{id, path, line, body}]}.
# Só considera reviews cujo corpo começa com "🤖 **Review do Codex**".

set -uo pipefail
pr="${1:?uso: codex-review-threads.sh <pr_url|número> [dono/repo]}"
if [[ "$pr" =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]]; then
  repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
else
  num="$pr"; repo="${2:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
fi

reviews="$(gh api --paginate "repos/$repo/pulls/$num/reviews" | jq -s 'add // []')" || exit 1
review="$(jq 'map(select(.body | startswith("🤖 **Review do Codex**"))) | last // empty' <<<"$reviews")"
[[ -n "$review" ]] || { echo "nenhum review do Codex em $repo#$num" >&2; exit 1; }
rid="$(jq -r .id <<<"$review")"

# O endpoint por review não traz `line`; o geral traz (e `original_line` se o commit já mudou).
gh api --paginate "repos/$repo/pulls/$num/comments" | jq -s --argjson r "$review" --argjson rid "$rid" '{
  review_url: $r.html_url,
  summary: $r.body,
  commit_id: $r.commit_id,
  comments: ((add // []) as $all
    | $all | map(select(.pull_request_review_id == $rid and .in_reply_to_id == null))
    | map(. as $c | {id, path, line: (.line // .original_line), body, replied: ($all | any(.in_reply_to_id == $c.id))}))
}'
