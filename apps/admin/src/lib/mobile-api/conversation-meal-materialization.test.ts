import {
  calcMealMacros,
  consumedFoodDefault,
  everydayFoodDefault,
  type MealCalcResult,
} from '@mpp/agent'
import type { Json, ServiceClient } from '@mpp/db'
import { GeminiVision, parseConversationImageResult } from '@mpp/providers/vision'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { bindConversationCommand } from './conversation-command-contracts'
import {
  buildConversationMealInterpretationSource,
  type ConversationMealInterpretation,
  type MealInterpretationModelResult,
} from './conversation-meal-interpretation-contracts'
import { validateConversationMealInterpretationModel } from './conversation-meal-interpretation-validation'
import {
  CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV,
  conversationMealCalculationInputs,
  mapConversationMealCalculationSources,
  materializeConversationMealContinuation,
  materializeConversationMealInterpretation,
  materializeStoredConversationMealContinuation,
} from './conversation-meal-materialization'
import { createBoundConversationMealCorrectionReader } from './conversation-meal-personal-correction'
import type { CapturedConversationMealSource } from './conversation-meal-source'
import { workoutDigest } from './conversation-workout-contracts'
import { mobileQuantityDisplay } from './mobile-quantity-display'
import { applyMobilePreparedDishEstimate } from './prepared-dish-estimate'

const OWNER = '10000000-0000-4000-8000-000000000001'
const COMMAND = '10000000-0000-4000-8000-000000000002'
const ATTEMPT = '10000000-0000-4000-8000-000000000003'
const ASSET = '10000000-0000-4000-8000-000000000004'
const EPOCH = '10000000-0000-4000-8000-000000000005'
const options = { confidenceThreshold: 0.6 }
const row = (name: string, id = 91) => ({
  id,
  name_pt: name,
  category: 'alimento',
  similarity: 1,
  kcal_per_100g: 100,
  protein_g: 10,
  carbs_g: 10,
  fat_g: 2,
  fiber_g: 0 as number | null,
  country_code: 'BR',
})
function db(names: string[] = []) {
  const rpc = vi.fn(async (_name: string, p: Record<string, unknown>) => ({
    data: names.filter((n) => n.toLowerCase() === p.search_term).map((n) => row(n)),
    error: null,
  }))
  const from = vi.fn(() => {
    const result = Promise.resolve({ data: [], error: null })
    return Object.assign(result, {
      select: () => result,
      eq: () => result,
      neq: () => result,
      gte: () => result,
      order: () => result,
      limit: () => result,
    })
  })
  return { client: { rpc, from } as unknown as ServiceClient, rpc, from }
}
function at<T>(list: readonly T[], index = 0): T {
  const item = list[index]
  if (item === undefined) throw new Error('fixture item missing')
  return item
}
type Item = { name: string; quantity?: string; unit?: string }
function fixture(text: string, items: Item[]) {
  const command = bindConversationCommand(OWNER, `cmsg1:${COMMAND}`, {
    command_protocol: 'conversation.command.v1',
    command_id: COMMAND,
    kind: 'meal.report',
    source: { channel: 'text', text },
  })
  const capture: CapturedConversationMealSource = {
    action: 'captured',
    sourceHash: 'a'.repeat(64),
    capturedAt: '2026-11-05T01:00:00.000001Z',
    epoch: EPOCH,
    context: {
      schema: 'conversation.meal-source.v1',
      owner_id: OWNER,
      command_id: COMMAND,
      input_hash: command.inputHash,
      epoch: EPOCH,
      source_input: command.command,
      source_units: ['command_text'],
      source_evidence: {},
      media: null,
      catalog: {},
      clinical: {},
      day: {},
      owner: {
        country: 'BR',
        country_confirmed: true,
        locale: 'pt-BR',
        timezone: 'America/Sao_Paulo',
      },
    },
    sourceReader: {
      ownerId: OWNER,
      asOf: '2026-11-05T01:00:00.000001Z',
      read: vi.fn(async () => []),
    },
    sourceReceipts: () => [],
    auditSink: vi.fn(),
    auditEvents: () => [],
  }
  const source = buildConversationMealInterpretationSource(command, capture)
  const spans: MealInterpretationModelResult['sources'][number]['spans'] = []
  const foods: MealInterpretationModelResult['foods'] = []
  let cursor = 0
  for (const [index, item] of items.entries()) {
    const ref = (value: string) => {
      const start = text.indexOf(value, cursor)
      if (start < 0) throw new Error(`missing ${value}`)
      return { unit: 'command_text' as const, start, end: start + value.length }
    }
    const name = ref(item.name),
      quantity = item.quantity ? ref(item.quantity) : null,
      unit =
        item.unit && quantity
          ? {
              unit: 'command_text' as const,
              start: text.indexOf(item.unit, quantity.end),
              end: text.indexOf(item.unit, quantity.end) + item.unit.length,
            }
          : null
    const parts = [
      { ...name, kind: 'food' as const },
      ...(quantity ? [{ ...quantity, kind: 'quantity' as const }] : []),
      ...(unit ? [{ ...unit, kind: 'unit' as const }] : []),
    ].sort((a, b) => a.start - b.start)
    for (const part of parts) {
      if (part.start > cursor)
        spans.push({
          start: cursor,
          end: part.start,
          kind: cursor === 0 && text.slice(0, part.start).trim() ? 'report' : 'separator',
          food_index: null,
        })
      spans.push({ start: part.start, end: part.end, kind: part.kind, food_index: index })
      cursor = part.end
    }
    foods.push({ index, name, quantity, unit, visual_index: null })
  }
  if (cursor < text.length)
    spans.push({ start: cursor, end: text.length, kind: 'separator', food_index: null })
  const reported = spans.some((s) => s.kind === 'report')
  const model: MealInterpretationModelResult = {
    schema: 'conversation.meal-interpretation.v1',
    decision: 'reported_meal',
    reason: reported ? 'explicit_report' : 'nominal_food_list',
    sources: [
      {
        unit: 'command_text',
        classification: reported ? 'reported' : 'nominal_list',
        spans,
        visual_indexes: [],
      },
    ],
    foods,
  }
  const interpretation: ConversationMealInterpretation = {
    ...model,
    interpreter_version: 'conversation.meal-interpreter.v1',
    owner_id: OWNER,
    command_id: COMMAND,
    attempt_id: ATTEMPT,
    input_hash: command.inputHash,
    source_hash: capture.sourceHash,
    source_units: source.source_units,
    provider_metadata: {
      model: 'synthetic',
      prompt_tokens: 1,
      completion_tokens: 1,
      cost_usd: null,
      latency_ms: 1,
    },
  }
  return { command, capture, source, model, interpretation }
}
function transcriptFixture(text: string, items: Item[]) {
  const base = fixture(text, items)
  const command = bindConversationCommand(OWNER, `cmsg1:${COMMAND}`, {
    command_protocol: 'conversation.command.v1',
    command_id: COMMAND,
    kind: 'meal.report',
    source: { channel: 'media', media_asset_id: ASSET, user_action: 'register_consumed_meal' },
  })
  const capture: CapturedConversationMealSource = {
    ...base.capture,
    context: {
      ...base.capture.context,
      input_hash: command.inputHash,
      source_input: command.command,
      source_units: ['media_transcript'],
      source_evidence: { caption: null, transcript: text },
      media: {
        asset_id: ASSET,
        kind: 'audio_note',
        status: 'processed',
        processed_at: '2026-11-05T01:00:00Z',
        updated_at: '2026-11-05T01:00:00Z',
        context_text: null,
        processing_result: { text, duration: 6.1495, language: 'Portuguese' },
      },
    },
  }
  const source = buildConversationMealInterpretationSource(command, capture)
  const ref = (value: ConversationMealInterpretation['foods'][number]['name']) =>
    value ? { ...value, unit: 'media_transcript' as const } : null
  const interpretation: ConversationMealInterpretation = {
    ...base.interpretation,
    input_hash: command.inputHash,
    source_units: source.source_units,
    foods: base.interpretation.foods.map((food) => ({
      ...food,
      name: ref(food.name),
      quantity: ref(food.quantity),
      unit: ref(food.unit),
    })),
    sources: base.interpretation.sources.map((value) => ({ ...value, unit: 'media_transcript' })),
  }
  return { command, capture, source, interpretation }
}

function visualFixture(items: Json[], caption?: string) {
  const base = fixture('arroz200g', [{ name: 'arroz', quantity: '200', unit: 'g' }])
  const command = bindConversationCommand(OWNER, `cmsg1:${COMMAND}`, {
    command_protocol: 'conversation.command.v1',
    command_id: COMMAND,
    kind: 'meal.report',
    source: {
      channel: 'media',
      media_asset_id: ASSET,
      user_action: 'register_consumed_meal',
      ...(caption ? { caption } : {}),
    },
  })
  const capture: CapturedConversationMealSource = {
    ...base.capture,
    context: {
      ...base.capture.context,
      input_hash: command.inputHash,
      source_input: command.command,
      source_units: [...(caption ? ['media_caption' as const] : []), 'vision_items'],
      source_evidence: { caption: caption ?? null, transcript: null },
      media: {
        asset_id: ASSET,
        kind: 'meal_photo',
        status: 'processed',
        processed_at: '2026-11-05T01:00:00Z',
        updated_at: '2026-11-05T01:00:00Z',
        context_text: null,
        processing_result: {
          items,
          nutrition_label: {
            product_name: 'arroz',
            serving_size_g: 100,
            per_serving: { kcal: 100, protein_g: 2, carbs_g: 20, fat_g: 1 },
            per_100g: null,
            confidence: 0.99,
          },
        },
      },
    },
  }
  const source = buildConversationMealInterpretationSource(command, capture)
  const interpretation: ConversationMealInterpretation = {
    ...base.interpretation,
    input_hash: command.inputHash,
    source_units: source.source_units,
    reason: 'explicit_media_action',
    sources: source.sources.map((s) => ({
      unit: s.unit,
      classification: s.unit === 'vision_items' ? 'visual' : 'media_pointer',
      spans:
        s.text === null ? [] : [{ start: 0, end: s.text.length, kind: 'other', food_index: null }],
      visual_indexes: s.visual_items.map((_, i) => i),
    })),
    foods: items.map((_, index) => ({
      index,
      name: null,
      quantity: null,
      unit: null,
      visual_index: index,
    })),
  }
  return { command, capture, source, interpretation }
}
async function classifiedPhotoFixture(
  observations: Json[],
  composition: Json = null,
  sharedPreparation?: { name: string; confidence: number },
  caption?: string,
  servingScope = sharedPreparation ? 'shared' : 'single',
) {
  const completion = (content: string) =>
    Response.json({ choices: [{ message: { content }, finish_reason: 'stop' }] })
  const fetch = vi
    .fn()
    .mockResolvedValueOnce(completion('meal'))
    .mockResolvedValueOnce(
      completion(
        JSON.stringify({
          items: observations,
          nutrition_label_visible: false,
          personal_portion_scope: servingScope,
          shared_preparation: sharedPreparation ?? null,
        }),
      ),
    )
    .mockResolvedValueOnce(completion(JSON.stringify(composition)))
  const vision = new GeminiVision({ apiKey: 'synthetic-key', fetch })
  const response = await vision.analyzeConversationImage('data:image/jpeg;base64,synthetic', {
    purposeEnabled: () => true,
  })
  const result = parseConversationImageResult(JSON.parse(JSON.stringify(response)))
  if (result.status !== 'ready' || result.analysis.type !== 'meal')
    throw new Error('Expected projected meal observations')

  const base = visualFixture(result.analysis.items)
  const origin = {
    schema: 'conversation.intake-media-origin.v1' as const,
    intake_id: '10000000-0000-4000-8000-000000000006',
    claim_id: '10000000-0000-4000-8000-000000000007',
    input_hash: 'd'.repeat(64),
    source_hash: 'e'.repeat(64),
    decision_hash: 'f'.repeat(64),
    epoch: EPOCH,
  }
  const command = bindConversationCommand(OWNER, `cmsg1:${COMMAND}`, {
    ...base.command.command,
    source: {
      channel: 'media',
      media_asset_id: ASSET,
      user_action: 'report_actual_record',
      ...(caption === undefined ? {} : { caption }),
    },
    intake_origin: origin,
  })
  const media = {
    asset_id: ASSET,
    owner_id: OWNER,
    catalog_version: 2 as const,
    kind: 'conversation_photo' as const,
    status: 'processed' as const,
    processed_at: '2026-11-05T01:00:00Z',
    updated_at: '2026-11-05T01:00:00Z',
    context_text: null,
    processing_result: result,
  }
  const capture: CapturedConversationMealSource = {
    ...base.capture,
    context: {
      ...base.capture.context,
      schema: 'conversation.meal-source.v2',
      input_hash: command.inputHash,
      source_input: command.command,
      source_units: caption === undefined ? ['vision_items'] : ['media_caption', 'vision_items'],
      source_evidence: { caption: caption ?? null, context_text: null, transcript: null },
      media,
      intake_projection: {
        schema: 'conversation.intake-media-projection.v1',
        origin,
        media: {
          asset_id: ASSET,
          owner_id: OWNER,
          kind: media.kind,
          catalog_version: 2,
          processed_at: media.processed_at,
          updated_at: media.updated_at,
          processing_hash: workoutDigest({ context_text: null, processing_result: result }),
        },
        child_input_hash: command.inputHash,
      },
    },
  }
  return {
    command,
    capture,
    interpretation: { ...base.interpretation, input_hash: command.inputHash },
  }
}
async function materialize(
  f: Pick<ReturnType<typeof fixture>, 'command' | 'capture' | 'interpretation'>,
  state: { client: ServiceClient } = db(),
) {
  return materializeConversationMealInterpretation(
    state.client,
    f.command,
    f.capture,
    f.interpretation,
    options,
  )
}
function prepared<T extends { status: string }>(value: T): Extract<T, { status: 'materialized' }> {
  if (value.status !== 'materialized')
    throw new Error(`Expected materialized: ${JSON.stringify(value)}`)
  return value as Extract<T, { status: 'materialized' }>
}

