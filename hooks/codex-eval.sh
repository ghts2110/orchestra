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
# 4. Regressão (issue #22): as evals guardadas em evals/ (um JSON por eval) que o Codex
#    julga relacionadas ao que o PR mexe entram nas mesmas execuções; o comentário traz
#    uma seção própria dizendo se alguma quebrou. Eval que já falhava antes não conta.
#    Os critérios dela (e o resultado da última eval) são gravados em evals/pr-<n>.json (commitar); na próxima eval do PR, esse arquivo é reaproveitado e só os critérios que falharam rodam de novo.
# O resultado é registrado como comentário no PR e a URL dele vai pro stdout. Reavaliar o mesmo PR
# edita o comentário de eval anterior (o mais recente, se houver vários) em vez de criar outro.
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
source "$here/codex-model.sh"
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
[[ -z "$(git status --porcelain)" ]] || die "há alterações locais não commitadas: o Codex julgaria código fora do PR. Faça commit/push ou stash antes (se for o evals/pr-<n>.json gravado pela eval anterior, commite e dê push dele)" "alterações locais não commitadas"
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
  (cd "${4:-.}" && codex -m "$codex_model" -c "model_reasoning_effort=\"$codex_effort\"" -a never -s read-only exec --output-schema "$1" -o "$2" "$3" </dev/null >"$2.log" 2>&1) && jq -e . "$2" >/dev/null 2>&1
}

# 1. Critérios. Eval guardada deste PR (evals/pr-<n>.json no checkout) = reaproveita os critérios, sem o Codex
# criar outros, e só reexecuta os que não passaram na última vez (campo `ultima`). Sem ela, o Codex extrai
# (uma vez, para todas as execuções julgarem a mesma lista).
crit="$base-criterios.json"
guard="$root/evals/pr-$pr_num.json"
ultima='{"k": 0, "criterios": [], "ok": [], "antes": []}'
if [[ -f "$guard" ]]; then
  jq -e '(.criterios | type == "array" and length > 0 and all(.[]; type == "string"))' "$guard" >/dev/null 2>&1 \
    || die "evals/pr-$pr_num.json inválida: precisa de 'criterios' (lista de textos, não vazia)" "evals/pr-$pr_num.json inválida"
  jq '{criterios}' "$guard" >"$crit"
  # `ultima` casa com os critérios pelo texto (não pela posição): critério editado, inserido ou reordenado roda de novo.
  ultima="$(jq -ce '(.ultima // {}) as $u | {k: ($u.k // 0), criterios: ($u.criterios // []), ok: ($u.ok // []), antes: ($u.antes // [])}
    | select((.k | type == "number") and (.criterios | type == "array") and (.ok | type == "array" and all(.[]; type == "number")) and (.antes | type == "array"))' "$guard" 2>/dev/null)" \
    || die "evals/pr-$pr_num.json inválida: 'ultima' malformada" "evals/pr-$pr_num.json inválida"
fi
# Plano vigente: último comentário de cada issue vinculada cujo corpo começa com `<!-- orchestra:plano -->`, lido pelo gh
# UMA vez para $base-plano.md (dado estruturado, sem separar comentários no texto do contexto). O `plano_sha` sai desse
# mesmo arquivo e é dele que o Codex extrai, então sha e critérios nunca divergem. Sha diferente do guardado (plano novo,
# alterado ou removido) = o Codex extrai de novo; `ultima` casa pelo texto, então critério igual mantém o resultado.
plano_file="$base-plano.md"
: >"$plano_file"
issues_pr="$(gh pr view "$pr_url" --json closingIssuesReferences -q '.closingIssuesReferences[].url')" \
  || die "falha ao listar as issues vinculadas ao PR para ler o plano" "issues vinculadas não listadas"
