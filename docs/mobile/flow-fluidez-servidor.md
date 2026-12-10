# Flow mais rápido — parte do servidor

Escrito em 09/12/2026, branch `ajudante/servidor-rapido` (a partir de
`cd3da3de`). É a parte do servidor do plano "Flow mais rápido", aprovado pelo
Eduardo. O iOS e a leitura de foto não mudam aqui.

## Regra geral

- Cada melhoria fica atrás de uma chave do servidor. **Todas começam
  desligadas.** A chave liga com o valor exato `true`.
- Desligada, a chave deixa tudo igual ao de antes. Um teste prova isso: com as
  chaves desligadas, a sequência de chamadas ao banco e ao Auth de um registro
  completo é a mesma do commit `cd3da3de` (132 passos).
- Ligar ou desligar é só mudar a variável de ambiente no deployment de PREVIEW
  do BFF do staging e publicar de novo. Nunca na produção antiga.
- Cada requisição medida (`MOBILE_FLOW_INTAKE_PROFILE=1`) mostra no campo
  `fast` da linha `flow_intake_profile` quais chaves estavam ligadas.

## O que a segurança continua garantindo

Com qualquer chave ligada, se a sessão for revogada ou a conta trocar entre
duas operações, o pedido é barrado. Os testes
`conversation-intake-runtime-fast.test.ts` e
`conversation-current-scope-fast.test.ts` provam isso para cada chave.
A checagem do token continua sendo feita pelo Auth, nunca pelo banco.

## As chaves

Os ganhos são estimativas feitas a partir da medição do registro de refeição
no staging. Eles valem por mensagem e não se somam de forma exata.

### `MOBILE_FLOW_FAST_CATALOG_READ`

- **O que faz:** a busca no catálogo de alimentos (`search_food_trgm`) deixa de
  checar a sessão antes e depois. O catálogo é público, só leitura e não tem
  dado de paciente.
- **O que não muda:** toda leitura e escrita de dado do paciente continua com
  as duas checagens. Se o pedido já foi fechado (sessão revogada), a busca
  também é recusada.
- **Ganho esperado:** de 2,5 s a 7 s por refeição (uma busca por alimento).
- **Desligar:** seguro, a qualquer hora.

### `MOBILE_FLOW_FAST_PARALLEL_RECHECK`

- **O que faz:** a checagem da sessão tem duas partes: a leitura do estado
  clínico e uma segunda conferência do token e do paciente. Com a chave, as
  duas correm ao mesmo tempo, e as duas precisam terminar bem.
- **O risco que fica:** sem a chave, a sessão é conferida de novo depois da
  leitura clínica. Com a chave, a conferência corre junto. Se a sessão cair
  bem no meio, a leitura clínica do próprio paciente ainda pode ser aceita
  nessa checagem. Toda operação seguinte continua barrada, e nenhum dado de
  outro paciente é lido.
- **Ganho esperado:** cerca de 2 s por mensagem.
- **Desligar:** seguro, a qualquer hora.

### `MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT`

- **O que faz:** depois de aceitar o pedido de leitura de uma foto ou áudio,
  o servidor espera até 10 s pelo resultado (olha a cada 0,4 s). Se a leitura
  terminar, a resposta já vem com ela, e o app não precisa perguntar de novo.
- **O que não muda:** a leitura da foto em si. Se passar de 10 s, ou se der
  erro, a resposta é a mesma de hoje.
- **O que fica a observar:** o pedido fica aberto até 10 s depois da checagem
  do token. Um token revogado nesse tempo ainda recebe o resultado (sem a
  chave, o app perguntaria de novo e seria barrado). E a rota pode chegar
  perto do tempo máximo da função se a fila também demorar. Medir no
  staging antes de deixar ligada.
