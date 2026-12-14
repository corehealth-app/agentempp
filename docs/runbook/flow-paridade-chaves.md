# Runbook — chaves da paridade do Flow com o WhatsApp

Escrito em 09/12/2026, para a branch `claude/flow-paridade-whatsapp-5e4433`.
O detalhe de cada entrega está em `docs/mobile/flow-paridade-whatsapp.md`.

**Onde:** só no staging do app (Supabase `xitugspwfxkcluxvrdeg`, deployments de
PREVIEW do BFF mobile; ver `docs/mobile/bff-region.md`). Nunca na produção
antiga (`xuxehkhdvjivitduarvb`, `agentempp.vercel.app`) e nunca com
`scripts/deploy.sh`. Publicar, aplicar migration e mudar chave exigem o ok do
Eduardo nomeando o alvo.

## As chaves

Todas ficam desligadas por padrão. Desligada, cada uma deixa as respostas
iguais byte a byte às de antes. A coluna "cliente" é o que o app precisa
mandar para ver o efeito: sem isso, ligar a chave não muda nada para ele.

| Chave (servidor) | Entrega | Migration antes | Cliente | Desligar depois de ligada |
|---|---|---|---|---|
| — (sem chave) | C1 bolhas v3 | não | `X-Conversation-Feedback-Presentation: 3` | não há chave: o app volta a mandar `2` |
| `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED` (+ `OPENROUTER_API_KEY`) | C2 comentário por IA | **sim**: `20261209230000_registration_education_v2.sql` | o mesmo da C1 | seguro: volta o texto fixo; os textos gravados ficam na tabela e voltam se religar |
| `MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED` | refeição em outro horário (placement) | já aplicada (`20261126220500`; a C3 depende dela) | `X-Conversation-Meal-Placement: 1` | **503** nos grupos cuja última operação foi placement (ver abaixo) |
| `MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED` | C3 excluir item | já aplicada no staging (09/12) | `X-Conversation-Meal-Placement: 1` e `X-Conversation-Meal-Item-Removal: 1` | **503** nos grupos cuja última operação foi exclusão ou desfazer da exclusão (ver abaixo) |
| `MOBILE_CONVERSATION_CORRECTION_PROPOSALS` | C4 troca pelo chat | não | `X-Conversation-Turns`, `X-Conversation-Turn-Drafts` e `X-Conversation-Turn-Corrections` com `1` | seguro: `correction` volta a `null`; o texto do lápis continua |
| `MOBILE_CONVERSATION_DAILY_OPENING_ENABLED` | C5 bom dia | não | chamar `GET /conversation/daily-opening` | seguro: responde `{ daily_opening: null }` |
| `MOBILE_CONVERSATION_FLOW_AGENT_REPLIES` | perguntas respondidas pelo Flow | não | — | seguro: a pergunta volta à resposta anterior |
| `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED` | W10 várias atividades numa mensagem | **sim**: `20261210000000_conversation_workout_activities_v3.sql` e `20261210010000_conversation_workout_activities_wiring.sql`, já aplicadas no staging (09/12) | `X-Conversation-Workout-Activities: 1` (o iOS ainda não manda) | mensagens novas voltam a um comando só; as já separadas continuam lidas por quem manda o cabeçalho. **Rollback do código não é limpo** (ver abaixo) |
| `MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED` | W3 estimar em vez de bloquear (texto e áudio, primeiro envio; regra no §9k do `docs/CALCULO-MPP.md`) | não | — (o app já mostra `llm_estimate` como "Estimativa") | seguro: volta a bloquear o nome não reconhecido e a perguntar a porção; os itens já estimados ficam gravados e editáveis |
| `MOBILE_FLOW_FAST_CATALOG_READ` | Flow mais rápido: busca no catálogo de alimentos sem as checagens de sessão | não | — | seguro: volta a checar antes e depois de cada busca |
| `MOBILE_FLOW_FAST_PARALLEL_RECHECK` | Flow mais rápido: a segunda checagem da sessão corre junto com a leitura do estado clínico | não | — | seguro: volta à ordem em fila |
| `MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT` | Flow mais rápido: o pedido de leitura de foto/áudio espera até 10 s pelo resultado | não | — | seguro: volta a responder na hora com `uploaded` |
| `MOBILE_FLOW_FAST_SCOPE_REUSE` | Flow mais rápido: reaproveita a checagem de sessão recém-feita (até 200 ms) | não | — | seguro: toda checagem volta a ser nova |
| `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP` | Flow mais rápido: a checagem de sessão em uma ida só ao banco | **sim**: `20261210020000_observe_conversation_scope_v1.sql` (ainda não aplicada) | — | seguro: volta às leituras separadas. **Ligar sem a migration dá 503 em todo registro** |
| `MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN` | Flow mais rápido: uma conferência de token por checagem, e não duas | não, mas só funciona com `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP` ligada | — | seguro: volta a conferir duas vezes |
| `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE` | Flow mais rápido: refeição óbvia por texto pula o roteador | não | — | seguro: toda mensagem volta a passar pelo roteador |

