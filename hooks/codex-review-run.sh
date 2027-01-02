#!/usr/bin/env bash
# Roda o Codex sobre um PR e publica o resultado como review do GitHub, com
# comentários inline nas linhas relevantes. Chamado por codex-review-on-pr.sh.
#
# Uso: codex-review-run.sh <pr_url> <contexto.md> <cwd> <dir-de-trabalho> <stamp> <sha>
#
# O Codex roda sem rede (sandbox somente leitura) e só devolve JSON
# (hooks/review-schema.json); quem posta no PR é este script, via `gh`.
# Ao terminar grava <dir>/<dono>_<repo>-pr-<n>-<stamp>.ready (sinal pro Claude): 1ª linha "ok <stamp>" ou
# "erro <stamp>", 2ª linha a URL do review ou o motivo da falha.

set -uo pipefail

pr_url="${1:?uso: codex-review-run.sh <pr_url> <ctx> <cwd> <dir> <stamp> <sha>}" ctx="${2:?}" cwd="${3:?}" dir="${4:?}" stamp="${5:?}" sha="${6:?}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/codex-model.sh"
pr_num="${pr_url##*/}"
repo="${pr_url#https://github.com/}"; repo="${repo%/pull/*}"
out="$dir/pr-$pr_num-$stamp.json"
ready="$dir/${repo//\//_}-pr-$pr_num-$stamp.ready"
# No tmux do hive, o pane do review fica "pronto" ao terminar (ver codex-review-on-pr.sh).
hive=; [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null && hive=1
[[ -z "$hive" ]] || tmux set -p -t "$TMUX_PANE" @status trabalhando 2>/dev/null
trap '[[ -s "$ready" ]] || printf "erro %s\nreview não publicado (veja o log)\n" "$stamp" >"$ready"; [[ -z "$hive" ]] || tmux set -p -t "$TMUX_PANE" @status pronto 2>/dev/null' EXIT

prompt="Revise o PR $pr_url. Descrição, issues vinculadas e diff estão em $ctx (leia o arquivo; não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. Procure bugs, regressões, casos de borda e desvios do que o PR/issue pede. Responda apenas no formato JSON pedido: 'summary' é UMA frase só (diga se não há problemas); cada item de 'comments' é um apontamento com 'path' (caminho relativo à raiz do repo), 'line' (número da linha no arquivo NOVO, que precisa estar dentro do diff), 'severity' (alta, média ou baixa) e 'body' (em pt-br, no máximo 2 frases curtas: o problema com o efeito, e a correção; sem rodeios nem parágrafos). Ordene da severidade mais alta para a mais baixa e não invente apontamentos: sem problemas, 'comments' vazio. Apenas revise: não altere arquivos, não faça commit e não poste nada no PR."

echo "Codex revisando o PR $pr_num..." >&2
(cd "$cwd" && codex -m "$codex_model" -c "model_reasoning_effort=\"$codex_effort\"" -a never -s read-only exec --output-schema "$here/review-schema.json" -o "$out" "$prompt" </dev/null >"$out.codex.log" 2>&1) || { tail -n 20 "$out.codex.log" >&2; echo "Codex falhou; review não publicado" >&2; exit 1; }
jq -e . "$out" >/dev/null 2>&1 || { echo "Codex não devolveu JSON válido ($out)" >&2; exit 1; }

jq -e '(.comments | type) == "array"' "$out" >/dev/null || { echo "JSON sem comments" >&2; exit 1; }
# Ordena por severidade (alta > média > baixa), preservando a ordem dentro de cada uma.
jq '.comments |= (to_entries | sort_by([({"alta":0,"média":1,"baixa":2}[.value.severity] // 3), .key]) | map(.value))' "$out" >"$out.sorted" && mv "$out.sorted" "$out" || { echo "Falha ao ordenar os apontamentos; review não publicado" >&2; exit 1; }
# Balanço: "2 apontamentos (1 média, 1 baixa)" ou "nenhum apontamento".
tally="$(jq -r '.comments as $c | if ($c|length) == 0 then "nenhum apontamento"
  else "\($c|length) apontamento\(if ($c|length) == 1 then "" else "s" end) (" +
    ([("alta","média","baixa") as $s | ($c | map(select(.severity == $s)) | length) as $k | select($k > 0) | "\($k) \($s)"] | join(", ")) + ")" end' "$out")"
header="🤖 **Review do Codex** — $tally.

_São sugestões: nenhuma mudança é obrigatória, aplique só o que concordar._"

# Review legível no terminal: um apontamento por linha.
jq -r '.summary, "", (.comments[] | "[\(.severity)] \(.path):\(.line) — \(.body | gsub("\\s*\n\\s*"; " "))")' "$out"
echo; echo "$tally"

# Review com comentários inline.
payload="$(jq --arg sha "$sha" --arg h "$header" '{
  commit_id: $sha, event: "COMMENT",
  body: ($h + "\n\n" + .summary),
  comments: [.comments[] | {path: (.path | ltrimstr("./")), line, side: "RIGHT", body: "**\(.severity)** — \(.body | gsub("\\s*\n\\s*"; " "))"}]
}' "$out")"
resp="$(gh api "repos/$repo/pulls/$pr_num/reviews" --input - <<<"$payload" 2>&1)" || {
  # Linha fora do diff faz o GitHub recusar o review inteiro: cai para um
  # review só com corpo, listando os apontamentos como texto.
  echo "Review inline recusado ($resp); publicando sem inline" >&2
  payload="$(jq --arg sha "$sha" --arg h "$header" '{
    commit_id: $sha, event: "COMMENT",
    body: ($h + "\n\n" + .summary + "\n\n" +
      ([.comments[] | "- **\(.severity)** `\(.path):\(.line)` — \(.body | gsub("\\s*\n\\s*"; " "))"] | join("\n")))
  }' "$out")"
  resp="$(gh api "repos/$repo/pulls/$pr_num/reviews" --input - <<<"$payload")" || { echo "Falha ao publicar review" >&2; exit 1; }
}

url="$(jq -r '.html_url // empty' <<<"$resp")"
[[ -n "$url" ]] || { echo "Resposta sem html_url" >&2; exit 1; }
printf "ok %s\n%s\n" "$stamp" "$url" >"$ready"
echo "Review do Codex publicado: $url" >&2
