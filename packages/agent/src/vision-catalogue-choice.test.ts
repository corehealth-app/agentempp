/**
 * Correção 2 do Luan (08/12/2026): sinônimos + escolha entre candidatos do
 * catálogo, só no caminho da foto. Os rótulos e as janelas do catálogo abaixo
 * são os da bateria de 08/12 (staging, search_food_trgm, BR).
 */
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import {
  calcVisionMealWithCatalogueChoice,
  canonicalVisionFoodName,
  eligibleCandidates,
  isCatalogueDoubt,
  VISION_FOOD_SYNONYMS,
} from './vision-catalogue-choice.js'

const row = (
  id: number,
  name_pt: string,
  similarity: number,
  kcal: number,
  category = 'Frutas e derivados',
) => ({
  id,
  name_pt,
  category,
  country_code: 'BR',
  similarity,
  kcal_per_100g: kcal,
  protein_g: 1,
  carbs_g: 10,
  fat_g: 1,
  fiber_g: null,
})

const WINDOWS: Record<string, ReturnType<typeof row>[]> = {
  'açaí na tigela': [
    row(325, 'Açaí, polpa, congelada', 0.241379, 58.05),
    row(8572, 'Açaí com granola', 0.230769, 110, 'Alimentos preparados'),
  ],
  'coco ralado': [row(590, 'Coco, cru', 0.33, 406.49), row(1, 'Coco, água de', 0.25, 21.51)],
}

function staging(windows = WINDOWS): { client: ServiceClient; searched: string[] } {
  const searched: string[] = []
  const chain = (rows: unknown): unknown => {
    const obj: Record<string, unknown> = { data: rows, error: null }
    for (const m of [
      'select',
      'eq',
      'ilike',
      'gte',
      'gt',
      'lt',
      'neq',
      'in',
      'or',
      'order',
      'limit',
    ])
      obj[m] = () => chain(rows)
    // biome-ignore lint/suspicious/noThenProperty: thenable query builder fake, as in the goldens
    obj.then = (cb: (v: { data: unknown; error: null }) => unknown) =>
      Promise.resolve(cb({ data: rows, error: null }))
    return obj
  }
  const client = {
    rpc: async (_fn: string, params: { search_term: string }) => {
      searched.push(params.search_term)
      return { data: windows[params.search_term.toLowerCase().trim()] ?? [], error: null }
    },
    from: (table: string) => (table === 'product_events' ? { insert: () => chain([]) } : chain([])),
  } as unknown as ServiceClient
  return { client, searched }
}

describe('correção 2 — dicionário de sinônimos', () => {
  it.each([
    ['coco ralado seco', 'coco ralado'],
    ['Coco Ralado', 'coco ralado'],
    ['creme de açaí', 'açaí na tigela'],
    ['açaí na tigela', 'açaí na tigela'],
    ['banana fatiada', 'banana'],
    ['banana em rodelas', 'banana'],
    ['quibe frito com requeijão', 'quibe frito recheado com requeijão'],
    ['quibe frito recheado com queijo cremoso', 'quibe frito recheado com requeijão'],
    ['molho de iogurte com pepino (raita)', 'raita de iogurte'],
    ['feijoada com carnes e linguiça', 'feijoada'],
    ['banana da terra cozida', 'banana-da-terra cozida'],
    ['Banana-da-terra cozida', 'banana-da-terra cozida'],
  ])('%s → %s', (label, canonical) => {
    expect(canonicalVisionFoodName(label).name).toBe(canonical)
  })

  it('não junta alimentos diferentes nem apaga dúvida da visão', () => {
    for (const label of [
      'bife bovino frito',
      'linguiça paio cozida',
      'queijo branco ralado',
      'peixe cozido ou banana-da-terra cozida',
      'pão de queijo',
    ])
      expect(canonicalVisionFoodName(label)).toEqual({ name: label, synonym_of: null })
  })

  it('banana-da-terra é nome próprio, não a fruta "banana" (moqueca, bateria de 19/12)', () => {
    const canonicals = VISION_FOOD_SYNONYMS.map((e) => e.canonical)
    expect(canonicals).toContain('banana-da-terra cozida')
    // A fruta continua separada, e "banana-da-terra frita" não vira cozida.
    expect(canonicalVisionFoodName('banana fatiada').name).toBe('banana')
    expect(canonicalVisionFoodName('banana-da-terra frita').name).toBe('banana-da-terra frita')
  })

  it('registra de qual rótulo veio o sinônimo', () => {
    expect(canonicalVisionFoodName('coco ralado seco')).toEqual({
      name: 'coco ralado',
      synonym_of: 'coco ralado seco',
    })
  })
})

