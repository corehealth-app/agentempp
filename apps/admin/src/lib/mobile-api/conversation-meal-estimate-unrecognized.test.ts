/**
 * W3 da paridade do Flow (decisão do Eduardo, 09/12/2026): estimar em vez de
 * bloquear. O caminho inteiro da conversa do app, com as frases exatas dos
 * relatos, interpretação sintética, materialização real, cálculo real
 * (`calcMealMacros`) com catálogo vazio e gravação simulada.
 *
 * Regra e números: `docs/CALCULO-MPP.md` §9k e o golden
 * `packages/agent/src/__golden__/audit-12-09-estimate-instead-of-block.test.ts`.
 */
import { calcMealMacros, type MealCalcResult } from '@mpp/agent'
import type { ServiceClient } from '@mpp/db'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { candidateAuth } from './__fixtures__/conversation-candidate'
import {
  writerBinding,
  writerCommandId,
  writerOwner,
  writerReceipt,
  writerSource,
} from './__fixtures__/conversation-meal-writer'
import { bindConversationCommand } from './conversation-command-contracts'
import type {
  ConversationMealInterpretation,
  MealInterpretationModelResult,
} from './conversation-meal-interpretation-contracts'
import {
  applyConversationMealNameEstimates,
  CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV,
  conversationEstimateUnrecognizedEnabled,
  materializeConversationMealInterpretation,
} from './conversation-meal-materialization'
import { registerPersistedConversationMeal } from './conversation-meal-registration-service'
import type { CapturedConversationMealSource } from './conversation-meal-source'

const ATTEMPT = '10000000-0000-4000-8000-000000000031'
const NOT_RECORDED_NAME = 'unqualified_whole_name'

/** Catálogo vazio: nenhum nome é reconhecido pelo catálogo, como no relato. */
function emptyCatalog(names: string[] = [], related: Record<string, string[]> = {}) {
  const rpc = vi.fn(async (_fn: string, args: Record<string, unknown>) => ({
    data: [
      ...names
        .filter((name) => name.toLowerCase() === args.search_term)
        .map((name) => ({ name, similarity: 1, kcal: 100 })),
      // Rows that are not the said name (e.g. its preparations), each with
      // its own energy so the preparations differ.
      ...(related[String(args.search_term)] ?? []).map((name, index) => ({
        name,
        similarity: 0.7,
        kcal: 80 + 180 * index,
      })),
    ].map(({ name, similarity, kcal }, index) => ({
      id: 900 + index,
      name_pt: name,
      category: 'alimento',
      similarity,
      kcal_per_100g: kcal,
      protein_g: 10,
      carbs_g: 10,
      fat_g: 2,
      fiber_g: 0,
      country_code: 'BR',
    })),
    error: null,
  }))
  const from = vi.fn(() => {
    const result = Promise.resolve({ data: [], error: null })
    const chain = Object.assign(result, {}) as unknown as Record<string, unknown>
    for (const method of [
      'select',
      'eq',
      'neq',
      'gte',
      'lte',
      'in',
      'or',
      'ilike',
      'order',
      'limit',
      'maybeSingle',
    ])
      chain[method] = () => chain
    return chain
  })
  return { rpc, from } as unknown as ServiceClient
}

