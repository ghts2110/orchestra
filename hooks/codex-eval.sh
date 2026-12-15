#!/usr/bin/env bash
# Eval pass^k do Codex sobre um PR (issue #6): mede se a implementação atende,
# de forma consistente, o que a issue pede. Opcional: o /avaliar-review só
# dispara se o usuário pedir, ao fim do ciclo de review.
#
# Uso: codex-eval.sh <pr_url>
#
# 1. O Codex extrai os critérios da issue/PR (uma vez), seguindo hooks/eval-rules.md.
# 2. k execuções independentes do Codex julgam cada critério no código do PR
#    (depois) e outras k no código antes da implementação (merge-base com a base,
#    num worktree temporário), todas em paralelo.
# 3. Critério passa no pass^k só se passou nas k do depois; a eval passa se todos
#    passam. O antes é só referência (mostra o que a implementação mudou).
# O resultado é registrado como comentário no PR e a URL dele vai pro stdout.
#
# k = ORCHESTRA_EVAL_K (padrão 3). O Codex roda sem rede e somente leitura.
# Dentro do tmux (issue #21), a eval aparece no hive numa janela própria, como agente
# "avalia" delegado pelo pane que a chamou, com o andamento no título; fora do tmux, nada disso.
# Código de saída: 0 = eval registrada (passando ou não), 1 = erro.

