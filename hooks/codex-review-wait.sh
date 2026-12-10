#!/usr/bin/env bash
# Espera o review do Codex de UMA execução específica terminar, sem gastar tokens.
# Pensado pra rodar em background pelo Claude (Bash run_in_background): ao sair,
# o Claude é reacionado com a saída daqui.
#
# Uso: codex-review-wait.sh <pr_url> <stamp> [timeout-em-segundos, padrão 1800]
# Saída: conteúdo do .ready (1ª linha "ok <stamp>"/"erro <stamp>", 2ª a URL do review ou o motivo).
# Código de saída: 0 = review publicado, 1 = erro no review, 2 = tempo esgotado.

set -uo pipefail
pr_url="${1:?uso: codex-review-wait.sh <pr_url> <stamp> [timeout]}" stamp="${2:?}" timeout="${3:-1800}"
pr_num="${pr_url##*/}"
repo="${pr_url#https://github.com/}"; repo="${repo%/pull/*}"
ready="${TMPDIR:-/tmp}/orchestra-codex-review/${repo//\//_}-pr-$pr_num-$stamp.ready"

end=$((SECONDS + timeout))
while [[ ! -s "$ready" ]]; do
  (( SECONDS < end )) || { echo "tempo esgotado esperando o review do Codex ($ready)"; exit 2; }
  sleep 5
done
cat "$ready"
[[ "$(head -n1 "$ready")" == ok\ * ]]
