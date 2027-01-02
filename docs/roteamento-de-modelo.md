# Roteamento de modelo

Regra única de qual modelo (Haiku, Sonnet ou Opus) faz cada trabalho e de quando subir de modelo. Vale para todos os comandos e agentes do orchestra: em vez de cada um decidir por conta própria, consulte esta página.

O padrão é o **menor modelo que dá conta**. Opus não é o padrão global: é o modelo de quem planeja e decide.

## Único escritor

Só um agente escreve código por vez (regra executada por `.claude/commands/implementar.md`). As tarefas do plano são implementadas uma de cada vez, em ordem, cada uma por um subagente **Sonnet** que devolve só um resumo (o que mudou, em quais arquivos, resultado dos testes), sem colar o código de volta. Assim o contexto do Opus não cresce a cada rodada, e não há escrita em paralelo, que gera decisões conflitantes. O Opus só edita código depois que o Sonnet falhou 2 vezes na mesma tarefa (ver "Escalonamento após falha").

## Papéis

| Modelo | Faz | Não faz |
|---|---|---|
| **Opus** | Planeja, quebra o pedido em tarefas, decide entre alternativas, arbitra discordância entre agentes, revisa o resultado final. Edita código só depois de 2 falhas do Sonnet na mesma tarefa. | Implementar tarefa que já tem plano, antes de o Sonnet falhar 2 vezes. |
| **Sonnet** | Único escritor: implementa cada tarefa com plano pronto, uma por vez: escreve código, ajusta testes, aplica apontamento de review procedente. Devolve só um resumo. | Decidir escopo ou arquitetura. Escrever em paralelo com outro agente. |
| **Haiku** | Só leitura, sem decisão: coletar informação (listar, contar, extrair). | Escrever código ou qualquer coisa em que o resultado depende de julgamento. |

## Critérios para escolher

Aplique na ordem; o primeiro que casar define o modelo. Quem planeja (Opus) ainda estima arquivos e linhas de cada tarefa, para ordenar o trabalho e dar para comparar com o diff real.

1. **Há decisão a tomar** (escopo ambíguo, mais de uma abordagem, plano a montar, conflito entre agentes): **Opus**. A decisão é uma tarefa à parte da implementação: o Opus decide, e o que decidiu vira tarefa de implementação do Sonnet.
2. **Qualquer outra implementação** (escrever ou alterar código, testes ou documentação): **Sonnet**, sozinho e uma tarefa por vez. Vale também para tarefa pequena ou mecânica, para haver um único escritor.
3. **Só coletar informação** (listar, contar, extrair, sem editar nada): **Haiku**.

O tamanho do diff, falha anterior e eval guardada na área não mudam o modelo de quem implementa, que é sempre o Sonnet; servem ao planejador para ordenar as tarefas e reforçar os critérios de aceite.

Na dúvida entre decidir e implementar, escolha Opus.

## Escalonamento após falha

Falha é: teste que não passa, critério de eval que falha, ou apontamento de review procedente devolvido. "Resultado que foge do que a tarefa pedia" também conta, mas só quem julga é o Opus (ao revisar) ou um teste/eval; o próprio modelo que implementou não se declara falho nem correto.

| Tentativa | Quem | Observação |
|---|---|---|
| 1ª | Sonnet | Implementa a tarefa. |
| 2ª | Sonnet | Leva o que a 1ª produziu e o motivo da falha (saída do teste, critério que falhou); não recomeça do zero às cegas. |
| Depois da 2ª falha | Opus | Assume a tarefa: diagnostica e corrige (ou replaneja, se o plano era o problema). É a única exceção à regra de que o Opus não implementa. |

Se o Opus também não resolver, a tarefa para e é devolvida ao usuário com o que foi tentado, quem tentou e o motivo de cada falha.

## Teto de tentativas

No máximo **2 tentativas do Sonnet por tarefa**, mais a intervenção do Opus depois da 2ª falha. Não há terceira tentativa do Sonnet. Tarefa que começou em Opus por exigir decisão (critério 1) tem uma só tentativa: se falhar, para e volta ao usuário. Correção de review que aponta falha de uma tarefa já implementada retoma a contagem dessa tarefa, em vez de abrir um ciclo novo de 2 tentativas.

## Relação com o modelo do Codex

Esta página trata dos modelos da Anthropic que planejam e implementam. O modelo do Codex, que revisa e avalia, é outro ajuste, fixo em `hooks/codex-model.sh` (ver "Modelo do Codex" no README).
