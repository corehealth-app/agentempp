/**
 * Audit 2026-12-14 — três padrões aprovados pelo Eduardo em 14/12/2026 ("Sim,
 * aplique as três") para quando a pessoa não diz o dado (CALCULO-MPP §9l):
 *   1. "jantei uma omelete de 3 ovos com tomate": 50 g por ovo contado;
 *   2. "comi 2 bifes de 120 g": bife sem preparo conta como grelhado;
 *   3. "comi 100 g de batata doce e 120 g de tilápia": batata doce sem preparo
 *      conta como cozida.
 *
 * Só a política `consumed-meal-v1` (registro pela conversa do app) usa esses
 * padrões. Sem ela, o cálculo é o de antes. O caminho inteiro do app, com as
 * frases exatas e os rótulos do modelo, está em
 * `apps/admin/src/lib/mobile-api/conversation-meal-two-quantities.test.ts`.
 *
 * > RC 9l — cenário foto NÃO coberto nesta PR (pendência da audit 2026-12-14):
 * > nome lido pela foto continua perguntando, como antes.
 */
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { calcMealMacros, consumedFoodLookupReferences, countedEggDish } from '../meal-pipeline.js'

/** Linhas lidas no staging em 14/12/2026, com o país de cada uma. */
const rows = [
  [519, 'Carne, bovina, miolo de alcatra, sem gordura, grelhado', 'BR', 241.36, 31.93, 0, 11.64],
  [5412, 'Egg, whole, cooked, omelet', 'US', 154, 10.57, 0.64, 11.66],
  [5414, 'Egg, whole, cooked, scrambled', 'US', 149, 9.99, 1.61, 10.98],
  [245, 'Batata, doce, cozida', 'BR', 76.76, 0.64, 18.42, 0.09],
] as const
const key = (value: string) =>
  value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll(',', '')

function database() {
  const chain = (): unknown => {
    const result = Promise.resolve({ data: [], error: null }) as unknown as Record<string, unknown>
    for (const method of [
      'select',
      'eq',
      'neq',
      'gt',
      'gte',
      'lte',
      'in',
      'or',
      'ilike',
      'order',
      'limit',
      'maybeSingle',
    ])
      result[method] = () => chain()
    return result
  }
  return {
    from: vi.fn(chain),
    rpc: vi.fn(async (_name: string, args: { search_term: string }) => ({
      data: rows
        .filter(([, name]) => key(name) === key(args.search_term))
        .map(([id, name_pt, country_code, kcal, protein_g, carbs_g, fat_g]) => ({
          id,
          name_pt,
          category: 'alimento',
          country_code,
          similarity: 1,
          kcal_per_100g: kcal,
          protein_g,
          carbs_g,
          fat_g,
          fiber_g: 0,
        })),
      error: null,
    })),
  } as unknown as ServiceClient
}
const app = { consumptionPolicy: 'consumed-meal-v1' } as const
async function line(food_name: string, quantity_g: number, options?: typeof app) {
  const result = await calcMealMacros(
    database(),
    [{ food_name, quantity_g, name_stated: true }],
    'BR',
    undefined,
    options,
  )
  const item = result.items[0]
  return { id: item?.matched_taco_id ?? null, kcal: item?.kcal, source: item?.source }
}

describe('audit 2026-12-14 — o que a pessoa não disse vira estimativa, só no app', () => {
  it.each([
    ['omelete de 3 ovos', 150, 5412, 231],
    ['ovos mexidos de 3 ovos', 150, 5414, 223.5],
    ['bifes', 240, 519, 579.3],
    ['bife', 120, 519, 289.6],
    ['bife bovino', 120, 519, 289.6],
    ['batata doce', 100, 245, 76.8],
    ['batatas-doces', 100, 245, 76.8],
  ])('%s, %d g', async (name, grams, id, kcal) => {
    expect(await line(name, grams, app)).toEqual({ id, kcal, source: 'llm_estimate' })
  })

  it('sem a política do app, nada usa os novos padrões', async () => {
    for (const name of ['omelete de 3 ovos', 'bife', 'bifes', 'bife bovino', 'batata doce'])
      expect((await line(name, 100)).id).toBeNull()
    expect((await line('bifes', 240)).kcal).toBe(480)
  })

  it('preparo dito, outro corte ou prato composto seguem o caminho de antes', () => {
    for (const name of [
      'bife frito',
      'bife acebolado',
      'bife à milanesa',
      'bife à parmegiana',
      'bife de fígado',
      'bife de frango',
      'bife de alcatra',
      'bife com batata frita',
      'carne',
      'batata doce crua',
      'batata doce assada',
      'batata doce frita',
      'batata doce roxa',
      'chips de batata doce',
      'purê de batata doce',
      'frango grelhado com batata doce',
      'batata',
      'omelete',
      'omelete de queijo',
      'crepioca de 2 ovos',
      'fritada de 3 ovos',
    ])
      expect(consumedFoodLookupReferences(name, true)).toEqual(consumedFoodLookupReferences(name))
    // Parte de um prato composto também não muda.
    expect(consumedFoodLookupReferences('batata doce')).toEqual([])
    expect(consumedFoodLookupReferences('bife')).toEqual([])
  })

  it('só os ovos contados, de 1 a 6, pesam a omelete', () => {
    expect(countedEggDish('Omelete de três ovos')?.grams).toBe(150)
    expect(countedEggDish('omelete com 1 ovo')?.grams).toBe(50)
    for (const name of [
      'omelete',
      'omelete de 7 ovos',
      'omelete de 0 ovos',
      'omelete de 3 claras',
      'omelete de 3 ovos com tomate',
      'omeletes de 3 ovos',
      'crepioca de 2 ovos',
      '3 ovos',
    ])
      expect(countedEggDish(name)).toBeNull()
  })
})
