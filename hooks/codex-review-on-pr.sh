#!/usr/bin/env bash
# Hook PostToolUse (Bash) do Claude Code: quando o Claude abre um PR com
# `gh pr create`, aciona o Codex para revisar esse PR.
#
# - Dentro do tmux: roda o review numa janela nova (sem dividir o terminal do Claude).
# - Fora do tmux: roda em background e grava o log em
#   $TMPDIR/orchestra-codex-review/pr-<n>-<stamp>.log.
#
# O Codex só revisa (não altera código); o review é publicado no PR com
# comentários inline por codex-review-run.sh, que ao final grava
# $TMPDIR/orchestra-codex-review/<dono>_<repo>-pr-<n>-<stamp>.ready com a URL do review.
#
# Desligado por padrão. Para ligar (a primeira que estiver definida vence):
#   1. env ORCHESTRA_CODEX_REVIEW=1|0 (também aceita true/false/on/off);
#   2. git config do repositório:  git config orchestra.codexReview true
#   3. git config global:          git config --global orchestra.codexReview true
# Desligado ou sem configuração: não faz nada. Para usar em outro repositório,
# registre este hook no ~/.claude/settings.json (ver README).

set -uo pipefail

command -v jq >/dev/null || exit 0
if [[ "${1:-}" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+$ ]]; then
  # Uso manual (ex.: /avaliar-review devolvendo o PR ao Codex): `codex-review-on-pr.sh <pr_url>`.
  pr_url="$1"; cwd="$PWD"; manual=1