type Item = { name: string; quantity?: string; unit?: string }
function phrase(text: string, items: Item[]) {
  const command = bindConversationCommand(writerOwner, `cmsg1:${writerCommandId}`, {
    command_protocol: 'conversation.command.v1',
    command_id: writerCommandId,
    kind: 'meal.report',
    meal_type: 'lanche',
    source: { channel: 'text', text },
  })
  const base = writerSource()
  const capture: CapturedConversationMealSource = {
    ...base,
    context: {
      ...base.context,
      input_hash: command.inputHash,
      source_input: command.command,
    },
    action: 'captured',
    sourceReader: { ownerId: writerOwner, asOf: base.capturedAt, read: vi.fn(async () => []) },
    sourceReceipts: () => [],
    auditSink: vi.fn(async () => {}),
    auditEvents: () => [],
  } as unknown as CapturedConversationMealSource
  const spans: MealInterpretationModelResult['sources'][number]['spans'] = []
  const foods: MealInterpretationModelResult['foods'] = []
  let cursor = 0
  for (const [index, item] of items.entries()) {
    const ref = (value: string, from: number) => {
      const start = text.indexOf(value, from)
      if (start < 0) throw new Error(`missing ${value}`)
      return { unit: 'command_text' as const, start, end: start + value.length }
    }
    const quantity = item.quantity ? ref(item.quantity, cursor) : null
    const unit = item.unit && quantity ? ref(item.unit, quantity.end) : null
    const name = ref(item.name, cursor)
    const parts = [
      { ...name, kind: 'food' as const },
      ...(quantity ? [{ ...quantity, kind: 'quantity' as const }] : []),
      ...(unit ? [{ ...unit, kind: 'unit' as const }] : []),
    ].sort((a, b) => a.start - b.start)
    for (const part of parts) {
      if (part.start > cursor)
        spans.push({ start: cursor, end: part.start, kind: 'separator', food_index: null })
      spans.push({ start: part.start, end: part.end, kind: part.kind, food_index: index })
      cursor = part.end
    }
    foods.push({ index, name, quantity, unit, visual_index: null })
  }
  if (cursor < text.length)
    spans.push({ start: cursor, end: text.length, kind: 'separator', food_index: null })
  const interpretation: ConversationMealInterpretation = {
    schema: 'conversation.meal-interpretation.v1',
    decision: 'reported_meal',
    reason: 'nominal_food_list',
    sources: [{ unit: 'command_text', classification: 'nominal_list', spans, visual_indexes: [] }],
    foods,
    interpreter_version: 'conversation.meal-interpreter.v1',
    owner_id: writerOwner,
    command_id: writerCommandId,
    attempt_id: ATTEMPT,
    input_hash: command.inputHash,
    source_hash: capture.sourceHash,
    source_units: ['command_text'],
    provider_metadata: {
      model: 'synthetic',
      prompt_tokens: 1,
      completion_tokens: 1,
      cost_usd: null,
      latency_ms: 1,
    },
  }
  return { command, capture, interpretation }
}

async function register(text: string, items: Item[], catalog = emptyCatalog()) {
  const { command, capture, interpretation } = phrase(text, items)
  const writer = {
    readPrepared: vi.fn().mockResolvedValue({ action: 'absent' }),
    readEffect: vi.fn().mockResolvedValue({ action: 'absent' }),
    prepare: vi.fn().mockResolvedValue({ action: 'prepared', resolvedHash: 'c'.repeat(64) }),
    commit: vi.fn().mockResolvedValue({
      action: 'committed',
      receipt: { ...writerReceipt(), input_hash: command.inputHash, meal_type: 'lanche' },
    }),
  }
  const result = await registerPersistedConversationMeal(
    catalog,
    candidateAuth,
    `cmsg1:${writerCommandId}`,
    command.command,
    {
      writer,
      journal: {
        read: vi.fn().mockResolvedValue({ action: 'absent' }),
        admit: vi.fn().mockResolvedValue({
          action: 'admitted',
          binding: { ...writerBinding(), input_hash: command.inputHash },
        }),
        attach: vi.fn(),
      } as never,
      sources: { capture: vi.fn().mockResolvedValue(capture) },
      initializeDay: vi.fn(async () => {}),
      interpreter: { interpret: vi.fn() } as never,
      interpret: vi.fn().mockResolvedValue(interpretation),
      calculate: calcMealMacros,
      confidenceThreshold: async () => 0.6,
      feedback: {
        ensureOriginal: vi.fn().mockResolvedValue(null),
        readOriginal: vi.fn().mockResolvedValue(null),
      } as never,
    },
  )
  const resolved = writer.prepare.mock.calls[0]?.[0]?.resolved as
    | { items: Record<string, unknown>[]; totals: Record<string, number> }
    | undefined
  return { result, resolved, writer }
}