for n in $issues_pr; do
  plano_n="$(gh issue view "$n" --json comments -q '[.comments[] | select(.body | startswith("<!-- orchestra:plano -->"))] | last | .body // empty')" \
    || die "falha ao ler o plano da issue $n" "plano da issue não lido"
  [[ -z "$plano_n" ]] || printf -- '---- PLANO %s ----\n%s\n' "$n" "$plano_n" >>"$plano_file"
done
plano_sha=
[[ ! -s "$plano_file" ]] || plano_sha="$(shasum -a 256 <"$plano_file" | cut -c1-64)"
reextrair=
if [[ -f "$guard" ]]; then
  if [[ "$plano_sha" == "$(jq -r '.plano_sha // ""' "$guard")" ]]; then
    echo "Reaproveitando os critérios de evals/pr-$pr_num.json." >&2
  else
    reextrair=1; echo "Plano da issue novo, alterado ou removido desde evals/pr-$pr_num.json: o Codex extrai os critérios de novo." >&2
  fi
fi
if [[ -f "$guard" && -z "$reextrair" ]]; then
  :
else
  echo "Codex extraindo os critérios do PR $pr_num..." >&2
  titulo "extraindo critérios"
  # Em background + wait: com o trap de sinais, um comando em primeiro plano adiaria o SIGTERM até o Codex acabar.
  codex_json "$here/eval-criteria-schema.json" "$crit" "Leia as regras da eval em $rules e o contexto do PR $pr_url em $ctx (não rode gh nem acesse a rede). Se $plano_file não estiver vazio, ele é o plano vigente da issue: os critérios são os itens da seção 'Critérios de aceite' dele, copiados literalmente, e os comentários de plano que aparecerem no contexto são ignorados. Extraia os critérios conforme a seção 'Critérios' das regras. Responda só no formato JSON pedido, com os critérios em pt-br. Não altere arquivos." &
  pids=($!); wait "${pids[0]}"; st=$?; pids=(); (( st == 0 )) \
    || { tail -n 20 "$crit.log" >&2; die "Codex falhou ao extrair os critérios" "critérios não extraídos"; }
fi
ntot="$(jq '.criterios | length' "$crit")"
(( ntot > 0 )) || die "nenhum critério encontrado na issue/PR; eval não registrada" "nenhum critério na issue/PR"
# Pendentes: sem resultado da última vez (ou com k diferente) ou que não passaram no pass^k. Os que já passaram não rodam de novo.
pend_idx="$(jq -c --argjson u "$ultima" --argjson k "$k" '.criterios as $cs | [range(0; $cs | length) as $j | ($u.criterios | index($cs[$j])) as $i | select($u.k != $k or $i == null or ($u.ok[$i] // -1) < $k) | $j]' "$crit")"
jq --argjson p "$pend_idx" '{criterios: [.criterios[$p[]]]}' "$crit" >"$base-pendentes.json"
n="$(jq '.criterios | length' "$base-pendentes.json")"
reaproveitados=$((ntot - n))
nada=; (( n > 0 )) || { nada=1; titulo "nada a executar (eval guardada sem critério falho)"; }  # eval guardada sem critério falho: nada a executar

