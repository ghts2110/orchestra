# Roteamento de modelo

Regra única de qual modelo (Haiku, Sonnet ou Opus) faz cada trabalho e de quando subir de modelo. Vale para todos os comandos e agentes do orchestra: em vez de cada um decidir por conta própria, consulte esta página.

O padrão é o **menor modelo que dá conta**. Opus não é o padrão global: é o modelo de quem planeja e decide.

## Papéis

| Modelo | Faz | Não faz |
|---|---|---|
| **Opus** | Planeja, quebra o pedido em tarefas, decide entre alternativas, arbitra discordância entre agentes, revisa o resultado final. | Implementar tarefa que já tem plano. |
| **Sonnet** | Implementa tarefa com plano pronto: escreve código, ajusta testes, aplica apontamento de review procedente. | Decidir escopo ou arquitetura. |
| **Haiku** | Tarefa fechada e sem decisão: renomear, formatar, mover arquivo, aplicar uma mudança mecânica já descrita, coletar informação (listar, contar, extrair). | Qualquer coisa em que o resultado depende de julgamento. |

## Critérios para escolher

Aplique na ordem; o primeiro que casar define o modelo. Os números são ponto de partida e podem ser ajustados aqui, num lugar só. Quem planeja (Opus) estima arquivos e linhas ao quebrar o pedido; se o diff real passar do estimado e cruzar um limite, a tarefa sobe de nível; só não conta como tentativa a troca feita com o trabalho ainda em andamento. Entrega já feita acima do limite conta como falha da tentativa usada, e só escala se ainda houver tentativa disponível.

1. **Há decisão a tomar** (escopo ambíguo, mais de uma abordagem, plano a montar, conflito entre agentes): **Opus**.
2. **Já falhou antes**: a mesma tarefa falhou numa tentativa anterior (ver "Subir de modelo após falha"), ou o PR/issue já teve review procedente devolvido na área: **Sonnet** no mínimo, nunca Haiku.
3. **Toca área com eval guardada**: algum `evals/pr-<n>.json` é apontado como relacionado aos arquivos alterados pelos mesmos critérios da regressão: mesmos arquivos ou áreas, mesma funcionalidade ou dependências diretas (`hooks/eval-rules.md`, ver "Regressão" no README). Como ainda não há diff, o planejador aplica esses critérios aos arquivos e áreas previstos no plano: **Sonnet** no mínimo, nunca Haiku. Esses arquivos têm critérios que já foram cobrados, e uma falha custa uma rodada inteira.
4. **Diff estimado acima de 3 arquivos ou acima de 100 linhas alteradas**: **Sonnet** no mínimo.
5. **Tarefa fechada**: o enunciado já diz o arquivo e a mudança a fazer, em até 3 arquivos e 100 linhas, e nenhum dos critérios acima casou: **Haiku**.
6. **Qualquer outro caso de implementação**: **Sonnet**.

Na dúvida entre dois níveis, escolha o maior.

## Subir de modelo após falha

Falha é: teste que não passa, critério de eval que falha, ou apontamento de review procedente devolvido. "Resultado que foge do que a tarefa pedia" também conta, mas só quem julga é o Opus (ao revisar) ou um teste/eval; o próprio modelo que implementou não se declara falho nem correto.

| Quem falhou | Próxima tentativa |
|---|---|
| Haiku | Sonnet |
| Sonnet | Opus |
| Opus | Para e pergunta ao usuário |

A tentativa seguinte leva o que a anterior produziu e o motivo da falha (saída do teste, critério que falhou); não recomeça do zero às cegas. Quando o Opus entra depois de uma falha, ele diagnostica e corrige (ou replaneja, se o plano era o problema): esta é a exceção à regra de que o Opus não implementa.

## Teto de tentativas

No máximo **2 tentativas por tarefa**, somando todos os modelos: a primeira no modelo escolhido pelos critérios e, se falhar, uma no modelo acima da tabela. Se a segunda também falhar, a tarefa para e é devolvida ao usuário com o que foi tentado, o modelo de cada tentativa e o motivo de cada falha. Não há terceira tentativa automática, nem repetir no mesmo modelo.

Por isso, na prática, só duas linhas da tabela se usam por tarefa: Haiku seguido de Sonnet, ou Sonnet seguido de Opus. A linha "Opus, para e pergunta" vale quando o Opus foi a primeira tentativa: aí há uma só tentativa antes de parar.

## Relação com o modelo do Codex

Esta página trata dos modelos da Anthropic que planejam e implementam. O modelo do Codex, que revisa e avalia, é outro ajuste, fixo em `hooks/codex-model.sh` (ver "Modelo do Codex" no README).