async function materialize(text: string, items: Item[], catalog = emptyCatalog()) {
  const { command, capture, interpretation } = phrase(text, items)
  return materializeConversationMealInterpretation(catalog, command, capture, interpretation, {
    confidenceThreshold: 0.6,
  })
}

/** The same phrase, said in a voice note (`media_transcript`). */
function voiceNote(text: string, items: Item[]) {
  const base = phrase(text, items)
  const command = bindConversationCommand(writerOwner, `cmsg1:${writerCommandId}`, {
    command_protocol: 'conversation.command.v1',
    command_id: writerCommandId,
    kind: 'meal.report',
    source: {
      channel: 'media',
      media_asset_id: VOICE_ASSET,
      user_action: 'register_consumed_meal',
    },
  })
  const capture = {
    ...base.capture,
    context: {
      ...base.capture.context,
      input_hash: command.inputHash,
      source_input: command.command,
      source_units: ['media_transcript'],
      source_evidence: { caption: null, transcript: text },
      media: {
        asset_id: VOICE_ASSET,
        kind: 'audio_note',
        status: 'processed',
        processed_at: '2026-11-05T01:00:00Z',
        updated_at: '2026-11-05T01:00:00Z',
        context_text: null,
        processing_result: { text, duration: 3.2, language: 'Portuguese' },
      },
    },
  } as unknown as CapturedConversationMealSource
  const ref = (value: ConversationMealInterpretation['foods'][number]['name']) =>
    value ? { ...value, unit: 'media_transcript' as const } : null
  const interpretation: ConversationMealInterpretation = {
    ...base.interpretation,
    input_hash: command.inputHash,
    source_hash: capture.sourceHash,
    source_units: ['media_transcript'],
    foods: base.interpretation.foods.map((food) => ({
      ...food,
      name: ref(food.name),
      quantity: ref(food.quantity),
      unit: ref(food.unit),
    })),
    sources: base.interpretation.sources.map((value) => ({
      ...value,
      unit: 'media_transcript' as const,
    })),
  }
  return { command, capture, interpretation }
}
const VOICE_ASSET = '10000000-0000-4000-8000-000000000077'

const BREAD = 'pão francês com manteiga e 2 fatias de queijo'
const BREAD_TWO_FOODS: Item[] = [
  { name: 'pão francês com manteiga' },
  { name: 'queijo', quantity: '2', unit: 'fatias' },
]
const BREAD_THREE_FOODS: Item[] = [
  { name: 'pão francês' },
  { name: 'manteiga' },
  { name: 'queijo', quantity: '2', unit: 'fatias' },
]
const DRINK = 'bebida achocolatada'
const BEEF = 'carne desfiada com molho e milho'

afterEach(() => {
  vi.unstubAllEnvs()
})

describe('W3 key', () => {
  it('is off unless the server key is exactly "true"', () => {
    expect(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV).toBe(
      'MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED',
    )
    expect(conversationEstimateUnrecognizedEnabled({})).toBe(false)
    expect(
      conversationEstimateUnrecognizedEnabled({
        MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED: '1',
      }),
    ).toBe(false)
    expect(
      conversationEstimateUnrecognizedEnabled({
        MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED: 'true',
      }),
    ).toBe(true)
  })
})

describe('W3 with the key off: the reported phrases still do not register (unchanged)', () => {
  it.each([
    [BREAD, BREAD_TWO_FOODS, NOT_RECORDED_NAME],
    [DRINK, [{ name: DRINK }], NOT_RECORDED_NAME],
    [BEEF, [{ name: BEEF }], 'missing_quantity'],
  ] as const)('%s', async (text, items, reason) => {
    const { result, writer } = await register(text, [...items])
    expect(result).toMatchObject({ status: 'not_recorded', reason })
    expect(writer.prepare).not.toHaveBeenCalled()
  })
})