# 1b. Evals guardadas relacionadas ao que o PR mexe (regressão). Sem evals guardadas, a seção diz que não havia.
git diff --name-only "$mb" "$sha" -- . ":!evals" >"$base-arquivos.txt" 2>/dev/null || die "falha ao listar os arquivos do PR" "arquivos do PR não listados"
guardadas="$base-guardadas.json"
# Lidas do merge-base (worktree de antes): o PR não pode remover nem enfraquecer evals pra esconder regressão.
if [[ -z "$nada" ]] && compgen -G "$wt/evals/*.json" >/dev/null; then  # sem nada a executar, não carrega as outras evals
  jq -s --arg own "pr-$pr_num" '[.[] | select(.id != null and .id != $own)]' "$wt"/evals/*.json >"$guardadas" \
    || die "evals/ com JSON inválido" "evals/ inválido"
else
  echo '[]' >"$guardadas"
fi
reg="$base-regressao.json"
if [[ -z "$nada" ]] && (( $(jq length "$guardadas") > 0 )); then
  echo "Codex escolhendo as evals guardadas relacionadas ao PR $pr_num..." >&2
  titulo "escolhendo evals relacionadas"
  rel="$base-relacionadas.json"
  codex_json "$here/eval-relacionadas-schema.json" "$rel" "Leia as evals guardadas em $guardadas (cada uma com id, titulo, arquivos e criterios), a lista de arquivos alterados pelo PR em $base-arquivos.txt e o contexto do PR em $ctx (não rode gh nem acesse a rede). Escolha as evals de funcionalidades relacionadas ao que o PR mexe: mesmos arquivos ou áreas, mesma funcionalidade ou dependências diretas; leia o código do repositório quando precisar. Responda só no formato JSON pedido, com os ids das evals relacionadas (vazio se nenhuma). Não altere arquivos." &
  pids=($!); wait "${pids[0]}"; st=$?; pids=(); (( st == 0 )) \
    || { tail -n 20 "$rel.log" >&2; die "Codex falhou ao escolher as evals relacionadas" "evals relacionadas não escolhidas"; }
  jq -e --slurpfile r "$rel" --slurpfile g "$guardadas" '$r[0].relacionadas - [$g[0][].id] == []' "$guardadas" >/dev/null \
    || die "o Codex devolveu ids de evals que não existem em evals/ ($(jq -c '.relacionadas' "$rel")); eval não registrada" "ids de evals inválidos"
  jq --slurpfile r "$rel" '[.[] | select(.id as $i | $r[0].relacionadas | index($i)) | .id as $id | (.criterios // [])[] | {eval: $id, criterio: .}]' "$guardadas" >"$reg"
else
  echo '[]' >"$reg"
fi
m="$(jq length "$reg")"
nome="$n critério$( ((n == 1)) || echo s)$( ((m == 0)) || echo " + $m de regressão")"
todos="$base-todos.json"  # critérios do PR seguidos dos de regressão: as mesmas execuções julgam tudo
jq --slurpfile r "$reg" '{criterios: (.criterios + [$r[0][].criterio])}' "$base-pendentes.json" >"$todos"
lista="$(jq -r --slurpfile r "$reg" '[.criterios[] | gsub("\\s*\n\\s*"; " ")] as $p | ([$p[] | {t: .}] + [$r[0][] | {t: "[regressão — eval \(.eval)] \(.criterio | gsub("\\s*\n\\s*"; " "))"}]) | to_entries[] | "\(.key + 1). \(.value.t)"' "$base-pendentes.json")"

if [[ -z "$nada" ]]; then
# 2. k julgamentos independentes do depois e k do antes, todos em paralelo.
echo "Codex julgando $n critério(s) (+ $m de regressão) em $k execuções, antes e depois da implementação..." >&2
titulo "$nome · 0/$((2 * k)) execuções"
fim="Julgue cada critério abaixo e responda só no formato JSON pedido: um item em 'resultados' por critério, com 'criterio' (o número), 'passou' e 'motivo' (pt-br). Apenas avalie: não altere arquivos, não faça commit e não poste nada.

Critérios:
$lista"
reg_instr=
if (( m > 0 )); then
  reg_instr="

Os critérios marcados '[regressão — eval X]' vêm de evals guardadas de funcionalidades próximas ao PR: julgue se o código continua atendendo cada um. Quando não atender, o 'motivo' diz em que ponto quebra e qual mudança do PR (arquivo:linha do diff) causou a quebra."
fi
p_depois="Avalie o PR $pr_url. Leia as regras da eval em $rules (seção 'Julgamento') e o contexto do PR em $ctx (não rode gh nem acesse a rede); leia o código ao redor no repositório quando precisar. $fim$reg_instr"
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
fi

# 3. Agregação: critério não julgado (ou julgado mais de uma vez) numa execução conta como falha nela.
agrega='
  ($c[0].criterios) as $crit |
  [range(0; $crit | length) as $j | ($j + 1) as $num |
    [.[] | [.resultados[] | select(.criterio == $num)] | if length == 1 then .[0]
      elif length == 0 then {passou: false, inval: true, motivo: "não julgado nesta execução"}
      else {passou: false, inval: true, motivo: "julgado \(length) vezes na mesma execução"} end] as $r |
    {num: $num, criterio: $crit[$j], ok: ([$r[] | select(.passou == true)] | length), inval: ([$r[] | select(.inval == true)] | length), fval: ([$r[] | select(.passou != true and .inval != true)] | length), falhas: [$r | to_entries[] | select(.value.passou != true) | "execução \(.key + 1): \(.value.motivo)"]}]'
if [[ -n "$nada" ]]; then
  res="$(jq -n --argjson k "$k" '{k: $k, criterios: [], passou: true, regressao: []}')"
else
res_antes="$(jq -s --slurpfile c "$todos" "$agrega" "${antes[@]}")" \
  && res="$(jq -s --slurpfile c "$todos" --slurpfile r "$reg" --argjson antes "$res_antes" --argjson k "$k" --argjson n "$n" "$agrega"' | [.[] | .antes = $antes[.num - 1].ok] as $t
    | {k: $k, criterios: $t[:$n], passou: ($t[:$n] | all(.[]; .ok == $k)),
       regressao: ([range($n; $t | length) as $j | $t[$j] + {eval: $r[0][$j - $n].eval}]
         | (group_by(.eval) | map({key: .[0].eval, value: all(.[]; .antes == $k)}) | from_entries) as $int
         | map(. + {integra: $int[.eval]}))}' "${depois[@]}")" \
  || die "falha ao agregar os resultados; eval não registrada" "resultados não agregados"
fi
# Junta os critérios reaproveitados (já passaram na última vez) aos reexecutados, na ordem original.
res="$(jq --argjson u "$ultima" --argjson p "$pend_idx" --argjson k "$k" --slurpfile c "$crit" '
  . as $r | [range(0; $c[0].criterios | length) as $j | ($p | index($j)) as $i
    | if $i != null then ($r.criterios[$i] + {num: ($j + 1)})
      else {num: ($j + 1), criterio: $c[0].criterios[$j], antes: ($u.antes[($u.criterios | index($c[0].criterios[$j]))] // 0), ok: $k, inval: 0, fval: 0, falhas: [], reaproveitado: true} end] as $cs
  | $r + {criterios: $cs, passou: ($cs | all(.[]; .ok == $k))}' <<<"$res")" \
  || die "falha ao juntar os critérios reaproveitados; eval não registrada" "resultados não agregados"

cel='gsub("\\s*\n\\s*"; " ") | gsub("\\|"; "\\|")'
body="$(jq -r --arg sha "${sha:0:7}" --arg mb "${mb:0:7}" "
  .k as \$k |
  ([.criterios[] | select(.ok == \$k)] | length) as \$pass |
  \"🧪 **Eval pass^k do Codex** — \(if .passou then \"passou ✅\" else \"falhou ❌\" end): \(\$pass)/\(.criterios | length) critérios em k=\(\$k) execuções (commit \`\(\$sha)\`; antes = \`\(\$mb)\`, sem o PR).\",
  \"\",
  \"| # | Critério | Antes | Execuções ok | pass^k |\",
  \"|---|---|---|---|---|\",
  (.criterios[] | \"| \(.num) | \(.criterio | $cel) | \(.antes)/\(\$k) | \(.ok)/\(\$k) | \(if .ok == \$k then \"✅\" else \"❌\" end)\(if .reaproveitado then \" ♻️\" else \"\" end) |\"),
  (if .passou then empty else
    \"\", \"**Falhas**\", \"\",
    (.criterios[] | select(.ok < \$k) | \"- **\(.num)** — \(.falhas | map($cel) | join(\"; \"))\")
  end)
" <<<"$res")" || die "falha ao montar o comentário; eval não registrada" "comentário não montado"

# Seção de regressão: resumo no topo; só detalha o que quebrou (eval que já falhava antes não conta).
reg_body="$(jq -r '
  .k as $k | .regressao as $r |
  ($r | map(select(.integra and .fval > 0))) as $quebrou |
  ($r | map(select(.antes < $k and .ok < $k))) as $ja |
  ($r | map(select(.integra and .fval == 0 and .ok < $k))) as $inconc |
  ($r | map(.eval) | unique) as $verif |
  def cel: gsub("\\s*\n\\s*"; " ");
  "", "### Regressão", "",
  (if ($r | length) == 0 then "Não havia evals próximas para verificar."
   elif ($quebrou | length) == 0 and ($inconc | length) > 0 then "**Nenhuma regressão confirmada** — \($inconc | length) critério(s) sem julgamento válido (não julgado ou julgado em duplicidade) em alguma execução; evals verificadas: \($verif | map("`\(.)`") | join(", "))."
   elif ($quebrou | length) == 0 then "**Nenhuma regressão** — evals verificadas: \($verif | map("`\(.)`") | join(", "))."
   else ($quebrou | map(.eval) | unique | length) as $ne | "**\($ne) \(if $ne == 1 then "eval quebrou" else "evals quebraram" end)** (\($quebrou | length) \(if ($quebrou | length) == 1 then "critério" else "critérios" end)); verificadas: \($verif | map("`\(.)`") | join(", "))." end),
  ($quebrou[] | "- `\(.eval)` — \(.criterio | cel) — \(.falhas | map(cel) | join("; "))"),
  (if ($quebrou | length) > 0 and ($ja | length) > 0 then "", "Já falhavam antes do PR (não contam como regressão): \($ja | map("`\(.eval)`: \(.criterio | cel)") | join("; "))." else empty end),
  "",
  "_Regras em `hooks/eval-rules.md`; evals guardadas em `evals/`. Critério passa no pass^k só se passou nas k execuções. Antes = execuções ok no código sem o PR (referência, não entra no veredito do PR; na regressão, falha que já havia antes não conta)._"
' <<<"$res")" || die "falha ao montar a seção de regressão; eval não registrada" "comentário não montado"
if [[ -n "$nada" ]]; then
  reg_body=$'\n### Regressão\n\nNão executada: a eval guardada `evals/pr-'"$pr_num"$'.json` não tem critério falho, então nada rodou de novo.'
fi
body+=$'\n'"$reg_body"
if [[ -n "$nada" ]]; then
  body="🧪 **Eval pass^k do Codex** — nada executado: a eval guardada \`evals/pr-$pr_num.json\` não tem critério falho (resultado da última eval, não deste commit \`${sha:0:7}\`)."$'\n\n'"${body#*$'\n'}"
fi
if (( reaproveitados > 0 )); then
  body+=$'\n\n'"♻️ $reaproveitados de $ntot critério(s) reaproveitado(s) de \`evals/pr-$pr_num.json\`: já tinham passado na última eval e não rodaram de novo (marcados com ♻️ na tabela; Antes/Execuções ok vêm dela)."
fi

# Reavaliação (issue #29): edita o comentário de eval mais recente do próprio usuário em vez de criar outro.
# Sem comentário anterior (ou apagado entre a busca e a edição), cria um novo.
repo_api="${pr_url#https://github.com/}"; repo_api="${repo_api%/pull/*}"
# Só o 404 (comentário apagado) cai em "criar novo"; outra falha da API aborta, pra não duplicar o comentário.
eu="$(gh api user -q .login)" || die "falha ao consultar o usuário do gh; eval não registrada" "usuário do gh não consultado"
lista="$(gh api --paginate "repos/$repo_api/issues/$pr_num/comments")" || die "falha ao listar os comentários do PR; eval não registrada" "comentários não listados"
cid="$(jq -rs --arg eu "$eu" '[.[][] | select(.user.login == $eu and (.body | startswith("🧪 **Eval pass^k do Codex**")))] | last | .id // empty' <<<"$lista")" \
  || die "falha ao ler os comentários do PR; eval não registrada" "comentários não lidos"
[[ -z "$nada" ]] || cid=  # nada rodou: comentário novo, o relatório anterior (com a regressão) fica como está
# O PR pode ter mudado durante os julgamentos e a busca do comentário: aí o resultado seria de um commit que já não é o do PR.
now="$(gh pr view "$pr_url" --json headRefOid -q .headRefOid 2>/dev/null)"
[[ "$now" == "$sha" ]] || die "o PR mudou durante a eval (${sha:0:7} → ${now:0:7}); eval não registrada, rode de novo" "PR mudou durante a eval"
url=
if [[ -n "$cid" ]]; then
  if ! url="$(jq -n --arg b "$body" '{body: $b}' | gh api -X PATCH "repos/$repo_api/issues/comments/$cid" --input - -q .html_url 2>"$base-patch.err")"; then
    grep -q "(HTTP 404)" "$base-patch.err" || die "falha ao editar o comentário da eval: $(<"$base-patch.err"); eval não registrada" "comentário não editado"
    url=
  fi
fi
[[ -n "$url" ]] || url="$(gh pr comment "$pr_url" --body-file - <<<"$body")" || die "falha ao registrar a eval no PR" "comentário não publicado no PR"
# Título final: "passou" ou "falhou <critérios que falharam>/<total>".
desfecho="$(jq -r '.k as $k | (if .passou then "passou" else "falhou \([.criterios[] | select(.ok < $k)] | length)/\(.criterios | length)" end)
  + ([.regressao[] | select(.integra and .fval > 0)] | if length > 0 then " · \(length) regressão(ões)" else "" end)' <<<"$res")"
jq -r '.k as $k | (.criterios[] | "\(if .ok == $k then "✅" else "❌" end) \(.num). \(.criterio) (antes \(.antes)/\($k), depois \(.ok)/\($k))"), "", "eval \(if .passou then "passou" else "falhou" end)", (.regressao[] | "\(if .integra and .fval > 0 then "❌ regressão" elif .ok < $k then "⚠️ já falhava" else "✅" end): \(.eval) — \(.criterio)")' <<<"$res" >&2
# Guarda os critérios em evals/ (editável, versionado), passando ou não, para as próximas evals de regressão.
if [[ -z "$nada" || -n "$reextrair" ]]; then  # sem nada executado e sem plano novo, a eval guardada já está certa
  mkdir -p "$root/evals" || die "não consegui criar evals/; eval registrada, mas os critérios não foram guardados" "evals/ não criado"
  jq -n --arg id "pr-$pr_num" --arg titulo "$(gh pr view "$pr_url" --json title -q .title 2>/dev/null)" \
    --rawfile arq "$base-arquivos.txt" --slurpfile c "$crit" --argjson res "$res" --arg psha "$plano_sha" \
    '{id: $id, titulo: $titulo, arquivos: ($arq | split("\n") | map(select(length > 0))), criterios: $c[0].criterios,
      plano_sha: $psha, ultima: {k: $res.k, criterios: $c[0].criterios, ok: [$res.criterios[].ok], antes: [$res.criterios[].antes]}}' >"$base-guardar.json" \
    && mv "$base-guardar.json" "$root/evals/pr-$pr_num.json" \
    || die "não consegui gravar evals/pr-$pr_num.json; eval registrada, mas os critérios não foram guardados" "evals/pr-$pr_num.json não gravado"
  echo "evals/pr-$pr_num.json guardada: faça commit e push dela." >&2
fi
devolve
echo "$url"
