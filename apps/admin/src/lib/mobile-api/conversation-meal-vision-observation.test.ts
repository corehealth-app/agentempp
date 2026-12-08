import type { ServiceClient } from '@mpp/db'
import { flushVisionObservabilityWrites } from '@mpp/providers'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const register = vi.hoisted(() => vi.fn())
vi.mock('./conversation-meal-registration-service', () => ({
  registerPersistedConversationMeal: register,
}))

import { registerPersistedConversationMealObserved } from './conversation-meal-vision-observation'

const OWNER = 'c3a00000-0000-4000-8000-000000000001'
const ASSET = 'c3a00000-0000-4000-8000-000000000002'
const COMMAND = 'c3a00000-0000-4000-8000-000000000003'
const REGISTRATION = 'c3a00000-0000-4000-8000-000000000004'
const calcResult = {
  items: [
    {
      food_name: 'maçã',
      matched_taco_name: 'Maçã, Fuji, com casca, crua',
      matched_taco_id: 379,
      quantity_g: 150,
      kcal: 83.28,
      protein_g: 0.43,
      carbs_g: 22.73,
      fat_g: 0,
      fiber_g: 1.95,
      similarity: 1,
      source: 'canonical_exact',
    },
  ],
  totals: { kcal: 83.28, protein_g: 0.43, carbs_g: 22.73, fat_g: 0, fiber_g: 1.95 },
  warnings: [],
  user_warnings: [],
  audit_warnings: [],
}
const command = {
  ownerId: OWNER,
  commandId: COMMAND,
  inputHash: 'a'.repeat(64),
  command: {
    command_protocol: 'conversation.command.v1',
    command_id: COMMAND,
    kind: 'meal.report',
    source: { channel: 'media', media_asset_id: ASSET, user_action: 'register_consumed_meal' },
  },
}
const savedResult = {
  status: 'saved',
  command,
  serverBinding: {},
  receipt: { registration_id: REGISTRATION, log_ids: ['c3a00000-0000-4000-8000-000000000005'] },
  historicalFeedback: null,
}

function database() {
  const inserts: Array<{ table: string; row: Record<string, unknown> }> = []
  const db = {
    from(table: string) {
      return {
        insert: async (row: Record<string, unknown>) => {
          inserts.push({ table, row })
          return { error: null }
        },
      }
    },
  } as unknown as ServiceClient
  return { db, inserts }
}

describe('observed conversation meal registration', () => {
  beforeEach(() => {
    register.mockReset()
  })

  it('delegates untouched when observability is off', async () => {
    const { db, inserts } = database()
    const dependencies = { interpreter: { interpret: vi.fn() } }
    register.mockResolvedValue(savedResult)
    const result = await registerPersistedConversationMealObserved(
      db,
      {} as never,
      'key',
      { raw: true },
      dependencies as never,
      {},
    )
    expect(result).toBe(savedResult)
    expect(register).toHaveBeenCalledWith(db, {}, 'key', { raw: true }, dependencies)
    await flushVisionObservabilityWrites(100)
    expect(inserts).toEqual([])
  })

  it('returns the same result, calls the same calculation and records the resolution', async () => {
    const { db, inserts } = database()
    const calculate = vi.fn().mockResolvedValue(calcResult)
    const interpret = vi.fn()
    const dependencies = { interpreter: { interpret }, calculate }
    const inputs = [{ food_name: 'maçã', quantity_g: 150 }]
    register.mockImplementation(async (...args: unknown[]) => {
      const deps = args[4] as {
        calculate: (...a: unknown[]) => Promise<unknown>
        interpreter: { interpret: unknown }
      }
      // O serviço real usa `dependencies.calculate?.bind(dependencies)`.
      const calc = deps.calculate.bind(deps)
      const value = await calc(db, inputs, 'BR', OWNER, { consumptionPolicy: 'consumed-meal-v1' })
      expect(value).toBe(calcResult)
      expect(deps.interpreter.interpret).toBe(interpret)
      return savedResult
    })
    const result = await registerPersistedConversationMealObserved(
      db,
      {} as never,
      'key',
      {},
      dependencies as never,
      { VISION_OBSERVABILITY_ENABLED: 'true', VISION_OBSERVABILITY_USER_SALT: 'salt' },
    )
    expect(result).toBe(savedResult)
    expect(calculate).toHaveBeenCalledWith(db, inputs, 'BR', OWNER, {
      consumptionPolicy: 'consumed-meal-v1',
    })
    await flushVisionObservabilityWrites(500)
    expect(inserts).toHaveLength(1)
    expect(inserts[0]?.table).toBe('vision_reading_outcomes')
    expect(inserts[0]?.row).toMatchObject({
      attachment_id: ASSET,
      command_id: COMMAND,
      registration_id: REGISTRATION,
      channel: 'app',
      kind: 'resolution',
      status: 'saved',
      kcal_saved: 83.28,
      portion_question_asked: false,
      items: [
        {
          label: 'maçã',
          grams: 150,
          chosen_food_id: 379,
          chosen_name: 'Maçã, Fuji, com casca, crua',
          kcal_per_100g: 55.52,
          kcal_computed: 83.28,
          rule_applied: 'canonical_exact',
        },
      ],
    })
    expect(JSON.stringify(inserts[0]?.row)).not.toContain(OWNER)
  })

  it('never changes the registration result when the write fails', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const db = {
      from: () => ({ insert: async () => ({ error: { code: '42P01' } }) }),
    } as unknown as ServiceClient
    register.mockResolvedValue({
      status: 'not_recorded',
      command,
      reason: 'photo_portion_question',
      foodIndexes: [0],
    })
    const result = await registerPersistedConversationMealObserved(
      db,
      {} as never,
      'key',
      {},
      {} as never,
      { VISION_OBSERVABILITY_ENABLED: 'true' },
    )
    expect(result).toMatchObject({ status: 'not_recorded' })
    await flushVisionObservabilityWrites(500)
    expect(warn).toHaveBeenCalled()
    warn.mockRestore()
  })
})