set -uo pipefail
pr_url="${1:?uso: codex-eval.sh <pr_url>}"
[[ "$pr_url" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+$ ]] || { echo "uso: codex-eval.sh https://github.com/<dono>/<repo>/pull/<n>" >&2; exit 1; }
k="${ORCHESTRA_EVAL_K:-3}"
[[ "$k" =~ ^[1-9][0-9]*$ ]] || { echo "ORCHESTRA_EVAL_K inválido ('$k'): use um inteiro positivo" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq não encontrado no PATH" >&2; exit 1; }
command -v codex >/dev/null || { echo "codex não encontrado no PATH" >&2; exit 1; }
command -v gh >/dev/null || { echo "gh não encontrado no PATH" >&2; exit 1; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rules="$here/eval-rules.md"
pr_num="${pr_url##*/}"
dir="${TMPDIR:-/tmp}/orchestra-codex-review"
mkdir -p "$dir"
base="$dir/eval-pr-$pr_num-$(date +%Y%m%d-%H%M%S)-$$"  # $$: duas evals no mesmo segundo não dividem arquivos
ctx="$base.md"

# Hive: o pane da eval mostra a saída (stderr) e o título acompanha cada etapa.
hpane= desfecho= pids=() wt=  # wt vazio: um `wt` herdado do ambiente não pode virar alvo de limpa()
# Encerra as execuções e seus descendentes (o codex roda num subshell dentro de cada uma) e espera saírem.
# `mortos` guarda todos, pra limpa() esperar também os descendentes saírem antes de remover o worktree.
mortos=()
mata() { local p; for p in "$@"; do mata $(pgrep -P "$p" 2>/dev/null); kill "$p" 2>/dev/null && mortos+=("$p"); done; }
# No tmux o stderr vai só pro arquivo que a janela mostra; devolve() repassa tudo ao stderr original
# de uma vez (síncrono: a saída chega inteira e antes da URL, que fica na última linha).
desvio=
devolve() { [[ -n "$desvio" ]] || return 0; exec 2>&3 3>&-; desvio=; cat "$base.andamento" >&2; }
titulo() { [[ -z "$hpane" ]] || tmux set -p -t "$hpane" @titulo "Eval PR #$pr_num · $1" 2>/dev/null; }
die() { echo "$1" >&2; desfecho="falhou: ${2:-$1}"; exit 1; } # <mensagem> [motivo curto pro título]
limpa() {
  devolve
  # Interrompida: as execuções paralelas não seguem gastando Codex (nem rodam no worktree removido).
  (( ${#pids[@]} == 0 )) || { mata "${pids[@]}"; wait "${pids[@]}" 2>/dev/null; }
  local _ p
  for _ in $(seq 50); do  # até ~5s pros descendentes (codex) saírem
    for p in ${mortos[@]+"${mortos[@]}"}; do kill -0 "$p" 2>/dev/null && break; p=; done
    [[ -n "${p:-}" ]] || break; sleep 0.1
  done
  [[ -z "${wt:-}" ]] || git -C "$root" worktree remove --force "$wt" 2>/dev/null
  [[ -n "$hpane" ]] || return 0
  titulo "${desfecho:-falhou: interrompida}"
  tmux set -p -t "$hpane" @status pronto 2>/dev/null
  : >"$base.andamento.fim"
}
trap limpa EXIT
trap 'exit 1' INT TERM HUP
if [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] && command -v tmux >/dev/null \
  && sess="$(tmux display -p -t "$TMUX_PANE" '#{session_id}' 2>/dev/null)" && [[ -n "$sess" ]]; then
  : >"$base.andamento"
  # A janela também fecha o tail se a eval morrer sem passar por limpa() (SIGKILL), marcando o pane pronto.
  printf -v inner 'tail -n +1 -f %q & t=$!; while [[ ! -e %q ]] && kill -0 %d 2>/dev/null; do sleep 0.5; done; sleep 0.5; kill $t; [[ -e %q ]] || tmux set -p -t "$TMUX_PANE" @titulo "Eval PR #%s · falhou: interrompida" \\; set -p -t "$TMUX_PANE" @status pronto; echo; read -rn1 -p "fim — tecle algo"' "$base.andamento" "$base.andamento.fim" "$$" "$base.andamento.fim" "$pr_num"
  hpane="$(tmux new-window -d -n "eval-pr$pr_num" -P -F '#{pane_id}' -t "$sess:" -c "$PWD" "bash -c $(printf %q "$inner")" 2>/dev/null)" || hpane=
  if [[ -n "$hpane" ]]; then
    # Quem delega precisa de papel no hive; não sobrescreve um que já exista (ex.: o revisor).
    [[ -n "$(tmux show -pqv -t "$TMUX_PANE" @papel 2>/dev/null)" ]] || tmux set -p -t "$TMUX_PANE" @papel executa 2>/dev/null
    "$here/hive-mark.sh" "$hpane" "$TMUX_PANE" avalia "Eval PR #$pr_num · coletando o contexto"
    exec 3>&2 2>>"$base.andamento"; desvio=1
  fi
fi

read -r sha base_ref < <(gh pr view "$pr_url" --json headRefOid,baseRefName -q '.headRefOid + " " + .baseRefName' 2>/dev/null)
[[ -n "${sha:-}" && -n "${base_ref:-}" ]] || die "não consegui obter o commit do PR $pr_url" "commit do PR não obtido"
# O Codex lê o código do checkout atual: ele precisa estar no commit avaliado.
root="$(git rev-parse --show-toplevel 2>/dev/null)" && [[ "$(git rev-parse HEAD)" == "$sha" ]] \
  || die "rode dentro do checkout do PR, no head dele (${sha:0:7}): git pull ou gh pr checkout $pr_num" "checkout fora do head do PR"
[[ -z "$(git status --porcelain)" ]] || die "há alterações locais não commitadas: o Codex julgaria código fora do PR. Faça commit/push ou stash antes" "alterações locais não commitadas"
cd "$root" || die "não consegui entrar em $root" "repositório inacessível"
"$here/codex-pr-context.sh" "$pr_url" --strict >"$ctx" || die "falha ao coletar o contexto do PR" "contexto do PR não coletado"
now="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)"
[[ "$now" == "$sha" ]] || die "o PR mudou durante a coleta (${sha:0:7} → ${now:0:7}); atualize o checkout e rode de novo" "PR mudou durante a coleta"

# Antes da implementação: o merge-base do PR com a base, num worktree descartável.
git fetch -q origin "$base_ref" 2>/dev/null && mb="$(git merge-base FETCH_HEAD "$sha")" \
  || die "não consegui achar o commit de antes do PR (merge-base com origin/$base_ref)" "commit de antes do PR não achado"
git worktree add -q --detach "$base-antes" "$mb" 2>/dev/null || die "falha ao criar o worktree de antes ($mb)" "worktree de antes não criado"
wt="$base-antes"  # removido em limpa()
# Contexto do antes: só PR e issues (sem comentários inline nem diff, que descrevem o código novo).
ctx_antes="$base-antes.md"
awk '/^---- (COMENTÁRIOS INLINE E RESPOSTAS|DIFF) ----$/ {exit} {print}' "$ctx" >"$ctx_antes"

codex_json() { # <schema> <saída> <prompt> [cwd]
  (cd "${4:-.}" && codex -a never -s read-only exec --output-schema "$1" -o "$2" "$3" </dev/null >"$2.log" 2>&1) && jq -e . "$2" >/dev/null 2>&1
}

# 1. Critérios (extraídos uma vez, para todas as execuções julgarem a mesma lista).
echo "Codex extraindo os critérios do PR $pr_num..." >&2
titulo "extraindo critérios"
crit="$base-criterios.json"
# Em background + wait: com o trap de sinais, um comando em primeiro plano adiaria o SIGTERM até o Codex acabar.
codex_json "$here/eval-criteria-schema.json" "$crit" "Leia as regras da eval em $rules e o contexto do PR $pr_url em $ctx (não rode gh nem acesse a rede). Extraia os critérios conforme a seção 'Critérios' das regras. Responda só no formato JSON pedido, com os critérios em pt-br. Não altere arquivos." &
pids=($!); wait "${pids[0]}"; st=$?; pids=(); (( st == 0 )) \
  || { tail -n 20 "$crit.log" >&2; die "Codex falhou ao extrair os critérios" "critérios não extraídos"; }
n="$(jq '.criterios | length' "$crit")"
(( n > 0 )) || die "nenhum critério encontrado na issue/PR; eval não registrada" "nenhum critério na issue/PR"
nome="$n critério$( ((n == 1)) || echo s)"
lista="$(jq -r '.criterios | to_entries[] | "\(.key + 1). \(.value | gsub("\\s*\n\\s*"; " "))"' "$crit")"

# 2. k julgamentos independentes do depois e k do antes, todos em paralelo.
echo "Codex julgando $n critério(s) em $k execuções, antes e depois da implementação..." >&2
titulo "$nome · 0/$((2 * k)) execuções"
fim="Julgue cada critério abaixo e responda só no formato JSON pedido: um item em 'resultados' por critério, com 'criterio' (o número), 'passou' e 'motivo' (pt-br). Apenas avalie: não altere arquivos, não faça commit e não poste nada.

Critérios:
$lista"
p_depois="Avalie o PR $pr_url. Leia as regras da eval em $rules (seção 'Julgamento') e o contexto do PR em $ctx (não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. $fim"
p_antes="Avalie o código ANTES da implementação do PR $pr_url: o repositório no diretório atual está no commit anterior ao PR, sem as mudanças dele. Leia as regras da eval em $rules (seção 'Julgamento', trocando 'código do PR' pelo código deste diretório) e o que o PR/issue pede em $ctx_antes (não rode gh nem acesse a rede). Julgue se o código deste diretório, como está, já atende cada critério; o que a descrição do PR promete não conta. $fim"
pids=() depois=() antes=()  # a extração já terminou
for i in $(seq "$k"); do
  depois+=("$base-depois$i.json"); codex_json "$here/eval-schema.json" "$base-depois$i.json" "$p_depois" & pids+=($!)
  antes+=("$base-antes$i.json"); codex_json "$here/eval-schema.json" "$base-antes$i.json" "$p_antes" "$wt" & pids+=($!)
done
saidas=()
for i in $(seq "$k"); do saidas+=("$base-depois$i.json" "$base-antes$i.json"); done
# Colhe as execuções na ordem em que terminam (bash 3.2 não tem `wait -n`) para o título mostrar o andamento.
pend=("${!pids[@]}") feitas=0
while (( ${#pend[@]} )); do
  resto=()
  for j in "${pend[@]}"; do
    kill -0 "${pids[$j]}" 2>/dev/null && { resto+=("$j"); continue; }
    wait "${pids[$j]}"; st=$?; unset "pids[$j]"  # já colhido: limpa() não sinaliza um PID que pode ter sido reaproveitado
    (( st == 0 )) || { tail -n 20 "${saidas[$j]}.log" >&2; die "execução do Codex falhou (${saidas[$j]##*/}); eval não registrada" "execução do Codex com erro"; }
    feitas=$((feitas + 1)); titulo "$nome · $feitas/$((2 * k)) execuções"
  done
  pend=(${resto[@]+"${resto[@]}"})
  (( ${#pend[@]} )) && sleep 1
done

# 3. Agregação: critério não julgado (ou julgado mais de uma vez) numa execução conta como falha nela.
agrega='
  ($c[0].criterios) as $crit |
  [range(0; $crit | length) as $j | ($j + 1) as $num |
    [.[] | [.resultados[] | select(.criterio == $num)] | if length == 1 then .[0]
      elif length == 0 then {passou: false, motivo: "não julgado nesta execução"}
      else {passou: false, motivo: "julgado \(length) vezes na mesma execução"} end] as $r |
    {num: $num, criterio: $crit[$j], ok: ([$r[] | select(.passou == true)] | length), falhas: [$r | to_entries[] | select(.value.passou != true) | "execução \(.key + 1): \(.value.motivo)"]}]'
res_antes="$(jq -s --slurpfile c "$crit" "$agrega" "${antes[@]}")" \
  && res="$(jq -s --slurpfile c "$crit" --argjson antes "$res_antes" --argjson k "$k" "$agrega"' | [.[] | .antes = $antes[.num - 1].ok]
    | {k: $k, criterios: ., passou: all(.[]; .ok == $k)}' "${depois[@]}")" \
  || die "falha ao agregar os resultados; eval não registrada" "resultados não agregados"

cel='gsub("\\s*\n\\s*"; " ") | gsub("\\|"; "\\|")'
body="$(jq -r --arg sha "${sha:0:7}" --arg mb "${mb:0:7}" "
  .k as \$k |
  ([.criterios[] | select(.ok == \$k)] | length) as \$pass |
  \"🧪 **Eval pass^k do Codex** — \(if .passou then \"passou ✅\" else \"falhou ❌\" end): \(\$pass)/\(.criterios | length) critérios em k=\(\$k) execuções (commit \`\(\$sha)\`; antes = \`\(\$mb)\`, sem o PR).\",
  \"\",
  \"| # | Critério | Antes | Execuções ok | pass^k |\",
  \"|---|---|---|---|---|\",
  (.criterios[] | \"| \(.num) | \(.criterio | $cel) | \(.antes)/\(\$k) | \(.ok)/\(\$k) | \(if .ok == \$k then \"✅\" else \"❌\" end) |\"),
  (if .passou then empty else
    \"\", \"**Falhas**\", \"\",
    (.criterios[] | select(.ok < \$k) | \"- **\(.num)** — \(.falhas | map($cel) | join(\"; \"))\")
  end),
  \"\",
  \"_Regras em \`hooks/eval-rules.md\`. Critério passa no pass^k só se passou nas k execuções. Antes = execuções ok no código sem o PR (referência, não entra no veredito)._\"
" <<<"$res")" || die "falha ao montar o comentário; eval não registrada" "comentário não montado"

# O PR pode ter mudado durante os julgamentos: aí o resultado seria de um commit que já não é o do PR.
now="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)"
[[ "$now" == "$sha" ]] || die "o PR mudou durante a eval (${sha:0:7} → ${now:0:7}); eval não registrada, rode de novo" "PR mudou durante a eval"
url="$(gh pr comment "$pr_url" --body-file - <<<"$body")" || die "falha ao registrar a eval no PR" "comentário não publicado no PR"
# Título final: "passou" ou "falhou <critérios que falharam>/<total>".
desfecho="$(jq -r '.k as $k | if .passou then "passou" else "falhou \([.criterios[] | select(.ok < $k)] | length)/\(.criterios | length)" end' <<<"$res")"
jq -r '.k as $k | (.criterios[] | "\(if .ok == $k then "✅" else "❌" end) \(.num). \(.criterio) (antes \(.antes)/\($k), depois \(.ok)/\($k))"), "", "eval \(if .passou then "passou" else "falhou" end)"' <<<"$res" >&2
devolve
echo "$url"
