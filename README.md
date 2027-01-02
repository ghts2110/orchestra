# orchestra

Uma ferramenta para fazer várias IAs trabalharem juntas numa mesma tarefa.

Você pede uma coisa e o fluxo roda sozinho:

1. **Planejamento:** um modelo mais forte (Opus) quebra o pedido em tarefas.
2. **Execução:** um único escritor, o Sonnet, implementa as tarefas uma por vez e devolve só um resumo; o Opus não edita código: se o Sonnet falhar, o Opus orienta a 2ª tentativa, e se falhar de novo o fluxo espera você.
3. **Revisão:** outra IA (Codex) revisa tudo o que foi implementado e sugere mudanças.
4. **Consenso:** os agentes discutem as sugestões, com um número limitado de rodadas, até concordarem.
5. **Entrega:** você recebe o resultado final.

Qual modelo faz o quê, a regra do único escritor e o teto de 2 tentativas do Sonnet por tarefa estão em [`docs/roteamento-de-modelo.md`](docs/roteamento-de-modelo.md).

## Planejamento (`/planejar`)

`/planejar <issue>` roda um agente Opus que lê a issue e o código, quebra o trabalho em tarefas, estima arquivos e linhas de cada uma, escolhe o modelo (Sonnet para implementar, Opus onde há decisão) pelos critérios de [`docs/roteamento-de-modelo.md`](docs/roteamento-de-modelo.md) e escreve os critérios de aceite. O plano é gravado como comentário na própria issue (marcador `<!-- orchestra:plano -->`; replanejar atualiza o comentário em vez de criar outro). Os critérios de aceite são a base da eval pass^k do PR. O comando é instalado nos outros repositórios por `hooks/install-commands.sh`, como o `/avaliar-review`.

`/implementar <issue>` (`.claude/commands/implementar.md`, instalado por `hooks/install-commands.sh`) é o ponto de entrada da execução e basta por si só: com o plano gravado na issue, dispara um subagente Sonnet por tarefa, uma por vez, e o Opus nunca edita código: após a 1ª falha só orienta a 2ª tentativa do Sonnet, e na 2ª falha o fluxo espera o usuário (`docs/roteamento-de-modelo.md`). Tarefa marcada Opus (decisão) o Opus só decide; a implementação vira tarefa Sonnet. Correção de review e de eval também passa por ele: o `/avaliar-review` nunca edita código de um PR em que alguma issue tem plano, cada correção vira tarefa nova no `/implementar`. A garantia do único escritor é do `/implementar` e vale para qualquer caminho que o chame. **Limite:** o `/go` global (`~/.claude/commands/go.md`) não é versionado neste repo nem instalado pelo `hooks/install-commands.sh`; é um atalho opcional, fora da garantia, e uma cópia antiga dele pode implementar sem chamar o `/implementar`. Para ter a garantia, chame `/implementar <issue>` direto (ou confira que o seu `/go` o chama).

## Review automático do Codex

Ao abrir um PR com `gh pr create`, o hook `hooks/codex-review-on-pr.sh` aciona o Codex para revisar. Vem **ligado**: vale em todo repositório onde o hook estiver registrado (ver "Usar em outros repositórios"), e você desliga onde não quiser.

### Modelo do Codex

O review e a eval usam modelo e esforço de raciocínio fixos, definidos em `hooks/codex-model.sh` (padrão `gpt-6.2-sol` em `medium`: perto do `gpt-6.3-astra` por um quinto do preço por token), para custo e qualidade não variarem com o padrão do CLI. Para trocar, edite os padrões do arquivo ou defina `ORCHESTRA_CODEX_MODEL` e `ORCHESTRA_CODEX_EFFORT` no ambiente.

