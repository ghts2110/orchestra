#!/usr/bin/env bash
# Roda o Codex sobre um PR e publica o resultado como review do GitHub, com
# comentários inline nas linhas relevantes. Chamado por codex-review-on-pr.sh.
#
# Uso: codex-review-run.sh <pr_url> <contexto.md> <cwd> <dir-de-trabalho> <stamp>
#
# O Codex roda sem rede (sandbox somente leitura) e só devolve JSON
# (hooks/review-schema.json); quem posta no PR é este script, via `gh`.
# Ao terminar grava <dir>/pr-<n>.ready com a URL do review (sinal pro Claude).

set -uo pipefail

pr_url="$1" ctx="$2" cwd="$3" dir="$4" stamp="$5"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pr_num="${pr_url##*/}"
repo="${pr_url#https://github.com/}"; repo="${repo%/pull/*}"
out="$dir/pr-$pr_num-$stamp.json"
ready="$dir/pr-$pr_num.ready"
rm -f "$ready"

prompt="Revise o PR $pr_url. Descrição, issues vinculadas e diff estão em $ctx (leia o arquivo; não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. Procure bugs, regressões, casos de borda e desvios do que o PR/issue pede. Responda apenas no formato JSON pedido: 'summary' é um resumo curto do review (diga se não há problemas); cada item de 'comments' é um apontamento com 'path' (caminho relativo à raiz do repo), 'line' (número da linha no arquivo NOVO, que precisa estar dentro do diff) e 'body' (problema e sugestão, em pt-br). Ordene do mais grave ao menos grave e não invente apontamentos: sem problemas, 'comments' vazio. Apenas revise: não altere arquivos, não faça commit e não poste nada no PR."

(cd "$cwd" && codex -a never -s read-only exec --output-schema "$here/review-schema.json" -o "$out" "$prompt" </dev/null) || { echo "Codex falhou; review não publicado" >&2; exit 1; }
jq -e . "$out" >/dev/null 2>&1 || { echo "Codex não devolveu JSON válido ($out)" >&2; exit 1; }

sha="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid)"
n="$(jq '.comments | length' "$out")"
header="🤖 **Review do Codex** — $n apontamento(s)."

# Review com comentários inline.
payload="$(jq --arg sha "$sha" --arg h "$header" '{
  commit_id: $sha, event: "COMMENT",
  body: ($h + "\n\n" + .summary),
  comments: [.comments[] | {path, line, side: "RIGHT", body}]
}' "$out")"
resp="$(gh api "repos/$repo/pulls/$pr_num/reviews" --input - <<<"$payload" 2>&1)" || {
  # Linha fora do diff faz o GitHub recusar o review inteiro: cai para um
  # review só com corpo, listando os apontamentos como texto.
  echo "Review inline recusado ($resp); publicando sem inline" >&2
  payload="$(jq --arg sha "$sha" --arg h "$header" '{
    commit_id: $sha, event: "COMMENT",
    body: ($h + "\n\n" + .summary + "\n\n" +
      ([.comments[] | "- `\(.path):\(.line)` — \(.body)"] | join("\n")))
  }' "$out")"
  resp="$(gh api "repos/$repo/pulls/$pr_num/reviews" --input - <<<"$payload")" || { echo "Falha ao publicar review" >&2; exit 1; }
}

jq -r '.html_url' <<<"$resp" >"$ready"
echo "Review do Codex publicado: $(cat "$ready")" >&2