describe('correção 2 — dúvida', () => {
  it('só há dúvida quando o catálogo não deu referência', () => {
    expect(isCatalogueDoubt({ source: 'llm_estimate', matched_taco_id: null })).toBe(true)
    expect(isCatalogueDoubt({ source: 'composite_rejected', matched_taco_id: null })).toBe(true)
    expect(isCatalogueDoubt({ source: 'llm_estimate', matched_taco_id: 222 })).toBe(false)
    expect(isCatalogueDoubt({ source: 'canonical_fuzzy', matched_taco_id: 590 })).toBe(false)
  })
})

describe('correção 2 — escolha entre candidatos', () => {
  it('sem dúvida, o código resolve sozinho e a IA não é chamada (coco ralado seco)', async () => {
    const { client } = staging()
    const chooser = vi.fn()
    const run = await calcVisionMealWithCatalogueChoice(
      client,
      [{ food_name: 'coco ralado seco', quantity_g: 15 }],
      'BR',
      undefined,
      undefined,
      chooser,
    )
    expect(chooser).not.toHaveBeenCalled()
    expect(run.choices[0]).toMatchObject({
      decision: 'code',
      canonical: 'coco ralado',
      synonym_of: 'coco ralado seco',
    })
    // O mesmo coco ralado do catálogo de "coco ralado" (406,49 kcal/100 g), não a estimativa de 150.
    expect(run.result.items[0]?.matched_taco_id).toBe(590)
    expect(run.result.items[0]?.kcal).toBeCloseTo(60.97, 1)
  })

  it('com dúvida, a IA escolhe entre os candidatos e o item usa a linha escolhida', async () => {
    const { client } = staging()
    const chooser = vi.fn().mockResolvedValue({ id: 325 })
    const run = await calcVisionMealWithCatalogueChoice(
      client,
      [{ food_name: 'creme de açaí', quantity_g: 350 }],
      'BR',
      undefined,
      undefined,
      chooser,
    )
    expect(chooser).toHaveBeenCalledOnce()
    expect(chooser.mock.calls[0]?.[0]).toMatchObject({
      label: 'creme de açaí',
      canonical: 'açaí na tigela',
    })
    expect(chooser.mock.calls[0]?.[0].candidates.map((c: { id: number }) => c.id)).toEqual([
      325, 8572,
    ])
    expect(run.choices[0]).toMatchObject({ decision: 'ai_choice', chosen_id: 325 })
    const item = run.result.items[0]
    expect(item?.matched_taco_id).toBe(325)
    expect(item?.matched_taco_name).toBe('Açaí, polpa, congelada')
    expect(item?.kcal).toBeCloseTo(203.2, 1)
  })

  it('"creme de açaí" e "açaí na tigela" chegam à mesma referência', async () => {
    const chooser = vi.fn().mockResolvedValue({ id: 325 })
    const kcal: number[] = []
    for (const label of ['creme de açaí', 'açaí na tigela']) {
      const run = await calcVisionMealWithCatalogueChoice(
        staging().client,
        [{ food_name: label, quantity_g: 350 }],
        'BR',
        undefined,
        undefined,
        chooser,
      )
      kcal.push(run.result.totals.kcal)
    }
    expect(kcal[0]).toBe(kcal[1])
  })

  it('resposta da IA fora dos candidatos é ignorada e fica a estimativa do código', async () => {
    const { client } = staging()
    const baseline = await calcVisionMealWithCatalogueChoice(
      client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      null,
    )
    const run = await calcVisionMealWithCatalogueChoice(
      client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      async () => ({ id: 999999 }),
    )
    expect(run.choices[0]?.decision).toBe('ai_invalid')
    expect(run.result.totals.kcal).toBe(baseline.result.totals.kcal)
  })

  it('IA diz "nenhum", falha ou não existe: o item continua como o código calculou', async () => {
    const baseline = await calcVisionMealWithCatalogueChoice(
      staging().client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      null,
    )
    expect(baseline.choices[0]?.decision).toBe('no_chooser')
    for (const [chooser, decision] of [
      [async () => ({ id: null }), 'ai_none'],
      [
        async () => {
          throw new Error('timeout')
        },
        'ai_error',
      ],
    ] as const) {
      const run = await calcVisionMealWithCatalogueChoice(
        staging().client,
        [{ food_name: 'açaí na tigela', quantity_g: 300 }],
        'BR',
        undefined,
        undefined,
        chooser,
      )
      expect(run.choices[0]?.decision).toBe(decision)
      expect(run.result.totals.kcal).toBe(baseline.result.totals.kcal)
    }
  })

  it('sem candidatos na busca, a IA não é chamada', async () => {
    const chooser = vi.fn()
    const run = await calcVisionMealWithCatalogueChoice(
      staging({}).client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      chooser,
    )
    expect(chooser).not.toHaveBeenCalled()
    expect(run.choices[0]?.decision).toBe('no_candidates')
  })
})

