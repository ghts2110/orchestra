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
# Ligado por padrão, em qualquer repositório onde o hook estiver registrado. Para
# desligar (a primeira que estiver definida vence):
#   1. env ORCHESTRA_CODEX_REVIEW=0|1 (também aceita false/true/off/on);
#   2. git config do repositório:  git config orchestra.codexReview false
#   3. git config global:          git config --global orchestra.codexReview false
# Sem configuração: liga. Para valer em outros repositórios, registre este hook
# no ~/.claude/settings.json (ver README). O modelo do Codex vem de codex-model.sh.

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

# Gate: o review automático roda, salvo onde foi desligado (o uso manual passa direto).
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
        url="${url%/}"; url="${url%.git}"; url="${url#*github.com[:/]}"
        [[ "$(tr '[:upper:]' '[:lower:]' <<<"$url")" == "$(tr '[:upper:]' '[:lower:]' <<<"$slug")" ]] && { scope=--includes; break; }
      done < <(git -C "${cwd:-$PWD}" remote -v 2>/dev/null | grep -i 'github\.com')
      if [[ "$(git -C "${cwd:-$PWD}" config $scope --type=bool --get orchestra.codexReview 2>/dev/null)" == false ]]; then exit 0; fi ;;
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
"$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-pr-context.sh" "$pr_url" >"$ctx" 2>"$ctx.err" || fail "$(cat "$ctx.err")"
rm -f "$ctx.err"

# O review em si (Codex sem rede/aprovação + publicação inline) está em
# codex-review-run.sh.
run="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-review-run.sh"

if [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null; then
  # A janela do tmux herda o ambiente do servidor, não o do Claude: o modelo vai explícito.
  source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/codex-model.sh"
  printf -v cmd '%q ' env "ORCHESTRA_CODEX_MODEL=$codex_model" "ORCHESTRA_CODEX_EFFORT=$codex_effort" "$run" "$pr_url" "$ctx" "$cwd" "$dir" "$stamp" "$sha"
  # O tmux usa o shell padrão do usuário (zsh não tem `read -n1`): força bash.
  # O runner espera o hook marcar o pane (@hive_ok, até ~15s, mais que os ~5s do lock do hook) antes de começar: título inicial e @status ficam consistentes.
  printf -v inner 'for _ in $(seq 150); do [[ -n "$(tmux show -pqv @hive_ok 2>/dev/null)" ]] && break; sleep 0.1; done; %s; echo; read -rn1 -p "fim — tecle algo"' "$cmd"
  # Marca a sessão do Claude como "executa" (o Codex precisa de alguém em @de).
  tmux set -p -t "$TMUX_PANE" @papel executa 2>/dev/null
  sess="$(tmux display -p -t "$TMUX_PANE" '#{session_id}' 2>/dev/null)" && [[ -n "$sess" ]] || fail "pane do Claude ($TMUX_PANE) não existe mais; review não disparado"
  pane="$(tmux new-window -d -n "codex-pr$pr_num" -P -F '#{pane_id}' -t "$sess:" -c "$cwd" "bash -c $(printf %q "$inner")")" || pane=""
  # Opções do hive (e @hive_ok, que libera o runner) em hive-mark.sh.
  [[ -z "$pane" ]] || "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hive-mark.sh" "$pane" "$TMUX_PANE" revisa "Revisando PR #$pr_num"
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