describe('W3 with the key on: the exact phrases register with a marked estimate', () => {
  it('"pão francês com manteiga e 2 fatias de queijo", read as two foods', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(BREAD, BREAD_TWO_FOODS)
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items).toEqual([
      {
        name: 'pão francês com manteiga',
        food_db_id: null,
        nutrition_source: 'llm_estimate',
        // Porção padrão: 1 pão francês (50 g) + manteiga (10 g).
        quantity_g: 60,
        kcal: 207.6,
        protein_g: 4.04,
        carbs_g: 25.01,
        fat_g: 10.2,
        confidence: null,
        input_indexes: [0],
        quantity_basis: 'portion_reference',
        display_qty: 60,
        display_unit: 'g',
      },
      {
        name: 'queijo',
        food_db_id: null,
        nutrition_source: 'llm_estimate',
        // 2 fatias × 15 g, a fatia de referência que já existia.
        quantity_g: 30,
        kcal: 87,
        protein_g: 6,
        carbs_g: 0.9,
        fat_g: 6.6,
        confidence: null,
        input_indexes: [1],
        quantity_basis: 'portion_reference',
        display_qty: 30,
        display_unit: 'g',
      },
    ])
    expect(resolved?.totals).toEqual({ kcal: 294.6, protein_g: 10, carbs_g: 25.9, fat_g: 16.8 })
  })

  it('"pão francês com manteiga e 2 fatias de queijo", read as three foods', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(BREAD, BREAD_THREE_FOODS)
    expect(result).toMatchObject({ status: 'saved' })
    expect(
      resolved?.items.map((item) => [
        item.name,
        item.nutrition_source,
        item.quantity_g,
        item.kcal,
        item.quantity_basis,
      ]),
    ).toEqual([
      ['pão francês', 'llm_estimate', 50, 135, 'portion_reference'],
      ['manteiga', 'llm_estimate', 10, 72.6, 'portion_reference'],
      ['queijo', 'llm_estimate', 30, 87, 'portion_reference'],
    ])
    expect(resolved?.totals.kcal).toBe(294.6)
  })

  it('"bebida achocolatada": one 200 ml glass, milk category', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(DRINK, [{ name: DRINK }])
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items).toEqual([
      expect.objectContaining({
        name: DRINK,
        food_db_id: null,
        nutrition_source: 'llm_estimate',
        quantity_g: 200,
        kcal: 130,
        quantity_basis: 'portion_reference',
        display_qty: 200,
        display_unit: 'ml',
      }),
    ])
  })

  it('"carne desfiada com molho e milho" as one food: the recognized prepared dish, default portion', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(BEEF, [{ name: BEEF }])
    expect(result).toMatchObject({ status: 'saved' })
    // Prato reconhecido (§9j): 150 kcal/100 g. Porção padrão: carne 120 g +
    // molho 30 g + milho 80 g = 230 g.
    expect(resolved?.items).toEqual([
      expect.objectContaining({
        name: BEEF,
        food_db_id: null,
        nutrition_source: 'llm_estimate',
        quantity_g: 230,
        kcal: 345,
        quantity_basis: 'portion_reference',
      }),
    ])
  })

  it('"carne desfiada com molho e milho" read as two foods: the unrecognized "milho" is estimated', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(BEEF, [
      { name: 'carne desfiada com molho' },
      { name: 'milho' },
    ])
    expect(result).toMatchObject({ status: 'saved' })
    expect(
      resolved?.items.map((item) => [item.name, item.nutrition_source, item.quantity_g, item.kcal]),
    ).toEqual([
      ['carne desfiada com molho', 'llm_estimate', 150, 225],
      ['milho', 'llm_estimate', 80, 28],
    ])
  })

  it('never records 0 kcal or "not calculated" for the reported phrases', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    for (const [text, items] of [
      [BREAD, BREAD_TWO_FOODS],
      [BREAD, BREAD_THREE_FOODS],
      [DRINK, [{ name: DRINK }]],
      [BEEF, [{ name: BEEF }]],
    ] as const) {
      const { result, resolved } = await register(text, [...items])
      expect(result.status, text).toBe('saved')
      for (const item of resolved?.items ?? []) {
        expect(item.kcal as number, text).toBeGreaterThan(0)
        expect([
          'no_match',
          'composite_rejected',
          'category_mismatch',
          'protein_mismatch',
        ]).not.toContain(item.nutrition_source)
      }
    }
  })

  it('a stated quantity is kept and only the nutrition is estimated', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register('pão francês com manteiga 80 g', [
      { name: 'pão francês com manteiga', quantity: '80', unit: 'g' },
    ])
    expect(result).toMatchObject({ status: 'saved' })
    // Mesma densidade da porção padrão (207,6 kcal em 60 g), nos 80 g ditos.
    expect(resolved?.items).toEqual([
      expect.objectContaining({
        name: 'pão francês com manteiga',
        nutrition_source: 'llm_estimate',
        quantity_g: 80,
        quantity_basis: 'stated',
        kcal: 276.8,
      }),
    ])
  })

  it('a volume of a drink without a density reference still asks (unchanged)', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result } = await register('bebida achocolatada 300 ml', [
      { name: DRINK, quantity: '300', unit: 'ml' },
    ])
    expect(result).toMatchObject({ status: 'not_recorded', reason: 'unsupported_quantity' })
  })
})

