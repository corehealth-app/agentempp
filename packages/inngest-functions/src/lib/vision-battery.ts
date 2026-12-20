/**
 * Lógica da rota temporária da bateria de leitura de foto (só em preview) e a
 * resolução no catálogo que a bateria usa (movida de
 * `scripts/vision-observability/resolution.ts`, que a reexporta).
 *
 * A rota não grava em banco nenhum: devolve a linha `vision_reading.v1` como
 * JSON e o script local escreve o jsonl. O cálculo roda com cliente só de
 * leitura.
 */
import { randomUUID, timingSafeEqual } from 'node:crypto'
import { calcMealMacros, draftFromVisionItems } from '@mpp/agent'
import { observeCatalogueLookups } from '@mpp/agent/catalogue-observation'
import type { VisionCatalogueChoice } from '@mpp/agent/vision-catalogue-choice'
import {
  type CatalogueCandidateChooser,
  calcVisionMealWithCatalogueChoice,
} from '@mpp/agent/vision-catalogue-choice'
import { applyVisionGramsRange } from '@mpp/agent/vision-grams-range'
import {
  type BatteryLevel,
  mealInterpretationFlagsForLevel,
  readConversationImage,
} from '@mpp/agent/vision-interpretation'
import {
  buildVisionReadingRow,
  CONVERSATION_MEAL_STRICT_CONTRACT,
  conversationImageFailureCategory,
  createVisionCallRecorder,
  visionObservabilityVersions,
} from '@mpp/providers'
import type { SupabaseClient } from '@supabase/supabase-js'
import { createFlowVisionReaders, effectivePrimaryVisionModel } from './flow-vision-readers.js'
import { loadVisionConfig } from './runtime-config.js'

type Row = Record<string, unknown>

interface NormalizedItem {
  label: string | null
  grams_estimated: number | null
  label_confidence: number | null
}

export async function loadConfidenceThreshold(client: SupabaseClient): Promise<number> {
  const { data } = await client
    .from('global_config')
    .select('value')
    .eq('key', 'vision.meal.confidence_threshold')
    .maybeSingle()
  const n = Number(data?.value)
  return Number.isFinite(n) && n > 0 && n <= 1 ? n : 0.6
}

