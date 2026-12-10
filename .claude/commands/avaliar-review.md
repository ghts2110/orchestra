---
description: Avalia o review do Codex num PR, aplica o que procede, responde o que não e devolve ao Codex
argument-hint: "[PR número ou URL — padrão: PR da branch atual]"
---

Avalie o review do Codex no PR `$ARGUMENTS` (se vazio, o PR da branch atual: `gh pr view --json url -q .url`). Sem perguntar nada, salvo decisão de escopo genuína.

1. **Busque os comentários:** `hooks/codex-review-threads.sh <pr>` (JSON com `id`, `path`, `line`, `body` de cada comentário inline). Se o review ainda não saiu, aguarde o arquivo `.ready` em `${TMPDIR:-/tmp}/orchestra-codex-review/` (1ª linha `ok`/`erro`).
2. **Decida por comentário**, lendo o código em `path:line` e a issue do PR. Não aceite nada cegamente: confirme que o problema é real antes de concordar.
3. **Concorda:** implemente a correção. **Discorda:** responda no thread com a justificativa: `hooks/codex-review-reply.sh <pr> <id> "<justificativa>"`.
4. **Push:** rode os testes relevantes, faça commit (`/ci`) e `git push` na branch do PR. Para os comentários aplicados, responda no thread dizendo o que mudou (commit curto).
5. **Devolva ao Codex:** `hooks/codex-review-on-pr.sh <pr_url>` (dispara novo review do Codex sobre o PR atualizado).

Ao final, reporte uma linha por comentário: aplicado (o quê) ou discordado (por quê).
