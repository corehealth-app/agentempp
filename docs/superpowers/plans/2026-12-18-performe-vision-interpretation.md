# Leitura de foto do Flow: interpretação da IA — plano de execução

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Medir e melhorar a leitura de foto do Flow (formato obrigatório, nome padrão, faixa de gramas, leitura dupla com dois modelos e juiz opcional), mexendo só na saída da IA, com cada melhoria atrás de uma chave desligada por padrão.

**Architecture:** O `GeminiVision` (providers) continua fazendo cada leitura e passa a expor, por callback, o escopo da porção e a confiança original do modelo. Um orquestrador novo em `@mpp/agent` (`vision-interpretation.ts`) aplica nome padrão e faixa de gramas, roda a segunda leitura em paralelo e funde as duas. O worker de mídia chama o orquestrador no lugar de `analyzeConversationImage`. Uma rota temporária no `apps/admin`, ativa só em preview com um código de acesso, roda cada nível de medição na Vercel, e um script local dispara a bateria por `vercel curl`.

**Tech Stack:** TypeScript, pnpm (`npx -y pnpm@10.33.2`), vitest, Next.js (apps/admin), OpenRouter via SDK `openai`, Supabase (staging `xitugspwfxkcluxvrdeg`), Vercel CLI 69.5.

**Spec:** `docs/superpowers/specs/2026-12-18-performe-vision-interpretation-design.md`

## Global Constraints

