# Performe AI: guia para instalar, testar e analisar o app (24/12/2026)

Para o Luan. Explica o que instalar, como rodar o app e o servidor, como testar
tudo e o que hoje está fora do esperado. A última seção é a análise completa:
velocidade, UI/UX e defeitos.

Este repositório é **público**. Este documento não traz chave, senha, e-mail
nem dado de paciente. Os valores das variáveis de ambiente chegam por um canal
privado, nunca por este repositório (ver §4).

Estado de referência: branch `claude/performe-design-paridade`, servidor do
app publicado como prévia no staging e o build 118 do iPhone.

---

## 1. O produto em 1 minuto

- O produto é **só o app iOS Performe AI**, com o assistente **Flow**. O nome
  técnico interno continua `BodyFlow`.
- O Flow é uma conversa. A pessoa registra refeições por texto, foto ou áudio,
  treinos, água e peso, e vê quanto ainda pode comer no dia.
- Onde fica cada parte:

| Parte | Onde fica |
|---|---|
| App iOS (SwiftUI) | `apps/ios/BodyFlow` |
| Servidor do app: rotas | `apps/admin/src/app/api/mobile/v1` |
| Servidor do app: serviços | `apps/admin/src/lib/mobile-api` |
| Publicação do servidor do app (BFF) | `apps/mobile-bff`, que reaproveita `apps/admin/src` |
| Motor do Flow (compartilhado) | `packages/agent`, entrada `processAuthenticatedMessage` |
| Worker de mídia (foto e áudio) | `packages/inngest-functions` (Inngest), projeto Vercel próprio |
| Banco | Supabase. **Só o staging**, ref `xitugspwfxkcluxvrdeg` |

- Leia antes de mexer: `CLAUDE.md` na raiz e `docs/CALCULO-MPP.md`. Toda
  fórmula de meta, balanço e bloco 7700 está travada por teste.

### Cuidados que não podem falhar

1. **Existe uma produção antiga** (Supabase `xuxehkhdvjivitduarvb`, Vercel
   `agentempp.vercel.app`). Nunca toque nela: nem leitura de dado pessoal, nem
   escrita, migration, cron ou deploy.
2. **`bash scripts/deploy.sh` publica essa produção antiga.** Nunca rode.
3. `pnpm db:reset` e `db:push` agem no projeto Supabase que estiver ligado.
   Confira o ref antes de qualquer comando contra banco.
4. **Repositório público.** Há planilhas antigas versionadas na raiz. Nunca
   acrescente dado de paciente, chave ou `.env`, e nunca empacote a raiz
   inteira num deploy.
5. O código do agente de WhatsApp (encerrado) passa pelo **mesmo motor** do
   Flow. Não acione nem altere esse código. Estão nele `processMessage`, o
   Playground, `apps/cli` e as funções de envio.
6. O `git stash` é compartilhado entre worktrees. Para guardar trabalho, use
   um commit temporário.
7. Todo deploy, mudança de chave, migration ou build para outras pessoas só
   acontece com ok do Eduardo.

---

## 2. O que instalar no Mac

| Ferramenta | Versão | Observação |
|---|---|---|
| macOS + **Xcode** | Xcode 26.6 ou mais novo (testado no 27.3) | Projeto: iOS 18.0 no mínimo, Swift 6.0 com concorrência estrita, só iPhone. Abra o Xcode uma vez para instalar os componentes e um simulador de iPhone |
| Command Line Tools | do mesmo Xcode | `xcode-select -p` precisa apontar para o Xcode |
| Homebrew | atual | para instalar o resto |
| **Node** | 22 (`.nvmrc`) | use `nvm` ou `fnm` |
| **pnpm** | 10.33.2 (`packageManager` no `package.json`) | `corepack enable` já pega a versão certa |
| Python 3 | 3.9 ou mais novo | o script de build pelo cabo só usa a biblioteca padrão |
| Git e GitHub CLI (`gh`) | atuais | clonar, abrir PR |
| Vercel CLI | atual (`npx vercel@latest`) | ler logs do servidor do app |
| Supabase CLI | 2.95 ou mais novo (já vem como dependência) | SQL de leitura no staging |
| `jq` | atual | ler logs em JSON |

Turbo, Biome e TypeScript vêm com o `pnpm install`.

**Pacotes Swift**, baixados sozinhos pelo Xcode: swift-markdown 0.8.0,
supabase-swift 2.55.1 e purchases-ios-spm 5.99.2 (RevenueCat).

