# orchestra

Uma ferramenta para fazer várias IAs trabalharem juntas numa mesma tarefa.

Você pede uma coisa e o fluxo roda sozinho:

1. **Planejamento:** um modelo mais forte (Opus) quebra o pedido em tarefas.
2. **Execução:** as tarefas simples vão para um modelo leve (Haiku) e as difíceis para um intermediário (Sonnet).
3. **Revisão:** outra IA (Codex) revisa tudo o que foi implementado e sugere mudanças.
4. **Consenso:** os agentes discutem as sugestões, com um número limitado de rodadas, até concordarem.
5. **Entrega:** você recebe o resultado final.

## Review automático do Codex

Ao abrir um PR com `gh pr create`, o hook `hooks/codex-review-on-pr.sh` aciona o Codex. Vem **desligado**; só vale onde for habilitado:

- por repositório: `git config orchestra.codexReview true`
- global (todos os repositórios): `git config --global orchestra.codexReview true`
- sobrescreve os dois: `ORCHESTRA_CODEX_REVIEW=1` (liga) ou `=0` (desliga). Precisa estar no ambiente do Claude Code (ex.: `env` do `settings.json`), não só num `export` do shell

Desligar num repositório: `git config orchestra.codexReview false`. O `--unset` só remove a config local e volta a herdar a global (que, se estiver `true`, mantém ligado).

Para usar em outro repositório sem copiar o hook, registre-o uma vez no `~/.claude/settings.json`, apontando para o caminho deste clone:

```json
{"hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/caminho/para/orchestra/hooks/codex-review-on-pr.sh"}]}]}}
```

O uso manual (`codex-review-on-pr.sh <url do PR>`, usado pelo `/avaliar-review`) é um pedido explícito e ignora o gate.

No próprio orchestra o hook já está registrado em `.claude/settings.json`; não registre também no global, senão ele roda duas vezes.

Sem `codex` ou `jq` no PATH, o PR abre normalmente.

## Status

Ideia inicial, ainda sem código.
