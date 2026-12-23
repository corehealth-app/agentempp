# Build de avaliação pelo cabo

Como gerar e instalar no iPhone o build de avaliação do Performe AI (conversa
nova do Flow ligada), reconstruído em 08/12/2026 a partir dos builds 82–93
que ficaram em `/private/tmp/performe-*`.

## Por que o build do Xcode "puro" não basta

O `Info.plist` do repositório só traz origem da API, Supabase, RevenueCat e
push. A conversa nova e o resto do runtime de avaliação dependem de chaves que
o produtor do build grava no `Info.plist` do app assinado:

| Chave | Valor no build 93 | O que liga |
|---|---|---|
| `PERFORME_FLOW_COMMAND_RUNTIME` | `neutral_intake_v1` | conversa nova (intakes) |
| `PERFORME_CURRENT_CLINICAL_RUNTIME` | `current_clinical_v1` | família clínica atual |
| `PERFORME_CURRENT_CLINICAL_QA_BINDING` | dicionário (abaixo) | amarra o app a UM deploy de preview do BFF |
| `PERFORME_TODAY_ENERGY_REPRESENTATION` | `field_availability_v1` | energia do dia v4 |
| `PERFORME_TRAINING_EXECUTION_RUNTIME` | `completion_v1` | execução de treino |
| `PERFORME_MOBILE_API_ORIGIN` | URL do deploy de preview do BFF | servidor do app |
| `PERFORME_SUPABASE_URL` | `https://xitugspwfxkcluxvrdeg.supabase.co` | staging |

O vínculo de QA (`App/CurrentClinicalQABinding.swift`) precisa de: `origin`
(igual à origem da API, `*.vercel.app`), `deployment_id` (`dpl_…`),
`project_id` (`prj_NTrnUNFXfmddMuci3VWjalfAoejW`), `source_manifest_sha256`
(hash do pacote de código enviado à Vercel), `receipt_sha256` (hash do recibo
`app-READY.json` do deploy) e `region` = `gru1`. Sem ele, ou com qualquer campo
fora do formato, o app cai para o runtime antigo.

## Script

`scripts/mobile/qa-cable-build.py`. Nenhuma chave fica no script nem no
repositório: ele copia as chaves `PERFORME_*` de um build anterior já
assinado (por padrão, o mais novo em `/private/tmp/performe-*`).

Só mudança no app (o servidor continua o mesmo deploy):

```bash
python3 scripts/mobile/qa-cable-build.py --out /private/tmp/performe-qa-cabo --install
```

Com um deploy de preview novo do BFF (o deploy em si exige autorização
explícita do Eduardo e segue `docs/mobile/bff-region.md`):

```bash
python3 scripts/mobile/qa-cable-build.py --out /private/tmp/performe-qa-cabo \
  --bff-ready <app-READY.json> --bff-deployment <app-DEPLOYMENT.json> \
  --bff-attempt <ATTEMPT.json> --install
```

O script:

1. parte do `Info.plist` do repositório e copia as chaves `PERFORME_*` do
   build anterior;
2. com recibos novos, troca a origem da API e monta o vínculo de QA (confere
   `READY`/`PASS`, projeto do BFF, `gru1`, deploy sem `target`);
3. roda `xcodebuild archive` em Release, assinatura de desenvolvimento da
   equipe do build anterior, bundle `com.performeai.app.dev.k6942zjtv6`,
   `FlowReminders.entitlements` e push de desenvolvimento;
4. confere assinatura, versão e que as chaves chegaram ao app, grava
   `ARCHIVE<n>-VERIFIED.json` e apaga o `Info.plist` gerado;
5. com `--install`, instala por `xcrun devicectl device install app` no iPhone
   do Eduardo (`00008110-001649510208401E`).

A pasta `--out` precisa ficar fora do repositório.

## Como publicar o preview do BFF (refeito em 09/12/2026)

O script de publicação do Codex não existe mais neste Mac. O caminho que
funcionou:

1. `npx vercel@latest login` com a conta **gestao-9664** (outra conta não
   enxerga o time; a API responde `forbidden`).
2. Pacote só com o que o servidor usa, a partir de um commit:
   `git archive HEAD -- package.json pnpm-lock.yaml pnpm-workspace.yaml
   turbo.json tsconfig.base.json biome.json apps/admin apps/mobile-bff
   apps/cli/package.json packages scripts/package.json eval/package.json`.
   **Nunca a raiz inteira:** ela tem planilhas com dados de pacientes
   versionadas. Em 10 e 11/12/2026 um script rápido descumpriu isso em 18
   prévias; desde 12/12 ele recusa o pacote que tiver CSV, zip, mídia ou chave.
   Grave o sha256 do pacote em `ATTEMPT.json`.
3. Do diretório extraído, com `VERCEL_ORG_ID` e `VERCEL_PROJECT_ID` do BFF:
   `vercel deploy --target preview --local-config apps/mobile-bff/vercel.json
   --archive=tgz` mais as configurações que existem só no deploy (não no
   projeto): `MOBILE_CONVERSATION_{PHOTOS,EARLIER_MEALS,MEAL_PLACEMENT,
   MEDIA_PROTOCOL,PRIVATE_CATALOG,PROCESSING_BRIDGE,TURN_REPLIES}_ENABLED=true`,
   `MOBILE_TRAINING_{EXECUTION,COMPLETION}_ENABLED=true`,
   `MOBILE_FLOW_MEAL_GAP_PUSH_ENABLED=true`,
   `MOBILE_FLOW_APNS_TOPIC=<bundle do app de avaliação>`,
   `MOBILE_JOURNEY_SOCIAL_ENABLED=false`, `MOBILE_FLOW_INTAKE_PROFILE=1`,
   `PERFORME_QA_OPENROUTER_OVERRIDE=1`. Os nomes foram conferidos contra o
   deploy `dpl_BoEW…` pela API; os valores vêm do código (a API não os mostra).
4. Conferir `x-vercel-id` com `gru1::gru1`, 401 sem token, e gravar
   `app-DEPLOYMENT.json` e `app-READY.json` para o `--bff-*` do script.

## Estado em 23/12/2026

- **Prévia `dpl_AtfmcoHaJDZWGhh5Ed8QSKCfkeP2`**
  (`agentempp-mobile-bff-staging-ecr5k16b0-…`), fonte `2b28c870`: refeição
  falada com vários alimentos e nome partido por "de", "dois copos de água"
  no cartão de água (1 copo = 200 ml) e o cartão do treino com a verificação
  de sessão em uma ida só. READY, gru1, 401/401, `target` nulo, as mesmas 89
  chaves da `dpl_2nXrq5…`. Pacote de 1.826 arquivos, sem CSV, zip, mídia ou
  chave. Recibos em `~/Library/Caches/performe-qa/bff-tres-audios/`.
  **Build 118** amarrado a ela, assinatura conferida, fonte limpa, instalado
  no iPhone do Eduardo pelo cabo. Uma prévia nova sempre exige build novo: a
  origem da API fica no build.

- Prévia **`dpl_9fNGXrFy22KpaGeDTYSc3QSGWNtM`**
  (`agentempp-mobile-bff-staging-1178dmnqt-…`), fonte `077fb5e3` (correções
  do QA do build 114: "no café" como contexto de refeição e câmera cancelada
  volta à conversa): READY, gru1, 401/401, `target` nulo, sem alias. As mesmas
  chaves da prévia `dpl_Dwpc…` (comparadas pela API). Recibos em
  `~/Library/Caches/performe-qa/bff-qa-cafe/`.
- **Build 115** amarrado a ela, assinatura conferida, instalado no iPhone do
  Eduardo pelo cabo em 23/12. Build em
  `~/Library/Caches/performe-qa/build115-qa-cafe/`.