As chaves `MOBILE_FLOW_FAST_*` estão explicadas, com o ganho esperado de cada
uma, em `docs/mobile/flow-fluidez-servidor.md`.

A pergunta "Adiciono ou corrijo?" (`@mpp/agent/meal-add-or-correct`) e a regra
da troca (`chatRecordCorrectionEdit`) não têm chave: são regras que o app
aplica. Ficam sem efeito até o iOS usá-las.

## Ordem para ligar no staging

1. Publicar o preview do BFF com o código da branch, com todas as chaves
   desligadas. **Feito em 09/12/2026:** `dpl_E9MVpLBKQKyDaLZ6Qq3AMhT93LB7`,
   fonte `0c5c4f1c` (ver `docs/mobile/qa-build-cabo.md`). Conferir que o app atual (build 1.0 (4)) continua igual: o
   registro de refeição, o diário e o chat.
2. Ligar uma chave por vez, na ordem C5, C4, C2 e C3 (C3 por último, porque é a
   única cujo desligamento quebra grupos).
3. Para a C2: aplicar antes a migration (com ok nomeando
   `xitugspwfxkcluxvrdeg`), no mesmo procedimento da C3: pré-checagem só de
   leitura, ensaio com rollback, aplicação pela API de gerenciamento com o
   registro em `supabase_migrations.schema_migrations` na mesma transação,
   e depois a conferência. Sem `db push` nem reparo de histórico.
4. Depois de cada chave: um registro de teste na conta de QA, e a leitura do
   diário e do fio depois de reabrir o app.

## Desligar placement ou exclusão (C3): o risco do 503

- Um grupo de refeição cuja **última** operação foi uma placement, uma
  exclusão ou o desfazer de uma exclusão só é lido por um servidor com a chave
  ligada e um cliente que mande o cabeçalho. Fora disso, a leitura desse grupo
  responde 503 (`conversation_meal_item_removal_unavailable` ou
  `conversation_meal_placement_unavailable`). As reconciliações em andamento nesses grupos também param.
- Por isso desligar uma dessas chaves **não é rollback limpo**: os grupos
  já tocados ficam em 503 para todos até religar. O mesmo vale para um cliente
  antigo com a chave ligada: o build 1.0 (4) manda o cabeçalho de placement,
  mas não o de exclusão, e recebe 503 nesses grupos até a próxima edição.
- Antes de ligar a C3, decidir o rollback: corrigir para frente com a chave
  ligada (o caminho preferido) ou aceitar o 503 nos grupos tocados.
- Para medir o alcance antes de desligar (só leitura, com ok para ler o
  staging): contar os grupos cuja cabeça de edição é `remove` ou
  `undo_remove`, e os de placement.

## Desligar a W10 e voltar o código

- **A chave controla só a separação de mensagens novas.** A leitura de uma
  mensagem já separada depende só do cabeçalho do cliente. Desligar a chave
  não prende nada: quem manda o cabeçalho continua recebendo os N
  resultados, e quem não manda recebe `held` com
  `workout_activities_client_update_required`. Os treinos já gravados
  continuam no dia e no diário.
- Uma mensagem admitida com a marca e ainda não selada (o roteamento estava
  em andamento quando a chave caiu) ainda é separada no selo. O cliente que a
  enviou mandou o cabeçalho, então lê o resultado.
- Sem a chave, o servidor nunca chama a admissão marcada
  (`admit_conversation_intake_activities`), e o selo dá o mesmo resultado de
  hoje.
- **Voltar o código (rollback da Vercel) depois que existir alguma mensagem
  separada quebra o diário desse paciente**: o código anterior não conhece a
  seleção v3 nem o comando com `activity`, e a página do diário e a leitura
  da mensagem respondem erro. Antes de voltar o código: desligar a chave e
  publicar, como alvo de rollback, um build que leia a v3 sem separar
  (este código com a chave desligada já faz isso).
- **Limite de taxa:** cada atividade conta uma admissão no limite de 10 por
  minuto, somando refeições e treinos. Se o limite estourar no meio da
  separação, o selo inteiro é desfeito e a mensagem responde `held`; o
  próximo envio do app recupera. A mesma mensagem sem a marca teria passado
  com uma admissão.
- **Catálogo:** o selo conta as atividades com o catálogo de treinos ativo na
  hora; cada comando é provado depois, com o catálogo da sua captura. Se o
  catálogo mudar entre os dois momentos, os N comandos viram a mesma
  pergunta. Não trocar o catálogo com mensagens em andamento.

## O que nenhuma chave muda

- Os números: meta, consumido, exercício e bloco seguem `docs/CALCULO-MPP.md`.
  A comida nunca conta exercício.
- Dados de outras pessoas: toda leitura e gravação nova é pelo dono.
- A produção antiga.

## Estado no preview do iPhone do Eduardo (10/12/2026)

Preview `dpl_JGfsEN2513L7z6A8Wvv6TYrQnoRZ` (build 98): todas as chaves desta
tabela ligadas com `true`, inclusive as seis `MOBILE_FLOW_FAST_*`, com o ok do
Eduardo depois de explicado o risco de `PARALLEL_RECHECK` e `SCOPE_REUSE`. As
migrations que elas pedem estão aplicadas no staging.
