import OpenAI from 'openai'
import { describe, expect, it, vi } from 'vitest'
import { GeminiVision, type MealReadingTrace } from './gemini.js'

const MEAL = (scope?: string) =>
  JSON.stringify({
    items: [
      { name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 },
      { name: 'banana', quantity_g_estimate: 100, confidence: 0.9 },
    ],
    meal_context: 'lanche',
    nutrition_label_visible: false,
    shared_preparation: null,
    ...(scope ? { personal_portion_scope: scope } : {}),
  })

function fixture(replies: string[], calls: Array<{ signal?: AbortSignal }> = []) {
  const vision = new GeminiVision({
    apiKey: 'synthetic-vision-key',
    model: 'google/gemini-3.8-flash',
  })
  const create = vi
    .fn()
    .mockImplementation(async (_body: unknown, opts: { signal?: AbortSignal }) => {
      calls.push(opts)
      return {
        choices: [{ message: { content: replies.shift() ?? 'extra' }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 10, completion_tokens: 5 },
      }
    })
  ;(vision as unknown as { client: { chat: { completions: { create: typeof create } } } }).client =
    { chat: { completions: { create } } }
  return vision
}
void OpenAI
const image = 'data:image/jpeg;base64,synthetic-fixture'
const run = (v: GeminiVision, onMealReading?: (t: MealReadingTrace) => void) =>
  v.analyzeConversationImage(image, { purposeEnabled: () => true, onMealReading })

describe('trace da leitura da refeição', () => {
  it('entrega o escopo e a confiança antes de zerar', async () => {
    const traces: MealReadingTrace[] = []
    const result = await run(fixture(['meal', MEAL('unclear')]), (t) => traces.push(t))
    expect(traces).toEqual([
      {
        model: 'google/gemini-3.8-flash',
        personal_portion_scope: 'unclear',
        items: [
          { name: 'maçã', quantity_g_estimate: 150, model_confidence: 0.98 },
          { name: 'banana', quantity_g_estimate: 100, model_confidence: 0.9 },
        ],
      },
    ])
    expect(result).toMatchObject({ analysis: { items: [{ confidence: 0 }, { confidence: 0 }] } })
  })

  it('escopo ausente vira null', async () => {
    const traces: MealReadingTrace[] = []
    await run(fixture(['meal', MEAL()]), (t) => traces.push(t))
    expect(traces[0]?.personal_portion_scope).toBeNull()
  })

  it('sem callback nada muda', async () => {
    const a = await run(fixture(['meal', MEAL('unclear')]))
    const b = await run(fixture(['meal', MEAL('unclear')]), () => {})
    expect(b).toEqual(a)
  })

  it('o sinal de quem chama cancela as chamadas ao modelo (leitura secundária)', async () => {
    const calls: Array<{ signal?: AbortSignal }> = []
    const cancel = new AbortController()
    await fixture(['meal', MEAL('single')], calls).analyzeConversationImage(image, {
      purposeEnabled: () => true,
      signal: cancel.signal,
    })
    expect(calls.length).toBeGreaterThan(0)
    expect(calls.every((c) => c.signal?.aborted === false)).toBe(true)
    cancel.abort()
    expect(calls.every((c) => c.signal?.aborted === true)).toBe(true)
  })
})