describe('W3 with the key on: a recognized neighbour keeps its catalogue line', () => {
  it('"arroz cru 100 g e bebida achocolatada": only the drink is estimated', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(
      'arroz cru 100 g e bebida achocolatada',
      [{ name: 'arroz cru', quantity: '100', unit: 'g' }, { name: DRINK }],
      emptyCatalog(['arroz cru']),
    )
    expect(result).toMatchObject({ status: 'saved' })
    expect(
      resolved?.items.map((item) => [
        item.name,
        item.nutrition_source,
        item.food_db_id,
        item.quantity_g,
        item.kcal,
      ]),
    ).toEqual([
      ['arroz cru', 'canonical_exact', 900, 100, 100],
      [DRINK, 'llm_estimate', null, 200, 130],
    ])
    expect(resolved?.totals.kcal).toBe(230)
  })

  it('refuses an estimated input merged into another line rather than guess', () => {
    const line = {
      food_name: 'x',
      matched_taco_name: 'x',
      matched_taco_id: 1,
      quantity_g: 100,
      kcal: 100,
      protein_g: 1,
      carbs_g: 1,
      fat_g: 1,
      fiber_g: 0,
      similarity: 1,
      source: 'canonical_exact' as const,
    }
    const input = (index: number, estimate?: 'unrecognized_name') => ({
      input_index: index,
      calculation_input: { food_name: 'x', quantity_g: 100 },
      candidate: {} as never,
      source_group_index: index,
      ...(estimate ? { estimate } : {}),
    })
    const calc: MealCalcResult = {
      items: [line],
      totals: { kcal: 100, protein_g: 1, carbs_g: 1, fat_g: 1, fiber_g: 0 },
      warnings: [],
      user_warnings: [],
      audit_warnings: [],
      input_indexes: [[0, 1]],
    }
    const material = {
      inputs: [input(0), input(1, 'unrecognized_name')],
    } as unknown as Parameters<typeof applyConversationMealNameEstimates>[0]
    expect(() => applyConversationMealNameEstimates(material, calc)).toThrow(
      expect.objectContaining({ status: 503 }),
    )
    // Without an estimated input the calculation is returned as is.
    const plain = { inputs: [input(0), input(1)] } as unknown as typeof material
    expect(applyConversationMealNameEstimates(plain, calc)).toBe(calc)
  })
})