describe('actual command interpretation materialization', () => {
  it('preserves the reported name and grams for the actual generic banana snack', async () => {
    const f = fixture('Comi 100 g de banana no lanche', [
      { name: 'banana', quantity: '100', unit: 'g' },
    ])
    const spans = at(f.interpretation.sources).spans
    spans.splice(
      -1,
      1,
      { start: 20, end: 21, kind: 'separator', food_index: null },
      { start: 21, end: 30, kind: 'other', food_index: null },
    )
    const banana = {
      ...row('Bananas, raw', 7171),
      country_code: 'US',
      kcal_per_100g: 89,
      protein_g: 1.09,
      carbs_g: 22.84,
      fat_g: 0.33,
      fiber_g: 2.6,
    }
    const state = calculationDb([banana])
    state.rpc.mockImplementation(async (_name, params) => ({
      data: ['bananas raw', 'bananas, raw'].includes(String(params.search_term).toLowerCase())
        ? [banana]
        : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((item) => item.calculation_input)).toEqual([
      { food_name: 'banana', quantity_g: 100 },
    ])
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: 'banana',
        matched_taco_id: 7171,
        quantity_g: 100,
        kcal: 89,
        protein_g: 1.09,
        display_qty: 1,
        display_unit: 'banana',
        source: 'llm_estimate',
      },
    ])
  })

  it.each([
    'text',
    'audio',
  ] as const)('materializes the actual %s milk and whey protein scoop report without manual grams', async (channel) => {
    const f = (channel === 'audio' ? transcriptFixture : fixture)(
      'No almoço eu consumi 200 ml de leite integral com uma medida de whey protein.',
      [
        { name: 'leite integral', quantity: '200', unit: 'ml' },
        { name: 'whey protein', quantity: 'uma', unit: 'medida' },
      ],
    )
    const result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'leite integral', quantity_g: 206 },
      { food_name: 'whey protein', quantity_g: 30 },
    ])
    expect(result.inputs[1]?.candidate).toMatchObject({
      quantity_basis: 'portion_reference',
      needs_review: true,
      count: 1,
      unit_label: 'medida',
      quantity_display: {
        unit: 'scoop',
        grams_per_unit: 30,
        estimated: true,
        reference_id: 'app-household-whey-scoop-v1',
      },
    })
  })
  it('calculates the app whole-name whey protein alias from the existing verified powder row', async () => {
    const state = calculationDb([
      {
        ...row('Beverages, Protein powder whey based'),
        kcal_per_100g: 352,
        protein_g: 78.13,
        carbs_g: 6.25,
        fat_g: 1.56,
      },
    ])
    const f = fixture('whey protein30g', [{ name: 'whey protein', quantity: '30', unit: 'g' }])
    const calc = await calcMealMacros(
      state.client,
      [{ food_name: 'whey protein', quantity_g: 30 }],
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: 'whey protein em pó',
        quantity_g: 30,
        kcal: 105.6,
        protein_g: 23.44,
        carbs_g: 1.88,
        fat_g: 0.47,
        source: 'canonical_fuzzy',
      },
    ])
    expect(calc.preparation_annotations ?? []).toEqual([])
  })

  it('materializes nominal rice/beans and duplicate occurrences preserving original refs', async () => {
    const f = fixture('arroz200g; feija\u0303o100g; arroz50g', [
        { name: 'arroz', quantity: '200', unit: 'g' },
        { name: 'feija\u0303o', quantity: '100', unit: 'g' },
        { name: 'arroz', quantity: '50', unit: 'g' },
      ]),
      state = db()
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'arroz', quantity_g: 200 },
      { food_name: 'feija\u0303o', quantity_g: 100 },
      { food_name: 'arroz', quantity_g: 50 },
    ])
    expect(result.source_groups.map((g) => g.interpretation_food_indexes)).toEqual([[0], [1], [2]])
    expect(result.source_groups[1]?.source_positions[0]?.name).toEqual(
      f.interpretation.foods[1]?.name,
    )
    expect(new Set(result.inputs.map((x) => x.candidate.candidate_id)).size).toBe(3)
    expect(Object.isFrozen(result.source_groups)).toBe(true)
    expect(state.rpc).not.toHaveBeenCalled()
  })
  it('qualifies whole verified catalog names and preserves explicit raw preparation', async () => {
    const f = fixture('Arroz cru100g', [{ name: 'Arroz cru', quantity: '100', unit: 'g' }]),
      state = db(['arroz cru'])
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input.food_name).toBe('Arroz cru')
    expect(state.rpc).toHaveBeenCalledWith('search_food_trgm', {
      search_term: 'arroz cru',
      min_similarity: 0.2,
      max_results: 20,
      p_country: 'BR',
    })
  })
  it('never promotes unknown whole prose through a similar nutritional row', async () => {
    const f = fixture('arroz triste100g', [{ name: 'arroz triste', quantity: '100', unit: 'g' }]),
      state = db()
    state.rpc.mockResolvedValue({ data: [row('arroz')], error: null })
    expect(await materialize(f, state)).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
      food_indexes: [0],
    })
  })
  it('qualifies an ordinary French bread photo against its complete verified catalogue name without losing other items', async () => {
    const f = visualFixture([
        { name: 'pão francês', quantity_g_estimate: 50, confidence: 0.9 },
        { name: 'arroz', quantity_g_estimate: 100, confidence: 0.9 },
      ]),
      state = db()
    state.rpc.mockImplementation(async (_name, args) => ({
      data: args.search_term === 'pao trigo frances' ? [row('Pão, trigo, francês', 210)] : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((item) => item.calculation_input)).toEqual([
      { food_name: 'pão francês', quantity_g: 50 },
      { food_name: 'arroz', quantity_g: 100 },
    ])
    expect(result.source_groups.map((group) => group.source_positions[0]?.visual_index)).toEqual([
      0, 1,
    ])
  })
  it.each([
    ...(
      [
        ['abacate em cubos', 'Abacate, cru', 163, 96.15, 96.2],
        ['acerola', 'Acerola, crua', 169, 33.46, 33.5],
        ['caju', 'Caju, cru', 186, 43.07, 43.1],
        ['carambola', 'Carambola, crua', 190, 45.74, 45.7],
        ['goiaba fatiada', 'Goiaba, vermelha, com casca, crua', 200, 54.17, 54.2],
        ['jabuticaba', 'Jabuticaba, crua', 203, 58.05, 58],
        ['kiwi em rodelas', 'Kiwi, cru', 207, 51.14, 51.1],
        ['laranja', 'Laranja, pêra, crua', 214, 36.77, 36.8],
        ['manga picada', 'Manga, Palmer, crua', 229, 72.49, 72.5],
        ['melão em cubos', 'Melão, cru', 236, 29.37, 29.4],
        ['pera', 'Pêra, Williams, crua', 243, 53.31, 53.3],
        ['pitanga', 'Pitanga, crua', 247, 41.42, 41.4],
        ['tangerina', 'Tangerina, Poncã, crua', 251, 37.83, 37.8],
        ['umbu', 'Umbu, cru', 254, 37.02, 37],
        ['uvas', 'Uva, Itália, crua', 256, 52.87, 52.9],
        ['alface', 'Alface, crespa, crua', 78, 10.68, 10.7],
        ['aipim cozido', 'Mandioca, cozida', 129, 125.36, 125.4],
        ['macaxeira cozida', 'Mandioca, cozida', 129, 125.36, 125.4],
        ['couve refogada', 'Couve, manteiga, refogada', 116, 90.34, 90.3],
        ['camarão cozido', 'Camarão, Rio Grande, grande, cozido', 284, 90.01, 90],
        ['ovo cozido', 'Ovo, de galinha, inteiro, cozido/10minutos', 488, 145.7, 145.7],
        ['kibe assado', 'Quibe, assado', 440, 136.23, 136.2],
        ['kibe frito', 'Quibe, frito', 442, 253.83, 253.8],
        ['caruru', 'Caruru baiano', 8505701, 215.87, 215.9],
        ['suco de laranja', 'Laranja, pêra, suco', 215, 32.71, 32.7],
      ] as const
    ).map(([name, canonical, referenceId, kcalPer100g, expectedKcal]) => ({
      name,
      canonical,
      referenceId,
      kcalPer100g,
      expectedKcal,
      grams: 100,
      macros: {},
    })),
    {
      name: 'banana fatiada',
      grams: 80,
      canonical: 'Bananas, raw',
      referenceId: 7171,
      kcalPer100g: 89,
      expectedKcal: 71.2,
      macros: { protein_g: 1.09, carbs_g: 22.84, fat_g: 0.33, fiber_g: 2.6 },
    },
    {
      name: 'maçã fatiada',
      grams: 100,
      canonical: 'Maçã, Fuji, com casca, crua',
      referenceId: 222,
      kcalPer100g: 55.52,
      expectedKcal: 55.5,
      macros: { protein_g: 0.29, carbs_g: 15.15, fat_g: 0, fiber_g: 1.35 },
    },
    {
      name: 'mamão em cubos',
      grams: 100,
      canonical: 'Mamão, Papaia, cru',
      referenceId: 226,
      kcalPer100g: 40.16,
      expectedKcal: 40.2,
      macros: { protein_g: 0.46, carbs_g: 10.44, fat_g: 0.12, fiber_g: 1.04 },
    },
    {
      name: 'pão de queijo',
      grams: 50,
      canonical: 'Pão, de queijo, assado',
      referenceId: 140,
      kcalPer100g: 363.08,
      expectedKcal: 181.5,
      macros: { protein_g: 5.12, carbs_g: 34.24, fat_g: 24.57, fiber_g: 0.56 },
    },
    {
      name: 'quibe frito com requeijão',
      observedName: '3x quibe frito com requeijão',
      grams: 210,
      canonical: 'Quibe de carne frito recheado com Catupiry Mania Foods',
      referenceId: 7341,
      kcalPer100g: 190.2,
      expectedKcal: 399.4,
      macros: { protein_g: 6.8, carbs_g: 19, fat_g: 9.67, fiber_g: 4.67 },
    },
    {
      name: 'bolinho de acarajé',
      observedName: '4x bolinho de acarajé',
      grams: 180,
      canonical: 'Acarajé sem acompanhamento',
      referenceId: 7342,
      kcalPer100g: 271.8,
      expectedKcal: 489.2,
      macros: { protein_g: 9.02, carbs_g: 27.86, fat_g: 13.81, fiber_g: null },
    },
    {
      name: 'camarão seco',
      grams: 25,
      canonical: 'Camarão seco USDA FNDDS',
      referenceId: 7343,
      country: 'US',
      kcalPer100g: 250,
      expectedKcal: 62.5,
      macros: { protein_g: 51.05, carbs_g: 0, fat_g: 3.4, fiber_g: 0 },
    },
    {
      name: 'vinagrete',
      grams: 35,
      canonical: 'Molho para salada, vinagrete (campanha), sem sal',
      referenceId: 7344,
      kcalPer100g: 97,
      expectedKcal: 33.9,
      macros: { protein_g: 0.9, carbs_g: 5.75, fat_g: 8.11, fiber_g: 1.03 },
    },
    {
      name: 'baião de dois',
      grams: 100,
      canonical: 'Baião de dois, arroz e feijão-de-corda',
      referenceId: 527,
      kcalPer100g: 135.68,
      expectedKcal: 135.7,
      macros: { protein_g: 6.24, carbs_g: 20.42, fat_g: 3.23, fiber_g: 5.07 },
    },
    {
      name: 'moqueca de peixe',
      grams: 100,
      canonical: 'Moqueca capixaba',
      referenceId: 8507101,
      kcalPer100g: 100.52,
      expectedKcal: 100.5,
      macros: { protein_g: 14.34, carbs_g: 1.75, fat_g: 3.66, fiber_g: 0.18 },
    },
    {
      name: 'feijoada',
      grams: 100,
      canonical: 'Feijoada caseira',
      referenceId: 244,
      kcalPer100g: 152,
      expectedKcal: 152,
      macros: { protein_g: 8.6, carbs_g: 10.5, fat_g: 8.6, fiber_g: null },
    },
    {
      name: 'pastel frito',
      grams: 150,
      canonical: 'Pastel, de carne, frito',
      referenceId: 56,
      kcalPer100g: 388.37,
      expectedKcal: 582.6,
      macros: { protein_g: 10.1, carbs_g: 43.77, fat_g: 20.14, fiber_g: 0.99 },
    },
    {
      name: 'bife bovino frito',
      grams: 130,
      canonical:
        'Beef, top sirloin, steak, separable lean and fat, trimmed to 1/8" fat, choice, cooked, pan-fried',
      referenceId: 2777,
      kcalPer100g: 313,
      expectedKcal: 406.9,
      macros: { protein_g: 28.77, carbs_g: 0, fat_g: 21.06, fiber_g: 0 },
    },
    {
      name: 'presunto cozido',
      grams: 15,
      canonical: 'Presunto, sem capa de gordura',
      referenceId: 588,
      kcalPer100g: 93.74,
      expectedKcal: 14.1,
      macros: { protein_g: 14.29, carbs_g: 2.15, fat_g: 2.71, fiber_g: null },
    },
    {
      name: 'queijo mussarela derretido',
      grams: 20,
      canonical: 'Queijo, mozarela',
      referenceId: 609,
      kcalPer100g: 329.87,
      expectedKcal: 66,
      macros: { protein_g: 22.65, carbs_g: 3.05, fat_g: 25.18, fiber_g: null },
    },
    {
      name: 'batata frita tipo chips',
      grams: 70,
      canonical: 'Batata, frita, tipo chips, industrializada',
      referenceId: 247,
      kcalPer100g: 542.73,
      expectedKcal: 379.9,
      macros: { protein_g: 5.58, carbs_g: 51.22, fat_g: 36.62, fiber_g: 2.46 },
    },
    {
      name: 'cuscuz nordestino',
      grams: 100,
      canonical: 'Cuscuz, de milho, cozido com sal',
      referenceId: 533,
      kcalPer100g: 113.46,
      expectedKcal: 113.5,
      macros: { protein_g: 2.16, carbs_g: 25.28, fat_g: 0.68, fiber_g: 2.05 },
    },
  ])('calculates an editable estimate for $name from a verified comparable', async (scenario) => {
    const item = {
      name: ('observedName' in scenario && scenario.observedName) || scenario.name,
      quantity_g_estimate: scenario.grams,
      confidence: 0.9,
    }
    const f = visualFixture([item])
    const media = f.capture.context.media
    if (!media) throw new Error('Missing photo fixture')
    media.processing_result = { items: [item] }
    const reference = {
      ...row(scenario.canonical, scenario.referenceId),
      country_code: ('country' in scenario && scenario.country) || 'BR',
      kcal_per_100g: scenario.kcalPer100g,
      ...scenario.macros,
    }
    const state = calculationDb([reference])
    const searchKey = (value: string) =>
      value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll(',', '')
    state.rpc.mockImplementation(async (_name, params) => ({
      data:
        searchKey(String(params.search_term)) === searchKey(scenario.canonical) ? [reference] : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((input) => input.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        preparationAnnotations: 'consumed.preparation.v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: scenario.name,
        matched_taco_id: scenario.referenceId,
        quantity_g: scenario.grams,
        kcal: scenario.expectedKcal,
        source: 'llm_estimate',
      },
    ])
    expect(mapConversationMealCalculationSources(result, calc)[0]?.quantity_basis).toBe(
      'visual_estimate',
    )
  })

  it('calculates the recaptured plain kibbeh and separated filling as one verified whole preparation', async () => {
    const f = await classifiedPhotoFixture(
      [
        { name: '3x quibe frito', quantity_g_estimate: 160, confidence: 0.95 },
        { name: 'requeijão cremoso', quantity_g_estimate: 45, confidence: 0.88 },
        { name: 'limão', quantity_g_estimate: 30, confidence: 0.95 },
      ],
      { relation: 'inside', filling: 'requeijao', total_g: 210 },
    )
    const reference = {
      ...row('Quibe de carne frito recheado com Catupiry Mania Foods', 7341),
      kcal_per_100g: 190.2,
      protein_g: 6.8,
      carbs_g: 19,
      fat_g: 9.67,
      fiber_g: 4.67,
    }
    const state = calculationDb([reference])
    state.rpc.mockImplementation(async (_name, params) => ({
      data:
        String(params.search_term).toLowerCase() === reference.name_pt.toLowerCase()
          ? [reference]
          : [],
      error: null,
    }))
    const meal = prepared(
      await materializeConversationMealInterpretation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
      ),
    )
    const calc = await calcMealMacros(
      state.client,
      meal.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(meal.photo_review).toEqual([1])
    expect(calc.items).toMatchObject([
      {
        food_name: 'quibe frito com requeijão',
        matched_taco_id: 7341,
        quantity_g: 210,
        kcal: 399.4,
      },
    ])
    expect(mapConversationMealCalculationSources(meal, calc)[0]?.quantity_basis).toBe(
      'visual_estimate',
    )
  })

  it('preserves identified items from a photo while the main ingredient has two visibly plausible identities', async () => {
    const f = await classifiedPhotoFixture([
      {
        name: 'peixe cozido ou banana-da-terra cozida',
        quantity_g_estimate: 250,
        confidence: 0.92,
      },
      { name: 'arroz branco cozido', quantity_g_estimate: 100, confidence: 0.98 },
    ])
    const result = prepared(
      await materializeConversationMealInterpretation(
        db().client,
        f.command,
        f.capture,
        f.interpretation,
        options,
      ),
    )
    expect(result.photo_review).toEqual([0])
    expect(result.inputs.map((input) => input.calculation_input)).toEqual([
      { food_name: 'arroz branco cozido', quantity_g: 100 },
    ])
  })

  it.each([
    {
      name: '4x mini acarajé',
      shrimp: 'camarão seco',
      reply: { relation: 'unclear', external_indices: [1, 2, 3, 4] },
      pending: [0],
      expectedIDs: [526, 8505701, 7343, 7344],
      grams: [50, 50, 25, 35],
    },
    {
      name: '4x bolinho de acarajé',
      shrimp: 'camarão seco',
      reply: null,
      pending: undefined,
      expectedIDs: [7342, 526, 8505701, 7343, 7344],
      grams: [180, 50, 50, 25, 35],
    },
    {
      name: '4x mini acarajé frito',
      shrimp: 'camarão seco frito',
      reply: { relation: 'separate' },
      pending: [3],
      expectedIDs: [7342, 526, 8505701, 7344],
      grams: [180, 50, 50, 40],
    },
  ])('counts only separable portions in the original acarajé observation ($name)', async ({
    name,
    shrimp,
    reply,
    pending,
    expectedIDs,
    grams,
  }) => {
    const friedShrimp = shrimp === 'camarão seco frito'
    const f = await classifiedPhotoFixture(
      [
        { name, quantity_g_estimate: 180, confidence: 0.95 },
        { name: 'vatapá', quantity_g_estimate: 50, confidence: 0.9 },
        { name: 'caruru', quantity_g_estimate: 50, confidence: 0.88 },
        {
          name: shrimp,
          quantity_g_estimate: friedShrimp ? 30 : 25,
          confidence: friedShrimp ? 0.92 : 0.9,
        },
        {
          name: 'vinagrete',
          quantity_g_estimate: friedShrimp ? 40 : 35,
          confidence: friedShrimp ? 0.9 : 0.92,
        },
      ],
      reply,
    )
    const catalog = [
      { ...row('Acarajé', 525), kcal_per_100g: 289 },
      { ...row('Acarajé sem acompanhamento', 7342), kcal_per_100g: 271.8 },
      { ...row('Vatapá', 526), kcal_per_100g: 254.86 },
      { ...row('Caruru baiano', 8505701), kcal_per_100g: 215.87 },
      { ...row('Camarão seco USDA FNDDS', 7343), kcal_per_100g: 250, country_code: 'US' },
      { ...row('Molho para salada, vinagrete (campanha), sem sal', 7344), kcal_per_100g: 97 },
    ]
    const state = calculationDb(catalog)
    const key = (value: string) =>
      value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll(',', '')
    state.rpc.mockImplementation(async (_name, params) => ({
      data: catalog.filter((entry) => key(entry.name_pt) === key(String(params.search_term))),
      error: null,
    }))
    const materialized = prepared(
      await materializeConversationMealInterpretation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
      ),
    )
    expect(materialized.photo_review).toEqual(pending)
    const calculation = await calcMealMacros(
      state.client,
      materialized.inputs.map((input) => input.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(calculation.items.map((item) => item.matched_taco_id)).toEqual(expectedIDs)
    expect(calculation.items.map((item) => item.quantity_g)).toEqual(grams)
  })

  it('keeps all identified foods in a photo of steak, egg, rice, fries and salad', async () => {
    const foods = [
      ['bife grelhado', 130, 'Carne, bovina, miolo de alcatra, sem gordura, grelhado', 370, 241.36],
      ['ovo frito', 55, 'Ovo, de galinha, inteiro, frito', 635, 240.19],
      ['arroz branco cozido', 120, 'Arroz, tipo 1, cozido', 160, 128.26],
      ['batata frita', 90, 'Batata, inglesa, frita', 93, 267.16],
      ['alface crespa', 25, 'Alface, crespa, crua', 78, 10.68],
      ['tomate', 25, 'Tomate, com semente, cru', 157, 15.34],
    ] as const
    const photo = visualFixture(
      foods.map(([name, grams]) => ({ name, quantity_g_estimate: grams, confidence: 0.9 })),
    )
    const references = foods.map(([, , name, id, kcal]) => ({
      ...row(name, id),
      kcal_per_100g: kcal,
      ...(id === 160 ? { protein_g: 2.52, carbs_g: 28.06, fat_g: 0.23 } : {}),
    }))
    const state = calculationDb(references)
    const searchKey = (value: string) =>
      value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll(',', '')
    state.rpc.mockImplementation(async (_name, params) => ({
      data: references.filter(
        (entry) => searchKey(String(params.search_term)) === searchKey(entry.name_pt),
      ),
      error: null,
    }))
    const meal = prepared(await materialize(photo, state))
    const result = await calcMealMacros(
      state.client,
      meal.inputs.map((input) => input.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: photo.capture.sourceReader,
        auditSink: photo.capture.auditSink,
      },
    )
    expect(result.items).toMatchObject(
      foods.map(([name, grams, , id]) => ({
        food_name: name,
        quantity_g: grams,
        matched_taco_id: id,
      })),
    )
    expect(result.items[0]?.source).toBe('llm_estimate')
    expect(result.items[5]?.source).toBe('llm_estimate')
    expect(result.user_warnings).toEqual([expect.stringContaining('arroz branco cozido')])
  })

  it.each([
    [
      'presunto cozido fatiado',
      'queijo prato derretido',
      'batata frita tipo chips',
      'bife bovino frito',
    ],
    [
      '1x fatia de presunto',
      'queijo mussarela fatiado',
      'batatas fritas estilo chips',
      'bife de carne bovina grelhado',
    ],
    ['presunto cozido', 'queijo derretido', 'batata frita em rodelas', 'bife bovino grelhado'],
  ])('calculates the same photo meal with varying labels and defers cheese and steak preparation (%#)', async (ham, cheese, potato, steak) => {
    const observations = [
      { name: ham, quantity_g_estimate: 15, confidence: 0.9 },
      { name: cheese, quantity_g_estimate: 20, confidence: 0.9 },
      { name: potato, quantity_g_estimate: 80, confidence: 0.9 },
      { name: steak, quantity_g_estimate: 130, confidence: 0.95 },
    ]
    const { command, capture, interpretation } = await classifiedPhotoFixture(observations)
    const catalog = [
      { ...row('Presunto, sem capa de gordura', 588), kcal_per_100g: 93.74 },
      { ...row('Batata, inglesa, frita', 250), kcal_per_100g: 267.16 },
      { ...row('Batata, frita, tipo chips, industrializada', 247), kcal_per_100g: 542.73 },
      {
        ...row('Carne, bovina, miolo de alcatra, sem gordura, grelhado', 519),
        kcal_per_100g: 241.36,
      },
      {
        ...row(
          'Beef, top sirloin, steak, separable lean and fat, trimmed to 1/8" fat, choice, cooked, pan-fried',
          2777,
        ),
        kcal_per_100g: 313,
      },
    ]
    const state = calculationDb(catalog)
    const searchKey = (name: string) => name.toLowerCase().replaceAll(',', '')
    state.rpc.mockImplementation(async (_name, params) => ({
      data: catalog.filter(
        (entry) => searchKey(entry.name_pt) === searchKey(String(params.search_term)),
      ),
      error: null,
    }))
    const meal = prepared(
      await materializeConversationMealInterpretation(
        state.client,
        command,
        capture,
        interpretation,
        options,
      ),
    )
    expect(meal.photo_review).toEqual([1, 3])
    const calculation = await calcMealMacros(
      state.client,
      meal.inputs.map((input) => input.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: capture.sourceReader },
    )
    expect(calculation.items).toMatchObject([
      { matched_taco_id: 588, quantity_g: 15, kcal: 14.1 },
      { food_name: 'batata frita em rodelas', matched_taco_id: 250, quantity_g: 80, kcal: 213.7 },
    ])
  })

  it('keeps fried banana separate from raw fruit when the picture shows slices', async () => {
    const name = 'banana frita em rodelas'
    const f = visualFixture([{ name, quantity_g_estimate: 80, confidence: 0.92 }])
    const fried = { ...row('Banana frita', 6801101), kcal_per_100g: 213.1 }
    const state = calculationDb([fried])
    const result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(calc.items).toMatchObject([
      { food_name: name, quantity_g: 80, matched_taco_id: 6801101, kcal: 170.5 },
    ])
  })

  it('preserves the preparation and fat qualifier of an ordinary-photo catalogue name', async () => {
    const name = 'Carne, bovina, patinho, sem gordura, grelhado'
    const f = visualFixture([{ name, quantity_g_estimate: 95, confidence: 0.92 }])
    const beef = row(name)
    const state = calculationDb([beef])
    state.rpc.mockImplementation(async (_name, params) => ({
      data: params.search_term === 'carne bovina patinho sem gordura grelhado' ? [beef] : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'Carne bovina patinho sem gordura grelhado',
      quantity_g: 95,
    })
    expect(result.source_groups[0]?.source_positions[0]?.visual_index).toBe(0)
  })

  it.each([
    'banana frita em rodelas',
    'banana fatiada com ingrediente desconhecido',
  ])('does not redirect %s to the raw banana reference', async (name) => {
    const f = visualFixture([{ name, quantity_g_estimate: 100, confidence: 0.92 }])
    const state = db()
    state.rpc.mockResolvedValue({ data: [row('Bananas, raw')], error: null })
    expect(await materialize(f, state)).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
    })
  })

  it('preserves the reported banana variety and uses its verified catalogue nutrients', async () => {
    const name = 'banana prata'
    const f = fixture('No café da manhã comi 42 g de banana prata.', [
      { name, quantity: '42', unit: 'g' },
    ])
    const reference = {
      ...row('Banana, prata, crua', 182),
      kcal_per_100g: 98.25,
      protein_g: 1.27,
      carbs_g: 25.96,
      fat_g: 0.07,
      fiber_g: 2.04,
    }
    const state = calculationDb([reference])
    state.rpc.mockImplementation(async (_name, params) => ({
      data:
        String(params.search_term).toLowerCase().replaceAll(',', '') === 'banana prata crua'
          ? [reference]
          : [],
      error: null,
    }))

    const result = prepared(await materialize(f, state))
    const calculation = await calcMealMacros(
      state.client,
      result.inputs.map((input) => input.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        preparationAnnotations: 'consumed.preparation.v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calculation.items).toMatchObject([
      {
        food_name: name,
        matched_taco_id: 182,
        matched_taco_name: 'Banana, prata, crua',
        quantity_g: 42,
        kcal: 41.3,
        source: 'canonical_fuzzy',
      },
    ])
  })

  it('recognizes a catalogue preparation when the photo describes its qualifiers in a different order', async () => {
    const name = 'pastel frito de queijo'
    const f = visualFixture([{ name, quantity_g_estimate: 120, confidence: 0.91 }])
    const reference = {
      ...row('Pastel, de queijo, frito', 58),
      kcal_per_100g: 422.11,
      protein_g: 8.71,
      carbs_g: 48.13,
      fat_g: 22.67,
    }
    const state = calculationDb([reference])
    state.rpc.mockImplementation(async (_name, params) => ({
      data: params.search_term === name ? [reference] : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        preparationAnnotations: 'consumed.preparation.v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: name,
        matched_taco_id: 58,
        quantity_g: 120,
        kcal: 506.5,
      },
    ])
  })
  it('uses the exact Portuguese catalogue alias for a bread photo when residence is US', async () => {
    const f = visualFixture([{ name: 'pão francês', quantity_g_estimate: 50, confidence: 0.9 }]),
      state = db()
    f.capture.context.owner.country = 'US'
    state.rpc.mockImplementation(async (_name, args) => ({
      data: args.search_term === 'pao frances' ? [row('pão francês', 8560)] : [],
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'pão francês',
      quantity_g: 50,
    })
    expect(state.rpc).toHaveBeenCalledWith('search_food_trgm', {
      search_term: 'pao frances',
      min_similarity: 0.2,
      max_results: 20,
      p_country: 'US',
    })
    expect(result.source_groups[0]?.source_positions[0]?.visual_index).toBe(0)
  })
  it.each([
    '½',
    '1/2',
    '¼',
    '3/4',
    '2 x',
  ])('keeps the Vision total mass when a portion prefixes the food name: %s', async (prefix) => {
    const f = visualFixture([
      { name: `${prefix} pão francês`, quantity_g_estimate: 25, confidence: 0.95 },
    ])
    const state = db(['pão francês'])
    state.rpc.mockImplementation(async (_name, args) => ({
      data: args.search_term === 'pao trigo frances' ? [row('Pão, trigo, francês', 210)] : [],
      error: null,
    }))
    const before = structuredClone(f.capture.context)
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'pão francês',
      quantity_g: 25,
    })
    expect(result.inputs[0]?.candidate.quantity_basis).toBe('visual_estimate')
    expect(result.source_groups[0]?.source_positions[0]?.visual_index).toBe(0)
    expect(f.capture.context).toEqual(before)
  })
  it.each([
    'BR',
    'US',
  ])('qualifies separated photo ingredients using the same strict references for %s', async (country) => {
    const names = ['pão francês aberto', 'ovo frito', 'ovo mexido', 'cebola']
    const catalogs = [
      row('Pão, trigo, francês', 210),
      row('Ovo, de galinha, inteiro, frito', 635),
      { ...row('Egg, whole, cooked, scrambled', 5414), country_code: 'US' },
      row('Cebola, crua', 264),
    ]
    const f = visualFixture(
      names.map((name) => ({ name, quantity_g_estimate: 50, confidence: 0.9 })),
    )
    f.capture.context.owner.country = country
    const state = calculationDb(catalogs)
    const norm = (v: string) =>
      v.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/,/g, '').trim()
    state.rpc.mockImplementation(async (_name, params) => ({
      data: catalogs.filter((item) => norm(item.name_pt) === norm(String(params.search_term))),
      error: null,
    }))
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((item) => item.calculation_input)).toEqual(
      names.map((food_name) => ({ food_name, quantity_g: 50 })),
    )
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      country,
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items.map((item) => item.matched_taco_id)).toEqual([210, 635, 5414, 264])
    expect(calc.items.map((item) => item.food_name)).toEqual(names)
    expect(calc.items.map((item) => item.kcal)).toEqual([50, 50, 50, 50])
    expect(calc.items.every((item) => item.source === 'canonical_fuzzy')).toBe(true)
    expect(calc.totals.kcal).toBe(200)
  })
  it.each([
    'BR',
    'US',
  ])('resolves the actual prepared-bread photo through all verified ingredients for %s', async (country) => {
    const names = [
      'pão francês aberto com ovo frito e cebola',
      'pão francês aberto com ovo mexido',
      'leite',
    ]
    const f = visualFixture(
      names.map((name, index) => ({
        name,
        quantity_g_estimate: [150, 100, 200][index],
        confidence: 0.9,
      })),
    )
    f.capture.context.owner.country = country
    const catalogs = [
      {
        ...row('Pão, trigo, francês', 210),
        kcal_per_100g: 299.81,
        protein_g: 7.95,
        carbs_g: 58.65,
        fat_g: 3.1,
        fiber_g: 2.31,
      },
      {
        ...row('Ovo, de galinha, inteiro, frito', 635),
        kcal_per_100g: 240.19,
        protein_g: 15.62,
        carbs_g: 1.19,
        fat_g: 18.59,
      },
      {
        ...row('Cebola, crua', 264),
        kcal_per_100g: 39.42,
        protein_g: 1.71,
        carbs_g: 8.85,
        fat_g: 0.08,
        fiber_g: 2.19,
      },
      {
        ...row('Egg, whole, cooked, scrambled', 5414),
        country_code: 'US',
        kcal_per_100g: 149,
        protein_g: 9.99,
        carbs_g: 1.61,
        fat_g: 10.98,
      },
      {
        ...row('Milk, whole, 3.25% milkfat, with added vitamin D', 1212),
        country_code: 'US',
        kcal_per_100g: 61,
        protein_g: 3.15,
        carbs_g: 4.8,
        fat_g: 3.25,
      },
    ]
    const state = calculationDb(catalogs)
    const norm = (value: string) =>
      value
        .normalize('NFD')
        .replace(/\p{M}/gu, '')
        .toLowerCase()
        .replace(/,/g, '')
        .replace(/\s+/g, ' ')
        .trim()
    state.rpc.mockImplementation(async (_name, params) => ({
      data: catalogs.filter((item) => norm(item.name_pt) === norm(String(params.search_term))),
      error: null,
    }))
    const before = structuredClone(f.capture.context)
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((item) => item.calculation_input)).toEqual(
      names.map((food_name, index) => ({ food_name, quantity_g: [150, 100, 200][index] })),
    )
    expect(f.capture.context).toEqual(before)
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      country,
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items.map((item) => item.source)).toEqual([
      'canonical_composite',
      'canonical_composite',
      'canonical_fuzzy',
    ])
    expect(calc.items[0]).toMatchObject({
      food_name: names[0],
      quantity_g: 150,
      display_unit: 'g',
      display_qty: 150,
      kcal: 289.7,
      protein_g: 12.64,
    })
    expect(calc.items[1]).toMatchObject({
      food_name: names[1],
      quantity_g: 100,
      kcal: 224.4,
      protein_g: 8.98,
    })
    expect(calc.items[2]).toMatchObject({
      food_name: 'leite integral',
      quantity_g: 200,
      kcal: 122,
      protein_g: 6.3,
    })
    expect(calc.user_warnings.join(' ')).toMatch(/proporções.*aproximadas/)
    expect(
      mapConversationMealCalculationSources(result, calc).map((item) => item.input_indexes),
    ).toEqual([[0], [1], [2]])
    expect(calc.totals.kcal).toBeCloseTo(636.1, 1)
  })
  it.each([
    'banana com aveia',
    'banana e aveia',
  ])('qualifies compositions by their parts rather than a fixed recipe list: %s', async (name) => {
    const f = visualFixture([{ name, quantity_g_estimate: 100, confidence: 0.9 }])
    const state = calculationDb([row('banana'), row('aveia', 92)])
    const result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(result.inputs[0]?.calculation_input.food_name).toBe(name)
    expect(calc.items).toMatchObject([
      { food_name: name, quantity_g: 100, source: 'canonical_composite', kcal: 100 },
    ])
  })
  it.each([
    'banana com ingrediente desconhecido',
    'pão francês integral com ovo frito',
  ])('does not qualify an unknown or changed component: %s', async (name) => {
    const f = visualFixture([{ name, quantity_g_estimate: 100, confidence: 0.9 }])
    expect(await materialize(f, db(['banana', 'aveia', 'pao frances', 'ovo frito']))).toMatchObject(
      { status: 'clarification_required', reason: 'unqualified_whole_name', food_indexes: [0] },
    )
  })
  it('does not erase an explicit bread variety when qualifying a familiar catalogue alias', async () => {
    const f = visualFixture([
        { name: 'pão francês integral', quantity_g_estimate: 50, confidence: 0.9 },
      ]),
      state = db()
    state.rpc.mockResolvedValue({ data: [row('Pão, trigo, francês', 210)], error: null })
    expect(await materialize(f, state)).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
      food_indexes: [0],
    })
  })
  it('recognizes the full catalogue wording despite its editorial comma, preserving the stated input', async () => {
    const f = fixture('iogurte natural200g', [
        { name: 'iogurte natural', quantity: '200', unit: 'g' },
      ]),
      state = db()
    // Actual staging catalogue: id597 "Iogurte, natural", similarity1.
    state.rpc.mockResolvedValue({ data: [row('Iogurte, natural', 597)], error: null })
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'iogurte natural',
      quantity_g: 200,
    })
    expect(result.source_groups[0]?.source_positions[0]?.name).toEqual(
      f.interpretation.foods[0]?.name,
    )
    expect(state.rpc).toHaveBeenCalledWith('search_food_trgm', {
      search_term: 'iogurte natural',
      min_similarity: 0.2,
      max_results: 20,
      p_country: 'BR',
    })
  })
  it('asks only for the missing quantity when the whole catalogue name contains an editorial comma', async () => {
    const f = fixture('iogurte natural', [{ name: 'iogurte natural' }]),
      state = db()
    state.rpc.mockResolvedValue({ data: [row('Iogurte, natural', 597)], error: null })
    expect(await materialize(f, state)).toMatchObject({
      status: 'clarification_required',
      reason: 'missing_quantity',
      food_indexes: [0],
    })
  })
  it.each([
    'Iogurte, natural desnatado',
    'Iogurte, natural com whey',
    'Iogurte, natural Marca X',
    'Iogurte, natural 0,1%',
  ])('does not discard catalogue qualifiers in %s', async (name) => {
    const state = db()
    state.rpc.mockResolvedValue({ data: [row(name)], error: null })
    expect(
      await materialize(
        fixture('iogurte natural200g', [{ name: 'iogurte natural', quantity: '200', unit: 'g' }]),
        state,
      ),
    ).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
    })
  })
  it('expands the original breakfast report from explicit milk volume without subtracting whey', async () => {
    const f = fixture('No café da manhã, consumi 200 mL de leite com 1 medida de whey.', [
      { name: 'leite com 1 medida de whey', quantity: '200', unit: 'mL' },
    ])
    expect(validateConversationMealInterpretationModel(f.model, f.source).decision).toBe(
      'reported_meal',
    )
    const result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'leite integral', quantity_g: 206 },
      { food_name: 'whey', quantity_g: 30 },
    ])
    expect(result.inputs[0]?.candidate).toMatchObject({
      count: 200,
      unit_label: 'ml',
      quantity_basis: 'portion_reference',
      needs_review: true,
      quantity_display: { unit: 'mL', grams_per_unit: 1.03 },
    })
    expect(result.inputs[1]?.candidate).toMatchObject({
      quantity_basis: 'portion_reference',
      needs_review: true,
      quantity_display: { unit: 'scoop', grams_per_unit: 30 },
    })
    expect(result.source_groups).toEqual([
      {
        group_index: 0,
        interpretation_food_indexes: [0],
        input_indexes: [0, 1],
        rule: 'mobile_household',
        source_positions: [
          {
            food_index: 0,
            unit: 'command_text',
            name: f.interpretation.foods[0]?.name,
            quantity: f.interpretation.foods[0]?.quantity,
            unit_ref: f.interpretation.foods[0]?.unit,
            visual_index: null,
          },
        ],
      },
    ])
  })
  it.each([
    ['200', 'mL', 'leite com uma dose de whey', 206],
    ['0,2', 'litros', 'leite integral com 1 medida de whey', 206],
    ['125', 'mL', 'leite com 1 medida de whey', 128.75],
  ] as const)('uses existing milk volume and scoop references for %s%s', async (quantity, unit, name, grams) => {
    const f = fixture(`${quantity}${unit} de ${name}`, [{ name, quantity, unit }]),
      result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([grams, 30])
    expect(result.inputs.every((x) => x.candidate.quantity_basis === 'portion_reference')).toBe(
      true,
    )
    expect(result.source_groups[0]?.rule).toBe('mobile_household')
  })
  it.each([
    'leite com 1 medida de whey 200mL',
    '200mL leite com 1 medida de whey',
    '200mL com leite com 1 medida de whey',
    '200mL da leite com 1 medida de whey',
  ])('does not infer milk volume from an unproven association: %s', async (text) => {
    const f = fixture(text, [{ name: 'leite com 1 medida de whey', quantity: '200', unit: 'mL' }])
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'unsupported_compound_association',
    })
  })
  it.each([
    'leite de coco com 1 medida de whey',
    'leite com 2 medidas de whey',
    'leite marca especial com 1 medida de whey',
  ])('does not invent a household recipe for %s', async (name) => {
    const f = fixture(`200mL de ${name}`, [{ name, quantity: '200', unit: 'mL' }])
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'interpretation_not_positive',
    })
  })
  it.each([
    '0',
    '10000',
  ])('refuses invalid milk volume %smL without producing ingredients', async (quantity) => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`${quantity}mL de ${name}`, [{ name, quantity, unit: 'mL' }])
    expect(await materialize(f)).toMatchObject({ status: 'clarification_required' })
  })
  it.each([
    [{ status: 'active', confirmed_count: 2 }, 'unsupported_compound_association'],
    [{ status: 'active', confirmed_count: 1 }, 'personal_correction_unproven'],
  ] as const)('keeps whole-recipe correction precedence with volume: %j', async (change, reason) => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`200mL de ${name}`, [{ name, quantity: '200', unit: 'mL' }]),
      state = correctionDb([
        correction({ said_name: name, corrected_to: 'shake pessoal', ...change }),
      ])
    expect(await materialize(f, state)).toMatchObject({ status: 'clarification_required', reason })
  })
  it('keeps ignored learning on the whole recipe and active ingredient correction in the actual calculator', async () => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`200mL de ${name}`, [{ name, quantity: '200', unit: 'mL' }]),
      learning = correction({ said_name: name, status: 'learning', confirmed_count: 1 }),
      milk = correction({
        id: ASSET,
        said_name: 'leite integral',
        corrected_to: 'leite pessoal',
        custom_kcal_per_100g: 100,
        custom_protein_g: 10,
        custom_carbs_g: 5,
        custom_fat_g: 2,
      }),
      state = correctionDb([learning, milk]),
      result = prepared(await materialize(f, state))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([206, 30])
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((x) => x.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items[0]).toMatchObject({
      food_name: 'leite pessoal',
      quantity_g: 206,
      kcal: 206,
      protein_g: 20.6,
      source: 'user_correction',
    })
  })
  it('retains each repeated compound and an additional explicit whey occurrence through real calculator merges', async () => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`200mL de ${name}; 200mL de ${name}; whey30g`, [
        { name, quantity: '200', unit: 'mL' },
        { name, quantity: '200', unit: 'mL' },
        { name: 'whey', quantity: '30', unit: 'g' },
      ]),
      catalogs = ['leite integral', 'whey'].map((name, i) => {
        const entry = everydayFoodDefault(name)
        if (!entry) throw new Error('Missing existing food reference')
        return {
          ...row(entry.catalog_name, 91 + i),
          kcal_per_100g: entry.per_100g.kcal,
          protein_g: entry.per_100g.protein_g,
          carbs_g: entry.per_100g.carbs_g,
          fat_g: entry.per_100g.fat_g,
        }
      }),
      state = calculationDb(catalogs),
      result = prepared(await materialize(f, state))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([206, 30, 206, 30, 30])
    expect(new Set(result.inputs.map((x) => x.candidate.candidate_id)).size).toBe(5)
    expect(
      result.source_groups.map((g) => [g.interpretation_food_indexes, g.input_indexes]),
    ).toEqual([
      [[0], [0, 1]],
      [[1], [2, 3]],
      [[2], [4]],
    ])
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((x) => x.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items.map((x) => [x.food_name, x.quantity_g])).toEqual([
      ['leite integral', 412],
      ['whey protein em pó', 90],
    ])
    expect(mapConversationMealCalculationSources(result, calc)).toMatchObject([
      { input_indexes: [0, 2], source_group_indexes: [0, 1], quantity_basis: 'portion_reference' },
      {
        input_indexes: [1, 3, 4],
        source_group_indexes: [0, 1, 2],
        quantity_basis: 'portion_reference',
      },
    ])
  })
  it('refuses expanded milk-volume overflow without dropping the final occurrence', async () => {
    const names = Array.from({ length: 29 }, () => ({ name: 'arroz', quantity: '1', unit: 'g' })),
      name = 'leite com 1 medida de whey'
    const text = `${names.map((x) => `${x.name}${x.quantity}${x.unit}`).join('; ')}; 200mL de ${name}`
    names.push({ name, quantity: '200', unit: 'mL' })
    expect(await materialize(fixture(text, names))).toMatchObject({
      status: 'clarification_required',
      reason: 'item_limit',
      food_indexes: [29],
    })
  })
  it('keeps200g compact total as170g milk+30g whey with one source group', async () => {
    const f = fixture('leite com 1 medida de whey 200g', [
      { name: 'leite com 1 medida de whey', quantity: '200', unit: 'g' },
    ])
    expect(validateConversationMealInterpretationModel(f.model, f.source).decision).toBe(
      'reported_meal',
    )
    const result = prepared(await materialize(f))
    expect(
      result.inputs.map((x) => [
        x.calculation_input.food_name,
        x.calculation_input.quantity_g,
        x.candidate.quantity_basis,
      ]),
    ).toEqual([
      ['leite integral', 170, 'portion_reference'],
      ['whey protein em pó', 30, 'portion_reference'],
    ])
    expect(result.source_groups).toMatchObject([
      { rule: 'milk_whey_total', input_indexes: [0, 1], interpretation_food_indexes: [0] },
    ])
  })
  it('materializes exact full cup recipe using existing206g milk+30g whey references', async () => {
    const f = fixture('1 caneca de leite com 1 medida de whey', [
      { name: '1 caneca de leite com 1 medida de whey' },
    ])
    expect(validateConversationMealInterpretationModel(f.model, f.source).decision).toBe(
      'reported_meal',
    )
    const result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([206, 30])
    expect(
      result.inputs.every(
        (x) => x.candidate.needs_review && x.candidate.quantity_basis === 'portion_reference',
      ),
    ).toBe(true)
  })
  it.each([
    'Sonhei que comi ',
    'Vou comer ',
    'Não comi ',
    'Costumo comer ',
    'Minha filha comeu ',
    'Ele disse: ',
  ])('does not upgrade recipe framing: %s', async (prefix) => {
    const f = fixture(`${prefix}leite com 1 medida de whey200g`, [
      { name: 'leite com 1 medida de whey', quantity: '200', unit: 'g' },
    ])
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'interpretation_not_positive',
    })
  })
  it('preserves explicit separate milk volume+whey mass, without adding another scoop', async () => {
    const f = fixture('200mL leite; whey30g', [
      { name: 'leite', quantity: '200', unit: 'mL' },
      { name: 'whey', quantity: '30', unit: 'g' },
    ])
    const result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([206, 30])
    expect(result.inputs[0]?.candidate).toMatchObject({
      count: 200,
      unit_label: 'ml',
      quantity_basis: 'portion_reference',
      quantity_display: { unit: 'mL', grams_per_unit: 1.03 },
    })
    expect(result.inputs[1]?.candidate.quantity_basis).toBe('stated')
    expect(result.source_groups.map((g) => g.input_indexes)).toEqual([[0], [1]])
  })
  it('keeps explicit grams unchanged and unsupported volume missing', async () => {
    const stated = prepared(
      await materialize(fixture('leite200g', [{ name: 'leite', quantity: '200', unit: 'g' }])),
    )
    expect(stated.inputs[0]?.calculation_input.quantity_g).toBe(200)
    const f = fixture('leite de coco200mL', [
      { name: 'leite de coco', quantity: '200', unit: 'mL' },
    ])
    expect(await materialize(f, db(['leite de coco']))).toMatchObject({
      status: 'clarification_required',
      reason: 'unsupported_quantity',
    })
  })
  it('preserves whole180g prepared dish and does not split weight onto its ingredients', async () => {
    const f = fixture('carne desfiada com molho e milho180g', [
      { name: 'carne desfiada com molho e milho', quantity: '180', unit: 'g' },
    ])
    const result = prepared(await materialize(f))
    expect(result.inputs).toHaveLength(1)
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'carne desfiada com molho e milho',
      quantity_g: 180,
    })
    expect(result.source_groups[0]?.rule).toBe('prepared_dish')
    const unknown = fixture('carne desfiada com molho e ingrediente secreto180g', [
      { name: 'carne desfiada com molho e ingrediente secreto', quantity: '180', unit: 'g' },
    ])
    expect(await materialize(unknown)).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
    })
  })
  it('preserves Vision indexes/count/estimated grams without label autoapproval', async () => {
    const f = visualFixture([
      { name: '2x ovo', quantity_g_estimate: 100, confidence: 0.9 },
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0.8 },
    ])
    const result = prepared(await materialize(f, db(['ovo'])))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([100, 150])
    expect(result.source_groups.map((g) => g.source_positions[0]?.visual_index)).toEqual([0, 1])
    expect(result.inputs[0]?.candidate).toMatchObject({
      count: 2,
      quantity_basis: 'visual_estimate',
      needs_review: true,
    })
    expect(result.nutrition_label).toMatchObject({ product_name: 'arroz', serving_size_g: 100 })
    expect(result.inputs.every((x) => !('approved_nutrition' in x.calculation_input))).toBe(true)
  })
  it.each([
    0, 0.3,
  ])('refuses missing/low-confidence Vision quantity instead of dropping item (%s)', async (confidence) => {
    const f = visualFixture([
      { name: 'arroz', quantity_g_estimate: confidence === 0 ? 0 : 100, confidence },
    ])
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: confidence === 0 ? 'missing_quantity' : 'low_confidence',
      food_indexes: [0],
    })
  })
  it('refuses invalid/omitted visual items, conflicting caption and wrong source binding', async () => {
    const f = visualFixture(
      [{ name: 'arroz', quantity_g_estimate: 100, confidence: 0.9 }],
      'Não comi',
    )
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'interpretation_not_positive',
    })
    const omitted = visualFixture([
      { name: 'arroz', quantity_g_estimate: 100, confidence: 0.9 },
      { name: '', quantity_g_estimate: 100, confidence: 0.9 },
    ])
    omitted.interpretation.foods.pop()
    await expect(materialize(omitted)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    const changed = fixture('arroz200g', [{ name: 'arroz', quantity: '200', unit: 'g' }])
    changed.interpretation.source_hash = 'b'.repeat(64)
    await expect(materialize(changed)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
  })
  it('does not infer missing portions or allow expanded item overflow', async () => {
    expect(
      await materialize(fixture('banana', [{ name: 'banana' }]), db(['banana'])),
    ).toMatchObject({ status: 'clarification_required', reason: 'missing_quantity' })
    const names = Array.from({ length: 29 }, () => ({ name: 'arroz', quantity: '1', unit: 'g' }))
    names.push({ name: 'leite com 1 medida de whey', quantity: '200', unit: 'g' })
    const f = fixture(names.map((x) => `${x.name}${x.quantity}${x.unit}`).join('; '), names)
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'item_limit',
    })
  })
  it('fails closed/redacted on catalog failure and malformed rows rather than treating as a miss', async () => {
    const f = fixture('goiaba100g', [{ name: 'goiaba', quantity: '100', unit: 'g' }]),
      state = db()
    state.rpc.mockRejectedValueOnce(new Error('private-token'))
    await expect(materialize(f, state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    state.rpc.mockResolvedValueOnce({
      data: [{ ...row('goiaba'), kcal_per_100g: Infinity }],
      error: null,
    })
    await expect(materialize(f, state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
  })
  it.each([
    20, 30,
  ])('refuses compact total%s even if a whole catalog row exists; never adds a dose', async (grams) => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`${name}${grams}g`, [{ name, quantity: String(grams), unit: 'g' }])
    expect(await materialize(f, db([name]))).toMatchObject({
      status: 'clarification_required',
      reason: 'unsupported_compound_association',
    })
  })
  it('does not clamp invalid visual confidence into accepted evidence', async () => {
    const f = visualFixture([{ name: 'arroz', quantity_g_estimate: 100, confidence: 1.5 }])
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'low_confidence',
    })
  })
  it('preserves complete identities rather than a cleaned prefix and converts existing quantity aliases once', async () => {
    const changed = fixture('de banana100g', [{ name: 'de banana', quantity: '100', unit: 'g' }])
    expect(await materialize(changed, db(['de banana']))).toMatchObject({
      status: 'clarification_required',
      reason: 'ambiguous_source_group',
    })
    const f = fixture('leite0,2litros; whey1scoop', [
      { name: 'leite', quantity: '0,2', unit: 'litros' },
      { name: 'whey', quantity: '1', unit: 'scoop' },
    ])
    const result = prepared(await materialize(f))
    expect(result.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([206, 30])
    expect(
      result.inputs.every(
        (x) => x.candidate.quantity_basis === 'portion_reference' && x.candidate.needs_review,
      ),
    ).toBe(true)
  })
  it('binds source, result, policy and RPC callback before any catalog await', async () => {
    const f = fixture('goiaba100g; pera50g', [
      { name: 'goiaba', quantity: '100', unit: 'g' },
      { name: 'pera', quantity: '50', unit: 'g' },
    ])
    let finish!: (value: { data: ReturnType<typeof row>[]; error: null }) => void
    const state = db(),
      first = new Promise<{ data: ReturnType<typeof row>[]; error: null }>((resolve) => {
        finish = resolve
      })
    state.rpc
      .mockImplementationOnce(() => first)
      .mockResolvedValueOnce({ data: [row('pera')], error: null })
    const policy = { confidenceThreshold: 0.6 },
      pending = materializeConversationMealInterpretation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        policy,
      )
    Object.assign(f.capture.context.owner, { country: 'XX' })
    Object.assign(at(f.interpretation.foods, 1), { name: at(f.interpretation.foods).name })
    policy.confidenceThreshold = NaN
    const replacement = vi.fn()
    Object.assign(state.client, { rpc: replacement })
    finish({ data: [row('goiaba')], error: null })
    const result = prepared(await pending)
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'goiaba', quantity_g: 100 },
      { food_name: 'pera', quantity_g: 50 },
    ])
    expect(state.rpc).toHaveBeenCalledTimes(2)
    expect(replacement).not.toHaveBeenCalled()
  })
  it('feeds the actual shared calculator and composes its real default merge map without writes', async () => {
    const f = fixture('leite100g; arroz100g; leite200mL', [
      { name: 'leite', quantity: '100', unit: 'g' },
      { name: 'arroz', quantity: '100', unit: 'g' },
      { name: 'leite', quantity: '200', unit: 'mL' },
    ])
    const catalogs = ['leite', 'arroz'].map((name) => {
      const entry = consumedFoodDefault(name, 'BR') ?? everydayFoodDefault(name)
      if (!entry) throw new Error('default')
      return {
        ...row(entry.catalog_name),
        kcal_per_100g: entry.per_100g.kcal,
        protein_g: entry.per_100g.protein_g,
        carbs_g: entry.per_100g.carbs_g,
        fat_g: entry.per_100g.fat_g,
      }
    })
    const state = calculationDb(catalogs),
      result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        preparationAnnotations: 'consumed.preparation.v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.input_indexes).toEqual([[0, 2], [1]])
    expect(calc.items.map((i) => i.quantity_g)).toEqual([306, 100])
    expect(mapConversationMealCalculationSources(result, calc)).toMatchObject([
      { input_indexes: [0, 2], source_group_indexes: [0, 2], quantity_basis: 'portion_reference' },
      { input_indexes: [1], source_group_indexes: [1], quantity_basis: 'stated' },
    ])
    expect(calc.preparation_annotations).toMatchObject([
      { input_indexes: [1], kind: 'default_cooked' },
    ])
    expect(state.tables.every((table) => table === 'user_food_corrections')).toBe(true)
  })
  it('keeps actual shared prepared-dish calculation as a whole editable estimate', async () => {
    const f = fixture('carne desfiada com molho e milho180g', [
        { name: 'carne desfiada com molho e milho', quantity: '180', unit: 'g' },
      ]),
      state = calculationDb([]),
      result = prepared(await materialize(f, state)),
      inputs = result.inputs.map((i) => i.calculation_input)
    const calc = await calcMealMacros(state.client, inputs, 'BR', OWNER, {
      consumptionPolicy: 'consumed-meal-v1',
      sourceReader: f.capture.sourceReader,
      auditSink: f.capture.auditSink,
    })
    const estimate = applyMobilePreparedDishEstimate(calc, inputs, 'mobile_app', 'pt-BR')
    expect(estimate.items).toMatchObject([{ quantity_g: 180, source: 'llm_estimate', kcal: 270 }])
    expect(estimate.user_warnings.join(' ')).toContain('aproximados')
    expect(mapConversationMealCalculationSources(result, estimate)[0]?.input_indexes).toEqual([0])
    expect(result.source_groups[0]?.source_positions[0]?.name).toEqual(
      f.interpretation.foods[0]?.name,
    )
  })
  it('preserves an owned active custom correction before the actual shared calculation', async () => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }]),
      state = correctionDb([correction()])
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({
      food_name: 'geleia da casa',
      quantity_g: 50,
    })
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: 'geleia caseira',
        source: 'user_correction',
        quantity_g: 50,
        kcal: 40,
        protein_g: 0,
        carbs_g: 10,
        fat_g: 0,
      },
    ])
  })
  it('preserves an active exact remap through verified destination and actual calculator', async () => {
    const f = fixture('batata da casa100g', [
        { name: 'batata da casa', quantity: '100', unit: 'g' },
      ]),
      state = correctionDb(
        [
          correction({
            said_name: 'batata da casa',
            corrected_to: 'mandioca',
            custom_kcal_per_100g: null,
            custom_carbs_g: null,
          }),
        ],
        ['mandioca'],
      )
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input.food_name).toBe('batata da casa')
    expect(state.calls.every((call) => call.method !== 'or')).toBe(true)
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      {
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
        consumptionPolicy: 'consumed-meal-v1',
      },
    )
    expect(calc.items[0]).toMatchObject({
      food_name: 'mandioca',
      quantity_g: 100,
      matched_taco_id: 91,
    })
    expect(state.calls.filter((call) => call.method === 'gte')[0]?.args).toEqual([
      'last_seen',
      '2026-10-06T01:00:00.000Z',
    ])
  })
  it('also qualifies exact corrected_to input without pre-rewriting the calculator name', async () => {
    const f = fixture('geleia caseira50g', [{ name: 'geleia caseira', quantity: '50', unit: 'g' }]),
      state = correctionDb([correction()])
    expect(prepared(await materialize(f, state)).inputs[0]?.calculation_input.food_name).toBe(
      'geleia caseira',
    )
    expect(
      state.calls.some(
        (call) =>
          call.method === 'eq' &&
          call.args[0] === 'corrected_to' &&
          call.args[1] === 'geleia caseira',
      ),
    ).toBe(true)
  })
  it.each([
    { status: 'learning', confirmed_count: 1 },
    { status: 'active', confirmed_count: 1 },
  ])('clarifies unproven correction approval %j', async (change) => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }])
    expect(await materialize(f, correctionDb([correction(change)]))).toMatchObject({
      status: 'clarification_required',
      reason: 'personal_correction_unproven',
    })
  })
  it.each([
    { status: 'retired' },
    { last_seen: '2026-10-01T00:00:00Z' },
  ])('does not revive retired/stale aliases %j', async (change) => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }])
    expect(await materialize(f, correctionDb([correction(change)]))).toMatchObject({
      status: 'clarification_required',
    })
  })
  it('selects latest learning before checking approval, not an older active mapping', async () => {
    const f = fixture('geleia caseira50g', [{ name: 'geleia caseira', quantity: '50', unit: 'g' }])
    const old = correction(),
      recent = correction({
        id: ASSET,
        said_name: 'outra geleia',
        status: 'learning',
        confirmed_count: 1,
        last_seen: '2026-11-04T13:00:00Z',
      })
    expect(await materialize(f, correctionDb([old, recent]))).toMatchObject({
      status: 'clarification_required',
      reason: 'personal_correction_unproven',
    })
  })
  it.each([
    { user_id: ASSET },
    { last_seen: '2026-11-05T01:00:00.000002Z' },
    { last_seen: '2026-02-30T12:00:00Z' },
    { custom_kcal_per_100g: Infinity },
  ])('refuses corrupt/unbound/future correction rows %j', async (change) => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }])
    await expect(
      materialize(f, correctionDb([correction(change)], [], true)),
    ).rejects.toMatchObject({ code: 'conversation_meal_materialization_unavailable' })
  })
  it('refuses equal-time competing winners rather than inventing a tie-breaker', async () => {
    const f = fixture('geleia caseira50g', [{ name: 'geleia caseira', quantity: '50', unit: 'g' }])
    await expect(
      materialize(
        f,
        correctionDb([correction(), correction({ id: ASSET, said_name: 'outra geleia' })]),
      ),
    ).rejects.toMatchObject({ code: 'conversation_meal_materialization_unavailable' })
  })
  it('does not turn incomplete remap or invalid custom nutrition into a fuzzy alias', async () => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }])
    for (const change of [
      { corrected_to: 'arroz estranho', custom_kcal_per_100g: null },
      { custom_kcal_per_100g: -1 },
      { custom_kcal_per_100g: 1000 },
    ])
      expect(await materialize(f, correctionDb([correction(change)]))).toMatchObject({
        status: 'clarification_required',
        reason: 'personal_correction_unproven',
      })
  })
  it('requires the bound frozen clock and rejects correction outages without fallback', async () => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }])
    Object.assign(f.capture.sourceReader, { ownerId: ASSET })
    await expect(materialize(f, correctionDb([correction()]))).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    const other = fixture('geleia da casa50g', [
      { name: 'geleia da casa', quantity: '50', unit: 'g' },
    ])
    Object.assign(other.capture.sourceReader, { asOf: '2026-11-06T01:00:00Z' })
    await expect(materialize(other, correctionDb([correction()]))).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    const state = correctionDb([])
    state.from.mockImplementation(() => {
      throw new Error('private-correction-token')
    })
    const clean = fixture('geleia da casa50g', [
      { name: 'geleia da casa', quantity: '50', unit: 'g' },
    ])
    await expect(materialize(clean, state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
  })
  it('captures actual read callback and never interpolates raw filter delimiters', async () => {
    const state = correctionDb([correction()]),
      read = createBoundConversationMealCorrectionReader(state.client, {
        ownerId: OWNER,
        asOf: '2026-11-05T01:00:00.000001Z',
      })
    const replacement = vi.fn()
    Object.assign(state.client, { from: replacement })
    expect(await read('geleia da casa')).toMatchObject({
      status: 'active',
      row: { corrected_to: 'geleia caseira' },
    })
    expect(replacement).not.toHaveBeenCalled()
    expect(state.calls.every((call) => call.method !== 'or')).toBe(true)
    await expect(read('geleia,corrected_to.neq.x')).rejects.toBeInstanceOf(Error)
  })
  it('ignores learning correction for an already qualified original food exactly as shared calculation does', async () => {
    const f = fixture('arroz200g', [{ name: 'arroz', quantity: '200', unit: 'g' }]),
      state = correctionDb([
        correction({
          said_name: 'arroz',
          corrected_to: 'batata',
          status: 'learning',
          confirmed_count: 1,
        }),
      ])
    const result = prepared(await materialize(f, state))
    expect(result.inputs[0]?.calculation_input).toEqual({ food_name: 'arroz', quantity_g: 200 })
  })
  it('gives approved whole recipe correction precedence over component expansion and reaches actual calc', async () => {
    const name = 'leite com 1 medida de whey',
      f = fixture(`${name}200g`, [{ name, quantity: '200', unit: 'g' }]),
      state = correctionDb([
        correction({
          said_name: name,
          corrected_to: 'shake pessoal',
          custom_kcal_per_100g: 100,
          custom_protein_g: 10,
          custom_carbs_g: 5,
          custom_fat_g: 2,
        }),
      ])
    const result = prepared(await materialize(f, state))
    expect(result.inputs.map((i) => i.calculation_input)).toEqual([
      { food_name: name, quantity_g: 200 },
    ])
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      { sourceReader: f.capture.sourceReader, auditSink: f.capture.auditSink },
    )
    expect(calc.items).toMatchObject([
      {
        food_name: 'shake pessoal',
        source: 'user_correction',
        quantity_g: 200,
        kcal: 200,
        protein_g: 20,
      },
    ])
  })
  it('preserves an approved measured whole cup correction but never fabricates its missing whole mass', async () => {
    const name = '1 caneca de leite com 1 medida de whey',
      state = correctionDb([correction({ said_name: name, corrected_to: 'shake pessoal' })])
    const measured = fixture(`${name}200g`, [{ name, quantity: '200', unit: 'g' }])
    expect(
      prepared(await materialize(measured, state)).inputs.map((i) => i.calculation_input),
    ).toEqual([{ food_name: name, quantity_g: 200 }])
    expect(await materialize(fixture(name, [{ name }]), state)).toMatchObject({
      status: 'clarification_required',
      reason: 'unsupported_compound_association',
    })
  })
  it('keeps explicit custom zero and ordinary recipe expansion under ignored learning', async () => {
    const f = fixture('geleia da casa50g', [{ name: 'geleia da casa', quantity: '50', unit: 'g' }]),
      state = correctionDb([correction({ custom_kcal_per_100g: 0, custom_carbs_g: null })])
    expect(prepared(await materialize(f, state)).inputs[0]?.calculation_input).toEqual({
      food_name: 'geleia da casa',
      quantity_g: 50,
    })
    const name = 'leite com 1 medida de whey',
      recipe = fixture(`${name}200g`, [{ name, quantity: '200', unit: 'g' }])
    const result = prepared(
      await materialize(
        recipe,
        correctionDb([correction({ said_name: name, status: 'learning', confirmed_count: 1 })]),
      ),
    )
    expect(result.inputs.map((i) => i.calculation_input.quantity_g)).toEqual([170, 30])
  })
  it('maps shared merges back to all expanded inputs/original groups with least precise basis', async () => {
    const f = fixture('leite100g; arroz100g; leite200mL', [
      { name: 'leite', quantity: '100', unit: 'g' },
      { name: 'arroz', quantity: '100', unit: 'g' },
      { name: 'leite', quantity: '200', unit: 'mL' },
    ])
    const result = prepared(await materialize(f))
    const calc = { items: [{}, {}], input_indexes: [[0, 2], [1]] } as MealCalcResult
    const metadata = mapConversationMealCalculationSources(result, calc)
    expect(metadata).toMatchObject([
      { input_indexes: [0, 2], source_group_indexes: [0, 2], quantity_basis: 'portion_reference' },
      { input_indexes: [1], source_group_indexes: [1], quantity_basis: 'stated' },
    ])
    expect(metadata[0]).not.toHaveProperty('candidate_id')
    expect(metadata[1]?.candidate_id).toBe(result.inputs[1]?.candidate.candidate_id)
    expect(() =>
      mapConversationMealCalculationSources(result, { ...calc, input_indexes: [[0], [1]] }),
    ).toThrow()
    expect(() =>
      mapConversationMealCalculationSources(result, { ...calc, input_indexes: undefined }),
    ).toThrow()
    expect(() =>
      mapConversationMealCalculationSources(result, {
        ...calc,
        input_indexes: [
          [0, 2],
          [0, 1],
        ],
      }),
    ).toThrow()
  })
})