describe('golden maçã (pacote de 07/12, bateria de 08/12)', () => {
  it('"maçã" 150 g, resposta exata da visão → TACO4:222, 83,3 kcal, sem chamar a IA', async () => {
    const maca = {
      ...WINDOWS,
      maçã: [
        row(222, 'Maçã, Fuji, com casca, crua', 0.23, 55.52),
        row(335, 'Banana, maçã, crua', 0.31, 86.81),
      ],
      'maçã, fuji, com casca, crua': [row(222, 'Maçã, Fuji, com casca, crua', 1, 55.52)],
    }
    const chooser = vi.fn()
    const run = await calcVisionMealWithCatalogueChoice(
      staging(maca).client,
      [{ food_name: 'maçã', quantity_g: 150 }],
      'BR',
      undefined,
      { consumptionPolicy: 'consumed-meal-v1' },
      chooser,
    )
    expect(chooser).not.toHaveBeenCalled()
    expect(run.choices[0]?.decision).toBe('code')
    expect(run.result.items[0]?.matched_taco_id).toBe(222)
    expect(run.result.totals.kcal).toBeCloseTo(83.3, 1)
  })
})

describe('revisão adversarial — catálogo', () => {
  it('H4: category_mismatch e protein_mismatch não são dúvida (a IA não desfaz a guarda do motor)', () => {
    expect(isCatalogueDoubt({ source: 'category_mismatch', matched_taco_id: null })).toBe(false)
    expect(isCatalogueDoubt({ source: 'protein_mismatch', matched_taco_id: null })).toBe(false)
  })

  it('H4: candidatos de preparo diferente, de prato composto ou de densidade impossível não chegam à IA', () => {
    const cand = (id: number, name: string, kcal: number, category = 'Alimentos') => ({
      id,
      name,
      category,
      country: 'BR',
      score: 0.5,
      kcal_per_100g: kcal,
      protein_g: 1,
      carbs_g: 1,
      fat_g: 1,
    })
    const ids = (requested: string, list: ReturnType<typeof cand>[]) =>
      eligibleCandidates(requested, list).map((c) => c.id)
    // frito pedido: cru e chips industrializado (frito) — só o frito fica
    expect(
      ids('banana frita', [cand(1, 'Banana, prata, crua', 98), cand(2, 'Banana frita', 213)]),
    ).toEqual([2])
    // grelhado × empanado
    expect(
      ids('frango à milanesa', [
        cand(3, 'Frango, peito, grelhado', 159),
        cand(4, 'Frango, empanado, frito', 280),
      ]),
    ).toEqual([4])
    // pizza de calabresa não serve para "calabresa fatiada"
    expect(
      ids('calabresa fatiada', [
        cand(5, 'Pizza, de calabresa', 270, 'Pratos'),
        cand(6, 'Linguiça, calabresa', 296),
      ]),
    ).toEqual([6])
    // densidade impossível
    expect(ids('açaí', [cand(7, 'Açaí', 950)])).toEqual([])
    // sem preparo no pedido: não filtra por preparo
    expect(ids('açaí na tigela', [cand(8, 'Açaí, polpa, congelada', 58)])).toEqual([8])
  })

  it('M6: falha na busca de candidatos mantém o primeiro cálculo', async () => {
    const base = staging().client
    const broken = {
      ...base,
      rpc: async (fn: string, params: { search_term: string }) => {
        if (params.search_term === 'açaí na tigela') {
          broken.calls += 1
          if (broken.calls > 1) return { data: null, error: { message: 'boom' } }
        }
        return (base as unknown as { rpc: (f: string, p: unknown) => Promise<unknown> }).rpc(
          fn,
          params,
        )
      },
      calls: 0,
    } as unknown as ServiceClient & { calls: number }
    const baseline = await calcVisionMealWithCatalogueChoice(
      staging().client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      null,
    )
    const run = await calcVisionMealWithCatalogueChoice(
      broken,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      vi.fn(),
    )
    expect(run.choices[0]?.decision).toBe('search_error')
    expect(run.result.totals.kcal).toBe(baseline.result.totals.kcal)
  })

  it('L1: resposta inválida da IA fica registrada como ai_invalid', async () => {
    const run = await calcVisionMealWithCatalogueChoice(
      staging().client,
      [{ food_name: 'açaí na tigela', quantity_g: 300 }],
      'BR',
      undefined,
      undefined,
      async () => ({ id: null, invalid: true }),
    )
    expect(run.choices[0]?.decision).toBe('ai_invalid')
  })

  it('M7: padrões ancorados não engolem outros componentes', () => {
    for (const label of [
      'arroz biryani com frango',
      'feijoada com linguiça e arroz',
      'molho de moqueca com camarão',
      'carnes de feijoada (linguiça paio e carne de porco)',
      'molho de iogurte e hortelã com batata',
    ])
      expect(canonicalVisionFoodName(label).name, label).toBe(label)
    expect(canonicalVisionFoodName('feijoada com linguiça e carnes').name).toBe('feijoada')
    expect(
      canonicalVisionFoodName('molho de moqueca com azeite de dendê e leite de coco').name,
    ).toBe('molho de moqueca')
  })
})

