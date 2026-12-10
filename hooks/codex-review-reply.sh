#!/usr/bin/env bash
# Responde no thread de um comentário inline do review do Codex.
#
# Uso: codex-review-reply.sh <pr_url|número> <comment_id> <texto|-> [dono/repo]

set -uo pipefail
pr="${1:?uso: codex-review-reply.sh <pr_url|número> <comment_id> <texto|-> [dono/repo]}" cid="${2:?}" body="${3:?}"
if [[ "$pr" =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]]; then
  repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
else
  num="$pr"; repo="${4:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
fi
# texto "-" lê do stdin (evita problemas de quoting com crases/$/aspas).
[[ "$body" == "-" ]] && body="$(cat)"
# Marcador oculto: é ele que o threads.sh usa pra saber que o apontamento já foi avaliado.
body="$body"$'\n\n<!-- orchestra-avaliado -->'
gh api "repos/$repo/pulls/$num/comments/$cid/replies" -f body="$body" -q .html_url
