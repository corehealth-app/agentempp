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
  bem no meio, a checagem ainda pode passar. Se era a checagem "antes" de uma
  operação, essa operação ainda roda, e pode gravar; a checagem depois dela
  recusa o pedido, e nenhuma outra roda. Se era a última checagem do pedido, a
  resposta ainda vai para o app. Nenhum dado de outro paciente é lido.
  (Corrigido em 14/12: o texto antigo dizia que toda operação seguinte era
  barrada.)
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
  (`supabase/tests/observe_conversation_scope_v1.sql`). Já está aplicada no
  staging; os previews de 10/12 rodam com a chave ligada. Ligar a chave sem
  ela faz todo registro responder 503.
- **Ganho esperado:** de 4 s a 4,5 s por mensagem.
- **Desligar:** seguro, a qualquer hora. A função pode ficar no banco.

### `MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN`

- **O que faz:** cada checagem da sessão confere o token no Auth uma vez, e não
  duas. Sai a primeira conferência e fica a segunda. Vale também para os
  serviços filhos.
- **Só funciona com** `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP` ligada. Sozinha,
  não muda nada.
- **Por que uma basta:** um token revogado não volta a valer. Se ele vale na
  segunda conferência, valia na primeira.
- **Quando a conferência acontece:**
  - nos serviços filhos, depois da leitura do estado clínico, como a segunda
    conferência de hoje. Nada que hoje é recusado passa a ser aceito.
  - no caminho principal, junto com a leitura, mas só se
    `PARALLEL_RECHECK` estiver ligada, porque ela já faz isso hoje. Sem ela,
    também é depois.
- **Token recusado:** o que foi lido é descartado, o pedido fecha e o app
  recebe a recusa do token. Se o token e a leitura falharem juntos, vale a
  recusa do token. Antes, se o token caísse entre as duas conferências e a
  leitura também recusasse, o app recebia o erro da leitura (403, 409 ou 503);
  agora recebe 401. Nos dois casos o pedido é recusado.
- **O risco que fica:** nenhum novo nos filhos. No caminho principal, o risco é
  o que `PARALLEL_RECHECK` já tem: se a sessão cair durante a leitura que vem
  antes de uma operação, essa operação ainda pode rodar, e pode gravar. A
  checagem depois dela recusa o pedido e nenhuma outra roda. Se for a última
  checagem do pedido, a resposta ainda vai para o app. A janela dura o
  tempo da leitura (~35 ms no normal, sem limite fixo se o banco travar).
  - Com `SCOPE_REUSE` junto, a conferência reaproveitada fica ~1 ida ao Auth
    mais velha. O limite de 200 ms continua o mesmo.
  - Um token já recusado agora só responde depois da leitura, e não antes dela.
- **Desenho recusado na revisão (14/12):** conferir o token junto com a leitura
  também nos filhos. Uma sessão revogada durante uma leitura lenta deixaria
  começar uma gravação que hoje é barrada.
- **Ganho esperado:** de 1,3 s a 1,6 s por refeição. É estimativa: a prévia de
  12/12 fez 131 idas ao Auth e 65 leituras numa refeição de 8,9 s.
- **Medido em 14/12** (prévia `dpl_CjNVTjARUv3Kz4QW1b1K9TVTCKo2`, conta de QA,
  quatro envios a quente): **o ganho esperado não apareceu.** As idas ao Auth
  caíram pela metade, mas o tempo da refeição ficou quase igual.

  | | Antes (12/12) | Depois, a quente |
  |---|---|---|
  | Tempo do POST | 8,9 s | 8,9 · 8,5 · 8,7 · 8,9 s (média 8,8 s) |
  | Idas ao banco e ao Auth | 255 | 186 · 194 · 187 · 194 |
  | Idas ao Auth | 131 | 64 · 65 · 64 · 65 (1,4 s a 2,8 s) |
  | `observe_scope` | 65 | 63 · 64 · 63 · 64 (1,6 s a 1,9 s) |

  O "antes" é um envio só. O primeiro envio depois de publicar (a frio) levou
  10,2 s.
- **Onde o resto do tempo está** (medido pela sessão principal nos registros
  do Supabase, 14/12, os quatro envios a quente): a refeição é gravada entre
  3,7 s e 5,5 s depois do início. Daí até a resposta vão mais 3,5 s a 5,2 s:
  2 s a 3,6 s de montagem da resposta, com dezenas de checagens de sessão em
  série, e 1,4 s a 2,2 s esperando a IA escrever o comentário. As duas chaves
  abaixo atacam essas duas partes.
