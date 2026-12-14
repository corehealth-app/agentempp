/**
 * Audit 2026-12-10 — dez refeições por texto no iPhone do Eduardo (build 101,
 * servidor dpl_ATATuY7X5XLp8bK92iE5hcUqXeEd). Cinco voltaram 409 com
 * validation_reason "reference_binding" (registros das 11:40, 11:41, 11:43,
 * 11:44 e 11:46) e o app ficou preso em "Aguardando a confirmação do registro".
 *
 * As frases são as exatas. O servidor não guarda a resposta do modelo: os
 * rótulos abaixo são a leitura que produz o motivo gravado em cada frase.
 */
import { calcMealMacros, consumedFoodDefault } from '@mpp/agent'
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
import { buildConversationMealInterpretationSource } from './conversation-meal-interpretation-contracts'
import { createOpenRouterConversationMealInterpreter } from './conversation-meal-interpreter'
import { CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV } from './conversation-meal-materialization'
import { registerPersistedConversationMeal } from './conversation-meal-registration-service'
import type { CapturedConversationMealSource } from './conversation-meal-source'
import { prepareConversationMealSourceLabels } from './conversation-meal-source-labels'

const ATTEMPT = '10000000-0000-4000-8000-000000000031'
type Label = readonly [word: string, kind: 'r' | 'q' | 'u' | 'f' | 's' | 'o', food?: number]
const KINDS = {
  r: 'report',
  q: 'quantity',
  u: 'unit',
  f: 'food',
  s: 'separator',
  o: 'other',
} as const
const SETTLED = ['select', 'eq', 'neq', 'gte', 'lte', 'in', 'or', 'ilike', 'order', 'limit']

/** The calculator searches reviewed rows without accents or commas. */
const searchKey = (value: string) =>
  value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll(',', '')

function catalog() {
  const from = vi.fn(() => {
    const result = Promise.resolve({ data: [], error: null })
    const chain = Object.assign(result, {}) as unknown as Record<string, unknown>
    for (const method of [...SETTLED, 'maybeSingle']) chain[method] = () => chain
    return chain
  })
  // The two staples resolve to their cooked rows and a grilled steak to its
  // reviewed row (food_db 519), as on staging; nothing else does.
  const staples = [
    ...['arroz', 'feijão'].flatMap((name) => consumedFoodDefault(name, 'BR') ?? []),
    {
      catalog_name: 'Carne, bovina, miolo de alcatra, sem gordura, grelhado',
      per_100g: { kcal: 241.36, protein_g: 31.93, carbs_g: 0, fat_g: 11.64 },
    },
  ]
  const rpc = vi.fn(async (_name: string, args: Record<string, unknown>) => ({
    data: staples.flatMap(({ catalog_name, per_100g }, index) =>
      searchKey(catalog_name) !== searchKey(String(args.search_term))
        ? []
        : [
            {
              id: 900 + index,
              name_pt: catalog_name,
              category: 'alimento',
              similarity: 1,
              kcal_per_100g: per_100g.kcal,
              protein_g: per_100g.protein_g,
              carbs_g: per_100g.carbs_g,
              fat_g: per_100g.fat_g,
              fiber_g: 1,
              country_code: 'BR',
            },
          ],
    ),
    error: null,
  }))
  return { rpc, from } as unknown as ServiceClient
}