- **Falha nessas três prévias (`dpl_6fAAru4…`, `dpl_Dwpc…`, `dpl_9fNG…`):**
  publicadas sem `MOBILE_CONVERSATION_PHOTOS_ENABLED=true`. O projeto tem a
  chave como `false`, então `POST /api/mobile/v1/media` de foto respondeu 503
  (`media_catalog_unavailable`) antes de criar o envio, e o app mostrou "Não
  consegui confirmar agora". O áudio não depende dessa chave e passou. Antes
  de publicar, confira a lista do passo 3 inteira, não a da prévia anterior.
- Prévia **`dpl_2oGoQytuHyeFhHjqQqTkDskF4Nse`**
  (`agentempp-mobile-bff-staging-mgsq6njxk-…`), fonte `2793bef0`, com
  `MOBILE_CONVERSATION_PHOTOS_ENABLED=true` além das demais: READY, gru1,
  401/401, `target` nulo, sem alias. Recibos em
  `~/Library/Caches/performe-qa/bff-fotos/`. **Build 116** amarrado a ela,
  assinatura conferida, instalado no iPhone do Eduardo em 23/12
  (`~/Library/Caches/performe-qa/build116-fotos/`).
- **Worker de mídia (foto e áudio) trocado em 23/12.** O anterior
  (`4dkw6hqvb`, 09/12) levava a chave de QA da OpenRouter daquele dia,
  trocada em 10/12 no servidor do app: a leitura de foto voltava 401 e o app
  mostrava "Não consegui analisar este anexo". A chave de QA atual entrou como
  variável do projeto do worker (sensível, só prévias, lida do arquivo local
  pela entrada padrão). Prévia nova **`dpl_ASh1Dry6p7iE2pbxVRunNmLs7n4u`**
  (`agentempp-media-worker-staging-bxk0uic4p-…`, iad1), fonte `42bc80aa`: o
  mesmo `8e2c5a48` do worker anterior (branch do Luan, sem as mudanças de
  catálogo que esperam o Walace) mais o registro do motivo da falha do áudio.
  O transporte `conversation_media_processing_transport_v2` do staging aponta
  para ela (desligar → preparar → configurar → ligar). Para publicar o worker:
  além das chaves do projeto, passe `INNGEST_FUNCTION_SET=media-conversation-staging`
  (sem ela o setup responde 503), e inclua no pacote os fixtures do iOS que o
  build do admin importa (`apps/ios/BodyFlow/BodyFlowTests/Fixtures/...`).
  Recibos em `~/Library/Caches/performe-qa/worker-chave3/`.
- Prévia **`dpl_2nXrq5viETVjf36QHeUm55AJDo3H`**
  (`agentempp-mobile-bff-staging-ew1k4tpds-…`), fonte `86dcd522` (correções
  do QA do build 116: a legenda "Esse foi meu lanche" sob a foto registra, e o
  arquivo de áudio espera com "Enviando áudio…"/"Ouvindo o áudio…"). Mesmas 89
  chaves de deploy da `dpl_2oGo…`, gru1, 401/401, `target` nulo. Recibos em
  `~/Library/Caches/performe-qa/bff-legenda/`. **Build 117** amarrado a ela,
  assinatura conferida e instalado pelo cabo
  (`~/Library/Caches/performe-qa/build117-legenda/`).
- O áudio continua sem transcrição: o worker registra
  `[flow-audio] transcription failed { category: 'provider_http', status: 429 }`
  (limite ou cota da conta da Groq, chave aceita).
- **Transcrição pela OpenRouter (23/12).** Prévia do worker
  **`dpl_6xaAhkbsguMr2ANKcAWoUAd8DY4T`**
  (`agentempp-media-worker-staging-apu8mzlll-…`, iad1), fonte `5ecf5c7e` (a
  mesma base `8e2c5a48` + registro do áudio + `2916033e`), com
  `CONVERSATION_AUDIO_TRANSCRIBER=openrouter`: o áudio vai como `input_audio`
  ao `google/gemini-3.8-flash` pela chave de QA da OpenRouter (prova com fala
  sintética: 2,7 s). Mesmas chaves do worker anterior mais essa. O transporte
  do staging aponta para ela. Recibos em
  `~/Library/Caches/performe-qa/worker-audio/`. Voltar para a Groq: publicar
  sem a chave `CONVERSATION_AUDIO_TRANSCRIBER`.