function calculationDb(catalogs: ReturnType<typeof row>[]) {
  const state = db(),
    tables: string[] = []
  state.rpc.mockImplementation(async (_name, params) => ({
    data: catalogs.filter((item) => item.name_pt.toLowerCase() === params.search_term),
    error: null,
  }))
  Object.assign(state.client, {
    from(table: string) {
      tables.push(table)
      if (table !== 'user_food_corrections') throw new Error(`Unexpected table read/write ${table}`)
      const result = Promise.resolve({ data: [], error: null })
      const chain = Object.assign(result, {
        select: () => result,
        eq: () => result,
        or: () => result,
        neq: () => result,
        gte: () => result,
        order: () => result,
        limit: () => result,
      })
      return chain
    },
  })
  return { ...state, tables }
}

function correction(change: Partial<Correction> = {}): Correction {
  return {
    id: '10000000-0000-4000-8000-000000000099',
    user_id: OWNER,
    said_name: 'geleia da casa',
    corrected_to: 'geleia caseira',
    status: 'active',
    confirmed_count: 2,
    last_seen: '2026-11-04T12:00:00Z',
    custom_kcal_per_100g: 80,
    custom_protein_g: null,
    custom_carbs_g: 20,
    custom_fat_g: null,
    ...change,
  }
}
type Correction = {
  id: string
  user_id: string
  said_name: string
  corrected_to: string
  status: string
  confirmed_count: number
  last_seen: string
  custom_kcal_per_100g: number | null
  custom_protein_g: number | null
  custom_carbs_g: number | null
  custom_fat_g: number | null
}
function correctionDb(rows: Correction[], names: string[] = [], raw = false) {
  const state = db(names),
    calls: Array<{ method: string; args: unknown[] }> = []
  const from = vi.fn((table: string) => {
    if (table !== 'user_food_corrections') throw new Error('unexpected table')
    const filters: Array<(row: Correction) => boolean> = []
    let count = 100
    const result = Promise.resolve().then(() => ({
      data: rows
        .filter((row) => raw || filters.every((fn) => fn(row)))
        .sort((a, b) => Date.parse(b.last_seen) - Date.parse(a.last_seen))
        .slice(0, count),
      error: null,
    }))
    const query = Object.assign(result, {} as Record<string, unknown>)
    query.select = (...args: unknown[]) => {
      calls.push({ method: 'select', args })
      return query
    }
    query.eq = (field: keyof Correction, value: unknown) => {
      calls.push({ method: 'eq', args: [field, value] })
      filters.push((row) => row[field] === value)
      return query
    }
    query.neq = (field: keyof Correction, value: unknown) => {
      calls.push({ method: 'neq', args: [field, value] })
      filters.push((row) => row[field] !== value)
      return query
    }
    query.gte = (field: keyof Correction, value: string) => {
      calls.push({ method: 'gte', args: [field, value] })
      filters.push((row) => Date.parse(String(row[field])) >= Date.parse(value))
      return query
    }
    query.order = (...args: unknown[]) => {
      calls.push({ method: 'order', args })
      return query
    }
    query.limit = (value: number) => {
      count = value
      calls.push({ method: 'limit', args: [value] })
      return query
    }
    query.or = (value: string) => {
      calls.push({ method: 'or', args: [value] })
      const match = /^said_name\.eq\.(.*),corrected_to\.eq\.(.*)$/u.exec(value)
      if (!match) throw new Error('unsafe legacy filter')
      filters.push((row) => row.said_name === match[1] || row.corrected_to === match[2])
      return query
    }
    return query
  })
  Object.assign(state.client, { from })
  return { ...state, from, calls }
}

