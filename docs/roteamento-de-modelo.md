# Roteamento de modelo

Regra única de qual modelo (Haiku, Sonnet ou Opus) faz cada trabalho e de quando subir de modelo. Vale para todos os comandos e agentes do orchestra: em vez de cada um decidir por conta própria, consulte esta página.

O padrão é o **menor modelo que dá conta**. Opus não é o padrão global: é o modelo de quem planeja e decide.

## Único escritor

Só um agente escreve código por vez (regra executada por `.claude/commands/implementar.md`). As tarefas do plano são implementadas uma de cada vez, em ordem, cada uma por um subagente **Sonnet** que devolve só um resumo (o que mudou, em quais arquivos, resultado dos testes), sem colar o código de volta. Assim o contexto do Opus não cresce a cada rodada, e não há escrita em paralelo, que gera decisões conflitantes. O Opus nunca edita o código de uma tarefa com plano: depois da 1ª falha do Sonnet ele só orienta (diagnóstico e o que mudar), e se o Sonnet falhar de novo o fluxo para e espera o usuário (ver "Escalonamento após falha").

## Papéis

| Modelo | Faz | Não faz |
|---|---|---|
| **Opus** | Planeja, quebra o pedido em tarefas, decide entre alternativas, arbitra discordância entre agentes, revisa o resultado final. Depois da 1ª falha do Sonnet, diagnostica e orienta a próxima tentativa, sem editar código. | Editar o código de tarefa com plano. |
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

Falha é o que aparece na conferência da própria tarefa, durante a execução: teste que não passa, critério de aceite que não é atendido ou resultado que foge do que a tarefa pedia. Só quem julga é o Opus (ao conferir) ou um teste; o próprio modelo que implementou não se declara falho nem correto. Uma tarefa conferida termina ali: apontamento de review, critério de eval reprovado ou pedido do usuário **depois disso** não são falha dela, geram uma **tarefa de correção nova**, no mesmo ciclo.

| Tentativa | Quem | Observação |
|---|---|---|
| 1ª | Sonnet | Implementa a tarefa. |
| 2ª | Sonnet | Leva o que a 1ª produziu, o motivo da falha (saída do teste, critério que falhou) e a orientação do Opus; não recomeça do zero às cegas. |
| Entre a 1ª e a 2ª | Opus | Lê o erro e os arquivos da tarefa e devolve um diagnóstico curto e o que mudar (ou replaneja, se o plano era o problema). Não edita código. |

Se a 2ª tentativa também falhar, o fluxo para e espera o usuário, com o que foi tentado, a orientação do Opus e o motivo de cada falha. O Opus não assume a tarefa.

## Teto de tentativas

No máximo **2 tentativas do Sonnet por tarefa**, com uma orientação do Opus entre elas. Não há terceira tentativa. Tarefa que começou em Opus por exigir decisão (critério 1) tem uma só tentativa: se falhar, para e volta ao usuário. Correção de review, de eval ou pedida pelo usuário é uma tarefa nova, com suas próprias 2 tentativas. O total continua limitado: cada correção tem no máximo 2 tentativas, e as rodadas de review são limitadas por `max_rounds` (padrão 2). Numa issue com plano, toda correção de código passa pelo `/implementar` (o `/avaliar-review` encaminha a ele as de review e de eval); o Opus não edita esse código. A garantia é dos comandos versionados neste repo; o `/go` global é um atalho fora dela (ver README).

## Relação com o modelo do Codex

Esta página trata dos modelos da Anthropic que planejam e implementam. O modelo do Codex, que revisa e avalia, é outro ajuste, fixo em `hooks/codex-model.sh` (ver "Modelo do Codex" no README).
