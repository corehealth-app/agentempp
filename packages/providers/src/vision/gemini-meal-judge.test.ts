import { describe, expect, it, vi } from 'vitest'
import { CONVERSATION_MEAL_JSON_SCHEMA, GeminiVision, type MealReadingTrace } from './gemini.js'

function fixture(content: string, model = 'google/gemini-3.8-flash') {
  const vision = new GeminiVision({ apiKey: 'synthetic-vision-key', model })
  const create = vi.fn().mockImplementation(async () => ({
    choices: [{ message: { content }, finish_reason: 'stop' }],
    usage: { prompt_tokens: 10, completion_tokens: 5 },
  }))
  ;(vision as unknown as { client: { chat: { completions: { create: typeof create } } } }).client =
    { chat: { completions: { create } } }
  return { vision, create }
}

const image = 'data:image/jpeg;base64,synthetic-fixture'
const readings: [MealReadingTrace, MealReadingTrace] = [
  {
    model: 'a/model',
    personal_portion_scope: 'single',
    items: [{ name: 'arroz', quantity_g_estimate: 100, model_confidence: 0.9 }],
  },
  {
    model: 'b/model',
    personal_portion_scope: 'shared',
    items: [{ name: 'arroz', quantity_g_estimate: 250, model_confidence: 0.8 }],
  },
]
const ANSWER = JSON.stringify({
  items: [{ name: 'arroz', quantity_g_estimate: 120, confidence: 0.85 }],
  meal_context: 'almoço',
  nutrition_label_visible: false,
  shared_preparation: null,
  personal_portion_scope: 'single',
})

describe('juiz da leitura dupla', () => {
  it('o juiz manda a foto e as duas leituras e usa o schema estrito', async () => {
    const { vision, create } = fixture(ANSWER)
    const out = await vision.judgeMealReadings(image, readings, { userMessage: 'meu almoço' })
    expect(create).toHaveBeenCalledOnce()
    const body = create.mock.calls[0]?.[0]
    expect(body.response_format.type).toBe('json_schema')
    expect(body.response_format.json_schema.name).toBe(CONVERSATION_MEAL_JSON_SCHEMA.name)
    expect(body.seed).toBe(20261208)
    const system = body.messages[0]
    expect(system.role).toBe('system')
    expect(system.content).toContain(
      'Você recebe uma foto de refeição e duas leituras independentes dela.',
    )
    expect(system.content).toContain(
      'Devolva uma única leitura final no mesmo formato, mantendo só itens que a foto sustenta, com gramas da leitura mais plausível e o escopo da porção que a foto mostra.',
    )
    const user = JSON.stringify(body.messages[1].content)
    expect(body.messages[1].content[0]).toEqual({ type: 'image_url', image_url: { url: image } })
    expect(user).toContain(JSON.stringify(JSON.stringify(readings[0])).slice(1, -1))
    expect(user).toContain(JSON.stringify(JSON.stringify(readings[1])).slice(1, -1))
    expect(user).toContain('meu almoço')
    expect(out).toEqual({
      model: 'google/gemini-3.8-flash',
      personal_portion_scope: 'single',
      items: [{ name: 'arroz', quantity_g_estimate: 120, model_confidence: 0.85 }],
    })
  })

  it('o juiz tem espaço para prato grande (4096 tokens, como o contrato estrito) e repassa o sinal', async () => {
    const { vision, create } = fixture(ANSWER)
    const cancel = new AbortController()
    await vision.judgeMealReadings(image, readings, { signal: cancel.signal })
    expect(create.mock.calls[0]?.[0].max_tokens).toBe(4096)
    expect(create.mock.calls[0]?.[1].signal).toBe(cancel.signal)
  })

  it('anthropic recebe só temperature 0', async () => {
    const { vision, create } = fixture(ANSWER, 'anthropic/claude-sonnet-4.5')
    await vision.judgeMealReadings(image, readings, {})
    const body = create.mock.calls[0]?.[0]
    expect(body.temperature).toBe(0)
    expect(body.seed).toBeUndefined()
  })

  it('resposta inválida vira erro', async () => {
    const { vision } = fixture('nada de json')
    await expect(vision.judgeMealReadings(image, readings, {})).rejects.toThrow()
  })

  it('escopo ausente vira null', async () => {
    const { vision } = fixture(
      JSON.stringify({ items: [{ name: 'arroz', quantity_g_estimate: 120, confidence: 0.85 }] }),
    )
    const out = await vision.judgeMealReadings(image, readings, {})
    expect(out.personal_portion_scope).toBeNull()
  })
})