- **Desligar:** seguro, a qualquer hora.

### `MOBILE_FLOW_FAST_EDUCATION_AFTER_REPLY` (14/12)

- **O que faz:** a resposta sai assim que o registro está gravado e o cartão e
  o dia estão prontos. O comentário da IA é escrito depois, na mesma execução
  do servidor (`after()` do Next), mesmo se a pessoa fechar o app.
- **Os números do cartão nunca são parciais:** registro, dia e saldo vão
  prontos na primeira resposta. Só o terceiro balão espera.
- **O que o app recebe:** a seção `education` com `facts.status: "pending"` e o
  texto fixo em `text`. O app até a build 111 ignora o `pending` e mostra o
  texto fixo. A build 112 mostra "Escrevendo um comentário…" e relê as últimas
  mensagens até o texto chegar (cerca de 1,5 s, 2,5 s, 3,5 s, 5 s, 7 s e depois
  a cada 3 s). Em 18 s desiste e mostra o texto fixo, mesmo com uma leitura
  ainda aberta. Depois de mostrado, o texto fixo fica: um comentário que chegue
  mais tarde só aparece quando a pessoa sai da conversa e volta.
- **Uma geração só:** o trabalho relê o que está gravado antes de chamar a IA,
  e a primeira gravação vence no banco, como na C2. Reenvio da mesma mensagem
  não gera de novo na mesma instância; noutra instância pode gerar duas vezes,
  mas só um texto fica.
- **Quem não ganha comentário continua sem:** conta pausada ou com a orientação
  escondida não gera. Antes de chamar a IA e de novo antes de gravar, o servidor
  confere sessão, conta, época e pausa. Se mudou, nada é gravado.
- **O histórico** devolve `pending` só para registro de hoje com até 45 s e sem
  texto gravado. Ele nunca gera nem agenda nada. Um reenvio depois dos 45 s
  espera o comentário na própria resposta, como antes.
- **Custo aceito:** o histórico decide só pela idade. Se a IA falhar (ou falhar
  no treino concluído pela tela de treino), o app espera os 18 s à toa antes do
  texto fixo.
- **Custo aceito:** dois treinos na mesma mensagem têm os comentários escritos
  ao mesmo tempo, então um não evita repetir o outro.
- **Fora do alcance:** o histórico antigo (`version=2`), que o app atual não
  usa, continua gerando na leitura, como antes.
- **Na medição:** a linha `registration_education_after_reply` do log diz o
  desfecho: `written`, `stored`, `fixed`, `refused` (conta, sessão ou pausa
  mudou) ou `failed`.
- **Alcance:** refeição por texto, foto ou resposta a uma pergunta, e treino
  registrado pela conversa. O treino concluído pela tela de treino continua
  esperando o comentário na resposta.
- **Se não der para agendar** (fora de uma requisição), o comentário é escrito
  na hora, como antes.
- **Precisa de** `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED`. Não há migration.
- **O risco que fica:** se o servidor cair entre a resposta e a gravação, o
  comentário daquele registro não existe e fica o texto fixo.
- **Medido em 14/12** (prévia `dpl_GeNeHdAvhWabwiyUiDNja8un8iL1`, fonte
  `9f5e35b2`, conta de QA, com as duas chaves novas ligadas; horas UTC):

  | Envio | POST | até o `commit` | do `commit` ao fim | comentário gravado depois do POST |
  |---|---|---|---|---|
  | omelete de 3 ovos com tomate (a frio) | 6,6 s | 4,8 s | 1,8 s | 2,1 s, texto fixo |
  | 2 bifes de 120 g | 5,4 s | 3,7 s | 1,7 s | 1,9 s, IA |
  | batata doce + tilapia | 5,9 s | 4,5 s | 1,4 s | 1,6 s, IA |
  | arroz + frango grelhado | 5,1 s | 3,9 s | 1,2 s | 2,8 s, texto fixo |
  | banana + aveia | 6,3 s | 4,8 s | 1,5 s | 2,0 s, texto fixo |
  | café da manhã: iogurte + morango | 7,5 s | 5,7 s | 1,8 s | 1,9 s, IA |
  | café da manhã: mamão | 7,2 s | 5,3 s | 1,9 s | 2,1 s, IA |
  | foto de arroz, feijão e farofa | 5,1 s | 2,9 s | 2,1 s | 2,7 s, texto fixo |

  - As quatro frases a quente sem "no café da manhã": média de 5,7 s (antes,
    8,8 s). As duas com "no café da manhã" passam antes por outra leitura da IA
    (cerca de 1,4 s) e levam 7,2 s a 7,5 s.
  - Na foto, antes desse POST há o envio e a leitura da imagem: cerca de 20 s.
  - **Onde está o resto do tempo:** cerca de 2 s são a IA lendo a frase
    (medido em três envios); 1,2 s a 2,1 s são o cartão e o dia depois do
    registro; o restante são idas ao banco em sequência (145 a 154 por registro,
    cerca de 90 só de sessão e conta).
  - `after()` funciona na Vercel: 8 de 8, inclusive com o app encerrado antes da
    gravação (encerrado 18:13:02,3; gravado 18:13:03,9; visto ao reabrir).
