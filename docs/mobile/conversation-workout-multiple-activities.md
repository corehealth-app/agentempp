# Várias atividades numa mensagem (W10)

Desenho de 09/12/2026. Casos do grupo, com as frases exatas:

- P08-067 (04/06): "fiz 40 min de musculação e 18 min de bike". O WhatsApp
  registrou só a musculação (339 kcal).
- P08-052 (02/06): "45 min de musculação e 19 minutos andando de bicicleta".
  O WhatsApp registrou só a musculação (382 kcal).
- P09-017 (16/06): "42 minutos de musculação e 20 min de bicicleta". O
  WhatsApp registrou os dois, mas perguntou se a mensagem tinha vindo em
  dobro.

**No app hoje:** a gramática de treino (`conversation_workout_report_v2`) só
prova uma atividade. A mensagem vira a pergunta "Qual atividade você
realizou e por quantos minutos?", e nada é gravado. A bicicleta não some,
mas a musculação também não entra.

## Decisão de desenho: uma atividade = um comando de treino

Hoje uma mensagem da conversa (intake) reserva UM comando filho, e esse
comando grava UM treino. O id do registro é o id do comando, e o recibo, a
edição, o desfazer, o diário e as bolhas tratam um treino só.

Há dois caminhos:

| | A. Um comando grava N treinos | **B. N comandos, um treino cada** |
|---|---|---|
| Gravação, recibo, edição, desfazer, reconciliação | mudam todos (a tabela de efeitos tem um treino por comando) | **não mudam** |
| Recibo `registration.feedback.v3` e bolhas | treino vira lista | um recibo por atividade, como hoje |
| O que muda | o núcleo do treino | a entrada da conversa: reservar N filhos e devolver N resultados |

**Escolha: B.** Cada atividade passa pelo mesmo caminho já provado de um
treino. O que é novo fica concentrado na entrada da conversa.

## Parte 1 — a gramática (aplicada no staging em 09/12/2026)

`supabase/migrations/20261210000000_conversation_workout_activities_v3.sql`
cria só funções puras, que nada chama ainda:

- `private.conversation_workout_activities_v3(texto, catálogo)` devolve de 1
  a 4 atividades, ou a pergunta.
- `private.conversation_workout_report_v3(contexto, hash)` usa as mesmas
  unidades (texto, legenda, contexto, transcrição) e o mesmo filtro de "não
  realizado" da v2. Todas as unidades precisam dar a mesma lista.

Regras:

- **Onde separa:** em ", " ou " e " só quando o pedaço seguinte começa por
  duração ou verbo de movimento, ou quando o anterior termina em duração.
  "bíceps e tríceps", "peito e tríceps" e "1h e 30 min" continuam inteiros.
- **Cada pedaço:** passa pelo mesmo `clause_v2` de hoje, e o "fiz" do começo
  vale para todos.
- **Sem verbo:** só vale a lista "<duração> de <atividade> e <duração> de
  <atividade>" (P08-052, P09-017). Uma atividade sozinha sem verbo ("40 min
  de musculação hoje") continua perguntando, como na v2.
- **Apelidos do grupo:** "bike" vira bicicleta. "andando de bicicleta" e
  "pedalando" viram bicicleta; "caminhando" vira caminhada; "correndo",
  corrida; "nadando", natação.
- **A mensagem inteira pergunta quando:**
  - algum pedaço não prova;
  - um item não tem catálogo único, ou é "outro";
  - falta duração, ou ela passa de 1.440 min;
  - duas atividades são da mesma família: força, bicicleta, a pé, luta,
    pilates ou alongamento. São apelidos ou uma contida na outra
    ("musculação e peito", "esteira e corrida", "spinning e bike"), e somar as
    duas contaria o mesmo esforço duas vezes;
  - o genérico "cardio"/"aeróbico" vem com outra atividade;
  - a soma passa de 1.440 min;
  - há mais de 4 atividades.
  Nunca grava uma parte e esquece a outra.
