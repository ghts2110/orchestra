# orquestra

Uma ferramenta para fazer várias IAs trabalharem juntas numa mesma tarefa.

Você pede uma coisa e o fluxo roda sozinho:

1. **Planejamento:** um modelo mais forte (Opus) quebra o pedido em tarefas.
2. **Execução:** as tarefas simples vão para um modelo leve (Haiku) e as difíceis para um intermediário (Sonnet).
3. **Revisão:** outra IA (Codex) revisa tudo o que foi implementado e sugere mudanças.
4. **Consenso:** os agentes discutem as sugestões, com um número limitado de rodadas, até concordarem.
5. **Entrega:** você recebe o resultado final.

## Status

Ideia inicial, ainda sem código.
