#!/usr/bin/env bash
# Imprime o contexto de um PR pro Codex ler offline (o sandbox dele não tem rede):
# título, descrição e comentários do PR, issues vinculadas, comentários inline
# (com as respostas) e o diff. Usado pelo review (codex-review-on-pr.sh) e pela
# eval (codex-eval.sh). Comentários de eval anteriores ficam de fora, pros
# juízes da eval (e o review) não verem o veredito anterior.
#
# Uso: codex-pr-context.sh <pr_url> [--strict]
# Sai com erro se não conseguir o diff; o resto é melhor esforço. Com --strict
# (eval), falhar ao ler as issues vinculadas também é erro: sem elas a eval
# julgaria só pela descrição do PR.

set -uo pipefail
pr_url="${1:?uso: codex-pr-context.sh <pr_url> [--strict]}" strict="${2:-}"
pr_num="${pr_url##*/}"
repo="${pr_url#https://github.com/}"; repo="${repo%/pull/*}"

diff="$(gh pr diff "$pr_url" 2>&1)" || { echo "falha ao coletar o diff do PR $pr_url: $diff" >&2; exit 1; }
{
  # --json: o texto padrão de `gh pr/issue view` falha (GraphQL de projects) e vinha vazio.
  gh pr view "$pr_url" --json title,body,comments -q '"# " + .title + "\n\n" + .body + "\n\n" + ([.comments[] | select(.body | startswith("🧪 **Eval pass^k") | not) | "@" + .author.login + ": " + .body] | join("\n\n"))' \
    || { [[ -z "$strict" ]] || { echo "falha ao ler a descrição do PR $pr_url" >&3; exit 1; }; }
  issues="$(gh pr view "$pr_url" --json closingIssuesReferences -q '.closingIssuesReferences[].url' 2>/dev/null)" \
    || { [[ -z "$strict" ]] || { echo "falha ao listar as issues vinculadas ao PR $pr_url" >&3; exit 1; }; }
  for n in $issues; do  # URL: a issue pode ser de outro repositório
    echo; echo "---- ISSUE ${n#https://github.com/} ----"; gh issue view "$n" --json title,body,comments -q '"# " + .title + "\n\n" + .body + "\n\n" + ([.comments[] | "@" + .author.login + ": " + .body] | join("\n\n"))' \
      || { [[ -z "$strict" ]] || { echo "falha ao ler a issue $n vinculada ao PR" >&3; exit 1; }; }
  done
  # Comentários inline e respostas (ex.: justificativas de discordância do Claude), pro Codex não reabrir o que já foi respondido.
  inline="$(gh api --paginate "repos/$repo/pulls/$pr_num/comments" -q '.[] | "@" + .user.login + " em " + .path + ":" + ((.line // .original_line) | tostring) + (if .in_reply_to_id then " (resposta ao #" + (.in_reply_to_id | tostring) + ")" else " (#" + (.id | tostring) + ")" end) + ": " + .body' 2>/dev/null || true)"
  [[ -z "$inline" ]] || { echo; echo "---- COMENTÁRIOS INLINE E RESPOSTAS ----"; printf '%s\n' "$inline"; }
  echo; echo '---- DIFF ----'; printf '%s\n' "$diff"
} 3>&2 2>&1 || exit 1
exit 0