describe('W3 with the key on: voice note and ambiguous preparation', () => {
  it('a voice note saying "bebida achocolatada" is estimated like typed text', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { command, capture, interpretation } = voiceNote(DRINK, [{ name: DRINK }])
    const result = await materializeConversationMealInterpretation(
      emptyCatalog(),
      command,
      capture,
      interpretation,
      { confidenceThreshold: 0.6 },
    )
    expect(result).toMatchObject({
      status: 'materialized',
      inputs: [
        {
          calculation_input: { food_name: DRINK, quantity_g: 200 },
          estimate: 'unrecognized_name',
          estimate_reason: 'unqualified_whole_name',
        },
      ],
    })
    // With the key off the same voice note still asks the name.
    vi.unstubAllEnvs()
    expect(
      await materializeConversationMealInterpretation(
        emptyCatalog(),
        command,
        capture,
        interpretation,
        { confidenceThreshold: 0.6 },
      ),
    ).toMatchObject({ status: 'clarification_required', reason: 'unqualified_whole_name' })
  })

  it('"batata" with an ambiguous preparation asks the name as before, not a dead end', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, writer } = await register(
      'batata',
      [{ name: 'batata' }],
      emptyCatalog([], { batata: ['batata cozida', 'batata frita'] }),
    )
    expect(result).toMatchObject({
      status: 'not_recorded',
      reason: 'unqualified_whole_name',
      foodIndexes: [0],
    })
    expect(writer.prepare).not.toHaveBeenCalled()
    // The name itself was estimated; the question comes from the calculator
    // line that still needs the preparation, not from the name gate.
    expect(
      await materialize(
        'batata',
        [{ name: 'batata' }],
        emptyCatalog([], { batata: ['batata cozida', 'batata frita'] }),
      ),
    ).toMatchObject({
      status: 'materialized',
      inputs: [{ estimate: 'unrecognized_name', estimate_reason: 'unqualified_whole_name' }],
    })
  })
})

describe('W3 with the key on: what does not change', () => {
  it('a recognized food with its quantity materializes exactly as with the key off', async () => {
    const catalog = () => emptyCatalog(['arroz cru'])
    const off = await materialize(
      'arroz cru 100 g',
      [{ name: 'arroz cru', quantity: '100', unit: 'g' }],
      catalog(),
    )
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const on = await materialize(
      'arroz cru 100 g',
      [{ name: 'arroz cru', quantity: '100', unit: 'g' }],
      catalog(),
    )
    expect(on).toEqual(off)
    expect(on).toMatchObject({ status: 'materialized' })
    expect(JSON.stringify(on)).not.toContain('estimate')
  })

  it('a recognized food without a quantity uses its default portion, not an estimate', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const result = await materialize('arroz', [{ name: 'arroz' }], emptyCatalog(['arroz']))
    expect(result).toMatchObject({
      status: 'materialized',
      inputs: [
        {
          calculation_input: { food_name: 'arroz', quantity_g: 150 },
          candidate: { quantity_basis: 'portion_reference', review_reason: 'estimated_quantity' },
        },
      ],
    })
    if (result.status !== 'materialized') throw new Error('materialized expected')
    expect(result.inputs[0]?.estimate).toBeUndefined()
  })

  it('a recognized raw food, ingredient or sweet without a quantity still asks', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    for (const name of ['arroz cru', 'aveia', 'leite condensado', 'coco ralado']) {
      const result = await materialize(name, [{ name }], emptyCatalog([name]))
      expect(result, name).toMatchObject({
        status: 'clarification_required',
        reason: 'missing_quantity',
      })
    }
  })

  it('a product code (SKU) still asks instead of a category estimate', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, writer } = await register('rap10', [{ name: 'rap10' }], emptyCatalog())
    expect(result).toMatchObject({ status: 'not_recorded', reason: 'unqualified_whole_name' })
    expect(writer.prepare).not.toHaveBeenCalled()
  })

  it('a learning personal correction still asks', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const catalog = emptyCatalog()
    const learning = {
      id: '10000000-0000-4000-8000-000000000041',
      user_id: writerOwner,
      said_name: 'bebida achocolatada',
      corrected_to: 'toddynho',
      custom_kcal_per_100g: null,
      custom_protein_g: null,
      custom_carbs_g: null,
      custom_fat_g: null,
      status: 'learning',
      confirmed_count: 1,
      last_seen: '2026-11-01T12:00:00Z',
    }
    const from = vi.fn(() => {
      let field = ''
      const chain: Record<string, unknown> = {}
      for (const method of ['select', 'order', 'gte', 'neq']) chain[method] = () => chain
      chain.eq = (key: string) => {
        if (key !== 'user_id') field = key
        return chain
      }
      chain.limit = async () => ({ data: field === 'said_name' ? [learning] : [], error: null })
      return chain
    })
    Object.assign(catalog, { from })
    expect(await materialize(DRINK, [{ name: DRINK }], catalog)).toMatchObject({
      status: 'clarification_required',
      reason: 'personal_correction_unproven',
    })
  })

  it('a count without a weight per unit still asks for the quantity', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    expect(
      await materialize('8 guiozas assados', [{ name: 'guiozas assados', quantity: '8' }]),
    ).toMatchObject({ status: 'clarification_required', reason: 'unsupported_quantity' })
  })
})