- **Ganho esperado:** cerca de 1 s por foto ou áudio.
- **Desligar:** seguro, a qualquer hora.
- **Não feito:** começar a leitura já na confirmação do envio. O BFF certifica
  que só a rota de processamento pode pôr a leitura na fila; mudar isso é uma
  mudança de arquitetura de segurança. Uma saída mais simples, no iOS: pular o
  `GET` do arquivo logo depois de confirmar o envio.

### `MOBILE_FLOW_FAST_SCOPE_REUSE`

- **O que faz:** cada operação no banco checa a sessão antes e depois. Com a
  chave, a checagem "antes" de uma operação pode reaproveitar a checagem
  "depois" da operação anterior, se ela terminou há no máximo 200 ms.
- **Limites:** só a checagem imediatamente anterior, uma vez só. Os 200 ms
  contam do início dessa checagem, antes da ida ao Auth. Qualquer outra
  atividade no meio apaga o que foi guardado. A checagem "depois" é sempre
  nova.
- **O risco que fica:** se a sessão for revogada (ou a conta trocar) nesses
  200 ms, uma operação ainda pode rodar, e pode gravar no banco (por
  exemplo, admitir a mensagem ou gravar a refeição). A checagem nova logo
  depois dela recusa o pedido: nada é devolvido ao app e nenhuma outra
  operação roda. Uma troca de época continua barrada pelo próprio SQL.
  Decidir se esse risco é aceitável antes de ligar.
- **Ganho esperado:** de 6,5 s a 8 s por mensagem.
- **Desligar:** seguro, a qualquer hora.

### `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP`

- **O que faz:** a checagem da sessão passa a ler admin, paciente e estado
  clínico numa ida só ao banco, pela função nova
  `observe_conversation_scope_v1`. O token continua conferido no Auth, antes e
  depois.
- **Precisa da migration antes:** `20261210020000_observe_conversation_scope_v1.sql`.
  Ela só cria a função e foi testada num banco local
  (`supabase/tests/observe_conversation_scope_v1.sql`). **Ainda não foi
  aplicada no staging.** Ligar a chave sem ela faz todo registro responder 503.
- **Ganho esperado:** de 4 s a 4,5 s por mensagem.
- **Desligar:** seguro, a qualquer hora. A função pode ficar no banco.

### `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE`

- **O que faz:** uma refeição óbvia escrita no chat ("comi 2 ovos e pão") vai
  direto ao intérprete de refeição, sem passar pelo roteador.
- **Quando vale:** só texto, uma frase curta que começa com "comi", "bebi" ou
  "acabei de comer/beber", com uma quantidade.
- **Nunca pula o roteador:** correção ("Digo, salame por calabresa"), pergunta,
  negação, outro dia, atividade física, água, remédio, suplemento, foto, áudio
  ou frase com "mas". Os testes usam todas as frases do golden
  `audit-12-09-chat-record-correction.test.ts`.
- **Ganho esperado:** de 1 s a 1,5 s por refeição escrita.
- **Desligar:** seguro, a qualquer hora.

## Alcance

As chaves de checagem de sessão (`PARALLEL_RECHECK`, `SCOPE_REUSE`,
`SCOPE_SINGLE_TRIP`) valem para o caminho principal da mensagem: a entrada, o
roteamento e o registro de refeição. Os serviços filhos que criam a própria
checagem (por exemplo `conversation-meal-command-service.ts` e o retorno de
feedback) ainda não recebem essas opções. Passar as opções para eles fica
para uma próxima etapa.

## Ordem sugerida para ligar no staging

1. `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE` e `MOBILE_FLOW_FAST_CATALOG_READ`.
2. `MOBILE_FLOW_FAST_PARALLEL_RECHECK`.
3. `MOBILE_FLOW_FAST_SCOPE_REUSE`.
4. `MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT`.
5. Aplicar a migration (com o ok do Eduardo nomeando `xitugspwfxkcluxvrdeg`)
   e só então ligar `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP`.

Depois de cada chave: um registro de teste na conta de QA e a linha
`flow_intake_profile` para comparar o tempo.