elif [[ $# -gt 0 ]]; then
  echo "uso: codex-review-on-pr.sh [https://github.com/<dono>/<repo>/pull/<n>]" >&2; exit 1
else
  input="$(cat)"
  cmd="$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null || true)"
  out="$(jq -r '.tool_response | if type == "string" then . else (.stdout // .output // "") end' <<<"$input" 2>/dev/null || true)"
  cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"

  # Só reage a `gh pr create` (ignora --help/--web e qualquer outro comando).
  [[ "$cmd" =~ (^|[[:space:];\&|])gh([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+pr[[:space:]]+create ]] || exit 0

  pr_url="$(grep -Eo 'https://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+' <<<"$out" | tail -n1 || true)"
fi
[[ -n "$pr_url" ]] || exit 0

# Gate: o review automático só roda onde foi habilitado (o uso manual passa direto).
if [[ -z "${manual:-}" ]]; then
  enabled="${ORCHESTRA_CODEX_REVIEW:-}"
  case "$(tr '[:upper:]' '[:lower:]' <<<"$enabled")" in
    1|true|yes|on) ;;
    0|false|no|off) exit 0 ;;
    *)
      # Só vale a config local se o cwd for mesmo o repositório do PR (o comando pode ter feito
      # `cd outro-repo && gh pr create`); senão, só a global.
      slug="${pr_url#https://github.com/}"; slug="${slug%/pull/*}"
      scope=--global
      while read -r _ url _; do
        url="${url%.git}"; url="${url#*github.com[:/]}"
        [[ "$(tr '[:upper:]' '[:lower:]' <<<"$url")" == "$(tr '[:upper:]' '[:lower:]' <<<"$slug")" ]] && { scope=--includes; break; }
      done < <(git -C "${cwd:-$PWD}" remote -v 2>/dev/null | grep -i 'github\.com')
      [[ "$(git -C "${cwd:-$PWD}" config $scope --type=bool --get orchestra.codexReview 2>/dev/null)" == true ]] || exit 0 ;;
  esac
fi

command -v codex >/dev/null || { echo "codex não encontrado no PATH; review não disparado" >&2; exit 0; }

pr_num="${pr_url##*/}"
cwd="${cwd:-$PWD}"
dir="${TMPDIR:-/tmp}/orchestra-codex-review"
mkdir -p "$dir"
stamp="$(date +%Y%m%d-%H%M%S)"
ctx="$dir/pr-$pr_num-$stamp.md"
log="$dir/pr-$pr_num-$stamp.log"
repo="${pr_url#https://github.com/}"; repo="${repo%/pull/*}"
ready="$dir/${repo//\//_}-pr-$pr_num-$stamp.ready"
fail() { printf 'erro %s\n%s\n' "$stamp" "$1" >"$ready"; echo "$1" >&2; exit 0; }

# O sandbox do Codex pode não ter rede: o hook busca descrição e diff antes.
# O SHA é capturado junto com o diff e usado na publicação, para os números de
# linha dos comentários valerem para o commit revisado.
sha="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)" && [[ -n "$sha" ]] || fail "não consegui obter o commit do PR $pr_url"
diff="$(gh pr diff "$pr_url" 2>&1)" || fail "falha ao coletar o diff do PR $pr_url: $diff"
{
  # --json: o texto padrão de `gh pr/issue view` falha (GraphQL de projects) e vinha vazio.
  gh pr view "$pr_url" --json title,body,comments -q '"# " + .title + "\n\n" + .body + "\n\n" + ([.comments[] | "@" + .author.login + ": " + .body] | join("\n\n"))'
  for n in $(gh pr view "$pr_url" --json closingIssuesReferences -q '.closingIssuesReferences[].number' 2>/dev/null); do
    echo; echo "---- ISSUE #$n ----"; gh issue view "$n" --repo "$repo" --json title,body,comments -q '"# " + .title + "\n\n" + .body + "\n\n" + ([.comments[] | "@" + .author.login + ": " + .body] | join("\n\n"))'
  done
  # Comentários inline e respostas (ex.: justificativas de discordância do Claude), pro Codex não reabrir o que já foi respondido.
  inline="$(gh api --paginate "repos/$repo/pulls/$pr_num/comments" -q '.[] | "@" + .user.login + " em " + .path + ":" + ((.line // .original_line) | tostring) + (if .in_reply_to_id then " (resposta ao #" + (.in_reply_to_id | tostring) + ")" else " (#" + (.id | tostring) + ")" end) + ": " + .body' 2>/dev/null || true)"
  [[ -z "$inline" ]] || { echo; echo "---- COMENTÁRIOS INLINE E RESPOSTAS ----"; printf '%s\n' "$inline"; }
  echo; echo '---- DIFF ----'; printf '%s\n' "$diff"
} >"$ctx" 2>&1 || true

# O review em si (Codex sem rede/aprovação + publicação inline) está em
# codex-review-run.sh.
run="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-review-run.sh"

if [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null; then
  printf -v cmd '%q ' "$run" "$pr_url" "$ctx" "$cwd" "$dir" "$stamp" "$sha"
  # O tmux usa o shell padrão do usuário (zsh não tem `read -n1`): força bash.
  # O runner espera o hook marcar o pane (@hive_ok, até ~15s, mais que os ~5s do lock do hook) antes de começar: título inicial e @status ficam consistentes.
  printf -v inner 'for _ in $(seq 150); do [[ -n "$(tmux show -pqv @hive_ok 2>/dev/null)" ]] && break; sleep 0.1; done; %s; echo; read -rn1 -p "fim — tecle algo"' "$cmd"
  # Marca a sessão do Claude como "executa" (o Codex precisa de alguém em @de).
  tmux set -p -t "$TMUX_PANE" @papel executa 2>/dev/null
  sess="$(tmux display -p -t "$TMUX_PANE" '#{session_id}' 2>/dev/null)" && [[ -n "$sess" ]] || fail "pane do Claude ($TMUX_PANE) não existe mais; review não disparado"
  pane="$(tmux new-window -d -n "codex-pr$pr_num" -P -F '#{pane_id}' -t "$sess:" -c "$cwd" "bash -c $(printf %q "$inner")")" || pane=""
  if [[ -n "$pane" ]]; then
    # Opções do hive. @ia vem antes de @conversa (o hive lê o agente ao listar o pane);
    # @topico_velho guarda o título atual, senão o título padrão do Codex esconde o @titulo.
    modelo="$(sed -n 's/^model[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' "${CODEX_HOME:-$HOME/.codex}/config.toml" 2>/dev/null | head -n1)"
    # Reserva o número em @proxima da sessão do Claude; o lock (mkdir) evita dois reviews com o mesmo número.
    lock="$dir/proxima.lock"; got=
    for _ in $(seq 50); do mkdir "$lock" 2>/dev/null && { got=1; break; }; sleep 0.1; done
    if [[ -n "$got" ]]; then
      n="$(tmux show -qv -t "$TMUX_PANE" @proxima 2>/dev/null)"; tmux set -q -t "$TMUX_PANE" @proxima $((${n:-1}+1)) 2>/dev/null
      rmdir "$lock" 2>/dev/null
      tmux set -p -t "$pane" @ia codex \; \
        set -p -t "$pane" @papel revisa \; \
        set -p -t "$pane" @de "$TMUX_PANE" \; \
        set -p -t "$pane" @status trabalhando \; \
        set -p -t "$pane" @titulo "Revisando PR #$pr_num" \; \
        set -p -t "$pane" @modelo "${modelo:-codex}" \; \
        set -p -t "$pane" @topico_velho "$(tmux display -p -t "$pane" '#{pane_title}')" \; \
        set -p -t "$pane" @conversa "${n:-1}" 2>/dev/null
    else
      echo "não consegui reservar @conversa (lock ocupado); pane do review fica fora do hive" >&2
    fi
    tmux set -p -t "$pane" @hive_ok 1 2>/dev/null  # libera o runner
  fi
else
  nohup "$run" "$pr_url" "$ctx" "$cwd" "$dir" "$stamp" "$sha" </dev/null >"$log" 2>&1 &
  echo "Codex acionado para revisar $pr_url (log: $log)" >&2
fi

# Avisa o Claude como ser reacionado quando o review sair, sem ficar consultando:
# rodar o wait em background (ao terminar, o Claude é reacionado com a saída dele).
wait_cmd="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-review-wait.sh $pr_url $stamp"
msg="Review do Codex disparado para $pr_url (execução $stamp). Para ser avisado sem gastar tokens, rode em background (Bash com run_in_background): $wait_cmd — quando ele terminar com \"ok\", rode /avaliar-review $pr_url passando a URL do review impressa por ele (3º argumento de codex-review-threads.sh); com \"erro\" ou tempo esgotado, avise o usuário."
if [[ -n "${manual:-}" ]]; then
  echo "$msg"
else
  jq -n --arg c "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
fi
exit 0