describe('W3 with the key on: a household container or a bare count (simulador 10/12)', () => {
  it('"bebi 1 copo de bebida achocolatada": the glass is the same 200 ml estimate', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register('1 copo de bebida achocolatada', [
      { name: DRINK, quantity: '1', unit: 'copo' },
    ])
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items).toEqual([
      expect.objectContaining({ name: DRINK, quantity_g: 200, quantity_basis: 'portion_reference' }),
    ])
  })

  it('"lanchei 1 iogurte natural": a recognized food counted without unit', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(
      '1 iogurte natural',
      [{ name: 'iogurte natural', quantity: '1' }],
      emptyCatalog(['iogurte natural']),
    )
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items[0]).toMatchObject({ quantity_g: 170, quantity_basis: 'portion_reference' })
  })

  it.each([
    ['2 copos de bebida achocolatada', { name: DRINK, quantity: '2', unit: 'copos' }, 400],
    ['1 xícara de bebida achocolatada', { name: DRINK, quantity: '1', unit: 'xícara' }, 150],
  ] as const)('"%s": the container times the count', async (text, item, grams) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(text, [item])
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items[0]).toMatchObject({ quantity_g: grams, quantity_basis: 'portion_reference' })
  })

  it.each([
    ['1 copo de achocolatado em pó', { name: 'achocolatado em pó', quantity: '1', unit: 'copo' }],
    ['1 copo de farinha', { name: 'farinha', quantity: '1', unit: 'copo' }],
    ['1 copo de whey', { name: 'whey', quantity: '1', unit: 'copo' }],
    ['1 xícara de whey protein', { name: 'whey protein', quantity: '1', unit: 'xícara' }],
    ['1 xícara de leite ninho', { name: 'leite ninho', quantity: '1', unit: 'xícara' }],
  ] as const)('"%s": a powder or an ingredient in a glass still asks', async (text, item) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    expect(await materialize(text, [item])).toMatchObject({
      status: 'clarification_required',
      reason: 'unsupported_quantity',
    })
  })

  it('a recognized whey in a glass still asks', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result } = await register(
      '1 copo de whey',
      [{ name: 'whey', quantity: '1', unit: 'copo' }],
      emptyCatalog(['whey']),
    )
    expect(result).toMatchObject({ status: 'not_recorded', reason: 'unsupported_quantity' })
  })

  it('an unknown container still asks', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    expect(
      await materialize('1 balde de bebida achocolatada', [
        { name: DRINK, quantity: '1', unit: 'balde' },
      ]),
    ).toMatchObject({ status: 'clarification_required' })
  })

  it('with the key off, "1 copo de leite integral" still asks the quantity (unchanged)', async () => {
    const { result } = await register(
      '1 copo de leite integral',
      [{ name: 'leite integral', quantity: '1', unit: 'copo' }],
      emptyCatalog(['leite integral']),
    )
    expect(result).toMatchObject({ status: 'not_recorded', reason: 'unsupported_quantity' })
  })

  it('with the key on, "1 copo de leite integral" (recognized) is one 200 g glass', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const { result, resolved } = await register(
      '1 copo de leite integral',
      [{ name: 'leite integral', quantity: '1', unit: 'copo' }],
      emptyCatalog(['leite integral']),
    )
    expect(result).toMatchObject({ status: 'saved' })
    expect(resolved?.items[0]).toMatchObject({
      food_db_id: 900,
      quantity_g: 200,
      quantity_basis: 'portion_reference',
    })
  })
})
