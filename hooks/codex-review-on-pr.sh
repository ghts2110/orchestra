#!/usr/bin/env bash
# Hook PostToolUse (Bash) do Claude Code: quando o Claude abre um PR com
# `gh pr create`, aciona o Codex para revisar esse PR.
#
# - Dentro do tmux: abre um painel novo com uma sessão interativa do Codex.
# - Fora do tmux: roda `codex exec` em background e grava o log em
#   $TMPDIR/orchestra-codex-review-<n>.log.
#
# O Codex só revisa e reporta; não altera código nem posta comentários
# (comentários inline ficam para a issue #3).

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

# Sem perguntas: nunca pede aprovação; sandbox somente leitura (sem rede/escrita).
# Tudo o que o Codex precisa já está em $ctx.
flags="-a never -s read-only"

prompt="Revise o PR $pr_url. Descrição, issues vinculadas e diff estão em $ctx (leia o arquivo; não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. Procure bugs, regressões, casos de borda e desvios do que o PR/issue pede. Responda com uma lista de apontamentos (arquivo:linha, problema, sugestão), do mais grave ao menos grave. Apenas revise: não altere arquivos, não faça commit e não poste comentários no PR."
printf '%s' "$prompt" >"$dir/pr-$pr_num-$stamp.prompt"

if [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null; then
  tmux split-window -d -h -t "$TMUX_PANE" -c "$cwd" "bash -lc 'codex $flags \"\$(cat \"$dir/pr-$pr_num-$stamp.prompt\")\"'"
else
  (cd "$cwd" && nohup codex -a never -s read-only exec "$prompt" </dev/null >"$log" 2>&1 &)
  echo "Codex acionado para revisar $pr_url (log: $log)" >&2
fi
exit 0
