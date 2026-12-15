#!/usr/bin/env bash
# Marca um pane do tmux como agente do Codex no hive (usado pelo review e pela eval).
#
# Uso: hive-mark.sh <pane> <pane_de> <papel> <titulo>
#
# Grava @ia, @papel, @de, @status (trabalhando), @titulo, @modelo, @topico_velho e,
# por último, @conversa (o hive lê o agente ao listar o pane, então @ia vem antes).
# @topico_velho guarda o título atual do pane, senão o título padrão esconde o @titulo.
# O número de @conversa é reservado em @proxima da sessão de <pane_de>; o lock (mkdir)
# evita dois agentes com o mesmo número. No fim grava @hive_ok (libera quem espera a marcação).
# Código de saída: 0 = marcado, 1 = lock ocupado (pane fica fora do hive).

set -uo pipefail
pane="${1:?uso: hive-mark.sh <pane> <pane_de> <papel> <titulo>}" de="${2:?}" papel="${3:?}" titulo="${4:?}"
dir="${TMPDIR:-/tmp}/orchestra-codex-review"
mkdir -p "$dir"
modelo="$(sed -n 's/^model[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' "${CODEX_HOME:-$HOME/.codex}/config.toml" 2>/dev/null | head -n1)"

lock="$dir/proxima.lock"; got=
for _ in $(seq 50); do mkdir "$lock" 2>/dev/null && { got=1; break; }; sleep 0.1; done
st=0
if [[ -n "$got" ]]; then
  n="$(tmux show -qv -t "$de" @proxima 2>/dev/null)"; tmux set -q -t "$de" @proxima $((${n:-1}+1)) 2>/dev/null
  rmdir "$lock" 2>/dev/null
  tmux set -p -t "$pane" @ia codex \; \
    set -p -t "$pane" @papel "$papel" \; \
    set -p -t "$pane" @de "$de" \; \
    set -p -t "$pane" @status trabalhando \; \
    set -p -t "$pane" @titulo "$titulo" \; \
    set -p -t "$pane" @modelo "${modelo:-codex}" \; \
    set -p -t "$pane" @topico_velho "$(tmux display -p -t "$pane" '#{pane_title}')" \; \
    set -p -t "$pane" @conversa "${n:-1}" 2>/dev/null
else
  echo "não consegui reservar @conversa (lock ocupado); pane $pane fica fora do hive" >&2; st=1
fi
tmux set -p -t "$pane" @hive_ok 1 2>/dev/null
exit "$st"