/** The whole text path: provider labels → interpretation → grams → record. */
async function send(text: string, labels: readonly Label[]) {
  const command = bindConversationCommand(writerOwner, `cmsg1:${writerCommandId}`, {
    command_protocol: 'conversation.command.v1',
    command_id: writerCommandId,
    kind: 'meal.report',
    meal_type: 'almoco',
    source: { channel: 'text', text },
  })
  const base = writerSource()
  const capture = {
    ...base,
    context: { ...base.context, input_hash: command.inputHash, source_input: command.command },
    action: 'captured',
    sourceReader: { ownerId: writerOwner, asOf: base.capturedAt, read: vi.fn(async () => []) },
    sourceReceipts: () => [],
    auditSink: vi.fn(async () => {}),
    auditEvents: () => [],
  } as unknown as CapturedConversationMealSource
  const source = buildConversationMealInterpretationSource(command, capture)
  const tokens = prepareConversationMealSourceLabels(source).input.sources[0]?.tokens ?? []
  expect(tokens.map(([, word]) => word)).toEqual(labels.map(([word]) => word))
  const count = new Set(labels.flatMap(([, , food]) => (food === undefined ? [] : [food]))).size
  const complete = vi.fn().mockResolvedValue({
    content: JSON.stringify({
      schema: 'conversation.meal-source-labels.v1',
      decision: 'reported_meal',
      reason: 'explicit_report',
      sources: {
        command_text: {
          classification: 'reported',
          labels: labels.map(([, kind, food]) => ({ kind: KINDS[kind], food_index: food ?? -1 })),
        },
      },
      foods: Array.from({ length: count }, (_, index) => ({ index, visual_index: -1 })),
    }),
    toolCalls: [],
    finishReason: 'stop',
    model: 'synthetic',
    promptTokens: 1,
    completionTokens: 1,
    costUsd: 0,
    latencyMs: 1,
  })
  const diagnostic = vi.fn()
  const screening = vi.fn()
  const interpretation = await createOpenRouterConversationMealInterpreter(
    'synthetic',
    { complete },
    diagnostic,
    screening,
  ).interpret(source, { attemptId: ATTEMPT, remainingMs: 30_000 })
  const writer = {
    readPrepared: vi.fn().mockResolvedValue({ action: 'absent' }),
    readEffect: vi.fn().mockResolvedValue({ action: 'absent' }),
    prepare: vi.fn().mockResolvedValue({ action: 'prepared', resolvedHash: 'c'.repeat(64) }),
    commit: vi.fn().mockResolvedValue({
      action: 'committed',
      receipt: { ...writerReceipt(), input_hash: command.inputHash, meal_type: 'almoco' },
    }),
  }
  const result = await registerPersistedConversationMeal(
    catalog(),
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
  const items = (writer.prepare.mock.calls[0]?.[0]?.resolved?.items ?? []) as {
    name: string
    quantity_g: number
    kcal: number
  }[]
  return {
    status: result.status,
    reason: 'reason' in result ? result.reason : null,
    decision: interpretation.decision,
    foods: items.map((item) => [item.name, item.quantity_g]),
    kcal: items.map((item) => Math.round(item.kcal)),
    diagnostic,
    screening,
    complete,
  }
}

/** What the person gets: a question in the Flow, with nothing recorded. */
async function asks(text: string, labels: readonly Label[]) {
  const sent = await send(text, labels)
  expect(sent).toMatchObject({ status: 'not_recorded', reason: 'ambiguous', foods: [] })
  expect(sent.complete).toHaveBeenCalledTimes(1)
  return sent
}

describe('audit 12-10: count and weight of the same food, exact iPhone phrases', () => {
  afterEach(() => vi.unstubAllEnvs())
  const on = () => vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')

  it('"almocei 150 g de arroz, 100 g de feijão e 1 bife grelhado de 120 g"', async () => {
    on()
    const sent = await send('almocei 150 g de arroz, 100 g de feijão e 1 bife grelhado de 120 g', [
      ['almocei', 'r'],
      ['150', 'q', 0],
      ['g', 'u', 0],
      ['de', 's'],
      ['arroz', 'f', 0],
      [',', 's'],
      ['100', 'q', 1],
      ['g', 'u', 1],
      ['de', 's'],
      ['feijão', 'f', 1],
      ['e', 's'],
      ['1', 'q', 2],
      ['bife', 'f', 2],
      ['grelhado', 'f', 2],
      ['de', 's'],
      ['120', 'q', 2],
      ['g', 'u', 2],
    ])
    expect(sent.status).toBe('saved')
    expect(sent.foods.map(([, grams]) => grams)).toEqual([150, 100, 120])
    expect(sent.diagnostic).not.toHaveBeenCalled()
  })

  it('"comi 1 banana e 1 iogurte natural de 170 g"', async () => {
    on()
    const sent = await send('comi 1 banana e 1 iogurte natural de 170 g', [
      ['comi', 'r'],
      ['1', 'q', 0],
      ['banana', 'f', 0],
      ['e', 's'],
      ['1', 'q', 1],
      ['iogurte', 'f', 1],
      ['natural', 'f', 1],
      ['de', 's'],
      ['170', 'q', 1],
      ['g', 'u', 1],
    ])
    expect(sent.status).toBe('saved')
    expect(sent.foods).toHaveLength(2)
    expect(sent.foods[1]?.[1]).toBe(170)
  })

  it('"comi 1 tapioca de 70 g com 30 g de queijo minas"', async () => {
    on()
    const sent = await send('comi 1 tapioca de 70 g com 30 g de queijo minas', [
      ['comi', 'r'],
      ['1', 'q', 0],
      ['tapioca', 'f', 0],
      ['de', 's'],
      ['70', 'q', 0],
      ['g', 'u', 0],
      ['com', 's'],
      ['30', 'q', 1],
      ['g', 'u', 1],
      ['de', 's'],
      ['queijo', 'f', 1],
      ['minas', 'f', 1],
    ])
    expect(sent.status).toBe('saved')
    expect(sent.foods.map(([, grams]) => grams)).toEqual([70, 30])
  })

  it('"almocei 200 g de macarrão com molho de tomate e 100 g de carne moída": o peso é do prato', async () => {
    on()
    for (const split of [true, false]) {
      const sent = await send(
        'almocei 200 g de macarrão com molho de tomate e 100 g de carne moída',
        [
          ['almocei', 'r'],
          ['200', 'q', 0],
          ['g', 'u', 0],
          ['de', 's'],
          ['macarrão', 'f', 0],
          ['com', 's'],
          ['molho', 'f', 0],
          split ? ['de', 's'] : ['de', 'f', 0],
          ['tomate', 'f', 0],
          ['e', 's'],
          ['100', 'q', 1],
          ['g', 'u', 1],
          ['de', 's'],
          ['carne', 'f', 1],
          ['moída', 'f', 1],
        ],
      )
      expect(sent.status).toBe('saved')
      expect(sent.foods.reduce((sum, [, grams]) => sum + Number(grams), 0)).toBe(300)
      expect(sent.foods[0]?.[0]).toBe('macarrão com molho de tomate')
    }
  })

  it('"jantei uma omelete de 3 ovos com tomate": pergunta, sem 409 e sem somar', async () => {
    on()
    const rest: Label[] = [
      ['jantei', 'r'],
      ['uma', 'q', 0],
      ['omelete', 'f', 0],
      ['de', 's'],
    ]
    // The recorded refusal: everything bound to one food.
    const one = await asks('jantei uma omelete de 3 ovos com tomate', [
      ...rest,
      ['3', 'q', 0],
      ['ovos', 'f', 0],
      ['com', 's'],
      ['tomate', 'f', 0],
    ])
    expect(one.diagnostic).toHaveBeenCalledWith(
      expect.objectContaining({ validation_reason: 'reference_binding' }),
    )
    // Another possible reading: the eggs as a separate food. An omelette AND
    // three eggs would count the same eggs twice.
    await asks('jantei uma omelete de 3 ovos com tomate', [
      ...rest,
      ['3', 'q', 1],
      ['ovos', 'f', 1],
      ['com', 's'],
      ['tomate', 'f', 1],
    ])
  })

  it('"tomei 1 scoop de whey com 200 ml de leite": "scoop de" is still the unit scoop', async () => {
    on()
    const sent = await send('tomei 1 scoop de whey com 200 ml de leite', [
      ['tomei', 'r'],
      ['1', 'q', 0],
      ['scoop', 'u', 0],
      ['de', 'u', 0],
      ['whey', 'f', 0],
      ['com', 's'],
      ['200', 'q', 1],
      ['ml', 'u', 1],
      ['de', 'u', 1],
      ['leite', 'f', 1],
    ])
    expect(sent.status).toBe('saved')
    expect(sent.foods[0]?.[1]).toBe(30)
    expect(sent.foods[1]?.[1]).toBeGreaterThanOrEqual(200)
  })
})

describe('audit 12-10: the same rule around the exact phrases', () => {
  afterEach(() => vi.unstubAllEnvs())
  const meat = (count: string, tail: readonly Label[]): [string, Label[]] => {
    const labels: Label[] = [['comi', 'r'], [count, 'q', 0], ['bifes', 'f', 0], ...tail]
    return [labels.map(([word]) => word).join(' '), labels]
  }
  it.each([
    ['2', 240],
    ['dois', 240],
    ['1', 120],
  ])('"comi %s bifes de 120 g" weighs each unit: %i g', async (count, grams) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const sent = await send(
      ...meat(count, [
        ['de', 's'],
        ['120', 'q', 0],
        ['g', 'u', 0],
      ]),
    )
    expect(sent.status).toBe('saved')
    expect(sent.foods).toEqual([['bifes', grams]])
  })
  it('"2 fatias de pão de 30 g" keeps both numbers: 60 g', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const sent = await send('comi 2 fatias de pão de 30 g', [
      ['comi', 'r'],
      ['2', 'q', 0],
      ['fatias', 'u', 0],
      ['de', 's'],
      ['pão', 'f', 0],
      ['de', 's'],
      ['30', 'q', 0],
      ['g', 'u', 0],
    ])
    expect(sent.status).toBe('saved')
    expect(sent.foods[0]?.[1]).toBe(60)
  })
  it.each<[string, string, readonly Label[]]>([
    [
      'total or each?',
      '2',
      [
        [',', 's'],
        ['120', 'q', 0],
        ['g', 'u', 0],
      ],
    ],
    [
      'half of 120 g, or a half that weighs 120 g?',
      'meio',
      [
        ['de', 's'],
        ['120', 'q', 0],
        ['g', 'u', 0],
      ],
    ],
    [
      'two counts, no weight',
      '2',
      [
        ['de', 's'],
        ['3', 'q', 0],
      ],
    ],
  ])('asks when the amount has two readings (%s)', async (_why, count, tail) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    await asks(...meat(count, tail))
  })
  it('asks when the weight belongs to a filling, not to the food', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const head: Label[] = [
      ['comi', 'r'],
      ['2', 'q', 0],
      ['tapiocas', 'f', 0],
      ['de', 's'],
    ]
    for (const tail of [
      [
        ['30', 'q', 0],
        ['g', 'u', 0],
        ['de', 's'],
        ['queijo', 'f', 1],
      ],
      [
        ['30', 'q', 1],
        ['g', 'u', 1],
        ['de', 's'],
        ['queijo', 'f', 1],
      ],
    ] as Label[][])
      await asks('comi 2 tapiocas de 30 g de queijo', [...head, ...tail])
  })
  it('asks when a weighed food already had a weight', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    await asks('comi 200 g de frango de 120 g', [
      ['comi', 'r'],
      ['200', 'q', 0],
      ['g', 'u', 0],
      ['de', 's'],
      ['frango', 'f', 0],
      ['de', 's'],
      ['120', 'q', 0],
      ['g', 'u', 0],
    ])
  })

  /** "bife/f0" is the word bife labelled food of occurrence 0; untagged = separator. */
  const tagged = (phrase: string): [string, Label[]] => {
    const labels = phrase.split(' ').map((item): Label => {
      const [word = '', tag = 's'] = item.split('/')
      const kind = tag[0] as Label[1]
      return tag.length > 1 ? [word, kind, Number(tag.slice(1))] : [word, kind]
    })
    return [labels.map(([word]) => word).join(' '), labels]
  }
  // Independent review of 12/12/2026: each was recorded with a wrong amount.
  it.each([
    // The weight of each, or of all of them?
    'comi/r 10/q0 nuggets/f0 de 200/q0 g/u0',
    'comi/r 6/q0 nuggets/f0 de 120/q0 g/u0',
    'comi/r 15/q0 uvas/f0 de 100/q0 g/u0',
    'comi/r 3/q0 fatias/u0 de presunto/f0 de 60/q0 g/u0',
    'comi/r 4/q0 ovos/f0 de 200/q0 g/u0',
    // A small, concentrated side is not half of the dish.
    'comi/r 200/q0 g/u0 de iogurte/f0 com castanha/f0',
    'comi/r 200/q0 g/u0 de iogurte/f0 com aveia/f0',
    'comi/r 200/q0 g/u0 de frango/f0 com bacon/f0',
    'comi/r 200/q0 g/u0 de salada/f0 com um/f0 fio/f0 de/f0 azeite/f0',
    'comi/r 200/q0 g/u0 de salada/f0 com molho/f0 de maionese/f0',
    'comi/r 200/q0 g/u0 de salada/f0 com molho/f0 de/f0 maionese/f0',
    'comi/r 200/q0 g/u0 de macarrão/f0 com muita/f0 manteiga/f0',
    'comi/r 1/q0 pão/f0 com/f0 manteiga/f0 de 50/q0 g/u0',
    // A count labelled as part of the name.
    'comi/r dois/f0 bifes/f0 de 120/q0 g/u0',
    'comi/r três/f0 bifes/f0 grelhados/f0 de 120/q0 g/u0',
    'comi/r duas/f0 fatias/f0 de/f0 pão/f0 de 30/q0 g/u0',
    // Second round of the review.
    'comi/r doze/f0 ovos/f0 de 50/q0 g/u0',
    'comi/r meio/f0 bife/f0 de 120/q0 g/u0',
    'comi/r um/f0 par/f0 de/f0 bifes/f0 de 120/q0 g/u0',
    'tomei/r 3/q0 copos/u0 de leite/f0 de 600/q0 ml/u0',
    'comi/r 3/q0 bananas/f0 de 200/q0 g/u0',
    'comi/r 3/q0 tapiocas/f0 de 150/q0 g/u0',
    'comi/r 2/q0 bifes/f0 de 1.200/q0 g/u0',
    'comi/r 1/q0 crepioca/f0 com 2/q1 ovos/f1',
    // The eggs are already in the omelette.
    'comi/r 1/q0 omelete/f0 com 3/q1 ovos/f1',
  ])('asks instead of recording a wrong amount: %s', async (phrase) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    await asks(...tagged(phrase))
  })
  it.each([
    ['tomei/r 2/q0 copos/u0 de leite/f0 de 200/q0 ml/u0', 400],
    ['comi/r 3/q0 ovos/f0 de 50/q0 g/u0', 150],
    ['comi/r 2/q0 pães/f0 de 50/q0 g/u0', 100],
    ['comi/r 200/q0 g/u0 de arroz/f0 com feijão/f0', 200],
  ])('records %s', async (phrase, grams) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const sent = await send(...tagged(phrase))
    expect(sent.status).toBe('saved')
    const total = sent.foods.reduce((sum, [, each]) => sum + Number(each), 0)
    // ml of milk are converted by density: 1.03 g per ml.
    expect(Math.abs(total - grams) / grams).toBeLessThan(0.04)
  })

  // Audit 2026-12-14. The only sensible reading that matches the counts and
  // reasons logged for the real model on 12/12 (2 foods, 1 quantity, 1 unit,
  // 5 separators, 1 other; unaccounted_discourse + unit): "ovos" is the UNIT of
  // the omelette and "uma" is left over. How much an egg of omelette weighs is
  // Eduardo's decision (docs/CALCULO-MPP.md 9l), so it stays a question.
  it('"jantei uma omelete de 3 ovos com tomate": the real reading asks, with both reasons', async () => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const sent = await asks(...tagged('jantei/r uma/o omelete/f0 de 3/q0 ovos/u0 com tomate/f1'))
    expect(sent.screening).toHaveBeenCalledWith(
      expect.objectContaining({
        model_food_count: 2,
        screening_reasons: ['unaccounted_discourse', 'unit'],
        sources: [
          expect.objectContaining({
            runs: { food: 2, quantity: 1, unit: 1, report: 1, separator: 5, other: 1 },
          }),
        ],
      }),
    )
  })
  // Audit 2026-12-14: the plural was never the problem. What changes the energy
  // is saying how the steak was cooked; without it, the fixed meat estimate
  // (200 kcal per 100 g) is used for one steak and for two.
  it.each([
    ['comi/r 2/q0 bifes/f0 de 120/q0 g/u0', 480],
    ['comi/r 1/q0 bife/f0 de 120/q0 g/u0', 240],
    ['comi/r 2/q0 bifes/f0 grelhados/f0 de 120/q0 g/u0', 579],
    ['comi/r 1/q0 bife/f0 grelhado/f0 de 120/q0 g/u0', 290],
  ])('steak energy depends on the preparation, not on the plural: %s', async (phrase, kcal) => {
    vi.stubEnv(CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV, 'true')
    const sent = await send(...tagged(phrase))
    expect(sent.status).toBe('saved')
    expect(sent.kcal).toEqual([kcal])
  })
})