function continuationFixture<
  T extends Pick<ReturnType<typeof fixture>, 'command' | 'capture' | 'interpretation'>,
>(f: T) {
  Object.assign(f.capture.context.day, { date: '2026-11-04', day_closed: false })
  const resolution: CapturedConversationMealSource = {
    ...f.capture,
    sourceHash: 'b'.repeat(64),
    capturedAt: '2026-11-05T02:00:00.000002Z',
    context: structuredClone(f.capture.context),
    sourceReader: { ...f.capture.sourceReader, asOf: '2026-11-05T02:00:00.000002Z' },
  }
  return { ...f, resolution }
}
function quantityReply(name: string, foodIndex = 0, amount = 200, unit = 'g', id = ASSET) {
  const ref = mobileQuantityDisplay(name),
    units = ['g', 'kg']
  if (ref?.unit === 'mL') {
    units.push('mL', 'L')
    if (ref.reference_id === 'fao-infoods-v2-whole-milk-tb') units.push('caneca')
  } else if (ref) units.push(ref.unit)
  return {
    replyId: id,
    input: {
      schema: 'conversation.meal-clarification.v1',
      expected_revision: foodIndex,
      question_key: 'e'.repeat(64),
      answer: { kind: 'quantity', food_index: foodIndex, amount, unit },
    },
    question: {
      schema: 'conversation.meal-question.v1',
      question_key: 'e'.repeat(64),
      revision: foodIndex,
      kind: 'quantity',
      food_index: foodIndex,
      food_name: name,
      allowed_units: units,
      quantity_reference: ref,
    },
  }
}
function continueMeal(
  f: ReturnType<typeof continuationFixture>,
  answers: unknown[],
  state: { client: ServiceClient } = db(),
  policy = options,
) {
  return materializeConversationMealContinuation(
    state.client,
    f.command,
    f.capture,
    f.interpretation,
    policy,
    { resolutionSource: f.resolution, quantityAnswers: answers },
  )
}