Medição (issue #45): `gpt-6.2-sol` e `gpt-6-luna` em low, medium e high, em 3 PRs já revisados (review) e 2 evals guardadas, 3 execuções cada (eval). O `gpt-6.3-astra` ficou de fora: custa mais por token que os dois.

| Modelo / esforço | Tokens no review (3 PRs) | Apontamentos | Eval: estável nas 3 execuções? |
|---|---|---|---|
| sol low | 81 mil | 9 | não (critério oscilou entre passou e falhou) |
| **sol medium** | 109 mil | 11 | sim |
| sol high | 139 mil | 12 | sim, mas 27% mais tokens que o medium |
| luna low | 68 mil | 3 | não (falhou critérios sem evidência) |
| luna medium | 84 mil | 2 | sim, mas aprova tudo |
| luna high | 84 mil | 1 | sim, mas aprova tudo |

O luna gasta quase tantos tokens quanto o sol e acha muito menos; na eval aprovou critérios que o sol reprova com motivo verificável. O `sol medium` fica como padrão de review e eval: o `high` só acrescenta um apontamento por mais 27% de tokens, e o `low` perde consistência na eval. Amostra pequena (3 PRs, 2 evals); o julgamento de procedência dos apontamentos foi feito por leitura, não por execução.

A eval reaproveita o `evals/pr-<n>.json` já guardado: não cria critérios novos e, ao reavaliar, só reexecuta os que falharam (ver "Reaproveitar a eval guardada" em `hooks/eval-rules.md`).

### Comandos

**Desligar só neste repositório** (rode dentro dele):

```bash
git config orchestra.codexReview false
```

**Desligar em todos os repositórios:**

```bash
git config --global orchestra.codexReview false
```

**Forçar por cima de qualquer config** (no ambiente do Claude Code, ex.: `env` do settings.json): `ORCHESTRA_CODEX_REVIEW=0` ou `=1`. Para disparar a mão num PR já aberto:

```bash
hooks/codex-review-on-pr.sh https://github.com/<dono>/<repo>/pull/<n>   # manual, ignora a flag
```

`git config --unset orchestra.codexReview` remove a config local e volta a herdar a global (ou o padrão, ligado).

Precedência: `ORCHESTRA_CODEX_REVIEW` > config local do repositório > config global > ligado. A config local só vale se o diretório da sessão for o repositório do PR; senão, só a global.

### Usar em outros repositórios

Sem copiar o hook: mantenha **um** clone do orchestra na `main` e registre o hook uma vez no `~/.claude/settings.json`, com o caminho absoluto do clone:

```json
{"hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/caminho/para/orchestra/hooks/codex-review-on-pr.sh"}]}]}}
```

Pronto: todo PR aberto com `gh pr create` em qualquer repositório passa pelo review (desligue onde não quiser, como acima). Para ter o `/avaliar-review`, o `/planejar` e o `/implementar` nos outros projetos, rode `hooks/install-commands.sh` no clone: ele cria em `~/.claude/commands/` um symlink para cada comando de `.claude/commands/` (o repositório é a única fonte de verdade; um arquivo comum com o mesmo nome vira `.bak`). Atualizar o clone (`git pull`) atualiza o comando em todos os repositórios; rode o script de novo ao adicionar um comando (instalações anteriores ao `/implementar` precisam disso para tê-lo). Comandos globais que não estão em `.claude/commands/` do repositório não são tocados: a fonte única vale só para os que estão lá.

No próprio orchestra o hook já está registrado em `.claude/settings.json`; não registre também no global, senão ele roda duas vezes. Sem `codex` ou `jq` no PATH, o PR abre normalmente.

### Aparecer no hive

Dentro do tmux, o review roda numa janela própria (o terminal do Claude não é dividido) e o pane do Codex nasce marcado para o hive (`@ia`, `@papel revisa`, `@de`, `@titulo`, `@modelo`, `@topico_velho` e, por último, `@conversa`, reservado em `@proxima`). A sessão do Claude que pediu o review é marcada com `@papel executa`. O `@status` do pane é `trabalhando` durante o review e `pronto` ao terminar (sucesso ou erro).

A eval pass^k também aparece no hive (dentro do tmux): ganha uma janela própria, marcada com `@papel avalia` e `@de` apontando para o pane que a disparou (a sessão do Claude ou o revisor), que mostra a saída da eval. O `@titulo` acompanha o andamento (`Eval PR #20 · extraindo critérios`, `Eval PR #20 · 3 critérios · 4/6 execuções`) e termina em `passou`, `falhou 1/3` (critérios que falharam) ou `falhou: <motivo>` se der erro. O `@status` vai de `trabalhando` para `pronto` no fim, em qualquer caso. Fora do tmux, roda sem marcação. A marcação comum aos dois fica em `hooks/hive-mark.sh`.

### Fluxo

```mermaid
flowchart TD
    A[Claude abre o PR<br/>gh pr create] --> B{Review desligado?<br/>env > config local > global}
    B -- sim --> Z[PR segue normal,<br/>Codex não é acionado]
    B -- não --> C{codex e jq<br/>no PATH?}
    C -- não --> Z
    C -- sim --> D[Hook coleta descrição,<br/>issue, diff e comentários]
    D --> E[Codex revisa<br/>somente leitura, sem rede]
    E --> F[Review publicado no PR<br/>com comentários inline]
    F --> G[codex-review-wait avisa<br/>o Claude quando sai]
    G --> H[Claude roda /avaliar-review]
    H --> I{Cada comentário<br/>procede?}
    I -- sim --> J["Corrige (com plano, via /implementar),<br/>commit e push, responde no thread"]
    I -- não --> K[Responde no thread<br/>com a justificativa]
    J --> L{Rodada < máximo<br/>e houve mudança?}
    K --> L
    L -- sim --> M[Devolve o PR ao Codex<br/>nova rodada]
    M --> E
    L -- não --> O{Rodar eval pass^k?}
    O -- não --> N[Fim do ciclo]
    O -- sim --> P[Codex julga os critérios k vezes,<br/>resultado comentado no PR]
    P --> N
```

O máximo de rodadas é 2 por padrão (`ORCHESTRA_MAX_ROUNDS`). O ciclo também para se o Codex não apontar nada ou se o Claude só discordar (sem mudança, não há o que re-revisar). Os comentários do Codex são sugestões: nenhum é obrigatório.

### Eval pass^k (opcional)

Quando o ciclo de review termina, o `/avaliar-review` pergunta se você quer rodar a eval pass^k do Codex. Só roda se responder que sim; senão o ciclo termina como antes. Para rodar à mão:

```bash
hooks/codex-eval.sh https://github.com/<dono>/<repo>/pull/<n>
```

O Codex extrai os critérios da issue vinculada (ou da descrição do PR), julga cada um em k execuções independentes no código do PR e em outras k no código antes dele (merge-base com a base), e o resultado vira um comentário no PR com as duas colunas. Reavaliar o mesmo PR edita o comentário de eval anterior do mesmo usuário do `gh` (o mais recente, se houver vários; se foi apagado, ou se o anterior é de outro usuário, cria um novo) em vez de criar outro. O antes é só referência: o veredito é do depois. Um critério só passa se passou nas k; a eval só passa se todos passam. As regras ficam em `hooks/eval-rules.md` (edite para mudar o julgamento) e o k em `ORCHESTRA_EVAL_K` (padrão 3). No `/avaliar-review`, a pergunta da eval deixa escolher 3 ou 5 execuções (ou não rodar) e recomenda uma conforme o PR.

**Regressão:** os critérios de cada eval (passando ou não) ficam em `evals/pr-<n>.json` (o script grava; faça commit e push). Nas próximas evals, o Codex escolhe as evals guardadas relacionadas ao que o PR mexe (mesmos arquivos/áreas, mesma funcionalidade, dependências diretas) e elas são julgadas nas mesmas execuções. O comentário ganha a seção "Regressão", com o resumo no topo (nenhuma regressão ou N evals quebraram); só detalha o que quebrou, em que ponto e que mudança do PR causou. Eval que já falhava antes do PR não conta, e a regressão não muda o veredito da eval do PR.

## Status

Em andamento: o ciclo de review Claude ↔ Codex nos PRs já funciona; o planejamento (item 1) é o `/planejar`; a execução por modelos (item 2) já roda no `/implementar` a partir do plano, mas ainda sem medição em issues reais.