export async function resolveReading(
  client: SupabaseClient,
  calcClient: SupabaseClient,
  row: Row,
  threshold: number,
  qaUser: string,
  /** Correção 2: sinônimos + escolha entre candidatos. Ausente = como o app hoje. */
  catalogueChoice?: { chooser: CatalogueCandidateChooser | null },
  /** Correção 3: faixa de gramas por categoria. Falso = como o app hoje. */
  gramsRange = false,
): Promise<Row | null> {
  const normalized = (row.items as NormalizedItem[] | undefined) ?? []
  const drafts = draftFromVisionItems(
    normalized.map((i) => ({
      name: i.label,
      quantity_g_estimate: i.grams_estimated,
      confidence: i.label_confidence,
    })),
    threshold,
  )
  if (drafts.length === 0) return null
  const reasons = drafts.map((d) => d.review_reason)
  const portionQuestion = reasons.some((r) => r === 'missing_quantity' || r === 'low_confidence')
  const base = {
    reading_id: row.reading_id,
    attachment_id: row.attachment_id,
    channel: 'qa',
    kind: 'resolution',
    portion_question_asked: null,
    portion_question_expected: portionQuestion,
    confidence_threshold: threshold,
    catalog_version: row.catalog_version ?? null,
    versions: row.versions,
  }
  const priced = drafts.filter((d) => d.quantity_g !== null && d.quantity_g > 0)
  // Correção 3: o que sai da faixa é limitado e marcado "ajustado", com o valor
  // original preservado no item.
  const ranges = priced.map((d) =>
    gramsRange
      ? applyVisionGramsRange({ name: d.name, quantity_g: d.quantity_g, count: d.count })
      : null,
  )
  const inputs = priced.map((d, i) => ({
    food_name: d.name,
    quantity_g: (ranges[i]?.quantity_g ?? d.quantity_g) as number,
  }))
  const reviewOnly = drafts
    .filter((d) => !priced.includes(d))
    .map((d) => ({
      label: d.name,
      count: d.count,
      grams: null,
      review_reason: d.review_reason,
      confidence: d.confidence,
      chosen_food_id: null,
      chosen_ref: null,
      kcal_computed: null,
      rule_applied: 'not_priced_missing_quantity',
      candidates: [],
    }))
  if (inputs.length === 0)
    return { ...base, status: 'needs_quantity', kcal_saved: null, items: reviewOnly }
  try {
    const options = { consumptionPolicy: 'consumed-meal-v1' as const }
    const {
      result: { calc, usedInputs, choices },
      lookups,
    } = await observeCatalogueLookups(async () => {
      if (!catalogueChoice) {
        const calc = await calcMealMacros(calcClient as never, inputs, 'BR', qaUser, options)
        return { calc, usedInputs: inputs, choices: [] as VisionCatalogueChoice[] }
      }
      const run = await calcVisionMealWithCatalogueChoice(
        calcClient as never,
        inputs,
        'BR',
        qaUser,
        options,
        catalogueChoice.chooser,
      )
      return { calc: run.result, usedInputs: run.inputs, choices: run.choices }
    })
    const items: Row[] = calc.items.map((item, index) => {
      const at = calc.input_indexes?.[index]?.[0] ?? index
      const input = usedInputs[at]
      const draft = priced[at]
      const choice = choices[at] ?? null
      const lookup =
        lookups.find(
          (l) =>
            l.chosen_id === item.matched_taco_id &&
            (l.query === item.food_name || l.query === input?.food_name),
        ) ??
        lookups.find((l) => l.query === item.food_name || l.query === input?.food_name) ??
        null
      return {
        label: choice?.label ?? input?.food_name ?? item.food_name,
        ...(choice ? { canonical_label: choice.canonical, catalogue_choice: choice } : {}),
        count: draft?.count ?? null,
        grams: input?.quantity_g ?? null,
        ...(ranges[at]
          ? {
              grams_adjusted: ranges[at]?.adjusted ?? false,
              grams_original: ranges[at]?.original_g ?? null,
              grams_range: ranges[at],
            }
          : {}),
        grams_resolved: item.quantity_g,
        review_reason: draft?.review_reason ?? null,
        confidence: draft?.confidence ?? null,
        candidates: lookup?.candidates ?? [],
        chosen_food_id: item.matched_taco_id,
        chosen_name: item.matched_taco_name,
        kcal_per_100g:
          lookup?.chosen_id === item.matched_taco_id && lookup
            ? lookup.chosen_kcal_per_100g
            : item.quantity_g > 0
              ? Math.round((item.kcal / item.quantity_g) * 10000) / 100
              : null,
        kcal_computed: item.kcal,
        similarity: item.similarity,
        rule_applied: choice?.decision === 'ai_choice' ? 'ai_choice' : item.source,
      }
    })
    const ids = items
      .map((i) => i.chosen_food_id)
      .filter((id): id is number => typeof id === 'number')
    if (ids.length) {
      const { data } = await client.from('food_db').select('id, source_ref').in('id', ids)
      const refs = new Map(
        (data ?? []).map((r: { id: number; source_ref: string }) => [r.id, r.source_ref]),
      )
      for (const item of items) item.chosen_ref = refs.get(item.chosen_food_id as number) ?? null
    }
    return {
      ...base,
      status: 'calculated',
      kcal_saved: calc.totals.kcal,
      items: [...items, ...reviewOnly],
    }
  } catch (error) {
    return {
      ...base,
      status: 'calculation_error',
      reason: error instanceof Error ? error.name : 'unknown',
      kcal_saved: null,
      items: reviewOnly,
    }
  }
}

/**
 * Cliente só de leitura para o cálculo da bateria: qualquer insert/update/
 * upsert/delete vira no-op. O cálculo lê catálogo e correções, mas não grava
 * eventos nem diário de uma conta de QA sintética.
 */