describe('what was not said (docs/CALCULO-MPP.md 9l, 14/12/2026): photos and linked answers', () => {
  afterEach(() => vi.unstubAllEnvs())
  const cooked = [row('Batata, doce, cozida', 245)]
  const grilled = 'Carne, bovina, miolo de alcatra, sem gordura, grelhado'
  // The search ignores accents and commas, as on staging.
  const search = (rows: ReturnType<typeof row>[]) => {
    const state = calculationDb(rows)
    const key = (value: string) => value.toLowerCase().replaceAll(',', '')
    state.rpc.mockImplementation(async (_name, params) => ({
      data: rows.filter((item) => key(item.name_pt) === key(String(params.search_term))),
      error: null,
    }))
    return state
  }
  const photo = (name: string) =>
    classifiedPhotoFixture([{ name, quantity_g_estimate: 120, confidence: 0.92 }])

  it('a photo of "bife", "batata doce" or a counted omelette still asks the name', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    for (const name of ['bife', 'batata doce', 'omelete de 3 ovos']) {
      const result = await materialize(
        await photo(name),
        search([...cooked, row(grilled, 519), row('Egg, whole, cooked, omelet', 5412)]),
      )
      expect(result).toMatchObject({ reason: 'unqualified_whole_name', food_indexes: [0] })
    }
  })
  it('the calculator is told who named the food: the person, or the photo', async () => {
    const state = db()
    const inputs = async (f: Parameters<typeof materialize>[0]) =>
      conversationMealCalculationInputs(prepared(await materialize(f, state)))
    const typed = fixture('comi 120 g de arroz', [{ name: 'arroz', quantity: '120', unit: 'g' }])
    expect(await inputs(typed)).toEqual([
      { food_name: 'arroz', quantity_g: 120, name_stated: true },
    ])
    expect(await inputs(await photo('arroz'))).toEqual([{ food_name: 'arroz', quantity_g: 120 }])
  })
  it('"comi cebola e omelete de 3 ovos": after "10 g" of onion, nothing is lost', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const f = continuationFixture(
      fixture('comi cebola e omelete de 3 ovos', [
        { name: 'cebola' },
        { name: 'omelete de 3 ovos' },
      ]),
    )
    const state = search([row('cebola', 1), row('Egg, whole, cooked, omelet', 5412)])
    expect(await materialize(f, state)).toMatchObject({
      reason: 'missing_quantity',
      food_indexes: [0],
    })
    const { materialization } = await continueMeal(f, [quantityReply('cebola', 0, 10)], state)
    expect(prepared(materialization).inputs.map((input) => input.calculation_input)).toEqual([
      { food_name: 'cebola', quantity_g: 10 },
      { food_name: 'omelete de 3 ovos', quantity_g: 150 },
    ])
  })
  it('"comi uma omelete de 3 ovos com cebola": the same after the onion', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const f = continuationFixture(
      fixture('comi uma omelete de 3 ovos com cebola', [
        { name: 'omelete de 3 ovos', quantity: 'uma' },
        { name: 'cebola' },
      ]),
    )
    const state = search([row('cebola', 1), row('Egg, whole, cooked, omelet', 5412)])
    const first = await materialize(f, state)
    expect(first).toMatchObject({ reason: 'missing_quantity', food_indexes: [1] })
    const { materialization } = await continueMeal(f, [quantityReply('cebola', 1, 10)], state)
    expect(prepared(materialization).inputs.map((input) => input.calculation_input)).toEqual([
      { food_name: 'omelete de 3 ovos', quantity_g: 150 },
      { food_name: 'cebola', quantity_g: 10 },
    ])
  })
})

