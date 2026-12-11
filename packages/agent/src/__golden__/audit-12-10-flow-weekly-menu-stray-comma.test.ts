/**
 * Staging, 10/12/2026 21h31, the account owner's iPhone: "Monta um cardapio da
 * semana pra mim", then "Sem restricao, como de tudo". The Flow called the diet
 * generator (target 2.988 kcal / 144,9 g, ganho de massa, weekly). About 55 s
 * in, the answer was refused with
 *   json_parse_error: Expected double-quoted property name in JSON at
 *   position 2755 (finish_reason stop)
 * and the second generation did not fit in the Flow's 70 s inside the
 * conversation: the person saw "Não consegui responder agora".
 *
 * > The generated text itself was not stored, so this fixture is a VARIANT:
 * > a complete weekly plan with the targets of that day and a comma before a
 * > closing brace, which produces the same error message. The failure event
 * > now keeps an excerpt around the error position, so a repeat shows the
 * > exact cause (pendência da audit 2026-12-10 if it is not a stray comma).
 */
import type { ServiceClient } from '@mpp/db'
import type { OpenRouterLLM } from '@mpp/providers'
import { describe, expect, it } from 'vitest'
import {
  dropStrayJsonCommas,
  generateDietPlan,
  jsonErrorContext,
  parseGeneratedJson,
} from '../diet-generator.js'

const TYPES = ['cafe', 'almoco', 'lanche_tarde', 'jantar'] as const

function weeklyPlan(): string {
  const daily_meals = Array.from({ length: 7 }, (_, d) =>
    TYPES.map((meal_type) => ({
      meal_type,
      day_of_week: d + 1,
      items: [
        { food_name: 'arroz', quantity_g: 200, kcal: 400, protein_g: 6, carbs_g: 84, fat_g: 1 },
        { food_name: 'frango', quantity_g: 120, kcal: 347, protein_g: 30.2, carbs_g: 0, fat_g: 24 },
      ],
      total_kcal: 747,
      total_protein_g: 36.2,
    })),
  ).flat()
  return JSON.stringify({
    daily_meals,
    shopping_list: [
      { category: 'carboidratos', food_name: 'arroz', quantity_g: 5600 },
      { category: 'proteínas', food_name: 'frango', quantity_g: 3360 },
    ],
  })
}

/** The same plan with the stray comma: `..."fat_g":24,}` in one item. */
function brokenPlan(): string {
  const text = weeklyPlan()
  const at = text.indexOf('"fat_g":24}')
  return `${text.slice(0, at)}"fat_g":24,}${text.slice(at + '"fat_g":24}'.length)}`
}

const input = {
  userId: 'qa',
  identity: 'flow' as const,
  horizon: 'weekly' as const,
  meals_per_day: 4,
  profile: {
    name: 'QA',
    sex: 'masculino',
    age: 36,
    weight_kg: 80.5,
    height_cm: 185,
    activity_level: 'moderado',
    protocol: 'ganho_massa',
    meta_kcal: 2988,
    meta_protein_g: 144.9,
    bf_percent: null,
    restrictions: [],
    preferences: ['como de tudo'],
  },
}

function oneAnswer(text: string) {
  const calls: unknown[] = []
  const llm = {
    complete: async (params: unknown) => {
      calls.push(params)
      return { content: text, model: 'mock', finishReason: 'stop' }
    },
  } as unknown as OpenRouterLLM
  return { llm, calls }
}
const events: unknown[] = []
const supabase = {
  from: () => ({ insert: async (row: unknown) => (events.push(row), { error: null }) }),
} as unknown as ServiceClient

describe('audit 12-10: a stray comma no longer throws away the weekly menu', () => {
  it('reproduces the exact error message of that turn', () => {
    expect(() => JSON.parse(brokenPlan())).toThrow(/Expected double-quoted property name/)
  })

  it('accepts the plan on the first generation, with no second call', async () => {
    const { llm, calls } = oneAnswer(brokenPlan())
    const plan = await generateDietPlan(llm, supabase, input as never)
    expect(plan).not.toBeNull()
    expect(plan?.daily_meals).toHaveLength(28)
    expect(calls).toHaveLength(1)
  })

  it('repairs only commas outside strings, never text inside a food name', () => {
    expect(dropStrayJsonCommas('{"a":[1,2,],"b":"x,}",,"c":3,}')).toBe(
      '{"a":[1,2],"b":"x,}","c":3}',
    )
    expect(dropStrayJsonCommas('{"q":"diz \\"oi,]\\"",}')).toBe('{"q":"diz \\"oi,]\\""}')
  })

  it('still refuses other broken JSON, and keeps an excerpt of where it broke', () => {
    const missing = '{"daily_meals":[{meal_type:"cafe"}]}'
    let error: unknown
    try {
      parseGeneratedJson(missing)
    } catch (e) {
      error = e
    }
    expect(String(error)).toMatch(/Expected (double-quoted )?property name/)
    expect(jsonErrorContext(missing, error)).toContain('meal_type')
  })

  it('a repaired plan still has to pass the checks: wrong day totals are refused', async () => {
    const off = brokenPlan().replaceAll('"total_kcal":747', '"total_kcal":400')
    const { llm, calls } = oneAnswer(off)
    expect(await generateDietPlan(llm, supabase, input as never)).toBeNull()
    expect(calls).toHaveLength(2)
  })

  it('when the repair is not enough, the error reported is the one from the model text', () => {
    const text = '{"x":[1,],"y":{z:1}}'
    expect(() => parseGeneratedJson(text)).toThrow(/\]/)
    expect(() => JSON.parse(dropStrayJsonCommas(text))).toThrow(/property name/)
  })
})