- **Leitura só do comentário (14/12, commit `53751e43`).** Antes, o app relia as
  últimas 5 mensagens, o servidor conferia uma por uma (cerca de 6 s) e o
  comentário aparecia 7,7 s depois da resposta. Agora o app pede só o texto que
  falta: `GET /api/mobile/v1/conversation/journal?comment=<registro>&kind=meal|workout`.
  - Responde `available` (com o texto), `fixed` (vale o texto que veio com o
    cartão), `pending` ou `restricted` (a regra clínica esconde comentários).
  - As conferências são as do histórico: conta, sessão, época e regra clínica,
    feitas depois da leitura. Não grava nada e não chama a IA.
  - O app pergunta 1,5 s depois do cartão, depois a cada 0,5 s por umas seis
    vezes, e mais devagar até 18 s. Cada registro espera por conta própria.
  - Com `restricted`, ou num servidor antigo (422
    `conversation_journal_invalid_query`), o app volta a reler a página.
  - Não há chave nova nem migration. App antigo com servidor novo não muda.
  - **Medido** na prévia `dpl_G88cScJR9D61AecyYxbe4nPQEyYM` (conta de QA, UTC):

    | Envio | comentário gravado | leitura que o encontrou | na tela | depois do cartão |
    |---|---|---|---|---|
    | 150 g de arroz + 120 g de frango | 18:44:26,4 | 18:44:27,2 | 18:44:27,7 | 3,2 s |
    | caminhada de 35 min | 18:47:35,35 | 18:47:35,49 | 18:47:35,7 | 1,9 s |
    | 2 ovos + 100 g de batata doce | 18:45:44,2 | 18:45:45,1 | fora da parte visível | — |
    | 170 g de iogurte + 100 g de morango | 18:46:14,47 | 18:46:14,49 | fora da parte visível | — |

  - Refeição de outro dia já vem com o texto fixo no cartão, sem espera.
  - **Fica sabido:** a leitura confere a época atual da conta, não a do registro.
    Depois de um "Resetar conversa", uma chamada direta da própria pessoa
    poderia ler o comentário de um treino anterior ao reset. O app não faz isso,
    e nunca vale para outra conta.
- **O comentário da IA foi recusado em 4 de 8 envios** (`unsolicited_suggestion`)
  e ficou o texto fixo. Na prévia anterior, 3 de 5: não veio desta mudança.
  Tratado em 14/12 (ver "O que o comentário diz" em `flow-paridade-whatsapp.md`).
  - Uma recusa agora faz uma segunda chamada à IA, depois da resposta e dentro
    do mesmo limite de 8 s. Ela não começa depois de 80% do limite. A resposta
    ao registro não espera por isso.
  - Log `registration_education_refused`: `kind`, `refused` (motivo e regra de
    cada tentativa) e `result` (`rewritten`, ou o motivo que ficou). Nunca leva
    o texto.
  - Medido na prévia `dpl_6fAAru4src9XPxmBobQaikqWWxoa` (14/12, 4 envios): o
    comentário ficou pronto 1,4 s depois da resposta, e 3,4 s no envio que
    precisou da segunda tentativa. O app o leu de 0,4 s a 0,7 s depois de
    gravado; no único que estava à vista, apareceu na tela em até 1,3 s
    (registro 19:26:20,1 UTC, gravado 19:26:24,0, quadro 19:26:25,3). Nos outros
    três, gravado cerca de 2 s depois do registro, ele ficou fora da tela. POST a
    quente de 5,5 s a 6,7 s; o primeiro, frio, 7,1 s.