describe('separate linked missing quantity overlay', () => {
  it('uses the reply of 120 g for cuscuz instead of the 250 g visible in the container', async () => {
    const f = continuationFixture(
      await classifiedPhotoFixture(
        [{ name: 'cuscuz de milho cozido', quantity_g_estimate: 250, confidence: 0.92 }],
        null,
        undefined,
        undefined,
        'unclear',
      ),
    )
    const catalogueRow = {
      ...row('Cuscuz, de milho, cozido com sal', 676),
      kcal_per_100g: 113.46,
      protein_g: 2.16,
      carbs_g: 25.28,
      fat_g: 0.68,
      fiber_g: 2.05,
    }
    const state = calculationDb([catalogueRow])
    state.rpc.mockImplementation(async (_name, params) => ({
      data:
        String(params.search_term).replaceAll(',', '') === 'cuscuz de milho cozido com sal'
          ? [catalogueRow]
          : [],
      error: null,
    }))
    expect(await materialize(f, state)).toEqual({
      status: 'clarification_required',
      reason: 'missing_quantity',
      food_indexes: [0],
    })

    const result = await continueMeal(f, [quantityReply('cuscuz de milho cozido', 0, 120)], state)
    const resolved = prepared(result.materialization)
    expect(resolved.source_hash).toBe(f.capture.sourceHash)
    expect(resolved.inputs).toMatchObject([
      {
        calculation_input: { food_name: 'cuscuz de milho cozido', quantity_g: 120 },
        candidate: { quantity_basis: 'stated' },
      },
    ])
    expect(resolved.inputs).toHaveLength(1)
    const calc = await calcMealMacros(
      state.client,
      resolved.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(calc.items).toEqual([
      expect.objectContaining({ matched_taco_id: 676, quantity_g: 120, kcal: 136.2 }),
    ])
  })

  it('honors the configured confidence threshold when the caption supplies only an amount', async () => {
    const f = await classifiedPhotoFixture(
      [{ name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0.9 }],
      null,
      { name: 'moqueca de peixe', confidence: 0.82 },
      'Comi 220 g.',
    )
    const interpretation: ConversationMealInterpretation = {
      ...f.interpretation,
      reason: 'explicit_report',
      source_units: ['media_caption', 'vision_items'],
      sources: [
        {
          unit: 'media_caption',
          classification: 'reported',
          spans: [
            { start: 0, end: 4, kind: 'report', food_index: null },
            { start: 4, end: 5, kind: 'separator', food_index: null },
            { start: 5, end: 8, kind: 'quantity', food_index: 0 },
            { start: 8, end: 9, kind: 'separator', food_index: null },
            { start: 9, end: 10, kind: 'unit', food_index: 0 },
            { start: 10, end: 11, kind: 'separator', food_index: null },
          ],
          visual_indexes: [],
        },
        ...f.interpretation.sources,
      ],
      foods: [
        {
          index: 0,
          name: null,
          quantity: { unit: 'media_caption', start: 5, end: 8 },
          unit: { unit: 'media_caption', start: 9, end: 10 },
          visual_index: 0,
        },
      ],
    }
    const reference = row('Moqueca capixaba', 8571)
    const state = calculationDb([reference])
    expect(
      await materializeConversationMealInterpretation(
        state.client,
        f.command,
        f.capture,
        interpretation,
        { confidenceThreshold: 0.9 },
      ),
    ).toMatchObject({ status: 'clarification_required', reason: 'low_confidence' })
    const material = prepared(await materialize({ ...f, interpretation }, state))
    expect(material.inputs).toMatchObject([
      {
        candidate: {
          name: 'moqueca de peixe',
          quantity_g: 220,
          confidence: 0.82,
          quantity_basis: 'stated',
        },
      },
    ])
  })

  it.each([
    { caption: 'Comi 220 g de moqueca de peixe.', quantityText: '220', grams: 220, kcal: 221.1 },
    {
      caption: 'No almoço, comi 1.200 g de moqueca de peixe.',
      quantityText: '1.200',
      grams: 1200,
      kcal: 1206.2,
    },
    {
      caption: 'Comi 1.200,5 g de moqueca de peixe.',
      quantityText: '1.200,5',
      grams: 1200.5,
      kcal: 1206.7,
    },
  ])('calculates only the amount in a complete late caption ($caption)', async ({
    caption,
    quantityText,
    grams,
    kcal,
  }) => {
    const f = await classifiedPhotoFixture(
      [
        { name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0.92 },
        { name: 'molho de moqueca', quantity_g_estimate: 450, confidence: 0.9 },
      ],
      null,
      { name: 'moqueca de peixe', confidence: 0.92 },
      caption,
    )
    const text = fixture(caption, [{ name: 'moqueca de peixe', quantity: quantityText, unit: 'g' }])
    const captionRef = (
      ref: NonNullable<ConversationMealInterpretation['foods'][number]['name']>,
    ) => ({ ...ref, unit: 'media_caption' }) as const
    const { name, quantity, unit } = at(text.interpretation.foods)
    if (!name || !quantity || !unit) throw new Error('Expected whole caption references')
    const interpretation: ConversationMealInterpretation = {
      ...f.interpretation,
      reason: 'explicit_report',
      source_units: ['media_caption', 'vision_items'],
      sources: [
        { ...at(text.interpretation.sources), unit: 'media_caption' },
        ...f.interpretation.sources,
      ],
      foods: [
        {
          index: 0,
          name: captionRef(name),
          quantity: captionRef(quantity),
          unit: captionRef(unit),
          visual_index: 0,
        },
      ],
    }
    const state = calculationDb([
      {
        ...row('Moqueca capixaba', 8571),
        kcal_per_100g: 100.52,
        protein_g: 14.34,
        carbs_g: 1.75,
        fat_g: 3.66,
      },
    ])
    const material = prepared(await materialize({ ...f, interpretation }, state))
    expect(material.source_hash).toBe(f.capture.sourceHash)
    expect(material.source_groups[0]?.source_positions).toMatchObject([
      { unit: 'media_caption', visual_index: 0 },
    ])
    expect(material.inputs).toMatchObject([
      {
        calculation_input: { food_name: 'moqueca de peixe', quantity_g: grams },
        candidate: { quantity_basis: 'stated', needs_review: false },
      },
    ])
    const calc = await calcMealMacros(
      state.client,
      material.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(calc.items).toMatchObject([{ matched_taco_id: 8571, quantity_g: grams, kcal }])

    if (quantityText === '220') {
      const substituted = structuredClone(interpretation)
      at(substituted.foods).quantity = { unit: 'media_caption', start: 6, end: 8 }
      await expect(materialize({ ...f, interpretation: substituted }, state)).rejects.toMatchObject(
        {
          code: 'conversation_meal_materialization_unavailable',
        },
      )
    }
  })

  it('records only the stated portion for the same shared-dish photo after its quantity reply', async () => {
    const f = continuationFixture(
      await classifiedPhotoFixture(
        [
          { name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0.92 },
          { name: 'molho de moqueca', quantity_g_estimate: 450, confidence: 0.9 },
        ],
        null,
        { name: 'moqueca de peixe', confidence: 0.92 },
      ),
    )
    const catalogueRow = {
      ...row('Moqueca capixaba', 8571),
      kcal_per_100g: 100.52,
      protein_g: 14.34,
      carbs_g: 1.75,
      fat_g: 3.66,
    }
    const state = calculationDb([catalogueRow])
    expect(
      await materializeConversationMealInterpretation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
      ),
    ).toEqual({ status: 'clarification_required', reason: 'missing_quantity', food_indexes: [0] })
    const result = await continueMeal(f, [quantityReply('moqueca de peixe', 0, 220)], state)
    const resolved = prepared(result.materialization)
    expect(resolved.source_hash).toBe(f.capture.sourceHash)
    expect(resolved.inputs.map((item) => item.calculation_input)).toEqual([
      { food_name: 'moqueca de peixe', quantity_g: 220 },
    ])
    expect(resolved.inputs[0]?.candidate).toMatchObject({ quantity_basis: 'stated' })
    const calc = await calcMealMacros(
      state.client,
      resolved.inputs.map((item) => item.calculation_input),
      'BR',
      OWNER,
      { consumptionPolicy: 'consumed-meal-v1', sourceReader: f.capture.sourceReader },
    )
    expect(calc.items).toHaveLength(1)
    expect(calc.items[0]).toMatchObject({
      matched_taco_id: 8571,
      quantity_g: 220,
      kcal: 221.1,
      protein_g: 31.55,
      carbs_g: 3.85,
      fat_g: 8.05,
    })
  })

  it('continues the catalogue-comma quantity question through the unchanged shared calculator', async () => {
    const f = continuationFixture(fixture('iogurte natural', [{ name: 'iogurte natural' }])),
      state = calculationDb([row('Iogurte, natural', 597)])
    // This scenario reproduces the actual trigram RPC returning the comma
    // spelling for the unpunctuated search; the generic fixture is exact-only.
    state.rpc.mockResolvedValue({ data: [row('Iogurte, natural', 597)], error: null })
    expect(await materialize(f, state)).toMatchObject({ reason: 'missing_quantity' })
    const result = await continueMeal(f, [quantityReply('iogurte natural')], state),
      material = prepared(result.materialization)
    expect(material.inputs.map((i) => i.calculation_input)).toEqual([
      { food_name: 'iogurte natural', quantity_g: 200 },
    ])
    const calc = await calcMealMacros(
      state.client,
      material.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items).toMatchObject([
      { matched_taco_id: 597, quantity_g: 200, kcal: 200, protein_g: 20, carbs_g: 20, fat_g: 4 },
    ])
    expect(calc.totals).toMatchObject({ kcal: 200, protein_g: 20, carbs_g: 20, fat_g: 4 })
    expect(state.tables.every((table) => table === 'user_food_corrections')).toBe(true)
  })
  it('applies rice answer and preserves beans, original source/model bytes and source positions', async () => {
    const f = continuationFixture(
      fixture('arroz; feijão100g', [
        { name: 'arroz' },
        { name: 'feijão', quantity: '100', unit: 'g' },
      ]),
    )
    const before = structuredClone(f.interpretation),
      answer = quantityReply('arroz')
    expect(await materialize(f)).toMatchObject({
      status: 'clarification_required',
      reason: 'missing_quantity',
      food_indexes: [0],
    })
    const result = await continueMeal(f, [answer]),
      material = prepared(result.materialization)
    expect(material.inputs.map((i) => i.calculation_input)).toEqual([
      { food_name: 'arroz', quantity_g: 200 },
      { food_name: 'feijão', quantity_g: 100 },
    ])
    expect(material).toMatchObject({
      input_hash: f.command.inputHash,
      source_hash: f.capture.sourceHash,
      attempt_id: ATTEMPT,
    })
    expect(material.source_groups[0]?.rule).toBe('literal')
    expect(material.source_groups[0]?.source_positions[0]).toMatchObject({
      name: f.interpretation.foods[0]?.name,
      quantity: null,
      unit_ref: null,
    })
    expect(f.interpretation).toEqual(before)
    expect(result.quantity_witnesses).toEqual([
      {
        reply_id: ASSET,
        food_index: 0,
        amount: 200,
        unit: 'g',
        quantity_g: 200,
        quantity_basis: 'stated',
        quantity_display: null,
        input_indexes: [0],
      },
    ])
    expect(Object.isFrozen(result.quantity_witnesses[0]?.input_indexes)).toBe(true)
  })
  it('returns no invented partial input slots, then actual mapping after both answers', async () => {
    const f = continuationFixture(
        fixture('arroz; feijão', [{ name: 'arroz' }, { name: 'feijão' }]),
      ),
      first = quantityReply('arroz'),
      second = quantityReply('feijão', 1, 100, 'g', COMMAND)
    expect((await continueMeal(f, [])).quantity_witnesses).toEqual([])
    const partial = await continueMeal(f, [first])
    expect(partial.materialization).toEqual({
      status: 'clarification_required',
      reason: 'missing_quantity',
      food_indexes: [1],
    })
    expect(partial.quantity_witnesses[0]?.input_indexes).toEqual([])
    const complete = await continueMeal(f, [first, second])
    expect(complete.quantity_witnesses.map((w) => w.input_indexes)).toEqual([[0], [1]])
    expect(
      prepared(complete.materialization).inputs.map((i) => i.calculation_input.quantity_g),
    ).toEqual([200, 100])
  })
  it('retains reference metadata without adding source text refs or replacing the original rule', async () => {
    const f = continuationFixture(fixture('leite; whey', [{ name: 'leite' }, { name: 'whey' }]))
    const result = await continueMeal(f, [
      quantityReply('leite', 0, 200, 'mL'),
      quantityReply('whey', 1, 1.5, 'scoop', COMMAND),
    ])
    expect(
      prepared(result.materialization).inputs.map((i) => [
        i.calculation_input.quantity_g,
        i.candidate.quantity_basis,
        i.candidate.needs_review,
      ]),
    ).toEqual([
      [206, 'portion_reference', true],
      [45, 'portion_reference', true],
    ])
    expect(result.quantity_witnesses[0]?.quantity_display).toEqual(mobileQuantityDisplay('leite'))
    expect(prepared(result.materialization).source_groups.map((g) => g.rule)).toEqual([
      'literal',
      'literal',
    ])
    expect(
      prepared(result.materialization).source_groups.every(
        (g) => g.source_positions[0]?.quantity === null,
      ),
    ).toBe(true)
  })
  it.each([
    'wrong-name',
    'wrong-target',
    'explicit',
    'duplicate-food',
    'duplicate-reply',
    'extra',
    'meal-type',
    'unapplied-later',
  ])('refuses invalid/unapplied answer %s', async (attack) => {
    const explicit = attack === 'explicit',
      f = continuationFixture(
        fixture(
          explicit ? 'arroz100g; feijão' : 'arroz; feijão',
          explicit
            ? [{ name: 'arroz', quantity: '100', unit: 'g' }, { name: 'feijão' }]
            : [{ name: 'arroz' }, { name: 'feijão' }],
        ),
      )
    const a = quantityReply('arroz'),
      b = quantityReply('feijão', 1, 100, 'g', COMMAND),
      state = db()
    let answers: unknown[] = [a]
    if (attack === 'wrong-name') a.question.food_name = 'feijão'
    if (attack === 'wrong-target') {
      a.input.answer.food_index = 2
      a.question.food_index = 2
    }
    if (attack === 'duplicate-food') answers = [a, { ...a, replyId: COMMAND }]
    if (attack === 'duplicate-reply') answers = [a, { ...b, replyId: ASSET }]
    if (attack === 'extra') answers = [{ ...a, owner_id: OWNER }]
    if (attack === 'meal-type')
      answers = [
        {
          ...a,
          input: { ...a.input, answer: { kind: 'meal_type', meal_type: 'cafe' } },
          question: {
            ...a.question,
            kind: 'meal_type',
            food_index: null,
            food_name: null,
            quantity_reference: null,
            allowed_units: [],
          },
        },
      ]
    if (attack === 'unapplied-later') answers = [b]
    await expect(continueMeal(f, answers, state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    if (attack !== 'unapplied-later') {
      expect(state.rpc).not.toHaveBeenCalled()
      expect(state.from).not.toHaveBeenCalled()
    }
  })
  it('refuses exact expanded cup/ambiguous compact recipe answers instead of overwriting portions', async () => {
    for (const name of ['1 caneca de leite com 1 medida de whey', 'leite com 1 medida de whey']) {
      const f = continuationFixture(fixture(name, [{ name }]))
      await expect(continueMeal(f, [quantityReply(name)])).rejects.toMatchObject({
        code: 'conversation_meal_materialization_unavailable',
      })
    }
  })
  it('uses fresh correction cutoff while original interpretation remains bound to old capture', async () => {
    const f = continuationFixture(fixture('geleia da casa', [{ name: 'geleia da casa' }])),
      state = correctionDb([correction({ last_seen: '2026-11-05T01:30:00.000001Z' })])
    const result = await continueMeal(f, [quantityReply('geleia da casa', 0, 50)], state)
    expect(prepared(result.materialization).inputs[0]?.calculation_input).toEqual({
      food_name: 'geleia da casa',
      quantity_g: 50,
    })
    expect(result.materialization).toMatchObject({ source_hash: f.capture.sourceHash })
    expect(
      state.calls
        .filter((c) => c.method === 'gte')
        .every((c) => c.args[1] === '2026-10-06T02:00:00.000Z'),
    ).toBe(true)
    expect(f.capture.sourceReader.asOf).toBe('2026-11-05T01:00:00.000001Z')
    expect(f.resolution.sourceReader.asOf).toBe('2026-11-05T02:00:00.000002Z')
  })
  it.each([
    'owner',
    'epoch',
    'day',
    'empty-day',
    'zone',
    'country',
    'locale',
    'source-input',
    'source-units',
    'source-evidence',
    'original-reader',
    'fresh-reader',
    'fresh-clock',
  ])('refuses crossed %s before querying', async (attack) => {
    const f = continuationFixture(fixture('arroz', [{ name: 'arroz' }])),
      state = db()
    const c = f.resolution.context
    if (attack === 'owner') Object.assign(c, { owner_id: ASSET })
    if (attack === 'epoch') Object.assign(f.resolution, { epoch: ASSET })
    if (attack === 'day') c.day.date = '2026-11-05'
    if (attack === 'empty-day') {
      delete c.day.date
      delete f.capture.context.day.date
    }
    if (attack === 'zone') c.owner.timezone = 'UTC'
    if (attack === 'country') c.owner.country = 'US'
    if (attack === 'locale') c.owner.locale = 'en-US'
    if (attack === 'source-input') Object.assign(c.source_input.source, { text: 'feijão' })
    if (attack === 'source-units') Object.assign(c, { source_units: ['vision_items'] })
    if (attack === 'source-evidence')
      Object.assign(c, { source_evidence: { transcript: 'changed' } })
    if (attack === 'original-reader') Object.assign(f.capture.sourceReader, { ownerId: ASSET })
    if (attack === 'fresh-reader') Object.assign(f.resolution.sourceReader, { ownerId: ASSET })
    if (attack === 'fresh-clock')
      Object.assign(f.resolution.sourceReader, { asOf: f.capture.capturedAt })
    await expect(continueMeal(f, [quantityReply('arroz')], state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    expect(state.rpc).not.toHaveBeenCalled()
    expect(state.from).not.toHaveBeenCalled()
  })
  it('rejects media drift before querying and preserves explicit resolved visual mass', async () => {
    const f = continuationFixture(
        visualFixture([{ name: 'arroz', quantity_g_estimate: null, confidence: 0.9 }]),
      ),
      state = db()
    const media = f.resolution.context.media
    if (!media) throw new Error('missing media')
    media.updated_at = '2026-11-05T01:10:00Z'
    await expect(continueMeal(f, [quantityReply('arroz')], state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    expect(state.from).not.toHaveBeenCalled()
    const resolved = continuationFixture(
      visualFixture([{ name: 'arroz', quantity_g_estimate: 100, confidence: 0.9 }]),
    )
    await expect(continueMeal(resolved, [quantityReply('arroz')])).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
  })
  it('applies only qualified confident missing visual quantity with unchanged visual index', async () => {
    const f = continuationFixture(
      visualFixture([{ name: 'arroz', quantity_g_estimate: null, confidence: 0.9 }]),
    )
    const result = await continueMeal(f, [quantityReply('arroz')])
    expect(prepared(result.materialization).source_groups[0]).toMatchObject({
      rule: 'visual',
      input_indexes: [0],
      source_positions: [{ visual_index: 0, name: null, quantity: null }],
    })
    expect(prepared(result.materialization).inputs[0]?.candidate).toMatchObject({
      quantity_g: 200,
      quantity_basis: 'stated',
      confidence: 0.9,
      needs_review: false,
      review_reason: null,
    })
    const low = continuationFixture(
      visualFixture([{ name: 'arroz', quantity_g_estimate: null, confidence: 0.2 }]),
    )
    await expect(continueMeal(low, [quantityReply('arroz')])).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
  })
  it('pins both captures, all answers and callbacks before the first awaited lookup', async () => {
    const f = continuationFixture(
        fixture('arroz; feijão100g', [
          { name: 'arroz' },
          { name: 'feijão', quantity: '100', unit: 'g' },
        ]),
      ),
      a = quantityReply('arroz'),
      state = db(),
      policy = { confidenceThreshold: 0.6 }
    const pending = continueMeal(f, [a], state, policy)
    a.input.answer.amount = 999
    a.question.food_name = 'feijão'
    f.resolution.context.owner.timezone = 'UTC'
    f.capture.context.owner.country = 'US'
    policy.confidenceThreshold = NaN
    Object.assign(f.resolution.sourceReader, { asOf: 'invalid' })
    const replacement = vi.fn()
    Object.assign(state.client, { rpc: replacement, from: replacement })
    const result = prepared((await pending).materialization)
    expect(result.inputs.map((i) => i.calculation_input.quantity_g)).toEqual([200, 100])
    expect(result.source_hash).toBe('a'.repeat(64))
    expect(replacement).not.toHaveBeenCalled()
  })
})

describe('continuation closed boundary and whole qualification preservation', () => {
  it('rejects foreign outer symbol and getter without invoking it', async () => {
    const f = continuationFixture(fixture('arroz', [{ name: 'arroz' }])),
      state = db(),
      a = quantityReply('arroz')
    const foreign = {
      resolutionSource: f.resolution,
      quantityAnswers: [a],
      [Symbol('foreign')]: true,
    }
    await expect(
      materializeConversationMealContinuation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
        foreign,
      ),
    ).rejects.toMatchObject({ code: 'conversation_meal_materialization_unavailable' })
    let reads = 0
    const getter = {
      resolutionSource: f.resolution,
      get quantityAnswers() {
        reads++
        return [a]
      },
    }
    await expect(
      materializeConversationMealContinuation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
        getter,
      ),
    ).rejects.toMatchObject({ code: 'conversation_meal_materialization_unavailable' })
    expect(reads).toBe(0)
    expect(state.from).not.toHaveBeenCalled()
  })
  it('rejects over-bound/sparse/non-JSON answer batches before querying', async () => {
    const f = continuationFixture(fixture('arroz', [{ name: 'arroz' }])),
      state = db(),
      a = quantityReply('arroz')
    for (const answers of [
      Array.from({ length: 31 }, () => a),
      new Array(1),
      [{ ...a, extra: undefined }],
      [{ ...a, input: { ...a.input, answer: { ...a.input.answer, amount: NaN } } }],
    ])
      await expect(continueMeal(f, answers, state)).rejects.toMatchObject({
        code: 'conversation_meal_materialization_unavailable',
      })
    expect(state.rpc).not.toHaveBeenCalled()
    expect(state.from).not.toHaveBeenCalled()
  })
  it('preserves prepared whole-dish rule with one actual missing-mass candidate', async () => {
    const name = 'carne desfiada com molho e milho',
      f = continuationFixture(fixture(name, [{ name }]))
    const result = await continueMeal(f, [quantityReply(name, 0, 180)])
    expect(prepared(result.materialization).source_groups[0]).toMatchObject({
      rule: 'prepared_dish',
      input_indexes: [0],
    })
    expect(prepared(result.materialization).inputs[0]?.calculation_input).toEqual({
      food_name: name,
      quantity_g: 180,
    })
  })
  it.each([
    'Vou comer ',
    'Não comi ',
    'Minha filha comeu ',
  ])('cannot upgrade original framing %s with a quantity answer', async (prefix) => {
    const f = continuationFixture(fixture(`${prefix}arroz`, [{ name: 'arroz' }])),
      state = db()
    await expect(continueMeal(f, [quantityReply('arroz')], state)).rejects.toMatchObject({
      code: 'conversation_meal_materialization_unavailable',
    })
    expect(state.rpc).not.toHaveBeenCalled()
    expect(state.from).not.toHaveBeenCalled()
  })
})

function storedLink(index = 0, amount = 200, unit = 'g', id = ASSET) {
  return {
    reply_id: id,
    reply_input_hash: '1'.repeat(64),
    question_key: String(index + 2).repeat(64),
    answer: { kind: 'quantity', food_index: index, amount, unit },
  }
}
function storedRun(
  f: ReturnType<typeof continuationFixture>,
  answerChain: unknown[],
  state = db(),
) {
  return materializeStoredConversationMealContinuation(
    state.client,
    f.command,
    f.capture,
    f.interpretation,
    options,
    { resolutionSource: f.resolution, answerChain },
  )
}
describe('actual stored linked-answer materialization without historical questions', () => {
  it('applies an explicit linked name correction to one photo item while preserving all original quantities, other foods and source positions', async () => {
    const f = continuationFixture(
        visualFixture([
          { name: 'alimento do buffet', quantity_g_estimate: 50, confidence: 0.9 },
          { name: 'arroz', quantity_g_estimate: 100, confidence: 0.9 },
        ]),
      ),
      original = structuredClone(f.interpretation),
      originalContext = structuredClone(f.capture.context),
      state = db()
    state.rpc.mockImplementation(async (_name, args) => ({
      data: args.search_term === 'pao trigo frances' ? [row('Pão, trigo, francês', 210)] : [],
      error: null,
    }))
    const result = await storedRun(
      f,
      [
        {
          ...storedLink(),
          answer: { kind: 'food_name', food_index: 0, name: 'pão francês' },
        },
      ],
      state,
    )
    const material = prepared(result.materialization)
    expect(material.inputs.map((item) => item.calculation_input)).toEqual([
      { food_name: 'pão francês', quantity_g: 50 },
      { food_name: 'arroz', quantity_g: 100 },
    ])
    expect(material.source_groups.map((group) => group.source_positions[0]?.visual_index)).toEqual([
      0, 1,
    ])
    expect(result.quantity_witnesses).toEqual([])
    expect(f.interpretation).toEqual(original)
    expect(f.capture.context).toEqual(originalContext)
  })
  it('uses an explicit answer to resolve a zero-confidence visual alternative at its original mass', async () => {
    const f = continuationFixture(
      visualFixture([
        { name: 'peixe cozido ou banana-da-terra cozida', quantity_g_estimate: 250, confidence: 0 },
        { name: 'arroz branco cozido', quantity_g_estimate: 100, confidence: 0.99 },
      ]),
    )
    const state = db()
    state.rpc.mockImplementation(async (_name, args) => ({
      data: args.search_term === 'tilapia cozida' ? [row('Tilápia cozida', 317)] : [],
      error: null,
    }))
    const pending = await materialize(f, state)
    expect(pending).toMatchObject({ status: 'clarification_required', food_indexes: [0] })
    const result = await storedRun(
      f,
      [
        {
          ...storedLink(),
          answer: { kind: 'food_name', food_index: 0, name: 'tilápia cozida' },
        },
      ],
      state,
    )
    const resolved = prepared(result.materialization)
    expect(resolved.inputs.map((item) => item.calculation_input)).toEqual([
      { food_name: 'tilápia cozida', quantity_g: 250 },
      { food_name: 'arroz branco cozido', quantity_g: 100 },
    ])
    expect(resolved.inputs[0]?.candidate).toMatchObject({
      quantity_basis: 'visual_estimate',
      needs_review: true,
      review_reason: 'estimated_quantity',
    })
    expect(resolved.source_groups.map((group) => group.source_positions[0]?.visual_index)).toEqual([
      0, 1,
    ])
  })

  it('uses the original missing rice occurrence and preserves explicit beans and original evidence', async () => {
    const f = continuationFixture(
      fixture('Comi arroz e feijão 100 g', [
        { name: 'arroz' },
        { name: 'feijão', quantity: '100', unit: 'g' },
      ]),
    )
    const original = structuredClone(f.interpretation),
      result = await storedRun(f, [storedLink()])
    expect(result.materialization.status).toBe('materialized')
    if (result.materialization.status !== 'materialized') throw new Error('materialized required')
    expect(result.materialization.inputs.map((x) => x.calculation_input.quantity_g)).toEqual([
      200, 100,
    ])
    expect(result.quantity_witnesses[0]?.input_indexes).toEqual([0])
    expect(f.interpretation).toEqual(original)
    expect(result.materialization.source_hash).toBe(f.capture.sourceHash)
  })
  it('keeps an applied answer while another original quantity is still missing, then maps real indexes', async () => {
    const f = continuationFixture(
      fixture('Comi leite e whey', [{ name: 'leite' }, { name: 'whey' }]),
    )
    const milk = storedLink(0, 200, 'mL'),
      whey = storedLink(1, 1, 'scoop', COMMAND)
    const partial = await storedRun(f, [milk])
    expect(partial.materialization).toEqual({
      status: 'clarification_required',
      reason: 'missing_quantity',
      food_indexes: [1],
    })
    expect(partial.quantity_witnesses[0]?.input_indexes).toEqual([])
    const complete = await storedRun(f, [
      milk,
      whey,
      {
        reply_id: OWNER,
        reply_input_hash: 'a'.repeat(64),
        question_key: 'b'.repeat(64),
        answer: { kind: 'meal_type', meal_type: 'almoco' },
      },
    ])
    expect(complete.materialization.status).toBe('materialized')
    expect(complete.quantity_witnesses.map((w) => [w.quantity_g, w.input_indexes])).toEqual([
      [206, [0]],
      [30, [1]],
    ])
  })
  it.each([
    ['unknown link', (a: ReturnType<typeof storedLink>) => ({ ...a, hidden: true })],
    [
      'unknown answer',
      (a: ReturnType<typeof storedLink>) => ({ ...a, answer: { ...a.answer, quantity_g: 200 } }),
    ],
    ['bad hash', (a: ReturnType<typeof storedLink>) => ({ ...a, reply_input_hash: 'BAD' })],
    [
      'wrong target',
      (a: ReturnType<typeof storedLink>) => ({ ...a, answer: { ...a.answer, food_index: 1 } }),
    ],
    [
      'unsupported reference',
      (a: ReturnType<typeof storedLink>) => ({ ...a, answer: { ...a.answer, unit: 'scoop' } }),
    ],
  ])('rejects %s before catalog lookup', async (_label, mutate) => {
    const f = continuationFixture(fixture('Comi arroz', [{ name: 'arroz' }])),
      state = db()
    await expect(storedRun(f, [mutate(storedLink())], state)).rejects.toThrow()
    expect(state.rpc).not.toHaveBeenCalled()
    expect(state.from).not.toHaveBeenCalled()
  })
  it('rejects duplicate reply/question/target and more than one meal target', async () => {
    const f = continuationFixture(
      fixture('Comi arroz e feijão', [{ name: 'arroz' }, { name: 'feijão' }]),
    )
    for (const answers of [
      [storedLink(), storedLink()],
      [storedLink(), { ...storedLink(1), reply_id: COMMAND, question_key: '2'.repeat(64) }],
      [
        {
          reply_id: ASSET,
          reply_input_hash: 'a'.repeat(64),
          question_key: 'b'.repeat(64),
          answer: { kind: 'meal_type', meal_type: 'almoco' },
        },
        {
          reply_id: COMMAND,
          reply_input_hash: 'c'.repeat(64),
          question_key: 'd'.repeat(64),
          answer: { kind: 'meal_type', meal_type: 'jantar' },
        },
      ],
    ])
      await expect(storedRun(f, answers)).rejects.toThrow()
  })
  it('never executes custom array prototypes, getters or unknown hooks', async () => {
    const f = continuationFixture(fixture('Comi arroz', [{ name: 'arroz' }])),
      calls = vi.fn()
    const chain = [storedLink()]
    Object.setPrototypeOf(chain, { toJSON: calls })
    await expect(storedRun(f, chain)).rejects.toThrow()
    const link = storedLink()
    Object.defineProperty(link.answer, 'amount', { enumerable: true, get: calls })
    await expect(storedRun(f, [link])).rejects.toThrow()
    expect(calls).not.toHaveBeenCalled()
  })
  it('does not overwrite an explicit original mass', async () => {
    const f = continuationFixture(
      fixture('Comi arroz 100 g', [{ name: 'arroz', quantity: '100', unit: 'g' }]),
    )
    await expect(storedRun(f, [storedLink()])).rejects.toThrow()
  })
})

describe('stored-answer original evidence and asynchronous snapshot preservation', () => {
  it.each([
    'Vou comer ',
    'Não comi ',
    'Minha filha comeu ',
  ])('does not upgrade %s into a consumption', async (prefix) => {
    const f = continuationFixture(fixture(`${prefix}arroz`, [{ name: 'arroz' }])),
      state = db()
    await expect(storedRun(f, [storedLink()], state)).rejects.toThrow()
    expect(state.rpc).not.toHaveBeenCalled()
    expect(state.from).not.toHaveBeenCalled()
  })
  it('retains the detached stored quantity when a caller mutates its answer during catalog resolution', async () => {
    const name = 'geleia rara',
      f = continuationFixture(fixture(`Comi ${name}`, [{ name }])),
      state = db([name]),
      chain = [storedLink(0, 25)]
    const original = state.rpc.getMockImplementation()
    state.rpc.mockImplementation(async (...args) => {
      const current = chain[0]
      if (!current) throw new Error('actual chain entry')
      current.answer.amount = 999
      return await (
        original as (...v: typeof args) => Promise<Awaited<ReturnType<typeof state.rpc>>>
      )(...args)
    })
    const result = await storedRun(f, chain, state)
    expect(result.materialization.status).toBe('materialized')
    expect(result.quantity_witnesses[0]?.quantity_g).toBe(25)
    expect(result.quantity_witnesses[0]?.amount).toBe(25)
  })
  it('preserves qualified visual source positions and refuses an already resolved visual mass', async () => {
    for (const mass of [null, 100]) {
      const f = continuationFixture(
          visualFixture([{ name: 'arroz', quantity_g_estimate: mass, confidence: 0.9 }]),
        ),
        state = db()
      const promise = materializeStoredConversationMealContinuation(
        state.client,
        f.command,
        f.capture,
        f.interpretation,
        options,
        { resolutionSource: f.resolution, answerChain: [storedLink()] },
      )
      if (mass !== null) await expect(promise).rejects.toThrow()
      else {
        const r = await promise
        expect(r.materialization.status).toBe('materialized')
        if (r.materialization.status !== 'materialized') throw new Error('visual materialized')
        expect(r.materialization.source_groups[0]?.source_positions[0]).toMatchObject({
          visual_index: 0,
          name: null,
          quantity: null,
        })
      }
    }
  })
})

describe('ordinary-photo catalog naming: prepared farofa reference', () => {
  it('materializes the actual visual bare name without dropping the bean occurrence', async () => {
    const f = visualFixture([
      { name: 'feijão preto cozido', quantity_g_estimate: 150, confidence: 0.9 },
      { name: 'farofa', quantity_g_estimate: 80, confidence: 0.85 },
    ])
    const result = prepared(await materialize(f, db()))
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'feijão preto cozido', quantity_g: 150 },
      { food_name: 'farofa', quantity_g: 80 },
    ])
    expect(result.source_groups.map((x) => x.interpretation_food_indexes)).toEqual([[0], [1]])
  })
  it('feeds the public-photo observations through the actual shared calculator and preserves both editable source groups', async () => {
    const f = visualFixture([
      { name: 'feijão preto cozido', quantity_g_estimate: 150, confidence: 0.9 },
      { name: 'farofa', quantity_g_estimate: 80, confidence: 0.85 },
    ])
    const state = calculationDb([
      {
        ...row('Feijão, preto, cozido', 709),
        kcal_per_100g: 77.03,
        protein_g: 4.48,
        carbs_g: 14.01,
        fat_g: 0.54,
        fiber_g: 8.4,
      },
      {
        ...row('Mandioca, farofa, temperada', 288),
        kcal_per_100g: 405.69,
        protein_g: 2.06,
        carbs_g: 80.3,
        fat_g: 9.12,
        fiber_g: 7.82,
      },
    ])
    const result = prepared(await materialize(f, state))
    const calc = await calcMealMacros(
      state.client,
      result.inputs.map((i) => i.calculation_input),
      'BR',
      OWNER,
      {
        consumptionPolicy: 'consumed-meal-v1',
        preparationAnnotations: 'consumed.preparation.v1',
        sourceReader: f.capture.sourceReader,
        auditSink: f.capture.auditSink,
      },
    )
    expect(calc.items.map((i) => [i.food_name, i.quantity_g, i.kcal])).toEqual([
      ['feijão preto cozido', 150, 115.5],
      ['farofa de mandioca temperada', 80, 324.6],
    ])
    expect(calc.totals.kcal).toBe(440.1)
    expect(mapConversationMealCalculationSources(result, calc)).toMatchObject([
      { input_indexes: [0], source_group_indexes: [0], quantity_basis: 'visual_estimate' },
      { input_indexes: [1], source_group_indexes: [1], quantity_basis: 'visual_estimate' },
    ])
    // The bean already explicitly says cooked, and the farofa is only a prepared reference.
    expect(calc.preparation_annotations).toEqual([])
  })
  it('uses the same whole-name qualification for a free-text report', async () => {
    const f = fixture('farofa80g', [{ name: 'farofa', quantity: '80', unit: 'g' }])
    const result = prepared(await materialize(f, db()))
    expect(result.inputs[0]?.calculation_input).toEqual({ food_name: 'farofa', quantity_g: 80 })
  })
})

describe('second actual public-photo analysis wording', () => {
  it('qualifies cassava flour as its own reference without equating it to farofa', async () => {
    const f = visualFixture([
      { name: 'feijão preto cozido', quantity_g_estimate: 150, confidence: 0.9 },
      { name: 'farinha de mandioca', quantity_g_estimate: 50, confidence: 0.85 },
    ])
    const result = prepared(await materialize(f, db()))
    expect(result.inputs.map((x) => x.calculation_input)).toEqual([
      { food_name: 'feijão preto cozido', quantity_g: 150 },
      { food_name: 'farinha de mandioca', quantity_g: 50 },
    ])
  })
})

describe('verified equivalents for spoken preparation descriptions', () => {
  const cassava = {
    ...row('Mandioca, cozida', 286),
    similarity: 0.5,
    kcal_per_100g: 125.36,
    protein_g: 0.57,
    carbs_g: 30.09,
    fat_g: 0.3,
    fiber_g: 1.56,
  }
  const potato = {
    ...row('Batata, inglesa, cozida', 248),
    similarity: 0.724138,
    kcal_per_100g: 51.59,
    protein_g: 1.16,
    carbs_g: 11.94,
    fat_g: 0,
    fiber_g: 1.34,
  }

  const yam = {
    ...row('Cará, cozido', 259),
    similarity: 0.411765,
    kcal_per_100g: 77.58,
    protein_g: 1.53,
    carbs_g: 18.85,
    fat_g: 0.11,
    fiber_g: 2.63,
  }

  const saltedCuscuz = {
    ...row('Cuscuz, de milho, cozido com sal', 676),
    similarity: 0.735294,
    kcal_per_100g: 113.46,
    protein_g: 2.16,
    carbs_g: 25.28,
    fat_g: 0.68,
    fiber_g: 2.05,
  }

  it.each([
    { name: 'mandioca fervida', reference: cassava, kcal: 125.4 },
    { name: 'cuscuz de milho fervido com sal', reference: saltedCuscuz, kcal: 113.5 },
    { name: 'cará fervido', reference: yam, kcal: 77.6 },
    { name: 'cará cozido em água', reference: { ...yam, similarity: 0.24 }, kcal: 77.6 },
    { name: 'batata inglesa cozida em água', reference: potato, kcal: 51.6 },
  ])('keeps $name and uses the verified reference in the official calculation', async ({
    name,
    reference,
    kcal,
  }) => {
    const photo = visualFixture([{ name, quantity_g_estimate: 100, confidence: 0.96 }])
    const text = fixture(`${name}100g`, [{ name, quantity: '100', unit: 'g' }])
    const state = calculationDb([reference])
    const competing = {
      ...reference,
      id: reference.id + 50000,
      name_pt: `${reference.name_pt} com manteiga`,
      similarity: 0.87,
      kcal_per_100g: 220,
    }
    state.rpc.mockImplementation(async (_rpc, params) => ({
      data: [competing, reference].filter(
        (candidate) => candidate.similarity >= Number(params.min_similarity),
      ),
      error: null,
    }))
    for (const source of [photo, text]) {
      const meal = prepared(await materialize(source, state))
      expect(meal.inputs.map((item) => item.calculation_input)).toEqual([
        { food_name: name, quantity_g: 100 },
      ])
      const calculated = await calcMealMacros(
        state.client,
        meal.inputs.map((item) => item.calculation_input),
        'BR',
        OWNER,
        {
          consumptionPolicy: 'consumed-meal-v1',
          sourceReader: source.capture.sourceReader,
          auditSink: source.capture.auditSink,
        },
      )
      expect(calculated.items).toMatchObject([
        {
          food_name: name,
          matched_taco_id: reference.id,
          matched_taco_name: reference.name_pt,
          quantity_g: 100,
          kcal,
          source: 'canonical_fuzzy',
        },
      ])
    }
  })

  it.each([
    'mandioca fervida com sal',
    'mandioca frita',
    'mandioca fervida em leite',
    'batata doce cozida em água',
  ])('preserves nutritional qualifiers in %s', async (name) => {
    const text = fixture(`${name}100g`, [{ name, quantity: '100', unit: 'g' }])
    const state = calculationDb([cassava, potato])
    state.rpc.mockResolvedValue({ data: [cassava, potato], error: null })
    expect(await materialize(text, state)).toMatchObject({
      status: 'clarification_required',
      reason: 'unqualified_whole_name',
    })
  })
})