export function readOnlyClient(client: SupabaseClient): SupabaseClient {
  const blocked = new Set(['insert', 'update', 'upsert', 'delete'])
  const wrapBuilder = (builder: object): object =>
    new Proxy(builder, {
      get(target, prop, receiver) {
        if (typeof prop === 'string' && blocked.has(prop))
          return () => Promise.resolve({ data: null, error: null })
        return Reflect.get(target, prop, receiver)
      },
    })
  return new Proxy(client, {
    get(target, prop, receiver) {
      if (prop === 'from')
        return (table: string) => wrapBuilder(target.from(table) as unknown as object)
      if (prop === 'rpc') {
        return (name: string, args?: Record<string, unknown>) => {
          if (name !== 'search_food_trgm' && !name.startsWith('search_'))
            throw new Error(`RPC bloqueada na bateria: ${name}`)
          return target.rpc(name, args)
        }
      }
      return Reflect.get(target, prop, receiver)
    },
  }) as SupabaseClient
}

export const BATTERY_LEVELS: readonly BatteryLevel[] = ['0', '1', '2', '3', '4a', '4b', '5']
export const BATTERY_TOKEN_HEADER = 'x-vision-battery-token'

/** Os dois candidatos a segundo modelo da spec; qualquer outro é recusado. */
export const BATTERY_SECOND_MODELS: readonly string[] = [
  'anthropic/claude-sonnet-5.5',
  'openai/gpt-6.2-sol',
]

export interface BatteryInput {
  image_base64: string
  mime: string
  caption?: string
  level: BatteryLevel
  second_model?: string
  repeat: number
  photo_file: string
}

export interface BatteryDeps {
  env: Readonly<Record<string, string | undefined>>
  client: SupabaseClient
  /** Já deve ser só de leitura (`readOnlyClient`). */
  calcClient: SupabaseClient
  fetch: typeof globalThis.fetch
}

/** Uma leitura da bateria: mesmo caminho do worker, com as chaves do nível. */
export async function runBatteryReading(
  input: BatteryInput,
  deps: BatteryDeps,
): Promise<Record<string, unknown>> {
  const { env } = deps
  // Só a bateria pode usar a chave de QA (VISION_BATTERY_OPENROUTER_KEY=qa).
  const batteryKey = env.VISION_BATTERY_OPENROUTER_KEY === 'qa' ? 'qa' : 'default'
  const keyName = batteryKey === 'qa' ? 'PERFORME_OPENROUTER_QA_RC_KEY' : 'OPENROUTER_API_KEY'
  const apiKey = env[keyName]
  if (!apiKey) throw new Error(`${keyName} ausente`)
  const flags = mealInterpretationFlagsForLevel(input.level, input.second_model ?? null)
  const config = await loadVisionConfig(deps.client)
  const threshold = await loadConfidenceThreshold(deps.client)
  const recorder = createVisionCallRecorder(deps.fetch)
  const strictContract = flags.strictContract ? CONVERSATION_MEAL_STRICT_CONTRACT : undefined
  const { primary, secondary } = createFlowVisionReaders({
    fetch: recorder.fetch,
    apiKey,
    heliconeApiKey: env.HELICONE_API_KEY,
    config,
    flags,
    strictContract,
  })
  const bytes = new Uint8Array(Buffer.from(input.image_base64, 'base64'))
  const caption = input.caption?.trim() ? input.caption : null
  let result: unknown = null
  let interpretation: unknown
  let errorCategory: string | null = null
  try {
    const read = await readConversationImage({
      imageUrl: `data:${input.mime};base64,${input.image_base64}`,
      ...(caption ? { userMessage: caption } : {}),
      purposeEnabled: () => true,
      primary,
      secondary,
      flags,
    })
    result = read.result
    interpretation = read.trace
  } catch (error) {
    errorCategory = conversationImageFailureCategory(error).category
  }
  const qaUser = randomUUID()
  const row = buildVisionReadingRow(
    {
      channel: 'qa',
      attachmentId: randomUUID(),
      userId: qaUser,
      imageBytes: bytes,
      imageMime: input.mime,
      caption,
      catalogVersion: env.VISION_OBSERVABILITY_CATALOG_VERSION ?? null,
      versions: visionObservabilityVersions(env, {
        level: input.level,
        repeat: input.repeat,
        photo_file: input.photo_file,
        second_model: input.second_model ?? null,
        battery_key: batteryKey,
        vision_model_config: config.model,
        vision_model_effective_config: effectivePrimaryVisionModel(config.model),
        nutrition_label_model: config.nutrition_label_model ?? null,
        meal_confidence_threshold: threshold,
        strict_meal_contract: strictContract ?? null,
        ...(interpretation === undefined ? {} : { interpretation }),
      }),
      calls: await recorder.calls(),
      result,
      errorCategory,
    },
    { userHashSalt: env.VISION_OBSERVABILITY_USER_SALT ?? 'performe-vision' },
  )
  // A faixa de gramas do nível já foi aplicada na leitura (flags.gramsRange):
  // aplicar de novo na resolução contaria duas vezes.
  const resolution = await resolveReading(deps.client, deps.calcClient, row, threshold, qaUser)
  return { ...row, outcomes: resolution ? [resolution] : [] }
}