- **Desligar:** seguro, a qualquer hora.

### `MOBILE_FLOW_FAST_SCOPE_REUSE_FEEDBACK` (14/12)

- **O que faz:** leva a regra da `SCOPE_REUSE` para a montagem da resposta. A
  checagem "antes" de cada leitura pode usar a última checagem concluída, se
  ela começou há no máximo 200 ms. A checagem "depois" é sempre nova.
- **Só funciona com** `SCOPE_REUSE` e `SCOPE_SINGLE_TRIP` ligadas.
- **O que nunca reaproveita:** pedido fechado, token, conta ou época diferente.
- **O risco que fica:** o mesmo da `SCOPE_REUSE`. Uma sessão revogada dentro
  dos 200 ms deixa começar uma operação; a checagem nova depois dela recusa e
  fecha o pedido.
- **Ganho:** nos testes, as checagens de um registro caem de 19 para 15
  (refeição), de 15 para 12 (resposta a pergunta) e de 11 para 8 (treino). Na
  prévia as idas por registro caíram de 186 a 194 para 145 a 154. O tempo foi
  medido junto com a chave anterior; o efeito isolado não foi separado.
- **Desligar:** seguro, a qualquer hora.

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
roteamento e o registro de refeição.

Desde 10/12 (commit `f799ad36`), os serviços filhos que criam a própria
checagem também usam a leitura numa ida só (`SCOPE_SINGLE_TRIP`). São eles: o
registro de refeição (`conversation-meal-command-service.ts`), a composição e a
apresentação do retorno, e a ponte do retorno original. Eles não recebem
`PARALLEL_RECHECK` nem `SCOPE_REUSE`; as checagens deles continuam em
sequência e sem compartilhar resultado.
`SCOPE_SINGLE_TOKEN` (14/12) vale no caminho principal e nos filhos, porque vai
dentro dessa mesma porta compartilhada.

A porta compartilhada roda dentro da trava do pedido todas as recusas que as
leituras separadas faziam, na mesma ordem: admin, paciente, estado clínico,
admin e paciente de novo. Assim, uma recusa vista primeiro num filho que
engole o próprio erro ainda fecha o pedido inteiro, como antes. Essa garantia
faltava na primeira versão; a revisão adversarial achou o problema e ele foi
corrigido antes do commit.

## A causa principal da lentidão (medida em 10/12/2026)

Com todas as chaves ligadas, uma refeição escrita ainda levava 26–30 s
(preview `dpl_9kzr…`, conta de QA, instância quente: 26,4 s e 390 idas ao
banco). O modelo de IA soma só uns 6 s, em três chamadas de ~2 s. O resto é
banco:

- 33 `get_mobile_current_clinical_state` (~167 ms cada) e 37
  `observe_conversation_scope_v1` (~178 ms cada) somam ~12 s. Pelo
  `pg_stat_statements` do staging, só a execução no banco leva 113 ms e 171 ms
  em média.
- Dentro do banco, ~100% desse tempo é a checagem de fuso horário
  `EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=X)`, que lê a base inteira
  de fusos do disco a cada chamada: ~49 ms medidos. A leitura do estado clínico
  faz isso três vezes: nela mesma, em `mobile_reevaluation_context_at` e em
  `mobile_signup_clinical_safety_at`. A mesma checagem está em outras 25
  funções do caminho do app: a entrada da mensagem, a gravação e a edição de
  refeição, o fechamento do dia, o peso, os treinos de força e as rotinas.

**Correção:** `supabase/migrations/20261210040000_timezone_name_cache.sql`.
Cria `private.timezone_name_exists(X)`, que responde igual à checagem antiga
a partir de uma cópia da lista de fusos, carimbada com a versão do servidor.
Se não encontra o nome, ou se a versão mudou, faz a checagem original. As 28
funções que usam a forma simples passam a chamar essa função. Nada mais muda
nelas: a guarda confere o md5 de cada corpo antes e depois. As formas com
JOIN, `COLLATE "C"` ou `lower(name)` ficam como estão: rotinas agendadas,
aviso de refeição e semana de força.

Ensaio no staging, com tudo desfeito no fim:

- a leitura do estado clínico caiu de ~146 ms para ~3 ms;
- a função nova deu a mesma resposta da antiga para os 1.196 fusos e para
  nulo, vazio, maiúsculas, abreviações (`EST`, `BRT`), `UTC+3`, `Factory`,
  `posixrules` e espaço no fim;
