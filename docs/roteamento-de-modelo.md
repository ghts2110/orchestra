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

Aplique na ordem; o primeiro que casar define o modelo. Os números são ponto de partida e podem ser ajustados aqui, num lugar só.

1. **Há decisão a tomar** (escopo ambíguo, mais de uma abordagem, plano a montar, conflito entre agentes): **Opus**.
2. **Toca área com eval guardada** (existe `evals/pr-<n>.json` relacionada aos arquivos alterados): **Sonnet** no mínimo, nunca Haiku. Regressão nessa área é detectada, mas custa uma rodada.
3. **Diff estimado acima de 3 arquivos ou acima de 100 linhas alteradas**: **Sonnet** no mínimo.
4. **Tarefa fechada**: o enunciado diz exatamente o que mudar e onde, em até 3 arquivos e 100 linhas, sem lógica nova e sem eval relacionada: **Haiku**.
5. **Qualquer outro caso de implementação**: **Sonnet**.

Na dúvida entre dois níveis, escolha o maior.

## Subir de modelo após falha

Falha é: teste que não passa, critério de eval que falha, apontamento de review procedente que volta, ou resultado que foge do que a tarefa pedia.

| Quem falhou | Próxima tentativa |
|---|---|
| Haiku | Sonnet |
| Sonnet | Opus |
| Opus | Para e pergunta ao usuário |

A tentativa seguinte leva o que a anterior produziu e o motivo da falha (saída do teste, critério que falhou); não recomeça do zero às cegas.

## Teto de tentativas

No máximo **2 tentativas por tarefa**, somando todos os modelos: a primeira no modelo escolhido pelos critérios e, se falhar, uma no modelo acima. Se a segunda também falhar, a tarefa para e é devolvida ao usuário com o que foi tentado, o modelo de cada tentativa e o motivo de cada falha. Não há terceira tentativa automática, nem repetir no mesmo modelo.

Uma tarefa que começa direto em Opus (critério 1) tem só uma tentativa antes de parar, já que não há modelo acima.

## Relação com o modelo do Codex

Esta página trata dos modelos da Anthropic que planejam e implementam. O modelo do Codex, que revisa e avalia, é outro ajuste, fixo em `hooks/codex-model.sh` (ver "Modelo do Codex" no README).