**iPhone físico** (opcional, mas necessário para câmera, microfone e
velocidade real):
- Ative o "Modo de desenvolvedor" no iPhone.
- O Eduardo precisa incluir você no time Apple Developer do projeto.
- Um cabo USB.

### Primeiros comandos

```bash
git clone https://github.com/corehealth-app/agentempp.git
cd agentempp
git checkout claude/performe-design-paridade
corepack enable
pnpm install
pnpm typecheck
```

---

## 3. Acessos e checklist de entrada

| Acesso | Situação em 24/12 | Para quê |
|---|---|---|
| GitHub `corehealth-app/agentempp` (escrita) | **liberado** | branch e PR |
| Vercel, time do projeto | **liberado** (você já é dono do time) | logs, variáveis, prévias. Publicar continua exigindo ok do Eduardo |
| Apple Developer (time do projeto) | pedir ao Eduardo | instalar no seu iPhone pelo cabo e push. Para o simulador não precisa |
| Supabase do staging | ver a observação abaixo | SQL de leitura e logs |
| Conta de teste do app | criar você mesmo, pelo cadastro do app no build de avaliação | entrar no app. Nunca use conta de paciente nem a do Eduardo |

**Supabase.** O staging (`xitugspwfxkcluxvrdeg`) é uma *branch* do Supabase,
e o acesso ao painel é dado por organização: ele alcançaria também a produção
antiga. Por isso esse acesso fica a critério do Eduardo. Para
quase tudo você não precisa dele: o servidor do app já fala com o staging, e
os logs de cada envio ficam na Vercel (§5.5).

**Checklist**
1. Aceitar o convite do GitHub e clonar (§2).
2. Instalar as ferramentas (§2) e rodar `pnpm install` e `pnpm typecheck`.
3. Fazer login na Vercel CLI (`npx vercel@latest login`) e baixar as
   variáveis do staging (§4).
4. Rodar os testes (§5.1) e abrir o app no simulador com os cenários (§5.2).
5. Pedir ao Eduardo a entrada no time Apple, para testar no iPhone (§5.3).
6. Seguir o roteiro (§6) e anotar cada achado com frase exata, horário e print.

## 4. Variáveis de ambiente (só os nomes)

**Os valores nunca entram no repositório**, que é público. Como você é dono
do time da Vercel, baixe-os direto do projeto do servidor do app no staging,
sem zip e sem passar por chat:

```bash
cd apps/admin
npx vercel@latest link --yes --scope gestao-9664s-projects --project agentempp-mobile-bff-staging
npx vercel@latest env pull .env.local --environment=preview
```

- O `.env.local` é ignorado pelo git. Nunca cole esses valores em issue, PR,
  print ou chat aberto.
- Se o comando de `link` não achar o time, rode `npx vercel@latest teams ls`
  e use o nome que aparecer.
- As chaves de função (`MOBILE_*`) são passadas em cada publicação da prévia
  (ver `docs/mobile/qa-build-cabo.md`). Para rodar o servidor local com o
  mesmo comportamento, acrescente ao `.env.local` as chaves listadas abaixo
  como ligadas, cada uma com o valor `true` (salvo onde o valor vem indicado).
- Variáveis marcadas como sensíveis na Vercel podem vir vazias. Nesse caso,
  peça ao Eduardo só a que faltar.
- O worker de mídia tem as próprias variáveis, no projeto
  `agentempp-media-worker-staging`.
- O `.env.example` da raiz é da época do WhatsApp e está desatualizado: vale
  esta lista.