describe('revisão adversarial — a IA não desfaz as guardas do motor', () => {
  const cand = (id: number, name: string, kcal: number, category = 'Carnes') => ({
    id,
    name,
    category,
    country: 'BR',
    score: 0.9,
    kcal_per_100g: kcal,
    protein_g: 20,
    carbs_g: 0,
    fat_g: 5,
  })

  it('no_match (preparo ambíguo ou código comercial) nunca é dúvida', () => {
    expect(isCatalogueDoubt({ source: 'no_match', matched_taco_id: null })).toBe(false)
    expect(
      isCatalogueDoubt({
        source: 'llm_estimate',
        matched_taco_id: null,
        preparation_options: ['cozido', 'frito'],
      }),
    ).toBe(false)
  })

  it('empanado/frito pedido não vê candidato abaixo do piso de 200 kcal/100 g', () => {
    const list = [
      cand(1, 'Frango, peito, cozido', 159),
      cand(2, 'Frango, peito, empanado, frito', 280),
    ]
    expect(eligibleCandidates('frango à parmegiana', list).map((c) => c.id)).toEqual([2])
    expect(eligibleCandidates('milanesa de frango', list).map((c) => c.id)).toEqual([2])
    // Sem marcador de empanado, o piso não se aplica.
    expect(eligibleCandidates('frango', list).map((c) => c.id)).toEqual([1, 2])
  })
})