- Prévia **`dpl_DwpcWprypudxPo7kEkvZVc9AaveQ`**
  (`agentempp-mobile-bff-staging-fiu0qe122-…`), fonte `40a80188` (branch
  `claude/performe-design-paridade`: design do Thiago junto com a paridade):
  READY, gru1, 401/401, `target` nulo, sem alias. Mesmas 29 chaves de deploy
  da prévia `dpl_6fAAru4…` (comparadas pela API), mais
  `MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED=true`, que agora vem do
  projeto (alvo preview, autorizada pelo Eduardo em 23/12). Pacote com 1.823
  arquivos, sem CSV, zip, mídia, `.env` ou chave.
- No zsh, passe as chaves num array (`E+=(--env "K=true")` e `"${E[@]}"`):
  numa string só, o `vercel` lê tudo como o caminho e falha sem publicar.
- Recibos em `~/Library/Caches/performe-qa/bff-design-paridade/`.
- **Build 114** amarrado a ela, fonte `92945975`, assinatura conferida,
  instalado no iPhone do Eduardo pelo cabo em 23/12 (a partir das chaves do
  build 113, `--previous-app`). Se o `devicectl` disser que o aparelho "não
  está acessível", o iPhone está bloqueado ou com a tela apagada: desbloquear
  e repetir só a instalação. Build em `~/Library/Caches/performe-qa/build114-design/`.

## Estado em 14/12/2026

- Prévia **`dpl_CjNVTjARUv3Kz4QW1b1K9TVTCKo2`**
  (`agentempp-mobile-bff-staging-oi3wlgzep-…`), fonte `68d1d01a`: READY, gru1,
  401/401, `target` nulo, sem alias. Mesmas chaves da prévia de 12/12 mais
  `MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN=true`, só neste deploy. Pacote com 1.817
  arquivos, sem CSV, zip, `.env` ou chave.
- O alias `performe-ai-staging-bff.vercel.app` continua em
  `dpl_DVGjRpUgXUprZ75Dd7KEgyRtRg9Y`.
- Recibos em `~/Library/Caches/performe-qa/bff-regras-bom-dia/`.
- Nenhuma build de iPhone está amarrada a esta prévia.

## Estado em 10/12/2026

- **Preview `dpl_GX4HiUYmTcNsdAefAkoNPog3nJ8p`**
  (`agentempp-mobile-bff-staging-e67wxdab0-…`), fonte `71f91c57` (o verbo
  escolhe a refeição no mesmo dia), mesmas chaves do `dpl_ATAT…`, gru1, 401
  sem login; recibos em `~/Library/Caches/performe-qa/bff-verbo-horario/`.
  "lanchei 2 ovos cozidos" às 11h44 foi gravado no lanche (conferido no banco).
  "lanchei 1 iogurte natural" não gravou: o Flow pediu a quantidade, como já
  fazia antes. **Build 102** amarrado a ele, assinatura conferida, fonte
  limpa, instalado no iPhone do Eduardo pelo cabo na primeira tentativa, em
  10/12. É o build atual dele. Não foi ao TestFlight.

- **Preview `dpl_ATATuY7X5XLp8bK92iE5hcUqXeEd`**
  (`agentempp-mobile-bff-staging-epns3sj1x-…`), fonte `66fc421f` ("almocei",
  "jantei" e "lanchei" no caminho rápido), mesmas chaves do `dpl_6sxr…`, gru1,
  401 sem login; recibos em `~/Library/Caches/performe-qa/bff-almocei-rapido/`.
  "almocei 150 g de arroz e 120 g de frango grelhado" levou 10,6 s (antes
  12,5 s). **Build 101** amarrado a ele, assinatura conferida, fonte limpa,
  instalado no iPhone do Eduardo pelo cabo na primeira tentativa, em 10/12. É
  o build atual dele. Não foi ao TestFlight.