**Segredos do servidor do app**
- Supabase: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`,
  `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`
- Modelos: `OPENROUTER_API_KEY`, `HELICONE_API_KEY`
- Assinatura (RevenueCat): `REVENUECAT_WEBHOOK_SIGNING_SECRET`,
  `REVENUECAT_WEBHOOK_ENVIRONMENT`, `REVENUECAT_PRODUCT_PLAN_MAP`
- Leitura de foto: `VISION_OBSERVABILITY_USER_SALT`,
  `VISION_OBSERVABILITY_CATALOG_VERSION`

**Trava por projeto.** O servidor confere o ref do Supabase e se recusa a rodar
contra outro.
- `MOBILE_CURRENT_CLINICAL_PROJECT_REF`
- `MOBILE_DAY_CLOSE_PROJECT_REF`
- `MOBILE_EVALUATION_ACCESS_PROJECT_REF`
- `MOBILE_PASSWORD_RECOVERY_PROJECT_REF`
- `MOBILE_REVENUECAT_BILLING_PROJECT_REF`
- `MOBILE_SIGNUP_BODY_PHOTOS_PROJECT_REF`
- `MOBILE_SIGNUP_COMPLETION_INTENTS_PROJECT_REF`
- `MOBILE_STRENGTH_WEEK_PROJECT_REF`
- `MOBILE_WORKOUT_REGISTRATION_PROJECT_REF`
- e também: `MOBILE_EVALUATION_ACCESS_ACTOR_ID`, `MOBILE_EVALUATION_ACCESS_DAYS`,
  `MOBILE_DAY_CLOSE_FROM`, `MOBILE_ONBOARDING_LEGAL_ORIGINS`

**Worker de mídia e Inngest**
- Transcrição: `OPENROUTER_API_KEY`, `GROQ_API_KEY`,
  `CONVERSATION_AUDIO_TRANSCRIBER` (`openrouter` no staging),
  `CONVERSATION_AUDIO_TRANSCRIBER_MODEL`
- `INNGEST_FUNCTION_SET=media-conversation-staging`: sem ela, o setup responde
  503
- `INNGEST_SYNC_URL`, `MOBILE_CONVERSATION_PROCESSING_SOURCE_SHA`,
  `MOBILE_CONVERSATION_PROCESSING_WORKER_PROJECT_ID`,
  `VERCEL_AUTOMATION_BYPASS_SECRET`
- Push: `MOBILE_FLOW_APNS_TEAM_ID`, `MOBILE_FLOW_APNS_TOPIC`,
  `MOBILE_FLOW_APNS_{DEVELOPMENT|PRODUCTION}_KEY_ID`,
  `MOBILE_FLOW_APNS_{DEVELOPMENT|PRODUCTION}_PRIVATE_KEY`

**Chaves de função ligadas na prévia do staging.** A tabela completa e o
estado de cada uma estão em `docs/runbook/flow-paridade-chaves.md`.
- Conversa: `MOBILE_CONVERSATION_{PHOTOS,EARLIER_MEALS,MEAL_PLACEMENT,MEDIA_PROTOCOL,PRIVATE_CATALOG,PROCESSING_BRIDGE,TURN_REPLIES}_ENABLED`
- Conversa: `MOBILE_CONVERSATION_{DAILY_OPENING_ENABLED,CORRECTION_PROPOSALS,MEAL_ITEM_REMOVAL_ENABLED,WORKOUT_ACTIVITIES_ENABLED,FLOW_AGENT_REPLIES,ESTIMATE_UNRECOGNIZED_ENABLED,MEASUREMENT_PROPOSALS_ENABLED}`
- Velocidade: `MOBILE_FLOW_FAST_{CATALOG_READ,EDUCATION_AFTER_REPLY,MEDIA_PROCESS_WAIT,PARALLEL_RECHECK,SCOPE_REUSE,SCOPE_REUSE_FEEDBACK,SCOPE_SINGLE_TOKEN,SCOPE_SINGLE_TRIP,TEXT_MEAL_ROUTE}`
- Outras: `MOBILE_TRAINING_{EXECUTION,COMPLETION}_ENABLED`,
  `MOBILE_FLOW_MEAL_GAP_PUSH_ENABLED`, `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED`,
  `MOBILE_FLOW_INTAKE_PROFILE=1`, `MOBILE_JOURNEY_SOCIAL_ENABLED=false`
- Só para QA: `PERFORME_QA_OPENROUTER_OVERRIDE=1` com
  `PERFORME_OPENROUTER_QA_RC_KEY`

**App iOS.** Os valores entram por um xcconfig privado ou pelo script de
build; nenhum vem do repositório.
- `Resources/Info.plist` lê `PERFORME_MOBILE_API_ORIGIN`,
  `PERFORME_SUPABASE_URL`, `PERFORME_SUPABASE_PUBLISHABLE_KEY`,
  `PERFORME_REVENUECAT_PUBLIC_KEY` e `PERFORME_FLOW_PUSH_ENVIRONMENT`.
- O build de avaliação ainda usa `PERFORME_FLOW_COMMAND_RUNTIME`,
  `PERFORME_CURRENT_CLINICAL_RUNTIME`, `PERFORME_CURRENT_CLINICAL_QA_BINDING`,
  `PERFORME_TODAY_ENERGY_REPRESENTATION` e
  `PERFORME_TRAINING_EXECUTION_RUNTIME`.
- A leitura fica em `App/PerformeRuntimeConfiguration.swift` e
  `App/FlowConversationRuntimeComposition.swift`.
- Sem esses valores, o app em Debug abre no **modo demonstração**.

---

## 5. Como rodar

### 5.1 Testes automáticos

```bash
pnpm typecheck
pnpm --filter @mpp/agent test        # regras de cálculo travadas
pnpm --filter @mpp/admin test        # servidor do app (~8.850 testes)
pnpm --filter @mpp/providers test
pnpm --filter @mpp/inngest-functions test
```

- O `@mpp/mobile-bff` tem testes de superfície de build que exigem a pasta
  `.next` compilada. Sem ela, cerca de 57 falham com ENOENT, e isso é esperado.
- App iOS (troque o simulador por um que exista na sua máquina:
  `xcrun simctl list devices`):

```bash
xcodebuild test -project apps/ios/BodyFlow/BodyFlow.xcodeproj -scheme BodyFlow \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:BodyFlowTests
```

### 5.2 App no simulador, sem servidor (o jeito mais rápido de ver a UI)

Abra `apps/ios/BodyFlow/BodyFlow.xcodeproj`, escolha o esquema `BodyFlow` e um
simulador, e rode (⌘R). Em Debug existem conversas de teste prontas
(`Features/PreviewSupport/FlowConversationScenario.swift`). Ponha estes
argumentos em *Scheme › Run › Arguments* ou use:

```bash
xcrun simctl launch booted com.bodyflow.app --ui-testing --ui-testing-prompt14-loaded \
  --ui-testing-conversational-navigation --ui-testing-flow-conversation=historico