- o estado clínico saiu idêntico; só muda a hora em que foi lido.

**Aplicada no staging** (`xitugspwfxkcluxvrdeg`) em 10/12, com o ok do
Eduardo. Ela foi aplicada numa transação junto com o registro em
`supabase_migrations.schema_migrations`, sem `db push`. Conferido depois: 1.196
nomes guardados, RLS ligada, `anon` e `authenticated` sem permissão de executar,
e as 28 funções chamando a função nova. O preview não mudou (`dpl_9kzr…`, fonte
`50b972db`), porque a melhoria está só no banco.

| Mensagem (conta de QA) | antes | depois | refeição gravada (antes → depois) |
|---|---:|---:|---:|
| "almocei 150 g de arroz e 120 g de frango grelhado" (frio) | 30,5 s | 14,2 s | 17,7 s → 7,4 s |
| "comi 2 ovos cozidos" (quente) | 26,4 s | 11,8 s | 14,6 s → 5,2 s |

Depois da correção, cada `observe_conversation_scope_v1` leva ~35 ms e cada
`get_mobile_current_clinical_state` ~25 ms, contra ~178 e ~167 ms antes. O que
sobra: ~6 s de modelo em três chamadas e ~3 s de Auth (123 checagens de
token). Havia também 61 + 61 leituras de `admin_users` e `users` nos serviços
filhos; isso foi resolvido na seção abaixo.

Risco aceito: um nome de fuso que saia da base de fusos sem mudar a versão do
servidor continuaria aceito. O cabeçalho da migration diz que a IANA não
remove nomes. **Isso está errado**, e o texto foi mantido só porque é o que foi
aplicado. A IANA já removeu nomes raros: `US/Pacific-New` saiu em 2020b e
`Canada/East-Saskatchewan` em 2017c. Também ficaria velho se a base de fusos
do sistema operacional mudasse sem mudar o Postgres, ou se a tabela fosse
restaurada em outro servidor. Nos três casos só um nome raro e já removido
passaria. O fuso do paciente vem do app, que manda nomes atuais.

Depois de uma atualização do Postgres no Supabase, a lista guardada passa a ser
ignorada e a lentidão volta, mas a resposta continua certa. Para recuperar a
velocidade, rodar de novo `SELECT private.refresh_timezone_name_cache();`.

Revisão adversarial independente (10/12) não achou nada que mude o resultado.
Ela comparou as 28 funções linha a linha: só as 30 ocorrências mudaram, e o
cabeçalho, as permissões e as configurações ficaram iguais. Uma das funções,
`private.routine_user_timezone`, tem permissão direta para o `service_role`.
Ela só funciona quando chamada por uma das 357 funções de permissão própria do
staging; todas pertencem a `postgres`, o mesmo dono da função nova. O app nunca
a chama diretamente, e o schema `private` não fica exposto na API.

### Os serviços filhos na leitura numa ida só (10/12, tarde)

Preview `dpl_6sxr…` (`agentempp-mobile-bff-staging-5d0bne8hx`, fonte
`f799ad36`, mesmas chaves), conta de QA, mesmas mensagens:

| Mensagem | só o fuso | + filhos numa ida | refeição gravada |
|---|---:|---:|---:|
| "almocei 150 g de arroz e 120 g de frango grelhado" | 14,2 s | 12,5 s | 7,4 s → 7,3 s |
| "comi 2 ovos cozidos" (quente) | 11,8 s | 9,4 s | 5,2 s → 4,6 s |

Idas ao banco por refeição: 390 → 247. `admin_users` e `users` caíram de 61
para 1 cada, e `get_mobile_current_clinical_state` de 33 para 3. As
`observe_conversation_scope_v1` subiram de 37 para ~63, porque substituem as
leituras separadas. O cartão da refeição saiu completo, com excedente,
proteína, bloco e comentário.

O que sobra em ~9–12 s:

- ~6–7 s de modelo, em três chamadas;
- ~2,7–3,3 s de Auth: 125–129 checagens de token por mensagem. Cortar isso é
  decisão de segurança, porque muda quando uma sessão revogada é percebida, e
  não foi mexido em 10/12. Em 14/12 entrou a chave `SCOPE_SINGLE_TOKEN`,
  desligada, que tira cerca de metade delas.