- **Preview `dpl_6sxrRyMw9HVFJ5g2kmjpSGPuujns`**
  (`agentempp-mobile-bff-staging-5d0bne8hx-…`), fonte `f799ad36` (serviços
  filhos com a leitura numa ida só), mesmas chaves do `dpl_9kzr…`, gru1, 401
  sem login; recibos em `~/Library/Caches/performe-qa/bff-filhos-uma-ida/`.
  Junto com a migration de fusos já aplicada no staging, uma refeição escrita
  caiu para 12,5 s ("almocei…") e 9,4 s ("comi 2 ovos cozidos", quente),
  contra 30,5 s e 26,4 s de manhã. Detalhes em `flow-fluidez-servidor.md`.
  - **Build 100** amarrado a ele, assinatura conferida, em
    `~/Library/Caches/performe-qa/build100-paridade/`. Instalado no iPhone do
    Eduardo pelo cabo em 10/12, na quarta tentativa: as três primeiras caíram
    por conexão (CoreDevice 4000, tempo esgotado); a quarta foi feita com o
    iPhone desbloqueado. É o build atual dele. Não foi ao TestFlight.
  - O build marca `dirty_worktree: true` só porque esta documentação estava
    sendo editada; o código é o do commit `f799ad36`.

- **Preview `dpl_9kzrXyVStWqUB8exd3YvATftMazA`**
  (`agentempp-mobile-bff-staging-47crmtr2e-…`), fonte `50b972db` (o "com"
  vira acompanhamento próprio), mesmas chaves, gru1, 401 sem login; recibos em
  `~/Library/Caches/performe-qa/bff-com-split/`. **Build 99** amarrado a ele,
  assinatura conferida, instalado no iPhone do Eduardo pelo cabo em 10/12 (a
  primeira instalação caiu por conexão; a segunda instalou). É o build atual
  dele; o 98 ficou com a chave morta. Não foi ao TestFlight.
  - Reteste no simulador: "no cafe da manha comi 2 ovos mexidos e 1 pao
    frances com manteiga" **registrou** (ovos mexidos 100 g 149 kcal,
    pão francês 50 g 149,9, manteiga 10 g 72,6 estimada; total 372, conferido
    no banco). Ainda 26,4 s com a instância quente.
  - "tomei um cafe com leite" e "tomei uma bebida achocolatada" não travam
    mais, mas o Flow pede "O que você comeu e em que quantidade?": o modelo
    marca "um"/"uma" como `other` e a triagem cai em
    `unaccounted_discourse`. **Próximo conserto** (ainda não feito).
  - A resposta do Flow depois da refeição saiu robótica ("este registro não
    gera crédito imediato…").
  - C4 (adiciono ou corrijo) e W10 (treinos) não foram retestados nesta rodada.
- **Chave trocada e reteste (10/12, fim da manhã).** O Eduardo trocou
  `PERFORME_OPENROUTER_QA_RC_KEY` (Preview) na Vercel. Preview novo
  **`dpl_LcKKDoM17fJryqD9J7pwwrgKzvQ3`**
  (`agentempp-mobile-bff-staging-gs9s28yqw-…`), mesma fonte `de8e0360` e
  mesmas chaves do `dpl_JGfs…`, gru1, 401 sem login; recibos em
  `~/Library/Caches/performe-qa/bff-chave-nova/`. A IA voltou a responder.
  - "comi 2 ovos cozidos" e "almocei 150 g de arroz e 120 g de frango
    grelhado" registraram; cartão e "Hoje" batem (1.693 − 146 = 1.547 kcal).
  - **Lento:** 26,4 s e 30,5 s no servidor (instância fria), 407–418 idas ao
    banco; o modelo só começa aos 8,6–12,7 s e, depois de gravar, mais
    12–13 s em devolutiva/educação/respostas do Flow (33 leituras do estado
    clínico). As chaves FAST não mostraram ganho sobre a base de 08/12
    (20–28 s). Detalhe na nota compartilhada
    `flow-velocidade-medida-20261210.md`.
  - **Falhou:** "tomei um cafe com leite" e "no cafe da manha comi 2 ovos
    mexidos e 1 pao frances com manteiga" → 503 `reference_binding`. Corrigido
    no servidor (o "com" no meio de um alimento vira acompanhamento próprio;
    ver `conversation-meal-interpretation-service.md`), ainda sem preview.
  - **Pendente (decisão):** depois de uma falha do modelo, a mensagem fica
    marcada "resultado desconhecido" e "Tentar de novo" volta 409 para
    sempre — regra de nunca pagar duas chamadas. A tela diz "Aguardando a
    confirmação do registro", o que engana.
  - **Visto, não corrigido:** "Não consegui carregar o histórico agora" depois
    de reabrir o app; a área da conversa ficou em branco uma vez antes de
    enviar.
- **Teste de ponta a ponta no simulador (10/12, manhã)** contra o
  `dpl_JGfs…`, com uma conta sintética criada pelo próprio cadastro do app
  (credenciais só em `~/Library/Caches/performe-qa/sim-e2e/`, fora do git):
  - Passaram: cadastro completo com a tela C2 e o texto "Sobre o ganho de
    massa muscular", a mensagem de boas-vindas da recomposição, a abertura do
    dia ("Bom dia…", meta, proteína e bloco), a faixa "Hoje" abrindo o Resumo
    do dia, as abas Alimentação, Treino e Jornada, e o modo escuro.
  - **Bloqueado:** toda resposta de IA. A primeira refeição por texto voltou
    "Aguardando a confirmação do registro"; o log do preview mostra
    `conversation_meal_interpreter_failure`, `stage: 'provider'`,
    `http_status: 401`. O preview usa `PERFORME_QA_OPENROUTER_OVERRIDE=1`, ou
    seja, a chave temporária `PERFORME_OPENROUTER_QA_RC_KEY`, e o provedor
    a recusa. Vale também para o build 98 do iPhone do Eduardo. Trocar a
    chave é do Eduardo; depois, publicar um preview novo (as variáveis só
    entram em deploy novo).
  - Corrigido no app: a Jornada mostrava "Próxima reavaliação: 2026-12-24"
    (data crua); agora mostra o dia como as outras telas.

- Preview **com todas as chaves de velocidade**, publicado com o ok do Eduardo
  ("sim, quero, deixe tudo o melhor possível", 10/12), depois de explicado o
  risco residual de `MOBILE_FLOW_FAST_PARALLEL_RECHECK` e
  `MOBILE_FLOW_FAST_SCOPE_REUSE` (`docs/mobile/flow-fluidez-servidor.md`):
  - Deploy **`dpl_JGfsEN2513L7z6A8Wvv6TYrQnoRZ`**
    (`agentempp-mobile-bff-staging-361w22x2q-…`), mesma fonte `de8e0360` e
    mesmas configurações do `dpl_DbVy…`, mais essas duas chaves com `true`.
  - Resultado: READY, `gru1::gru1`, 401 sem token e com token malformado.
  - **Build 98** amarrado a ele, fonte `de8e0360`, assinatura conferida,
    instalado no iPhone do Eduardo pelo cabo. É o build atual dele.
  - Recibos em `~/Library/Caches/performe-qa/bff-paridade-rapida/`.

- Preview da **paridade completa**, publicado com o ok do Eduardo ("pode
  aplicar e publicar quando terminar", 09/12 noite):
  - Deploy **`dpl_DbVydJQg1qeRxxSzPmPpwfbZFtNT`**
    (`agentempp-mobile-bff-staging-qo46zfgmg-…`), fonte `de8e0360`.
  - Mesmas configurações do preview `dpl_9c4L…`, mais com `true`:
    `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED` (C2),
    `MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED` (W3),
    `MOBILE_FLOW_FAST_CATALOG_READ`, `MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT`,
    `MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP` e `MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE`.
    **Desligadas de propósito:** `MOBILE_FLOW_FAST_PARALLEL_RECHECK` e
    `MOBILE_FLOW_FAST_SCOPE_REUSE` (risco residual descrito em
    `docs/mobile/flow-fluidez-servidor.md`; decisão do Eduardo).
  - Migrations aplicadas antes no staging `xitugspwfxkcluxvrdeg` (ensaio com
    rollback, uma transação, histórico registrado, conferência ok):
    `20261210020000_observe_conversation_scope_v1` e
    `20261210031000_conversation_journal_activity_origins`. A C2
    (`20261209230000`) foi aplicada em 09/12 noite.
  - Antes do deploy: typecheck limpo; admin 9459/9459; agent 6761/6761;
    iOS 3649 testes com só as 2 falhas antigas; BFF com só as 8 falhas
    antigas (o certificado T48 foi recertificado em `de8e0360`).
  - Resultado: READY, `gru1::gru1`, 401 sem token e com token malformado.
  - **Build 97** amarrado a ele, fonte `de8e0360`, assinatura conferida,
    instalado no iPhone do Eduardo pelo cabo. Não foi ao TestFlight.
  - Recibos em `~/Library/Caches/performe-qa/bff-paridade-completa/`.

## Estado em 09/12/2026

- Preview da **paridade com as chaves ligadas**, publicado com o ok do
  Eduardo ("Sim, preparar", 09/12 noite):
  - Deploy **`dpl_9c4LZ45CDVJa1JHGF26yiU3QDjqY`**
    (`agentempp-mobile-bff-staging-9sv7y61a8-…`), fonte `42aaf54e` (o
    servidor é o mesmo de `0c5c4f1c`; o commit só traz o iOS).
  - Mesmas configurações do preview anterior, mais
    `MOBILE_CONVERSATION_DAILY_OPENING_ENABLED`,
    `MOBILE_CONVERSATION_CORRECTION_PROPOSALS`,
    `MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED`,
    `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED` e
    `MOBILE_CONVERSATION_FLOW_AGENT_REPLIES` com `true`.
    `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED` (C2) continua sem valor: a
    migration `20261209230000` não foi aplicada.
  - Resultado: READY, `gru1::gru1`, 401 sem token e com token malformado.
  - **Build 96** amarrado a ele, fonte `42aaf54e` (o iOS da paridade:
    três balões, bom dia, vários treinos, correção pelo chat, lixeira,
    textos simples), assinatura conferida, instalado no iPhone do Eduardo
    pelo cabo (a primeira tentativa caiu por conexão; a segunda instalou).
    Não foi ao TestFlight.
  - Desligar a C3 depois de usada deixa em 503 os grupos cuja última
    operação foi exclusão (ver `docs/runbook/flow-paridade-chaves.md`). Este
    preview só serve os builds de cabo amarrados a ele.
  - Recibos em `~/Library/Caches/performe-qa/bff-paridade-chaves/`.

- Preview da **paridade com o WhatsApp, servidor completo** (C2, C4, C5,
  várias atividades e W11), publicado com o ok do Eduardo:
  - Deploy **`dpl_E9MVpLBKQKyDaLZ6Qq3AMhT93LB7`**
    (`agentempp-mobile-bff-staging-ewi1waxs6-…`), fonte `0c5c4f1c` (branch
    `claude/flow-paridade-whatsapp-5e4433`).
  - Resultado: READY, `gru1::gru1`, 401 sem token nas rotas da conversa, do
    bom dia e da janela de nutrição.
  - Mesmas configurações do preview da Onda A. **Nenhuma chave nova ligada**:
    `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED`,
    `MOBILE_CONVERSATION_CORRECTION_PROPOSALS`,
    `MOBILE_CONVERSATION_DAILY_OPENING_ENABLED`,
    `MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED`,
    `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED` e
    `MOBILE_CONVERSATION_FLOW_AGENT_REPLIES` ficaram sem valor.
  - Antes do deploy, os testes do BFF com compilação nova: 8 falhas, todas
    já existentes (fixações de compilação). Uma falha nova, a da leitura de
    imagem nas rotas de treino, foi corrigida em `0c5c4f1c`.
  - Recibos em `/private/tmp/performe-flow-paridade-w10/`.
  - **Build 95** amarrado a ele, fonte `52d7557f`, assinatura conferida,
    instalado no iPhone do Eduardo pelo cabo em 09/12. O código do iOS é o
    mesmo do build 94, então a tela é a mesma: o build só troca o servidor.
    Saiu do plist privado de chaves (`--previous-keys … --team K6942ZJTV6`).
    Recibos do deploy copiados para `~/Library/Caches/performe-qa/bff-paridade-w10/`
    (o `app-READY.json` foi refeito no formato que o script confere:
    `health: PASS` e as sondas 401/401/gru1). Build em
    `~/Library/Caches/performe-qa/build95-paridade/`. Não foi ao TestFlight:
    o app do Roberto continua no deploy antigo.

- Preview da **Onda A da paridade com o WhatsApp**:
  - Deploy **`dpl_DCANNzWXL2dkNb1dHYbwSRN3BQmc`** (`agentempp-mobile-bff-staging-ik42zxgnp-…`), fonte `63d6568a` (branch `claude/flow-paridade-whatsapp-5e4433`, que contém a Entrega 0 `9379786f`).
  - Resultado: gru1::gru1, READY, 401 sem token.
  - Configurações iguais às do preview da Entrega 0. `MOBILE_FLOW_APNS_TOPIC` vem do bundle do build 93. `MOBILE_CONVERSATION_FLOW_AGENT_REPLIES` **não** foi definida, então o Flow completo na conversa segue desligado.
  - Recibos em `/private/tmp/performe-flow-paridade-ondaA/`.
  - Ainda sem build de iPhone amarrado a ele.

- Preview novo **`dpl_7VJVAR1TsqiSJYB4oXmBNvW7rwDw`**
  (`agentempp-mobile-bff-staging-j4m3ouh3v-…`), fonte `9379786f` (Entrega 0
  do plano de fluidez, com a observabilidade de visão), gru1, READY. Recibos
  em `/private/tmp/performe-flow-fluidez-e0/`.
- **Build 94** amarrado a ele, instalado no iPhone pelo cabo em 09/12. Os
  builds anteriores em `/private/tmp` foram esvaziados pela limpeza do macOS
  (arquivos com mais de 3 dias), então o 94 saiu de um plist privado de
  chaves: `--previous-keys ~/Library/Caches/performe-qa/staging-keys.private.plist
  --team K6942ZJTV6`. Guarde builds e chaves em `~/Library/Caches/performe-qa/`,
  nunca em `/private/tmp`. Sem chave do RevenueCat (cobrança não configurada,
  como antes) e push em `sandbox`.

## Estado em 08/12/2026

- Último build encontrado: **93** (04/12), fonte `d4484c08`, amarrado ao
  deploy de preview do BFF `dpl_BoEW6JSGMxwkgMxkjS8PQqYfufzo` (gru1),
  instalado no iPhone pelo cabo e também enviado ao TestFlight.
- Os builds 89–92 eram amarrados a `dpl_EBTU6UYs7JTgycTg9HXzSjRSNVMs`.
- Ligar a gravação das fotos reais (`vision_readings`) exige um build novo
  amarrado a um deploy do BFF publicado a partir de
  `claude/performe-vision-observability` (ou de branch que a contenha).