```

- Cenários: `vazia`, `historico`, `salva`, `enviando`, `pergunta`, `conversa`,
  `pendente`, `sem-internet`, `entrega-incerta`, `foto`, `medida`.
- Extras: `--ui-testing-flow-conversation-delay=<segundos>`,
  `--ui-testing-flow-conversation-send=<texto>`, `--ui-testing-flow-home`.
- Teste também tema claro e escuro e letra grande. No simulador: *Settings ›
  Accessibility › Display & Text Size*.

### 5.3 App de verdade, falando com o staging

- O app **só aceita servidor `https`**, e a conversa nova exige uma prévia
  `*.vercel.app` amarrada no build. Por isso o simulador e o iPhone **não
  conversam com o `localhost`**.
- O caminho real é: prévia do servidor do app no staging (ok do Eduardo) →
  build amarrado a ela → instalação.
- **Cada prévia nova exige um build novo**, porque o endereço fica gravado no
  app.
- Build e instalação pelo cabo: `scripts/mobile/qa-cable-build.py`. O passo a
  passo e o histórico de cada build estão em `docs/mobile/qa-build-cabo.md`.
  - Passe `--device <UDID do seu iPhone>`.
  - O script copia as chaves de um build anterior ou de um plist privado
    (`--previous-keys`), que fica **fora** do repositório.
  - Guarde a saída fora do repositório e fora de `/private/tmp`, que o macOS
    limpa em cerca de 3 dias.
  - Se o `devicectl` disser "não acessível", desbloqueie o iPhone e repita.
- Como publicar a prévia do servidor do app: `docs/mobile/qa-build-cabo.md`
  ("Como publicar o preview do BFF") e `docs/mobile/bff-region.md`.
  - Pacote só com `git archive` dos caminhos listados (nunca a raiz).
  - Região `gru1`.
  - Conferir 401 sem login e a lista inteira de chaves. Em 23/12 faltou
    `PHOTOS` e as fotos responderam 503.

### 5.4 Servidor local (rotas e testes por `curl`)

```bash
pnpm --filter @mpp/admin dev   # http://localhost:3000/api/mobile/v1
```

- Precisa do `apps/admin/.env.local` com os valores do staging.
- O `mobile-bff` não tem `dev` próprio.
- Use o servidor local para depurar rotas e serviços. O app continua indo à
  prévia.

### 5.5 Ver o que aconteceu num envio

- **Logs do servidor do app:** cada envio grava uma linha
  `[mobile-api] flow_intake_profile`. Ela traz o tempo total, cada chamada ao
  banco com contagem e milissegundos, partida a frio e região.

```bash
npx vercel@latest logs --project prj_NTrnUNFXfmddMuci3VWjalfAoejW \
  --since 1h --query 'flow_intake_profile' --json --records-only -n 200
