#!/usr/bin/env bash
# Hook PostToolUse (Bash) do Claude Code: quando o Claude abre um PR com
# `gh pr create`, aciona o Codex para revisar esse PR.
#
# - Dentro do tmux: roda o review num painel novo.
# - Fora do tmux: roda em background e grava o log em
#   $TMPDIR/orchestra-codex-review/pr-<n>-<stamp>.log.
#
# O Codex só revisa (não altera código); o review é publicado no PR com
# comentários inline por codex-review-run.sh, que ao final grava
# $TMPDIR/orchestra-codex-review/pr-<n>.ready com a URL do review.

set -uo pipefail

command -v jq >/dev/null || exit 0
input="$(cat)"
cmd="$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null || true)"
out="$(jq -r '.tool_response | if type == "string" then . else (.stdout // .output // "") end' <<<"$input" 2>/dev/null || true)"
cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"

# Só reage a `gh pr create` (ignora --help/--web e qualquer outro comando).
[[ "$cmd" =~ (^|[[:space:];\&|])gh([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+pr[[:space:]]+create ]] || exit 0

pr_url="$(grep -Eo 'https://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+' <<<"$out" | tail -n1 || true)"
[[ -n "$pr_url" ]] || exit 0

command -v codex >/dev/null || { echo "codex não encontrado no PATH; review não disparado" >&2; exit 0; }

pr_num="${pr_url##*/}"
cwd="${cwd:-$PWD}"
dir="${TMPDIR:-/tmp}/orchestra-codex-review"
mkdir -p "$dir"
stamp="$(date +%Y%m%d-%H%M%S)"
ctx="$dir/pr-$pr_num-$stamp.md"
log="$dir/pr-$pr_num-$stamp.log"
# O sandbox do Codex pode não ter rede: o hook busca descrição e diff antes.
{
  gh pr view "$pr_url" --comments
  for n in $(gh pr view "$pr_url" --json closingIssuesReferences -q '.closingIssuesReferences[].number' 2>/dev/null); do
    echo; echo "---- ISSUE #$n ----"; gh issue view "$n" --repo "${pr_url%/pull/*}" --comments
  done
  echo; echo '---- DIFF ----'; gh pr diff "$pr_url"
} >"$ctx" 2>&1 || true

# O review em si (Codex sem rede/aprovação + publicação inline) está em
# codex-review-run.sh.
run="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-review-run.sh"

if [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null; then
  printf -v cmd '%q ' "$run" "$pr_url" "$ctx" "$cwd" "$dir" "$stamp"
  tmux split-window -d -h -t "$TMUX_PANE" -c "$cwd" "$cmd; echo; read -rn1 -p 'fim — tecle algo'"
else
  nohup "$run" "$pr_url" "$ctx" "$cwd" "$dir" "$stamp" </dev/null >"$log" 2>&1 &
  echo "Codex acionado para revisar $pr_url (log: $log)" >&2
fi
exit 0
