import type { ServiceClient } from '@mpp/db'
import { describe, expect, it } from 'vitest'
import { observeCatalogueLookups, recordCatalogueLookup } from './catalogue-observation.js'
import { calcMealMacros } from './meal-pipeline.js'

const OWNER = 'c3a00000-0000-4000-8000-000000000001'
const AS_OF = '2026-12-08T12:00:00.000000Z'
const row = (id: number, name: string, similarity: number, kcal: number) => ({
  id,
  name_pt: name,
  category: 'frutas',
  similarity,
  country_code: 'BR',
  kcal_per_100g: kcal,
  protein_g: 0.3,
  carbs_g: 15,
  fat_g: 0,
  fiber_g: 1.3,
})
const catalogue = [
  row(379, 'Maçã, Fuji, com casca, crua', 0.6, 55.52),
  row(380, 'Maçã, Argentina, com casca, crua', 0.6, 62.53),
  row(381, 'Maçã, desidratada', 0.4, 300),
  row(382, 'Maçã, Fuji, sem casca, crua', 0.55, 50),
  row(383, 'Maçã, cozida', 0.5, 58),
  row(384, 'Maçã, verde', 0.45, 52),
]

function service() {
  const chain = () => {
    const q = Promise.resolve({ data: [], error: null }) as Promise<unknown> &
      Record<string, unknown>
    for (const m of ['select', 'eq', 'or', 'neq', 'order', 'limit', 'in', 'gt', 'gte', 'ilike'])
      q[m] = () => q
    return q
  }
  return {
    rpc: async () => ({ data: structuredClone(catalogue), error: null }),
    from(table: string) {
      if (table === 'user_food_corrections') return chain()
      if (table === 'product_events') return { insert: async () => ({ data: null, error: null }) }
      throw new Error(`unexpected table ${table}`)
    },
  } as unknown as ServiceClient
}
const reader = { ownerId: OWNER, asOf: AS_OF, read: async () => [] }

async function calculate() {
  return calcMealMacros(service(), [{ food_name: 'maçã', quantity_g: 150 }], 'BR', OWNER, {
    consumptionPolicy: 'consumed-meal-v1',
    sourceReader: reader,
  })
}

describe('catalogue lookup observation', () => {
  it('is a no-op outside an observation scope', () => {
    let built = false
    recordCatalogueLookup(() => {
      built = true
      throw new Error('never built')
    })
    expect(built).toBe(false)
  })

  it('returns the identical calculation and exposes the top 5 candidates and the choice', async () => {
    const plain = await calculate()
    const { result, lookups } = await observeCatalogueLookups(calculate)
    expect(result).toEqual(plain)
    expect(lookups.length).toBeGreaterThan(0)
    const lookup = lookups[0]
    expect(lookup?.candidates.length).toBeLessThanOrEqual(5)
    expect(lookup?.candidates[0]).toMatchObject({ score: expect.any(Number) })
    expect(lookup?.chosen_id).toBe(lookup?.candidates.find((c) => c.id === lookup?.chosen_id)?.id)
  })

  it('keeps concurrent observations separate', async () => {
    const [a, b] = await Promise.all([
      observeCatalogueLookups(calculate),
      observeCatalogueLookups(calculate),
    ])
    expect(a.lookups.length).toBe(b.lookups.length)
    expect(a.lookups).not.toBe(b.lookups)
  })

  it('never breaks the calculation when building an observation fails', async () => {
    const { result } = await observeCatalogueLookups(async () => {
      recordCatalogueLookup(() => {
        throw new Error('broken observation')
      })
      return 42
    })
    expect(result).toBe(42)
  })
})