```

- A Vercel guarda pouco tempo de log. Baixe logo depois do teste.
- **Worker de mídia:** procure `[flow-audio]` e `[flow-photo]` nos logs do
  projeto `agentempp-media-worker-staging`.
- **Banco (só leitura, staging):**
  - `private.conversation_media_assets_v2`: status e transcrição de cada mídia.
  - `private.conversation_meal_semantic_results`: o que o intérprete devolveu.
  - `private.conversation_meal_decisions`: registrou ou não, e por quê.
  - `public.messages`, `public.workout_logs`, `public.daily_snapshots`.
  - Escrita em `daily_snapshots`, `meal_logs` e `user_progress` exige ok
    explícito do Eduardo.

---

## 6. Roteiro de teste completo

- Use a conta de teste do staging.
- Marque o horário de cada envio para cruzar com o log.
- Tudo o que você registrar fica na conta. Treino ainda não tem "desfazer"
  (D08).

| # | Área | O que fazer | O que deve acontecer |
|---|---|---|---|
| 1 | Abertura | Fechar o app de vez e abrir | Conversa utilizável em menos de 1,5 s, faixa "Hoje" preenchida |
| 2 | Texto | "Almocei 120 g de arroz e 100 g de frango grelhado" | Bolha na hora, etapas visíveis, card do almoço com kcal e proteína, faixa "Hoje" atualizada |
| 3 | Texto sem gramas | "Almocei arroz, feijão e um filé de frango grelhado" | Pergunta de quantidade, sem "não entendi" (corrigido no build 118, falta conferir) |
| 4 | Foto | Câmera no campo, prato com legenda "Esse foi meu almoço" | Card com os itens. Se perguntar a porção, deve haver botão rápido |
| 5 | Áudio gravado | Segurar o microfone: "Fiz 30 minutos de caminhada" | "Enviando áudio…", "Ouvindo o áudio…", treino registrado |
| 6 | Áudio de arquivo | "+" › Selecionar áudio | O arquivo fica pronto na primeira escolha (hoje às vezes falha, D07) |
| 7 | Água | "Bebi dois copos de água" e "bebi 500 ml de água" | Cartão "400 ml" / "500 ml" para conferir e Salvar |
| 8 | Peso | "Pesei 82,4" | Cartão de peso com Salvar |
| 9 | Treino | "Fiz 40 minutos de musculação" | Registro em poucos segundos (antes do build 118 levava ~15 s no servidor) |
| 10 | Correção | "Troca o frango por carne moída" | Ajuste aplicado ao item, sem somar outro |
| 11 | Desfazer | Remover um item e desfazer o registro inteiro | O dia volta ao valor anterior |
| 12 | Pergunta | "Quanto ainda posso comer hoje?" | Resposta com o valor da faixa "Hoje", sem conta diferente |
| 13 | Sem internet | Modo avião, enviar, voltar a rede | "Não enviou. Tentar de novo"; nada duplicado |
| 14 | Troca de aba | Enviar e trocar de aba no meio | O envio continua |
| 15 | Telas | Hoje, Plano, Progresso, Perfil em claro, escuro e letra grande | Nada cortado, nada em inglês, nenhum termo técnico, nenhum "MPP" |
| 16 | Acessibilidade | VoiceOver na conversa e nos cards | Cada botão com nome claro |

---

## 7. Análise completa: o que está fora do esperado

Fontes:
- os relatórios de QA dos builds 114 a 117 e do teste de áudio;
- os logs `flow_intake_profile` de 23/12;
- o plano "Flow mais rápido, mais bonito e mais simples";
- as decisões do designer de 22 e 23/12;
- a leitura do código desta branch.

O cliente (o médico responsável pelo método) resumiu o problema assim: "muito
lento ao enviar, layout ruim, usabilidade ruim".

### 7.1 Velocidade

| Momento | Meta | Medido | Situação |
|---|---|---|---|
| Refeição por texto (servidor) | 4–6 s | p50 6,1 s, p90 8,1 s (a quente 3,3–3,9 s; 6 de 8 envios a frio) | perto a quente, fora a frio |
| Conversa sem registro | 4–5 s | p50 3,1 s, máximo 6,7 s | perto |
| Foto (na tela) | 7–10 s | cerca de 31 s | muito fora |
| Áudio de 3 s (na tela) | — | cerca de 34 s (12–13 s só na transcrição) | muito fora |
| Treino (servidor) | como texto | 15,5–17,8 s com 540 idas ao banco; duas atividades: 27,6 s com 1.057 idas | corrigido no build 118 para uma atividade, **falta medir** |
| Abrir o app | menos de 1,5 s | cerca de 30 s em 10/12, sem medição recente | não verificado |
| Toque → bolha | menos de 0,1 s | bolha otimista existe; não medido no aparelho | não verificado |

**Onde o tempo ainda está**
- **Verificação de sessão repetida.** Cada operação no banco é cercada por uma
  checagem de login, conta e estado clínico.
  - O treino fazia 139 dessas checagens antes da correção.
  - A refeição ainda faz 26 a 47 checagens de ida única, o que soma 1,3 a 2,8 s.
  - Arquivos: `conversation-current-scope.ts`, `conversation-intake-store.ts`
    e `conversation-intake-driver.ts`.
- **Partida a frio.** 61 de 204 requisições pegaram o servidor dormindo, o que
  custa +3 a 6 s. O app não "acorda" o servidor ao abrir.
- **Conversa.** A tabela `messages` é lida 12 a 14 vezes por envio e o
  contexto do plano 8 vezes.
- **Consultas depois do envio.** Cerca de 6 a 7 `GET /intakes/:id` por envio,
  de cerca de 0,56 s cada.
- **Mídia.** Foto: leitura pelo modelo de visão mais admissão com 102 idas ao
  banco. Áudio: transcrição de 12 a 13 s via OpenRouter.

**Próximas otimizações, em ordem**
1. Medir o treino no build 118 (de 540 para cerca de 80 idas) e tratar o
   caso de duas atividades: `conversation-intake-runtime.ts` e
   `docs/mobile/conversation-workout-multiple-activities.md`.
2. Uma checagem de sessão por fase, e não por operação, na refeição
   (ganho estimado de 1 a 2,5 s).
3. Guardar durante a requisição as leituras de `messages` e do contexto do
   plano: `flow-chat-service.ts`, `conversation-turn-replies.ts` e
   `current-flow-draft-authority.ts`.
4. Aquecer o servidor ao abrir o app e ao voltar ao primeiro plano
   (`Core/Networking/MobileAPITransport.swift`). Avaliar instância mínima no
   BFF.
5. Áudio: testar outro modelo de transcrição
   (`packages/providers/src/stt/openrouter.ts`) e mandar a transcrição junto
   com a resposta.
6. Foto: preparar a imagem enquanto a pessoa digita
   (`MealMediaPreparation.swift`). Mudanças no resultado da leitura esperam a
   rodada da nutricionista.
7. Medir abertura e toque → bolha no iPhone com os signposts de
   `Core/Telemetry/FlowTimeline.swift`.

### 7.2 UI/UX: o que foi planejado e como está

| Item | Estado | Onde ver |
|---|---|---|
| 5 abas com o Flow no centro; sem menu "Mais" | feito | `App/AppTab.swift`, `AppShellView.swift` |
| Conversa como tela inicial | **divergente**: abre em Hoje. Flow → home → campo → conversa empilhada | `FlowHomeView.swift` |
| Foto e áudio dentro do campo, como no WhatsApp | feito | `FlowNeutralIntakeTranscriptContent.swift` |
| Faixa "Hoje" no topo | parcial: valor do servidor, mas sem a cor da marca, sem zoom para o Resumo e com decimais ("107,2 g") | `Transcript/FlowTodayStripView.swift` |
| Card de refeição visual | parcial: na maioria dos casos ainda aparece o texto do servidor ("P 1,7 g · C 36,5 g · G 0,5 g"), mais um balão "Seu dia hoje" repetido | `Transcript/FlowMealCardView.swift` |
| Uma transcrição só (fim das listas empilhadas) | feito | `Transcript/FlowTranscriptReducer.swift` |
| Botões rápidos de resposta | parcial: só tipo de refeição e quantidade; pergunta de nome abre formulário | `Transcript/FlowQuickReplyBar.swift` |
| Etapas da espera e paciência aos 8 e 30 s | feito (falta "Registrando") | `FlowCopy.swift` |
| Conferência automática do pendente | feito | `automaticCheckSchedule` |
| Linguagem simples | parcial: sobram "Fuso", "Retorno da confirmação original", erros de "cálculo nutricional… não registrou consumo" e cerca de 284 textos soltos fora do catálogo | `FlowConversationJournalV3Content.swift` (~126–138) |
| "MPP" escondido | feito | `Progress/ProgressDisplayName.swift` |
| Conversa vazia com sugestões | feito no código, não visto no aparelho | `FlowConversationView.swift` |
| Comemoração ao registrar | feito, mas cobre a conversa por cerca de 7 s a cada registro | `RegistrationVictoryView` |
| Lista sob demanda (`LazyVStack`) | divergente: `VStack` de propósito por defeito de rolagem | `FlowConversationView.swift` (~437) |
| Tema segue o iPhone | feito; escuro não conferido no aparelho | `BodyFlowAppearance` |
| Letra grande (Dynamic Type) | parcial: 18 tamanhos fixos | FlowChat, FlowHome |
| Animações (bolha subindo, contagem, cascata) | parcial: `BodyFlowCountUp` não é usado na conversa | `DesignSystem/BodyFlowMotion.swift` |
| Acessibilidade | parcial, sem auditoria | — |
| Carregamentos com esqueleto | feito; ainda há `ProgressView` solto | `FlowConversationView.swift` (~253, ~271) |

**Os 10 problemas que um testador encontra primeiro**
1. **Foto lenta e frágil.** Leva cerca de 31 s e pode terminar em "Qual é o
   nome correto de 'pão na chapa'?".
2. **Áudio de cerca de 34 s.** O texto transcrito não aparece. Treino por áudio
   não tem "desfazer". O arquivo às vezes falha na primeira escolha.
3. **Treino lento** se a correção do build 118 não se confirmar.
4. **Registro de refeição em bloco de texto.** Três balões (registro, "Seu dia
   hoje" e comentário), abreviações P/C/G, e o comentário pode ficar fora da
   tela.
5. **Foto vira "📎 Anexo" no histórico** depois de recarregar
   (`FlowChatAttachmentView.swift` ~68, `FlowTranscriptRowView.swift` ~506).
6. **A comemoração tapa a conversa** por cerca de 7 s a cada registro.
7. **Três toques até poder digitar.** A barra de abas e a faixa tiram altura da
   conversa.
8. **Perguntas sem botão rápido.** "Responder" é discreto e abre formulário.
9. **Partida a frio.** O primeiro envio depois de um tempo parado leva +3 a 6 s.
10. **Números e termos.** Decimais ("473,6 kcal"), "Fuso", erros técnicos e
    textos fora do catálogo.

### 7.3 Defeitos em aberto

Gravidade: alta trava ou engana; média atrapalha; baixa é acabamento.

| ID | Área | Sintoma | Como reproduzir | Status | Grav. |
|---|---|---|---|---|---|
| D01 | conversa/áudio | Refeição falada com vários alimentos era recusada (nome partido no "de") | Áudio "Almocei arroz, feijão e um filé de frango grelhado" | corrigido no código (build 118), falta conferir | alta |
| D02 | água | "Bebi dois copos de água" não virava cartão; o Flow respondia "acesse o app" | a frase | corrigido no código (build 118, 1 copo = 200 ml), falta conferir | alta |
| D03 | treino | Registro de treino com cerca de 15 s no servidor | qualquer treino | corrigido no código (build 118), falta medir | alta |
| D04 | água | Frase sem volume ou sem "de água" vai para o modelo de conversa ("Bebi 500 ml" já virou refeição incerta) | "bebi 500 ml", "bebi uma garrafa de água" | aberto | média |
| D05 | água/peso | Fora da faixa sem explicação: 9.000 ml respondeu "Anotado!"; 500 kg perguntou se é comida | "bebi 9000 ml", "pesei 500 kg" | aberto | média |
| D06 | foto | "Pão na chapa" é lido mas não está no catálogo; nada registra | foto de pão tostado | bloqueado: catálogo e leitura de foto congelados até a rodada da nutricionista | alta |
| D07 | áudio | Arquivo não fica pronto na primeira escolha ("Não foi possível preparar este anexo") | "+" › Selecionar áudio › .m4a | aberto | média |
| D08 | treino | Treino registrado não pode ser desfeito (cartão só tem Fechar/Continuar) | registrar treino e procurar como desfazer | aberto | alta |
| D09 | conversa | Depois de 5 min, apagar a refeição inteira não foi encontrado (incerto) | registrar, esperar, tentar apagar | aberto | média |
| D10 | áudio | A transcrição não aparece na conversa ("Áudio enviado 3 s") | qualquer áudio | aberto | média |
| D11 | conversa | Perguntas pendentes não podem ser dispensadas | provocar "Qual é o nome correto de…?" | aberto | média |
| D12 | áudio | Gravação ao vivo testada uma vez; cancelar por gesto nunca testado | segurar o microfone, arrastar para cancelar | aberto (sem cobertura) | média |
| D13 | velocidade | Foto e áudio acima de 30 s na tela; refeição a frio 6–10 s | cronometrar | aberto | alta |
| D14 | conversa | Troca de item com passos demais (Aplicar abre editor que pede Salvar) | "troca o frango por carne moída" | aberto | baixa |
| D15 | telas | Atalho Peso atrás da barra inferior; peso encoberto em Progresso | tela inicial do Flow; Progresso | aberto | baixa |
| D16 | telas | Progresso mostra nível, XP e sequência (a decisão de 22/12 manda mostrar o que o servidor envia) | Progresso | provavelmente não é defeito | baixa |
| D17 | foto | Foto às 16h, sem legenda, registrada como almoço (incerto) | foto à tarde | aberto | baixa |
| D18 | outros | Perfil sem número do build; nome do Perfil difere da saudação (incerto) | comparar | aberto | baixa |
| D19 | outros | Dados de teste acumulados na conta de teste | — | aberto | baixa |
| D20 | conversa | Depois de falha do modelo, "Tentar de novo" volta 409 para sempre | envio com falha do provedor | decisão pendente | média |
| D21 | catálogo | Sem acento não casa (melao, maca); plurais "salmões", "camarões" não casam | "comi uma maca" | decisão pendente | baixa |
| D22 | velocidade | Abertura de cerca de 30 s e "Não consegui carregar o histórico" em 10/12 | abrir a frio | sem reteste | média |
| D23 | outros | Foto vira "📎 Anexo" ao recarregar o histórico | enviar foto, sair e voltar | aberto | média |

**Já corrigido e conferido no iPhone:**
- prévia sem a chave de fotos (503);
- worker com chave velha;
- legenda "Esse foi meu lanche" recusada;
- áudio mostrando "Lendo a foto…";
- transcrição pela Groq com 429, que passou para a OpenRouter: três frases
  saíram palavra por palavra;
- "Comi 2 ovos e 1 pão francês no café" pedindo os dados de novo;
- folha "Anexar ao Flow" vazia.

**Conferido funcionando no build 114:**
- almoço por texto;
- trocar, remover e desfazer um item;
- pergunta de saldo;
- peso e água com Salvar;
- duas atividades numa mensagem;
- fechar e reabrir o app;
- tema claro e escuro.

**Nunca coberto:**
- cadastro com fotos do corpo;
- modo avião e fila de envio;
- "Tirar uma dúvida com o Flow" com plano ativo.

### 7.4 Decisões pendentes (não são defeitos de código)

- **Médico responsável:**
  - 22 perguntas do plano de paridade com o WhatsApp
    (`docs/mobile/flow-paridade-whatsapp.md`, na branch
    `claude/flow-paridade-whatsapp-5e4433`);
  - fotos de pratos pesados e lista de valores de alimentos que viu errados.
  - Há respostas provisórias da equipe ligadas no staging; não são decisão
    dele.
- **Nutricionista:** nova rodada da leitura de foto. Só depois entram as
  correções de leitura e catálogo, o que destrava D06.
- **Designer:**
  - onde mostrar a transcrição (D10);
  - "Desfazer" no cartão de treino (D08);
  - como dispensar pergunta pendente (D11);
  - encaixe do atalho Peso (D15).
- **Eduardo:**
  - água sem volume (D04/D05);
  - treino por áudio grava direto ou pede Salvar (D08);
  - "Tentar de novo" com 409 (D20);
  - alimentos sem acento (D21);
  - limpeza da conta de teste (D19);
  - manter a OpenRouter na transcrição.

---

## 8. Por onde começar

1. Siga o checklist do §3: instale (§2), baixe as variáveis (§4) e rode os testes (§5.1).
2. Veja a UI no simulador com os cenários (§5.2), em claro, escuro e letra
   grande.
3. Com o build no iPhone, siga o roteiro (§6) cronometrando e baixando o
   `flow_intake_profile` logo depois.
4. Para cada achado novo, anote a frase exata, o horário e o print. Pela
   regra do projeto (`CLAUDE.md`), todo defeito corrigido ganha um teste com o
   cenário exato, não uma variação parecida.