- **Teste:** `supabase/tests/conversation_workout_activities_v3.sql`, com 41
  verificações no Postgres local e o catálogo das migrations. Inclui as três
  frases exatas do grupo.
- **Revisão adversarial (09/12/2026):** cerca de 230 frases contra o
  catálogo real, sem CRITICAL nem HIGH. Nenhuma frase gravou atividade não
  feita nem trocou duração entre atividades.
  - Corrigidos os MEDIUM: apelidos e atividades contidas viravam dois
    treinos; uma atividade sem verbo valia; a soma não tinha teto. Também a
    vírgula decimal ("1,5 h").
  - Fica, do lado seguro: negação ou futuro em UMA parte ("fiz 40 min de
    musculação e amanhã vou de bike") descarta a mensagem toda
    (`not_reported`, como na v2). A pessoa repete a parte feita.
  - Não aceitas, todas perguntam: "uma hora", "1h e meia", "1:30", "mins",
    "1h e 30" sem unidade, ", e" antes de um nome. "corrida leve" pergunta
    por causa da regra de intensidade da v2.

## Parte 2 — a ligação (escrita e aplicada no staging em 09/12/2026)

As 4 decisões abaixo foram aceitas pelo Eduardo como desenhadas ("Sim, com o
desenho"). O que foi escrito:

- `supabase/migrations/20261210010000_conversation_workout_activities_wiring.sql`:
  a marca, a admissão marcada, a parte no comando, o preparo v3, o selo com N
  comandos e o diário aceitando a seleção v3.
- `supabase/tests/conversation_workout_activities_wiring.sql`: de ponta a ponta
  com as RPCs reais, num banco local descartável. As frases do P08-067,
  P08-052 e P09-017 gravam musculação e bicicleta com os minutos de cada uma,
  pelo commit de sempre. O teste cobre o replay do
  selo, a regravação sem duplicar, o diário v3 e v4, a mensagem sem a marca
  (fica como hoje), uma atividade só, a refeição e as partes forjadas.
- Servidor: `conversation-workout-activities-selection.ts` (cabeçalho e chave),
  a seleção v3 em `conversation-intake-contracts.ts`, o motorista em
  `conversation-intake-driver.ts` e a gramática em TypeScript em
  `conversation-workout-authority.ts`. As 234 frases da revisão dão a mesma
  resposta no TypeScript e no SQL
  (`conversation-workout-activities.test.ts`).

Diferenças do desenho abaixo, decididas ao escrever:

- **A marca** fica numa tabela própria
  (`private.conversation_intake_workout_activities`), não numa coluna nova de
  `conversation_intake_ids`. A tabela de entradas fica como está.
- **Cliente sem o cabeçalho** que lê uma mensagem já separada (outro aparelho,
  app antigo) recebe `held` com `workout_activities_client_update_required`.
  Nada é gravado por ele. A chave do servidor controla só a separação de
  mensagens novas; desligá-la não prende as já separadas (revisão
  adversarial, MEDIUM corrigido).
- **Revisão adversarial (09/12):** sem CRITICAL nem HIGH. Fuzz de 4.994
  frases sem divergência entre TS e SQL. Uma golden compara o relatório de
  cada comando, TS × SQL, na captura real (9 comandos, as três frases do grupo
  e uma de três atividades). O rollback do código, o limite de taxa e a troca
  de catálogo ficaram documentados em `docs/runbook/flow-paridade-chaves.md`.
- **O diário** mostra a mensagem com a primeira atividade, e as outras como
  treinos próprios (eventos `workout`), cada uma com o seu resultado. O app
  precisa juntar as atividades com `activity.index > 0` à mensagem, para não
  repetir o balão do paciente. O campo público que diz isso está na parte 3,
  abaixo.
- **A resposta** `conversation.intake-result.v3` traz `selection` sem
  `command` e `results[]` com `{command, result}` em ordem. Só vai para quem
  mandou o cabeçalho com a chave ligada.

## Parte 3 — o diário diz de qual mensagem vem cada treino (escrita em 09/12/2026, não aplicada)

**Problema.** Na hora do envio o app mostra os treinos juntos. Ao reabrir o
app, o diário público (`GET /api/mobile/v1/conversation/journal?version=3`)
lista a mensagem com a primeira atividade e cada extra como um treino
próprio (`kind: "workout"`), sem dizer de qual mensagem ele veio. O
`activity.index` fica só no comando privado. E o extra pode estar em outra
página: ele é selado depois da mensagem, então vem antes dela na ordem do
diário (mais novo primeiro). Com `limit=1`, a página 1 tem só o extra, e a
mensagem fica na página 2.

**O campo novo** (aditivo, só para quem pede), em cada item do diário:

```json
"activity_group": { "intake_id": "<id da mensagem>", "index": 1, "count": 2 }
```

- Na mensagem (`kind: "intake"`) que virou vários treinos: `index` 0.
  `lineage.command_id` dessa entrada é o treino principal.
- Em cada treino extra (`kind: "workout"`): `index` de 1 a `count − 1`, e
  `intake_id` é o `thread_id`/`lineage.intake_id` da entrada da mensagem.
- `count` é o número de treinos da mensagem (2 a 4).
- Item que não veio de uma mensagem com várias atividades não tem o campo
  (a chave não aparece; nunca vem `null`).
- Só ids técnicos e posições. Nenhum dado novo de paciente.

**Como pedir.** O app manda no GET do diário o mesmo cabeçalho do envio,
`X-Conversation-Workout-Activities: 1`. Sem ele, a resposta é **byte a
byte** a de antes (teste com a saída do serviço anterior guardada na golden).
Isso importa porque o decodificador atual do iOS recusa chave desconhecida
na entrada. Não há chave nova no servidor: juntar mensagens já separadas é só
leitura e continua valendo se `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED`
for desligada.

**Como o servidor acha a mensagem.**
- A mensagem na página: vem da própria seleção v3 (`commands[]`).
- O extra: uma leitura nova, só para o backend,
  `public.read_conversation_journal_activity_origins_v1(user, época, ids[])`
  (migration `20261210031000_conversation_journal_activity_origins.sql`).
  Numa passada só, ela acha as entradas marcadas, vivas e da época atual
  cuja seleção v3 lista algum comando pedido. Confere cada entrada uma vez:
  o binding da seleção, `selected_at`, o comando principal (vivo, da época,
  com o hash da seleção) e os extras, pela mesma função do diário
  (`conversation_journal_activities_v3`). Devolve, na ordem do pedido,
  `{command_id, intake_id, primary_command_id, index, count}`. Comando que
  não é atividade, comando em duas mensagens, ou seleção que não confere, dá
  `event_conflict`. As páginas v3/v4 do diário não mudam. A conferência é a
  da parte v3 do diário, não a da página inteira (cápsula, decisão).
- O servidor só chama essa leitura quando o app pediu E a página tem um extra.
  Ele confere:
  - que o id do extra é o derivado de (dono, mensagem, principal, posição),
    como no selo (`conversationIntakeActivityChildId`). Assim a resposta não
    consegue ligar o extra a outra mensagem, mesmo quando a mensagem está em
    outra página;
  - que `index` e `count` batem com o `activity` do comando privado;
  - se a mensagem estiver na mesma página, o principal e a posição em
    `commands[]`.
  Qualquer diferença derruba a página inteira (503
  `conversation_journal_unavailable`); época trocada dá 409
  `conversation_journal_changed`, como o resto do diário.
  `primary_command_id` fica só no servidor; não vai para o app.

**O que o iOS precisa fazer** (outra sessão):

1. Mandar `X-Conversation-Workout-Activities: 1` no GET do diário v3 e só
   aceitar o campo quando a resposta devolver o mesmo cabeçalho com `1`
   (como já faz no envio).
2. Aceitar a chave opcional `activity_group` na entrada
   (`ConversationJournalV3PageSnapshot`), com `intake_id` (UUID),
   `index` (0…3) e `count` (2…4), `index < count`. Sem o cabeçalho, continuar
   recusando a chave como hoje.
3. Juntar por `activity_group.intake_id`: um balão do paciente (o texto vem
   na entrada `index` 0), e os registros de cada treino em ordem de `index`.
   O treino extra não repete o balão do paciente.
4. O extra pode chegar antes da mensagem, até em outra página. Guardar o
   extra até a mensagem chegar (rolando para trás) e só então juntar; se a
   mensagem nunca chegar (fim do histórico), mostrar o extra sozinho, como
   hoje.
5. Fixture para os testes:
   `apps/ios/BodyFlow/BodyFlowTests/Fixtures/ConversationJournalV3ActivityGroupsFixture.json`,
   com três páginas reais do serviço: `without_header` (bytes de hoje),
   `with_header` (mensagem `index` 0 e extra `index` 1, frase exata do
   P08-067) e `with_header_extra_alone_limit_1` (o extra sozinho na página 1,
   com `has_more`). O teste do servidor
   (`conversation-journal-activity-origins.test.ts`) confere que a fixture é a
   saída atual do serviço.

**Para valer no app falta:**
- Na rota do diário (`conversation-meal-journal-routes.ts`, arquivo de outra
  frente): ler o cabeçalho com `conversationJournalActivitiesRequested`,
  passar `workoutActivities: true` ao serviço v3, devolver o cabeçalho com
  `1` e incluí-lo no `Vary`.
- Aplicar a migration `20261210031000` no staging **antes** de publicar o
  servidor com a rota que lê o cabeçalho, e antes de o iOS mandar o cabeçalho
  no GET do diário. Sem a migration, um app que pede o campo e tem um extra no
  diário recebe 503 no diário inteiro (não só perde o agrupamento). Sem
  extras, a leitura nova nem é chamada. A falha é fechada de propósito, como
  o resto do diário: nada de página meio conferida.
- O iOS (itens 1 a 4 acima).

**Testes.**
- `supabase/tests/conversation_journal_activity_origins.sql`: 28 verificações
  no Postgres local, com as RPCs reais e a frase exata do P08-067. Inclui o
  extra sozinho na página 1, a ordem da resposta, treino comum, comando
  inexistente, seleção adulterada, data corrompida, `selected_at` faltando,
  principal com outro hash,
  entrada invalidada, outro paciente (nos dois sentidos), época errada,
  argumentos inválidos e permissões. Com `-v capture=1`, imprime os envelopes
  da golden do servidor. Não coberto: o mesmo comando em duas mensagens (não
  há como criar sem adulterar duas seleções; o código recusa).
- `apps/admin/src/lib/mobile-api/conversation-journal-activity-origins.test.ts`:
  sem o pedido, bytes iguais aos do serviço como estava em `cd3da3de` (saída
  guardada na golden) e nenhuma chamada nova; com o pedido, o campo certo nos
  dois treinos; o extra sozinho na página; as recusas (event_conflict,
  stale_epoch, erro do banco, posição, mensagem ou principal errados — também
  com a mensagem fora da página —, outro dono, exceção).

> RC P08-067 — a frase exata está coberta no diário (SQL e servidor). Os
> casos P08-052 e P09-017 usam o mesmo caminho e não têm golden própria no
> diário nesta mudança (pendência da audit 2026-12-09). No app, o campo só
> aparece depois da rota, da migration no staging e do iOS.

### Desenho original


1. **Quem pede.** O app novo manda `X-Conversation-Workout-Activities: 1` ao
   criar a mensagem. A admissão grava isso na entrada
   (`conversation_intake_ids`, coluna nova e imutável), porque a separação é
   decidida depois, no selo, às vezes numa recuperação feita por outro
   aparelho. Entrada sem a marca segue a v2 de hoje, byte a byte. A chave no
   servidor é `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED`.
2. **O selo** (`seal_conversation_intake_routing`), quando a decisão é
   `workout.report` e a entrada tem a marca:
   - roda a `report_v3` no contexto capturado;
   - com N ≥ 2 atividades prontas, admite N comandos filhos na MESMA
     transação. O primeiro usa o filho já reservado. Os outros têm ids
     derivados de forma determinística de (dono, entrada, índice) e passam
     pela mesma cerca de nomes (`conversation_intake_namespace_fence`);
   - a seleção vira `conversation.intake-selection.v3`, com `commands[]`. O
     `command` continua sendo o primeiro, para quem lê a v1/v2;
   - o limite de 10 identidades por minuto conta os N. Se não couber, a
     mensagem inteira responde `rate_limited`, sem filho criado.
3. **O comando filho** ganha `activity: {index, count}` na entrada.
   `assert_conversation_workout_input` aceita a chave nova só com
   0 ≤ index < count ≤ 4. O hash da entrada inclui a parte, então os N filhos
   têm hashes diferentes.
4. **Preparo e commit** ganham `report_version = 3`:
   - a prova do filho é `report_v3(...)->activities[index]`, devolvida no
     MESMO formato da v2 (`activity`, `evidence`);
   - `count` diferente do número de atividades é `semantic_conflict`;
   - o commit, o recibo, a edição, o desfazer e a reconciliação ficam como
     estão, só despachando pela versão (o mesmo gancho da v2).
5. **O motorista da entrada** (`conversation-intake-driver.ts`):
   - envia os filhos em ordem;
   - devolve `conversation.intake-result.v3` com `results[]`, um por
     atividade;
   - a leitura e a reconciliação percorrem todos os filhos. Cada filho é
     idempotente pelo próprio id, então reenviar a mensagem não duplica (o
     "mandou duas vezes?" do P09-017 não acontece).
6. **Gravação parcial.** Os filhos são admitidos juntos, mas cada um grava no
   seu commit. Se o dia fechar entre um e outro, o primeiro fica gravado e o
   segundo responde `day_changed`, como uma mensagem isolada responderia
   hoje. O app mostra o resultado de cada um.
7. **Bolhas e diário.**
   - Cada atividade tem o seu recibo e as suas bolhas de registro.
   - O card do dia aparece uma vez, no último resultado.
   - O comentário de educação (C2) sai por recibo; no máximo um é gerado por
     requisição.
   - O diário já lista os treinos por comando.
8. **iOS:** mandar o cabeçalho, aceitar a v3 do resultado e mostrar N
   registros.

## Decisões que ficam com o Eduardo

1. Aceitar a lista sem verbo ("42 minutos de musculação e 20 min de
   bicicleta"), como o WhatsApp. É o que faz P08-052 e P09-017 passarem.
2. Duas atividades da mesma família ("musculação e abdominal", "corrida e
   esteira"): perguntar (desenho atual) ou gravar dois treinos.
3. O limite de 4 atividades por mensagem.
4. A gravação parcial do item 6, em vez de tudo ou nada.

## Para aplicar

- **Aplicadas no staging `xitugspwfxkcluxvrdeg` em 09/12/2026**, com o ok do
  Eduardo: as partes 1 e 2 numa transação só, com o registro das duas em
  `supabase_migrations.schema_migrations`. Antes, uma pré-checagem só de
  leitura e um ensaio com rollback. Depois, a conferência: no catálogo real,
  as três frases do grupo ficam prontas; o selo, o preparo e os diários v3 e
  v4 estão com os patches; a marca está vazia e com RLS; a admissão nova só
  aceita o backend.
- **Sem efeito no app até três passos:** publicar o servidor desta branch,
  ligar `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED=true` e o iOS mandar o
  cabeçalho. Sem a chave, nenhuma mensagem é marcada, e o selo dá o mesmo
  resultado de antes. O iOS (cabeçalho, resultado v3, juntar as atividades no
  diário) é de outra sessão.

> RC P08-052, P08-067 e P09-017 — as três frases exatas estão cobertas na
> gramática (SQL e TypeScript) e de ponta a ponta no banco local
> (`conversation_workout_activities_wiring.sql`: dois treinos por mensagem,
> com os minutos de cada uma). As migrations estão no staging, mas o servidor
> publicado não tem a chave ligada, e o app (iOS) ainda não manda o
> cabeçalho: no app, as três frases continuam virando pergunta (pendência da
> audit 2026-12-09).