- Mexer só na leitura da IA. Nada em `calcMealMacros`, catálogo, materialização, BFF ou iOS. O escolhedor de catálogo (correção 2, `chooseCatalogueCandidate`, `VISION_CATALOGUE_EQUIVALENTS`) não é ligado em nenhum caminho.
- Toda melhoria fica atrás de uma chave de ambiente desligada por padrão. Sem nenhuma chave, o comportamento do worker é byte a byte o de hoje.
- O resultado `conversation.image-result.v1` (`conversation-image-result.ts`) é `.strict()`: **nenhum campo novo nos itens ou na refeição**. Valores originais e a comparação das leituras vão para o registro de observabilidade.
- Gramas 0 ou ausentes nunca são alteradas (significam "pergunte a porção").
- Limiar de confiança do app: 0,6. Item "em dúvida" = confiança 0,5.
- A leitura dupla nunca transforma sucesso em erro: se a segunda falhar, segue a primeira sozinha.
- Teto de gasto da medição: US$ 10 no total.
- Nunca `scripts/deploy.sh`, nunca `vercel --prod`, nunca o Supabase `xuxehkhdvjivitduarvb`. Só deploy de **preview** em `agentempp-media-worker-staging` (time `gestao-9664s-projects`), liberado pelo Eduardo em 18/12.
- Nada grava em diário. A rota de teste usa cliente só de leitura para o cálculo.
- Commits com o autor configurado no repo (Thiago <thiagopco1213@gmail.com>), terminando com `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Sem push sem pedido.
- Comandos de teste: `npx -y pnpm@10.33.2 --filter <pacote> test <arquivo>`. Typecheck: `npx -y pnpm@10.33.2 typecheck`.

## Review Focus

1. **Segunda leitura falha, estoura o tempo ou volta vazia** enquanto a primeira trouxe itens → o resultado deve ser exatamente o da primeira (Task 4).
2. **Foto que não é refeição** (rótulo nutricional, equipamento, corpo) em qualquer uma das leituras → sem fusão; vale a primeira (Task 4).
3. **Nomes com contagem ("2x ovo frito") ou alternativa ("peixe ou banana-da-terra")** passando por nome padrão e fusão → a contagem é preservada, e a alternativa continua com confiança 0 e sem normalização (Tasks 3 e 4).
4. **Gramas 0 numa leitura e 150 g na outra** → o item fica em 0 (pergunta a porção), nunca a média 75 (Task 4).
5. **Rota de teste chamada fora do preview ou sem o código** → 404, sem chamar o modelo (Task 6).

---

### Task 1: Expor escopo da porção e confiança original por callback

**Files:**
- Modify: `packages/providers/src/vision/gemini.ts`
- Test: `packages/providers/src/vision/gemini-meal-reading-trace.test.ts`

**Interfaces:**
- Produces:
  ```ts
  export type PersonalPortionScope = 'single' | 'multiple' | 'shared' | 'unclear'
  export interface MealReadingTrace {
    model: string
    personal_portion_scope: PersonalPortionScope | null   // null = campo ausente
    items: Array<{ name: string; quantity_g_estimate: number; model_confidence: number }>  // antes de zerar pela porção
  }
  // nova opção em analyzeConversationImage(imageUrl, options):
  options.onMealReading?: (trace: MealReadingTrace) => void
  ```

- [ ] **Step 1: Teste que falha.** Em `gemini-meal-reading-trace.test.ts`, com um `fetch` falso no padrão de `gemini-strict-meal-contract.test.ts`:
  - `it('entrega o escopo e a confiança antes de zerar')`: classificação `meal` e resposta de refeição `{"items":[{"name":"maçã","quantity_g_estimate":150,"confidence":0.98}],"meal_context":"lanche","nutrition_label_visible":false,"shared_preparation":null,"personal_portion_scope":"unclear"}`. O callback recebe `personal_portion_scope: 'unclear'` e `items[0].model_confidence: 0.98`. O resultado continua com `confidence: 0` (comportamento de hoje).
  - `it('escopo ausente vira null')`: a mesma resposta sem o campo → `personal_portion_scope: null`.
  - `it('sem callback nada muda')`: o resultado é idêntico (`toEqual`) com e sem `onMealReading`.
- [ ] **Step 2:** Rodar `npx -y pnpm@10.33.2 --filter @mpp/providers test src/vision/gemini-meal-reading-trace.test.ts`. Esperado: FAIL (opção inexistente).
- [ ] **Step 3: Implementar.** Em `analyzeMeal`, depois de `normalizeMealOutputItems` e antes do mapeamento que zera confianças, montar o `MealReadingTrace` (com `this.model`) e passá-lo por `analyzeConversationImage` até o callback. Só no caminho `purpose === 'conversation'`.
- [ ] **Step 4:** Rodar o teste novo e `npx -y pnpm@10.33.2 --filter @mpp/providers test`. Esperado: tudo PASS (139+ testes, 0 falhas).
- [ ] **Step 5:** Commit `Expose the Flow meal reading portion scope and model confidence to callers`.

### Task 2: Prompt de nome padrão e amostragem por modelo

**Files:**
- Modify: `packages/providers/src/vision/gemini.ts`
- Test: `packages/providers/src/vision/gemini-meal-prompt-options.test.ts`

**Interfaces:**
- Produces:
  ```ts
  // nova opção do construtor GeminiVision:
  conversationMealPromptAppendix?: string   // anexada ao system prompt da refeição do Flow, depois de CONVERSATION_MEAL_VISUAL_CHECK
  export function conversationSamplingForModel(model: string): Record<string, unknown>
  ```
- Valores fixos de `conversationSamplingForModel`:
  - `google/*` e `openai/*` → `CONVERSATION_VISION_SAMPLING` como está;
  - `anthropic/*` → só `{ temperature: 0 }` (sem `seed` e sem `top_p`).

- [ ] **Step 1: Teste que falha.**
  - `it('anexa o apêndice só na refeição do Flow')`: o system prompt da chamada de refeição contém o texto do apêndice; o da classificação não contém.
  - `it('sem apêndice o prompt é o de hoje')`: o system prompt é igual ao gerado sem a opção.
  - `it('anthropic não recebe seed nem top_p')`: `conversationSamplingForModel('anthropic/claude-sonnet-5.5')` não tem as chaves `seed` e `top_p`; `conversationSamplingForModel('google/gemini-3.8-flash')` é igual a `CONVERSATION_VISION_SAMPLING`.
- [ ] **Step 2:** Rodar o teste. Esperado: FAIL.
- [ ] **Step 3: Implementar.** Em `analyzeMeal` (Flow), usar `conversationSamplingForModel(this.model)` onde hoje se usa `CONVERSATION_VISION_SAMPLING` no contrato estrito, e concatenar `conversationMealPromptAppendix` ao system prompt.
- [ ] **Step 4:** Rodar o teste e a suíte de providers. Esperado: PASS.
- [ ] **Step 5:** Commit `Let the Flow meal reading take a prompt appendix and per-model sampling`.

### Task 3: Nome padrão e faixa de gramas na saída da IA

**Files:**
- Create: `packages/agent/src/vision-interpretation.ts`
- Modify: `packages/agent/package.json` (export `./vision-interpretation`)
- Test: `packages/agent/src/vision-interpretation.test.ts`

**Interfaces:**
- Consumes: `canonicalVisionFoodName`, `VISION_FOOD_SYNONYMS` (`./vision-catalogue-choice.js`), `applyVisionGramsRange` (`./vision-grams-range.js`), `VisionMealAnalysis` (`@mpp/providers`).
- Produces:
  ```ts
  export type BatteryLevel = '0' | '1' | '2' | '3' | '4a' | '4b' | '5'
  export interface MealInterpretationFlags {
    strictContract: boolean
    canonicalNames: boolean
    gramsRange: boolean
    dualRead: { secondModel: string; portionRule: 'cautious' | 'confident'; judge: boolean } | null
  }
  export function mealInterpretationFlagsFromEnv(env: Record<string, string | undefined>): MealInterpretationFlags
  export function mealInterpretationFlagsForLevel(level: BatteryLevel, secondModel: string | null): MealInterpretationFlags
  export function canonicalNamesPromptAppendix(): string
  export interface ItemAdjustment { index: number; name_original: string | null; quantity_g_original: number | null; grams_bound: 'max' | 'min' | null }
  export function postProcessMealItems(
    items: VisionMealAnalysis['items'], flags: Pick<MealInterpretationFlags, 'canonicalNames' | 'gramsRange'>,
  ): { items: VisionMealAnalysis['items']; adjustments: ItemAdjustment[] }
  ```
- Valores fixos:
  - **Env:** `VISION_STRICT_MEAL_CONTRACT`, `VISION_CANONICAL_NAMES`, `VISION_GRAMS_RANGE`, `VISION_DUAL_READ`, `VISION_DUAL_READ_JUDGE` (cada uma ligada só com `'true'`), `VISION_SECOND_READER_MODEL` (sem ela, `dualRead` fica `null`) e `VISION_DUAL_READ_PORTION_RULE` (`'confident'`; qualquer outro valor = `'cautious'`).
  - **Níveis:**
    - `'0'` = tudo falso
    - `'1'` = strict
    - `'2'` = + canonicalNames
    - `'3'` = + gramsRange
    - `'4a'` = + dualRead cautious
    - `'4b'` = + dualRead confident
    - `'5'` = `'4a'` + judge
  - Contagem: prefixo `^(\d+)\s*[x×]\s*` é separado do nome antes do nome padrão e recolocado depois; vira `count` em `applyVisionGramsRange`.

- [ ] **Step 1: Testes que falham.**
  - `it('nível 0 desliga tudo')`; `it('nível 4b usa a regra confiante')`; `it('sem modelo secundário não há leitura dupla')`.
  - `it('padroniza o nome e preserva a contagem')`: `"2x creme de açaí"` (ou a variante real que `canonicalVisionFoodName` mapeia) → nome padrão com `"2x "` na frente e `name_original` preenchido.
  - `it('não normaliza alternativa')`: `"peixe ou banana-da-terra"` sai igual, com `name_original: null`.
  - `it('limita gramas absurdas e guarda o original')`: `{ name: "banana", quantity_g_estimate: 3000 }` → quantidade = teto da categoria de `vision-grams-range`, `quantity_g_original: 3000`, `grams_bound: 'max'`.
  - `it('não toca gramas zero')`: quantidade 0 continua 0 e não gera ajuste.
  - `it('flags desligadas devolvem os mesmos itens')`: `toEqual` da entrada, `adjustments: []`.
  - `it('o apêndice lista os nomes padrão')`: `canonicalNamesPromptAppendix()` contém cada `canonical` de `VISION_FOOD_SYNONYMS` e um exemplo JSON com `personal_portion_scope`.
- [ ] **Step 2:** Rodar `npx -y pnpm@10.33.2 --filter @mpp/agent test src/vision-interpretation.test.ts`. Esperado: FAIL.
- [ ] **Step 3:** Implementar as funções acima. O apêndice tem dois blocos fixos:
  - "Use exatamente estes nomes quando o alimento for um deles:", seguido da lista dos canônicos;
  - um exemplo de resposta do Flow com os 5 campos (`items`, `meal_context`, `nutrition_label_visible`, `shared_preparation`, `personal_portion_scope`).
- [ ] **Step 4:** Rodar o teste e `npx -y pnpm@10.33.2 --filter @mpp/agent test`. Esperado: PASS (6.702+ testes).
- [ ] **Step 5:** Commit `Add Flow photo canonical names and gram range on the AI output`.

### Task 4: Leitura dupla, fusão e juiz

**Files:**
- Modify: `packages/agent/src/vision-interpretation.ts`
- Modify: `packages/providers/src/vision/gemini.ts` (método do juiz)
- Test: `packages/agent/src/vision-interpretation-dual.test.ts`, `packages/providers/src/vision/gemini-meal-judge.test.ts`

**Interfaces:**
- Consumes: `MealReadingTrace`, `onMealReading` (Task 1); `conversationMealPromptAppendix` (Task 2); `postProcessMealItems`, `MealInterpretationFlags` (Task 3); `MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT`, `SHARED_DISH_SERVING_CONTEXT`, `UNVERIFIED_SERVING_CONTEXT` (`@mpp/providers/vision/conversation-photo-serving`).
- Produces:
  ```ts
  // providers, GeminiVision:
  judgeMealReadings(imageUrl: string, readings: [MealReadingTrace, MealReadingTrace],
    options: { userMessage?: string; signal?: AbortSignal }): Promise<MealReadingTrace>
  // agent:
  export interface ConversationImageReader {
    analyzeConversationImage: GeminiVision['analyzeConversationImage']
    judgeMealReadings?: GeminiVision['judgeMealReadings']
  }
  export interface InterpretationTrace {
    level_flags: MealInterpretationFlags
    readings: MealReadingTrace[]                 // 1 ou 2 (3 com juiz)
    adjustments: ItemAdjustment[]
    agreement: Array<{ name: string; status: 'agreed' | 'only_primary' | 'only_secondary' | 'grams_disagree' }>
    portion_scope_final: PersonalPortionScope | null
    secondary_error: string | null
    judge_used: boolean
  }
  export async function readConversationImage(input: {
    imageUrl: string; userMessage?: string; purposeEnabled: () => boolean
    primary: ConversationImageReader; secondary: ConversationImageReader | null
    flags: MealInterpretationFlags
  }): Promise<{ result: Awaited<ReturnType<GeminiVision['analyzeConversationImage']>>; trace: InterpretationTrace }>
  ```
- **Regras da fusão (valores fixos):**
  - **Comparação:** item a item pelo nome padrão normalizado (`normalizeVisionLabel`), contagem incluída.
  - **Concordam:** gramas = média arredondada; confiança = menor `model_confidence`. Se uma das gramas for 0, o item fica com 0.
  - **Gramas diferentes:** a maior passa do dobro da menor → `grams_disagree`, gramas do primário, confiança 0,5.
  - **Só um modelo viu:** `only_primary` / `only_secondary`, com confiança 0,5.
  - **Escopo final:**
    - `cautious` = o mais severo (`unclear` > `shared` > `multiple` > `single`; `null` conta como `unclear`);
    - `confident` = o do primário.
  - **Escopo final igual ao do primário:** `meal_context` e `shared_preparation` do resultado primário são mantidos.
  - **`cautious` mudou de `single` para outro:** todas as confianças vão a 0, e `meal_context` recebe a constante correspondente (`multiple` → MULTIPLE…, `shared` → SHARED…, `unclear` → UNVERIFIED…).
  - **Alternativas ("x ou y"):** continuam com confiança 0.
  - **Quando não há fusão (vale o primário):**
    - secundário falhou, estourou o tempo, não é `meal` ou voltou com 0 itens enquanto o primário trouxe itens;
    - o primário não é `meal` ou tem `nutrition_label_visible`.
  - **Juiz** (só com `flags.dualRead.judge` e ao menos um item ≠ `agreed`): `judgeMealReadings` substitui a fusão. Se o juiz falhar, fica a fusão.
  - **Paralelismo:** as duas leituras rodam juntas (`Promise.allSettled`).

- [ ] **Step 1: Testes que falham** (leitores falsos que devolvem resultados fixos e chamam `onMealReading`):
  - `it('concordância: média das gramas e menor confiança')`: 140 g / 0,9 e 160 g / 0,8 → 150 g / 0,8.
  - `it('item só de um modelo fica em dúvida')` → confiança 0,5.
  - `it('gramas mais que o dobro ficam em dúvida')`: 100 g e 250 g → 100 g / 0,5.
  - `it('gramas zero não viram média')`: 0 e 150 → 0.
  - `it('cautelosa: single + shared zera tudo e usa a constante')`.
  - `it('confiante: vale o escopo do primário')`.
  - `it('secundário falha: resultado idêntico ao primário')`, com `toEqual` e `secondary_error` preenchido.
  - `it('secundário vazio: vale o primário')`.
  - `it('rótulo nutricional: sem fusão')`.
  - `it('contagem e alternativa preservadas na fusão')`.
  - `it('juiz só roda com discordância')`: com tudo `agreed`, o juiz não é chamado.
  - `it('juiz falha: fica a fusão')`.
  - `it('sem dualRead: uma leitura e só pós-processamento')`.
  - Em providers, `gemini-meal-judge.test.ts`: `it('o juiz manda a foto e as duas leituras e usa o schema estrito')`. O corpo da requisição tem a imagem, as duas leituras serializadas e `response_format.json_schema.name === CONVERSATION_MEAL_JSON_SCHEMA.name`.
- [ ] **Step 2:** Rodar os dois arquivos de teste. Esperado: FAIL.
- [ ] **Step 3: Implementar.** O system prompt do juiz é fixo, em português:
  - "Você recebe uma foto de refeição e duas leituras independentes dela.";
  - "Devolva uma única leitura final no mesmo formato, mantendo só itens que a foto sustenta, com gramas da leitura mais plausível e o escopo da porção que a foto mostra.".
- [ ] **Step 4:** Rodar os testes novos e as suítes de `@mpp/agent` e `@mpp/providers`. Esperado: PASS.
- [ ] **Step 5:** Commit `Read Flow meal photos with two models and merge the readings`.

### Task 5: Ligar o orquestrador no worker de mídia

**Files:**
- Modify: `packages/inngest-functions/src/lib/private-conversation-media-dependencies.ts`
- Test: o teste existente desse arquivo (localizar com `git grep -l private-conversation-media-dependencies -- '*.test.ts'`)

**Interfaces:**
- Consumes: `readConversationImage`, `mealInterpretationFlagsFromEnv`, `canonicalNamesPromptAppendix` (Tasks 3 e 4).
- Produces: o registro de `vision_readings` passa a levar `trace` dentro de `versions.interpretation` (jsonb existente, sem migration).

- [ ] **Step 1: Testes que falham.**
  - `it('sem chaves o worker chama a leitura como hoje')`: um único `GeminiVision`, nenhuma segunda chamada ao provedor, resultado igual ao atual.
  - `it('com VISION_DUAL_READ e modelo secundário há duas leituras')`: o provedor falso recebe duas chamadas de refeição com modelos diferentes.
- [ ] **Step 2:** Rodar. Esperado: FAIL.
- [ ] **Step 3: Implementar.**
  - Montar `flags` com `mealInterpretationFlagsFromEnv(env)`.
  - Criar o `GeminiVision` primário como hoje, mais `conversationMealPromptAppendix` quando `canonicalNames` estiver ligado.
  - Criar o secundário (mesma config, `model = flags.dualRead.secondModel`, mesmo `fetch` do gravador) só com `dualRead`.
  - Trocar `vision.analyzeConversationImage(...)` por `readConversationImage(...)` e incluir o `trace` em `visionObservabilityVersions`.
- [ ] **Step 4:** Rodar `npx -y pnpm@10.33.2 --filter @mpp/inngest-functions test` e `npx -y pnpm@10.33.2 typecheck`. Esperado: PASS.
- [ ] **Step 5:** Commit `Use the Flow photo interpretation in the media worker behind env switches`.

### Task 6: Rota de teste temporária e script da bateria

**Files:**
- Create: `packages/inngest-functions/src/lib/vision-battery.ts` (lógica da rota: leitura + resolução)
- Move: `resolveReading` e `loadConfidenceThreshold` de `packages/inngest-functions/scripts/vision-observability/resolution.ts` para `vision-battery.ts`; `resolution.ts` reexporta.
- Modify: `packages/inngest-functions/package.json` (export `./vision-battery`)
- Create: `apps/admin/src/app/api/internal/vision-battery/route.ts`
- Create: `packages/inngest-functions/scripts/vision-observability/remote-battery.ts`
- Test: `packages/inngest-functions/src/lib/vision-battery.test.ts`

**Interfaces:**
- Consumes: `readConversationImage`, `mealInterpretationFlagsForLevel` (Tasks 3 e 4), `buildVisionReadingRow`, `createVisionCallRecorder`, `resolveReading`.
- Produces:
  - **Rota:** `POST /api/internal/vision-battery`.
    - Corpo: `{ image_base64: string; mime: string; caption?: string; level: BatteryLevel; second_model?: string; repeat: number; photo_file: string }`.
    - Resposta: 200 com a linha `vision_reading.v1` já com `outcomes`.
  - **Bloqueio:** responde 404, sem chamar nada, se `process.env.VERCEL_ENV !== 'preview'`, se `VISION_BATTERY_TOKEN` não estiver definido ou se o cabeçalho `x-vision-battery-token` for diferente. `maxDuration = 300`.
  - `export async function runBatteryReading(input, deps: { env; client; calcClient; fetch }): Promise<Record<string, unknown>>`
  - **Script:** `tsx remote-battery.ts --deployment <url> --photos <pasta> --levels 0,1 --repeats 3 [--cases acai,feijoada] [--second-model <id>] --max-cost 10 --out <pasta>`.
    - Chama `vercel curl /api/internal/vision-battery --deployment <url> -- -X POST -H 'x-vision-battery-token: …' -H 'content-type: application/json' --data-binary @<arquivo>`; o código vem de `VISION_BATTERY_TOKEN` do ambiente local.
    - Grava `<out>/<level>[-<modelo>]/vision_readings.jsonl`.
    - Para quando a soma de `cost_usd` passar de `--max-cost`.

- [ ] **Step 1: Testes que falham.**
  - `it('404 fora de preview')`; `it('404 sem código')`; `it('404 com código errado')`: nenhum desses chama o provedor falso.
  - `it('nível 0 lê como o worker sem chaves')`: uma chamada de classificação e uma de refeição, e a linha tem `outcomes`.
  - `it('nível 4a chama o modelo secundário')`.
  - `it('o cálculo usa cliente só de leitura')`: o cliente falso de cálculo rejeita `insert`, `update` e `upsert`, e o teste passa sem tentativa de escrita.
- [ ] **Step 2:** Rodar `npx -y pnpm@10.33.2 --filter @mpp/inngest-functions test src/lib/vision-battery.test.ts`. Esperado: FAIL.
- [ ] **Step 3:** Implementar a lógica, a rota (no padrão de `process-v2/route.ts`, com cliente Supabase do `SUPABASE_SERVICE_ROLE_KEY`) e o script.
  - Os `GeminiVision` são montados como no worker (Task 5), mas com as `flags` do nível, e não do ambiente.
  - `flags.strictContract` vira `conversationMealContract: 'strict-json-schema-v1'`.
  - `canonicalNames` vira `conversationMealPromptAppendix`.
  - O modelo do banco `google/gemini-2.5-flash` vira `google/gemini-3.8-flash`, como no worker.
- [ ] **Step 4:** Rodar os testes, `npx -y pnpm@10.33.2 typecheck` e `npx -y pnpm@10.33.2 --filter @mpp/admin build`. Esperado: PASS e build ok.
- [ ] **Step 5:** Commit `Add a preview-only Flow photo battery route and remote runner`.

### Task 7: Deploy de preview e medição

Sem código novo. Cada passo tem um resultado conferível. Fotos: `pacote-luan-bateria-2026-12-08/photos` (extraídas em `/tmp/claude-1000/s/228279010167/scratchpad/mat/2026-12-08-bateria-de-testes/`; copiar para `app/performe-ai-material/bateria-fotos/` antes).

- [ ] **Step 1: Código de acesso.** Gerar com `openssl rand -hex 24`, gravar em `app/.secrets/vision-battery.env` (`chmod 600`) e nunca mostrar no chat.
- [ ] **Step 2: Deploy de preview** a partir da raiz do repo (o projeto tem Root Directory `apps/admin`):
  ```bash
  vercel link --yes --project agentempp-media-worker-staging --scope gestao-9664s-projects
  vercel deploy --target=preview --env VISION_BATTERY_TOKEN=$VISION_BATTERY_TOKEN --scope gestao-9664s-projects
  ```
  Esperado: URL `…-gestao-9664s-projects.vercel.app` com status Ready (`vercel inspect <url>`). Conferir que **não** é produção.
- [ ] **Step 3: Teste de fumaça.** Rodar 1 foto (`maca-qa-original.jpg`) no nível 0 e no nível 1. Esperado: 2 linhas, `model_effective = google/gemini-3.8-flash` e custo menor que US$ 0,02.
- [ ] **Step 4: Teste de 1 foto por candidato a segundo modelo** (`anthropic/claude-sonnet-5.5`, `openai/gpt-6.2-sol`), no nível 4a. Esperado: nenhum erro de formato. O candidato que falhar é descartado.
- [ ] **Step 5: Subconjunto.** Rodar `--cases acai,feijoada,biryani,moqueca,acaraje,ovo-cozido --repeats 3` nos níveis 0, 1, 2, 3, 4a, 4b e 5 (4a, 4b e 5 com cada candidato que sobrou). Gerar os resumos com `summary.ts` em cada pasta.
- [ ] **Step 6: Conferência do nível 0.** As perguntas de porção devem ficar perto de 79% e os pratos instáveis devem ser os mesmos de 08/12. Se não reproduzir, parar e investigar antes de seguir.
- [ ] **Step 7: Bateria completa.** As 36 fotos com `--repeats 10`, só nos níveis que passaram no subconjunto, sem passar de US$ 10 no total.
- [ ] **Step 8: Conferência do nome padrão.** Para cada nome padrão que apareceu nas leituras, comparar em `outcomes` a linha do catálogo escolhida com a dos nomes que ele substituiu. Nome que cair numa linha pior sai do dicionário, e o nível 2 é medido de novo.
- [ ] **Step 9: Relatório.** Gravar `app/RELATORIO-leitura-foto-2026-12-19.md` com a tabela por nível e por prato:
  - kcal mínimo–máximo, rótulos distintos e % que pede porção;
  - erros, latência mediana e custo;
  - a regra de porção escolhida (cautelosa só se ≤ 25%);
  - quais chaves ligar.

### Task 8: Encerramento

- [ ] **Step 1: Apagar o deploy.** `vercel remove <url> --yes --scope gestao-9664s-projects`. Esperado: `vercel inspect <url>` responde que não existe.
- [ ] **Step 2: Remover a rota.** Apagar `apps/admin/src/app/api/internal/vision-battery/route.ts`, manter a lógica e os testes de `vision-battery.ts`, rodar o typecheck e commitar `Remove the temporary Flow photo battery route`.
- [ ] **Step 3: Revisão.** Revisão adversarial da branch inteira (exigida pelo `CLAUDE.md`). Corrigir os HIGHs na mesma branch.
- [ ] **Step 4: Mensagem ao grupo.** Mandar o resumo do relatório e pedir ao Eduardo o OK para publicar no staging com as chaves aprovadas.