function tokenMatches(sent: string | null, expected: string): boolean {
  if (sent === null) return false
  const a = Buffer.from(sent)
  const b = Buffer.from(expected)
  return a.length === b.length && timingSafeEqual(a, b)
}

const notFound = () => new Response(null, { status: 404 })
const badRequest = (reason: string) => Response.json({ error: reason }, { status: 400 })

/**
 * O código de acesso é conferido primeiro, antes de ler o corpo ou criar
 * qualquer cliente. Fora de preview, sem código configurado ou com código
 * diferente: 404 vazio.
 */
export async function handleBatteryRequest(
  request: Request,
  options: {
    env: Readonly<Record<string, string | undefined>>
    createDeps(): Pick<BatteryDeps, 'client' | 'calcClient' | 'fetch'>
  },
): Promise<Response> {
  const { env } = options
  const expected = env.VISION_BATTERY_TOKEN
  if (env.VERCEL_ENV !== 'preview' || !expected) return notFound()
  if (!tokenMatches(request.headers.get(BATTERY_TOKEN_HEADER), expected)) return notFound()

  let payload: Partial<BatteryInput>
  try {
    payload = (await request.json()) as Partial<BatteryInput>
  } catch {
    return badRequest('invalid_json')
  }
  if (!payload || typeof payload !== 'object') return badRequest('invalid_body')
  const level = payload.level
  if (typeof level !== 'string' || !BATTERY_LEVELS.includes(level as BatteryLevel))
    return badRequest('invalid_level')
  if (typeof payload.image_base64 !== 'string' || !payload.image_base64)
    return badRequest('invalid_image')
  if (typeof payload.mime !== 'string' || !payload.mime.startsWith('image/'))
    return badRequest('invalid_mime')
  const secondModelOk =
    typeof payload.second_model === 'string' &&
    BATTERY_SECOND_MODELS.includes(payload.second_model.trim())
  if (['4a', '4b', '5'].includes(level) && !secondModelOk)
    return badRequest('second_model_required')

  const input: BatteryInput = {
    image_base64: payload.image_base64,
    mime: payload.mime,
    ...(typeof payload.caption === 'string' ? { caption: payload.caption } : {}),
    level: level as BatteryLevel,
    ...(secondModelOk ? { second_model: (payload.second_model as string).trim() } : {}),
    repeat: Number(payload.repeat) || 0,
    photo_file: String(payload.photo_file ?? ''),
  }
  try {
    const row = await runBatteryReading(input, { env, ...options.createDeps() })
    return Response.json(row)
  } catch (error) {
    // Só a mensagem: nunca o código de acesso nem o corpo da requisição.
    console.error('[vision-battery]', error instanceof Error ? error.message : String(error))
    return Response.json({ error: 'battery_failed' }, { status: 500 })
  }
}