"almocei…" passava pelo roteador de IA, porque o caminho rápido de
refeição escrita só cobria "comi/bebi". Isso foi resolvido na seção abaixo.

### "almocei", "jantei" e "lanchei" no caminho rápido (10/12, tarde)

Commit `66fc421f`. `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE` agora aceita também
frases que começam com "almocei", "jantei", "lanchei" ou "acabei de
almoçar/jantar/lanchar". As mesmas travas de "comi" continuam valendo, e o
roteador só decide que a mensagem é refeição. O leitor de refeição decide de
novo o que gravar. O horário da refeição é escolhido depois, como no caminho
pela IA.

A revisão independente achou frases que o atalho pegaria errado, e elas agora
vão para a IA, também com "comi":

- atividade no infinitivo ou pelo nome ("almocei 1 prato e fui correr");
- só horário, sem comida ("jantei às 20h");
- repetição ou brincadeira ("já tinha mandado", "kkk").

Preview `dpl_ATATuY7X5XLp8bK92iE5hcUqXeEd`
(`agentempp-mobile-bff-staging-epns3sj1x`), mesmas chaves. "almocei 150 g de
arroz e 120 g de frango grelhado" foi de 12,5 s para **10,6 s**, mesmo com a
instância fria. A refeição foi gravada aos 5,9 s (antes 7,3 s) e somou as mesmas
383 kcal. Sobraram duas chamadas de modelo em vez de três.

Problema antigo, que valia nos dois caminhos: no dia de hoje, o verbo não
escolhia a refeição. Isso foi resolvido na seção abaixo.

### O verbo escolhe a refeição no mesmo dia (10/12, tarde)

Commit `71f91c57`, só no registro de refeição do app. O motor compartilhado não
foi mexido. Uma mensagem do dia que começa com "almocei/almoçar",
"jantei/jantar", "lanchei/lanchar" ou "ceei/cear" (depois de "hoje", "eu" ou
"acabei de", se houver) vai para essa refeição. As palavras "almoço", "jantar"
e "lanche" já faziam isso. A ordem de prioridade continua: primeiro a refeição
escolhida no app, depois a palavra escrita, depois a regra de "ontem". O
horário da rotina fica como último recurso. Os números de nutrientes não
dependem da refeição.

A revisão independente achou onde o verbo enganaria. Nesses casos continua
valendo o horário da rotina, como antes:

- **Antes da hora da refeição:** "jantei 2 ovos" às 08:00 ou às 00:40
  provavelmente fala da noite anterior. Valem a partir de: almoço 10h, lanche
  9h, jantar 17h, ceia 19h.
- **"ontem" ou "anteontem"** em qualquer lugar da frase.
- **Verbo numa linha de baixo**, como "comi pão\njantei arroz".
- **"jantei não, …"**.

A pergunta de continuação ("qual refeição?") não mudou e continua perguntando.

Conferido no staging (preview `dpl_GX4HiUYmTcNsdAefAkoNPog3nJ8p`,
`agentempp-mobile-bff-staging-e67wxdab0`): "lanchei 2 ovos cozidos" às 11h44
foi gravado no **lanche**. Antes, a rotina dessa conta mandava esse horário
para o almoço.

Risco aceito: as janelas pessoais aprendem com a hora de envio. Um "almocei…"
mandado às 16h vira amostra de almoço às 16h. Isso já acontecia com a palavra
"almoço" e agora fica mais frequente.

Com a leitura barata, a reutilização de 200 ms de
`MOBILE_FLOW_FAST_SCOPE_REUSE` começa a valer de fato. Antes, uma checagem
levava mais que os 200 ms contados do seu início, e a reutilização nunca
acontecia.

## Ordem sugerida para ligar no staging

1. `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE` e `MOBILE_FLOW_FAST_CATALOG_READ`.
2. `MOBILE_FLOW_FAST_PARALLEL_RECHECK`.
3. `MOBILE_FLOW_FAST_SCOPE_REUSE`.
4. `MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT`.
5. Aplicar a migration (com o ok do Eduardo nomeando `xitugspwfxkcluxvrdeg`)
   e só então ligar `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP`.
6. `MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN`, sempre depois da anterior.
7. `MOBILE_FLOW_FAST_EDUCATION_AFTER_REPLY` e
   `MOBILE_FLOW_FAST_SCOPE_REUSE_FEEDBACK`.

Depois de cada chave: um registro de teste na conta de QA e a linha
`flow_intake_profile` para comparar o tempo.
