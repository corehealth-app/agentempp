# Flow: treino, água e peso pela conversa

Desenho de 22/12/2026, pedido pelo Eduardo junto com o design novo do app (pacote do Thiago). O objetivo é que a pessoa conte na conversa do Flow "fiz 40 minutos de musculação", "bebi 500 ml de água" ou "pesei 82,4 hoje", e o registro aconteça ali, com um cartão.

## Como é hoje

| Registro | Pela conversa do app | Pelo formulário do app |
|---|---|---|
| Refeição | Sim. Salva direto; depois dá para ajustar e desfazer (`conversation-meal-command-api.md`, `conversation-meal-edit-api.md`). | Sim |
| Treino | **Sim, já existe.** "Corri 30 min", "fiz musculação 1h" salvam direto pela gramática de `conversation-workout-authority.ts` (sem IA). Falta a atividade ou a duração → o Flow pergunta. Não tem desfazer. | Sim |
| Água | Não. A frase cai na conversa comum, e a resposta não registra nada. | `POST /routine/hydration` (`record_hydration_atomic`, soma em `hydration_logs` e no dia) |
| Peso | Não. Mesmo caso da água. | `POST /weight` (`record_weight_atomic`) |

A conversa do app não usa o motor legado (`processAuthenticatedMessage`). O caminho é o roteador de relatos (`conversation-intake-router.ts`), que hoje só conhece refeição, treino, "não é registro" e "preciso perguntar". Esses tipos também estão gravados nas funções SQL do livro de relatos (`20261105110005_conversation_intake_ledger.sql` e seguintes).

## Proposta

### Treino

Nada novo no servidor: o botão "Treino" da home do Flow abre a conversa e a pessoa conta o treino. Ele continua salvando direto, como hoje, e o app mostra o cartão "Atividade registrada" no visual novo.

### Água e peso: o Flow propõe, a pessoa salva

1. **Reconhecer sem IA.** Uma gramática fixa, como a do treino, reconhece só a frase inteira de medida: "bebi 500 ml de água", "tomei 1,5 litro de água", "pesei 82,4", "meu peso hoje: 82,4 kg", "estou com 82,4 kg".
   - Fica de fora e segue o caminho de hoje: pergunta, negação, futuro, outra pessoa, "ontem", frase misturada com comida, copo ou garrafa sem quantidade.
   - Faixas válidas: água de 1 a 5.000 ml (a mesma do formulário); peso de 30 a 300 kg (as mesmas da rota `/weight`).
2. **Sem migração.** A decisão usa o tipo que já existe, "não é registro", com o motivo `hydration_proposal` ou `weight_proposal`. As funções SQL já aceitam qualquer motivo nesse formato. O valor não fica na decisão: o servidor relê a frase original guardada no livro.
3. **Resposta ao app.** O resultado do relato ganha um campo opcional `measurement`:
   ```json
   {
     "schema": "conversation.measurement-proposal.v1",
     "kind": "hydration",
     "amount_ml": 500,
     "idempotency_key": "cmeasure1:<intake_id>"
   }
   ```
   No peso, `kind: "weight"` e `weight_kg: 82.4` no lugar de `amount_ml`. A resposta escrita do Flow é fixa, sem IA: "Entendi: 500 ml de água. Confira e salve." Assim ele nunca diz que registrou algo que não registrou.
4. **Salvar.** O cartão tem Salvar e Ajustar.
   - Salvar chama as rotas que o formulário já usa (`POST /routine/hydration` ou `POST /weight`), com a chave `cmeasure1:<intake_id>`. Tocar duas vezes ou repetir depois de falha de rede não registra em dobro. Se a pessoa ajustou o valor, a chave vira `cmeasure1:<intake_id>:<valor>`.
   - Ajustar troca o valor antes de salvar.
   O valor da proposta sai da resposta fixa que o servidor gravou (`conversationMeasurementProposal`), por isso o campo aparece também na leitura posterior do relato. Precisa das respostas da conversa ligadas (`MOBILE_CONVERSATION_TURN_REPLIES_ENABLED` e o cabeçalho `X-Conversation-Turns: 1`).
5. **Chaves.**
   - No servidor, `MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED=true`, desligada por padrão.
   - O app novo manda o cabeçalho `X-Conversation-Measurements: 1`. Sem o cabeçalho (o build do Roberto, por exemplo), nada muda.

### Garantias

- Nada é salvo sem o toque em Salvar. Toque duplo e repetição mandam o mesmo pedido com a mesma chave.
- Depois de uma falha, só o mesmo valor pode ser repetido: o servidor pode ter salvo, e um valor novo com outra chave somaria água.
- O salvamento vai pela sessão da conversa, presa à conta e à geração do login; se a conta mudou, nada é enviado.
- Envio repetido ou leitura sem o cabeçalho `X-Conversation-Measurements: 1` recebem o corpo de antes, sem `measurement`, que um app antigo aceita.
- Água em mililitros só inteira; "1.500 ml" vale 1.500 ml; "1.500 l" é recusado.

### O que fica para depois

- **Desfazer depois de salvar água ou peso.** As rotas do formulário não têm desfazer. Por ora, "Ajustar" vem antes de salvar; para o peso, um novo registro do dia substitui o anterior.
- **Cartão não salvo depois de reabrir o app.** O histórico mostra a frase e a resposta do Flow, mas não o botão nem se foi salvo. Se a pessoa contar de novo depois de já ter salvo, a água entra em dobro (o peso do mesmo instante não). Precisa do histórico dizer "salvo" antes de liberar para mais gente.
- **Salvar depois da meia-noite.** O registro usa a hora em que a pessoa falou, então um cartão salvo no dia seguinte entra no dia anterior, mesmo fechado. O cartão ainda não mostra o dia.
- **Peso mais antigo que o atual.** A rota de peso avisa quando o registro é mais antigo que o último; o cartão mostra "Salvo" sem esse aviso.
- **Frase com comida e água juntas** ("comi 2 ovos e bebi 300 ml"). Registra a refeição como hoje; a água precisa ser contada à parte.
- **Meta de água.** Vem da preferência que a pessoa escolheu (pode estar vazia). O cartão só mostra "x de y L" quando ela existe.

## Ponto de atenção no design

A home do Flow traz a frase fixa "O Flow mostra o que entendeu e você confirma antes de salvar". Isso vale para água e peso neste desenho, mas **não para refeição e treino**, que salvam direto e depois deixam ajustar. Trocar a frase por "O Flow registra o que entendeu e você pode ajustar depois" deixa o texto verdadeiro sem mudar o comportamento da refeição.

## Testes

- Gramática: frases que entram e frases que ficam de fora, com as três do pedido.
- Roteador: com a chave e o cabeçalho, as frases viram proposta; sem um deles, o comportamento é o de hoje.
- Resultado do relato: o campo `measurement` sai só para os dois motivos novos, e a resposta fixa não diz "registrei".
- O motor legado e os goldens de `packages/agent` não são tocados.
