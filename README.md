# orchestra

Uma ferramenta para fazer várias IAs trabalharem juntas numa mesma tarefa.

Você pede uma coisa e o fluxo roda sozinho:

1. **Planejamento:** um modelo mais forte (Opus) quebra o pedido em tarefas.
2. **Execução:** as tarefas simples vão para um modelo leve (Haiku) e as difíceis para um intermediário (Sonnet).
3. **Revisão:** outra IA (Codex) revisa tudo o que foi implementado e sugere mudanças.
4. **Consenso:** os agentes discutem as sugestões, com um número limitado de rodadas, até concordarem.
5. **Entrega:** você recebe o resultado final.

## Review automático do Codex

Ao abrir um PR com `gh pr create`, o hook `hooks/codex-review-on-pr.sh` aciona o Codex para revisar. Vem **desligado**: só vale onde você ligar.

### Comandos

**Ligar só neste repositório** (rode dentro dele):

```bash
git config orchestra.codexReview true
```

**Ligar em todos os repositórios:**

```bash
git config --global orchestra.codexReview true
```

**Ligar mesmo sem estar habilitado** (por cima de qualquer config), ou disparar a mão num PR já aberto:

```bash
ORCHESTRA_CODEX_REVIEW=1                                   # no ambiente do Claude Code (ex.: `env` do settings.json)
hooks/codex-review-on-pr.sh https://github.com/<dono>/<repo>/pull/<n>   # manual, ignora a flag
```

**Desligar:**

```bash
git config orchestra.codexReview false   # neste repositório (vence o global)
ORCHESTRA_CODEX_REVIEW=0                 # por cima de tudo
```

`git config --unset orchestra.codexReview` só remove a config local e volta a herdar a global (que, se for `true`, mantém ligado).

Precedência: `ORCHESTRA_CODEX_REVIEW` > config local do repositório > config global > desligado. A config local só vale se o diretório da sessão for o repositório do PR; senão, só a global.

### Usar em outros repositórios

Sem copiar o hook: mantenha **um** clone do orchestra na `main` e registre o hook uma vez no `~/.claude/settings.json`, com o caminho absoluto do clone:

```json
{"hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/caminho/para/orchestra/hooks/codex-review-on-pr.sh"}]}]}}
```

Depois é só ligar a flag em cada repositório (ou a global). Para ter o `/avaliar-review` nos outros projetos, copie `.claude/commands/avaliar-review.md` para `~/.claude/commands/`.

No próprio orchestra o hook já está registrado em `.claude/settings.json`; não registre também no global, senão ele roda duas vezes. Sem `codex` ou `jq` no PATH, o PR abre normalmente.

### Aparecer no hive

Dentro do tmux, o review roda numa janela própria (o terminal do Claude não é dividido) e o pane do Codex nasce marcado para o hive (`@ia`, `@papel revisa`, `@de`, `@titulo`, `@modelo`, `@topico_velho` e, por último, `@conversa`, reservado em `@proxima`). A sessão do Claude que pediu o review é marcada com `@papel executa`. O `@status` do pane é `trabalhando` durante o review e `pronto` ao terminar (sucesso ou erro).

### Fluxo

```mermaid
flowchart TD
    A[Claude abre o PR<br/>gh pr create] --> B{Review ligado?<br/>env > config local > global}
    B -- não / sem config --> Z[PR segue normal,<br/>Codex não é acionado]
    B -- sim --> C{codex e jq<br/>no PATH?}
    C -- não --> Z
    C -- sim --> D[Hook coleta descrição,<br/>issue, diff e comentários]
    D --> E[Codex revisa<br/>somente leitura, sem rede]
    E --> F[Review publicado no PR<br/>com comentários inline]
    F --> G[codex-review-wait avisa<br/>o Claude quando sai]
    G --> H[Claude roda /avaliar-review]
    H --> I{Cada comentário<br/>procede?}
    I -- sim --> J[Corrige, commit e push,<br/>responde no thread]
    I -- não --> K[Responde no thread<br/>com a justificativa]
    J --> L{Rodada < máximo<br/>e houve mudança?}
    K --> L
    L -- sim --> M[Devolve o PR ao Codex<br/>nova rodada]
    M --> E
    L -- não --> N[Fim do ciclo]
```

O máximo de rodadas é 2 por padrão (`ORCHESTRA_MAX_ROUNDS`). O ciclo também para se o Codex não apontar nada ou se o Claude só discordar (sem mudança, não há o que re-revisar). Os comentários do Codex são sugestões: nenhum é obrigatório.

## Status

Em andamento: o ciclo de review Claude ↔ Codex nos PRs já funciona; planejamento e execução por modelos (itens 1 e 2 acima) ainda não foram implementados.
