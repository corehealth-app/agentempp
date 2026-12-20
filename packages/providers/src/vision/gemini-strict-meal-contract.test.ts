/**
 * Correção 1 do Luan (08/12/2026): saída de refeição do Flow com json_schema
 * estrito, personal_portion_scope obrigatório, um reenvio, seed/top_p fixos e
 * nenhuma confiança zerada só porque o campo faltou.
 *
 * As respostas da maçã abaixo são as EXATAS gravadas na bateria de 08/12
 * (pacote-luan-bateria-2026-12-08, maca-qa-original.jpg): uma com o campo e
 * uma das 226/359 sem o campo.
 */
import OpenAI from 'openai'
import { describe, expect, it, vi } from 'vitest'
import {
  CONVERSATION_MEAL_JSON_SCHEMA,
  CONVERSATION_VISION_SAMPLING,
  conversationImageFailureCategory,
  conversationMealContractFromEnv,
  GeminiVision,
  strictMealOutputProblem,
} from './gemini.js'

const MACA_COM_ESCOPO =
  '{   "items": [     {       "name": "maçã",       "quantity_g_estimate": 150,       "confidence": 0.98     }   ],   "meal_context": "fruta / lanche saudável",   "nutrition_label_visible": false,   "shared_preparation": null,   "personal_portion_scope": "single" }'
const MACA_SEM_ESCOPO =
  '{   "items": [     {       "name": "maçã",       "quantity_g_estimate": 150,       "confidence": 0.98     }   ],   "meal_context": "lanche com fruta",   "nutrition_label_visible": false }'

type Reply = string | { content: string; finish_reason?: string }

function fixture(replies: Reply[], strict = true) {
  const vision = new GeminiVision({
    apiKey: 'synthetic-vision-key',
    model: 'google/gemini-3.8-flash',
    ...(strict ? { conversationMealContract: 'strict-json-schema-v1' as const } : {}),
  })
  const create = vi.fn().mockImplementation(async () => {
    const next = replies.shift() ?? 'unexpected extra request'
    const reply = typeof next === 'string' ? { content: next } : next
    return {
      choices: [
        { message: { content: reply.content }, finish_reason: reply.finish_reason ?? 'stop' },
      ],
      usage: { prompt_tokens: 10, completion_tokens: 5 },
    }
  })
  ;(vision as unknown as { client: { chat: { completions: { create: typeof create } } } }).client =
    { chat: { completions: { create } } }
  return { vision, create }
}

const image = 'data:image/jpeg;base64,synthetic-fixture'
const read = (h: ReturnType<typeof fixture>) =>
  h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })

describe('correção 1 — contrato estrito da refeição do Flow', () => {
  it('envia json_schema estrito com personal_portion_scope obrigatório e o enum do app', async () => {
    const h = fixture(['meal', MACA_COM_ESCOPO])
    await read(h)
    const meal = h.create.mock.calls[1]?.[0]
    expect(meal.response_format.type).toBe('json_schema')
    expect(meal.response_format.json_schema.strict).toBe(true)
    expect(meal.response_format.json_schema.schema.required).toContain('personal_portion_scope')
    expect(meal.response_format.json_schema.schema.properties.personal_portion_scope.enum).toEqual([
      'single',
      'multiple',
      'shared',
      'unclear',
    ])
    expect(meal.response_format.json_schema).toEqual(CONVERSATION_MEAL_JSON_SCHEMA)
  })

  it('fixa e registra seed e top_p em todas as chamadas da foto', async () => {
    const h = fixture(['meal', MACA_COM_ESCOPO])
    await read(h)
    expect(h.create).toHaveBeenCalledTimes(2)
    for (const call of h.create.mock.calls) {
      expect(call[0].seed).toBe(CONVERSATION_VISION_SAMPLING.seed)
      expect(call[0].top_p).toBe(CONVERSATION_VISION_SAMPLING.top_p)
      expect(call[0].temperature).toBe(0)
    }
  })

  it('desligado (padrão do app), a requisição continua exatamente a de antes', async () => {
    const h = fixture(['meal', MACA_SEM_ESCOPO], false)
    const result = await read(h)
    const [classify, meal] = h.create.mock.calls.map((c) => c[0])
    expect(meal.response_format).toEqual({ type: 'json_object' })
    for (const body of [classify, meal]) {
      expect(body).not.toHaveProperty('seed')
      expect(body).not.toHaveProperty('top_p')
    }
    // O comportamento antigo: sem o campo, confiança 0 (pergunta a porção).
    expect(result).toMatchObject({ analysis: { items: [{ name: 'maçã', confidence: 0 }] } })
  })

  it('contrato estrito ligado: a refeição da conversa pede max_tokens 4096 (classificação segue como antes)', async () => {
    const h = fixture(['meal', MACA_COM_ESCOPO])
    await read(h)
    const [classify, meal] = h.create.mock.calls.map((c) => c[0])
    expect(meal.max_tokens).toBe(4096)
    expect(classify.max_tokens).not.toBe(4096)
  })

  it('contrato estrito desligado: a refeição segue com max_tokens 2048', async () => {
    const h = fixture(['meal', MACA_SEM_ESCOPO], false)
    await read(h)
    expect(h.create.mock.calls[1]?.[0].max_tokens).toBe(2048)
  })

  it('golden maçã 08/12: resposta exata com o campo → 150 g, confiança 0,98, uma chamada', async () => {
    const h = fixture(['meal', MACA_COM_ESCOPO])
    expect(await read(h)).toMatchObject({
      status: 'ready',
      analysis: { items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('golden maçã 08/12: resposta exata SEM o campo → reenvia uma vez e usa a segunda', async () => {
    const h = fixture([MACA_SEM_ESCOPO, MACA_COM_ESCOPO])
    const meal = await h.vision.analyzeMeal(image, undefined, undefined, 'conversation')
    expect(meal.items).toEqual([{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }])
    expect(meal.strict_contract).toEqual({
      resent_for: 'missing_scope',
      portion_scope_missing: false,
    })
  })

  it('campo ausente mesmo após o reenvio: NÃO zera a confiança e não reenvia de novo', async () => {
    const h = fixture(['meal', MACA_SEM_ESCOPO, MACA_SEM_ESCOPO, 'extra'])
    const result = await read(h)
    expect(result).toMatchObject({
      status: 'ready',
      analysis: { items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('"unclear" declarado pelo modelo continua pedindo a porção, como antes', async () => {
    const unclear = JSON.stringify({
      items: [
        { name: 'arroz branco cozido', quantity_g_estimate: 150, confidence: 0.9 },
        { name: 'feijão carioca cozido', quantity_g_estimate: 100, confidence: 0.9 },
      ],
      meal_context: 'almoço',
      nutrition_label_visible: false,
      shared_preparation: null,
      personal_portion_scope: 'unclear',
    })
    const h = fixture(['meal', unclear])
    expect(await read(h)).toMatchObject({
      analysis: { items: [{ confidence: 0 }, { confidence: 0 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
    // Item único "unclear" (a banca de bananas): vira preparo sem gramas, como antes.
    const single = fixture(['meal', MACA_COM_ESCOPO.replace('"single"', '"unclear"')])
    expect(await read(single)).toMatchObject({
      analysis: { items: [{ name: 'maçã', quantity_g_estimate: 0 }] },
    })
  })

  it('resposta truncada duas vezes: falha com a categoria de antes, sem terceira chamada', async () => {
    const truncated = { content: '{"items": [', finish_reason: 'length' }
    const h = fixture(['meal', truncated, truncated, MACA_COM_ESCOPO])
    const error = await read(h).catch((e: unknown) => e)
    expect(conversationImageFailureCategory(error)).toEqual({ category: 'provider_meal_truncated' })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('resposta truncada uma vez: o reenvio recupera a leitura', async () => {
    const h = fixture([
      'meal',
      { content: '{"items": [', finish_reason: 'length' },
      MACA_COM_ESCOPO,
    ])
    expect(await read(h)).toMatchObject({ status: 'ready' })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('a validação local reconhece cada problema', () => {
    expect(strictMealOutputProblem(MACA_COM_ESCOPO, 'stop')).toBeNull()
    expect(strictMealOutputProblem(MACA_SEM_ESCOPO, 'stop')).toBe('missing_scope')
    expect(strictMealOutputProblem(MACA_COM_ESCOPO.replace('"single"', '"todos"'), 'stop')).toBe(
      'missing_scope',
    )
    expect(strictMealOutputProblem('não é json', 'stop')).toBe('invalid_json')
    expect(strictMealOutputProblem('{"personal_portion_scope":"single"}', 'stop')).toBe(
      'invalid_items',
    )
    expect(strictMealOutputProblem(MACA_COM_ESCOPO, 'length')).toBe('truncated')
  })
})

describe('correção 2 — escolha de candidato pela IA', () => {
  const request = {
    label: 'creme de açaí',
    canonical: 'açaí na tigela',
    candidates: [
      {
        id: 325,
        name: 'Açaí, polpa, congelada',
        category: 'Frutas e derivados',
        kcal_per_100g: 58.05,
      },
      { id: 8572, name: 'Açaí com granola', category: 'Alimentos preparados', kcal_per_100g: 110 },
    ],
  }

  it('envia só texto, json_schema estrito, seed e top_p fixos', async () => {
    const h = fixture(['{"id": 325}'])
    expect(await h.vision.chooseCatalogueCandidate(request)).toEqual({ id: 325 })
    const body = h.create.mock.calls[0]?.[0]
    expect(body.response_format.type).toBe('json_schema')
    expect(body.response_format.json_schema.name).toBe('catalogue_choice_v1')
    expect(body.seed).toBe(CONVERSATION_VISION_SAMPLING.seed)
    expect(body.top_p).toBe(CONVERSATION_VISION_SAMPLING.top_p)
    expect(JSON.stringify(body.messages)).not.toContain('image_url')
    expect(body.messages[1].content).toContain('id 325')
  })

  it('id fora dos candidatos ou resposta quebrada vira null', async () => {
    expect(await fixture(['{"id": 7}']).vision.chooseCatalogueCandidate(request)).toEqual({
      id: null,
      invalid: true,
    })
    expect(await fixture(['{"id": null}']).vision.chooseCatalogueCandidate(request)).toEqual({
      id: null,
    })
    expect(await fixture(['sem json']).vision.chooseCatalogueCandidate(request)).toEqual({
      id: null,
      invalid: true,
    })
  })
})

describe('revisão adversarial — reenvio do contrato estrito', () => {
  const truncated = { content: '{"items": [', finish_reason: 'length' }

  it('M1: a primeira resposta utilizável (só sem escopo) não é trocada por um reenvio truncado', async () => {
    const h = fixture(['meal', MACA_SEM_ESCOPO, truncated])
    expect(await read(h)).toMatchObject({
      status: 'ready',
      analysis: { items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('M2: falha de rede NO reenvio não abre um terceiro envio da refeição', async () => {
    const h = fixture(['meal', truncated])
    h.create.mockImplementationOnce(async () => ({ choices: [{ message: { content: 'meal' } }] }))
    h.create.mockImplementationOnce(async () => ({
      choices: [{ message: { content: '{"items": [' }, finish_reason: 'length' }],
    }))
    h.create.mockImplementationOnce(async () => {
      throw new OpenAI.APIConnectionError({ message: 'sem rede' })
    })
    const error = await read(h).catch((e: unknown) => e)
    expect(conversationImageFailureCategory(error)).toEqual({ category: 'provider_connection' })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('M3: escopo presente mas fora do enum NÃO ganha a confiança do modelo (continua não verificado)', async () => {
    const invalid = MACA_COM_ESCOPO.replace('"single"', '"compartilhado"')
    const h = fixture(['meal', invalid, invalid])
    expect(await read(h)).toMatchObject({ analysis: { items: [{ confidence: 0 }] } })
  })

  it('L3: JSON dentro de bloco ```json não gera reenvio', async () => {
    const h = fixture(['meal', `\`\`\`json\n${MACA_COM_ESCOPO}\n\`\`\``])
    await read(h)
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('o escolhedor tem orçamento próprio de tempo quando ninguém passa um sinal', async () => {
    const { vision, create } = fixture(['{"id": 7}'])
    await vision.chooseCatalogueCandidate({
      label: 'maçã',
      canonical: 'maçã',
      candidates: [
        { id: 7, name: 'Maçã, fuji, com casca, crua', category: 'Frutas', kcal_per_100g: 56 },
      ],
    })
    expect(create).toHaveBeenCalledTimes(1)
    const options = create.mock.calls[0]?.[1] as { signal?: AbortSignal; maxRetries?: number }
    expect(options.signal).toBeInstanceOf(AbortSignal)
    expect(options.maxRetries).toBe(0)
  })

  it('o orçamento de 10 s vale mesmo quando o chamador passa só um sinal', async () => {
    const { vision, create } = fixture(['{"id": 7}'])
    const caller = new AbortController()
    await vision.chooseCatalogueCandidate(
      {
        label: 'maçã',
        canonical: 'maçã',
        candidates: [
          { id: 7, name: 'Maçã, fuji, com casca, crua', category: 'Frutas', kcal_per_100g: 56 },
        ],
      },
      { signal: caller.signal },
    )
    const options = create.mock.calls[0]?.[1] as {
      signal: AbortSignal
      timeout: number
      maxRetries: number
    }
    expect(options.timeout).toBe(10_000)
    expect(options.maxRetries).toBe(0)
    expect(options.signal.aborted).toBe(false)
    caller.abort()
    expect(options.signal.aborted).toBe(true)
  })

  it('a flag de ambiente liga o contrato só com o valor exato "true" (padrão desligado)', () => {
    expect(conversationMealContractFromEnv({ VISION_STRICT_MEAL_CONTRACT: 'true' })).toBe(
      'strict-json-schema-v1',
    )
    for (const value of [undefined, '', 'false', '1', 'TRUE', 'yes', ' true'])
      expect(
        conversationMealContractFromEnv({ VISION_STRICT_MEAL_CONTRACT: value }),
      ).toBeUndefined()
    expect(conversationMealContractFromEnv({})).toBeUndefined()
  })
})

describe('revisão adversarial — L4: seed e top_p também em equipamento e rótulo', () => {
  const EQUIPAMENTO = '{"equipment":["halter"],"location":"casa","confidence":0.8}'
  const ROTULO =
    '{"serving_size_g":30,"calories":120,"protein_g":3,"carbs_g":20,"fat_g":3,"fiber_g":1,"confidence":0.9}'

  it('equipamento com o contrato ligado recebe seed e top_p', async () => {
    const h = fixture(['equipment', EQUIPAMENTO])
    await read(h)
    const bodies = h.create.mock.calls.map((c) => c[0])
    expect(bodies).toHaveLength(2)
    for (const body of bodies) {
      expect(body.seed).toBe(CONVERSATION_VISION_SAMPLING.seed)
      expect(body.top_p).toBe(CONVERSATION_VISION_SAMPLING.top_p)
    }
  })

  it('rótulo com o contrato ligado recebe seed e top_p', async () => {
    const h = fixture(['nutrition_label', ROTULO])
    await read(h).catch(() => undefined)
    const bodies = h.create.mock.calls.map((c) => c[0])
    expect(bodies.length).toBeGreaterThanOrEqual(2)
    for (const body of bodies) {
      expect(body.seed).toBe(CONVERSATION_VISION_SAMPLING.seed)
      expect(body.top_p).toBe(CONVERSATION_VISION_SAMPLING.top_p)
    }
  })

  it('desligado, equipamento e rótulo seguem sem seed nem top_p', async () => {
    for (const [type, reply] of [
      ['equipment', EQUIPAMENTO],
      ['nutrition_label', ROTULO],
    ] as const) {
      const h = fixture([type, reply], false)
      await read(h).catch(() => undefined)
      for (const call of h.create.mock.calls) {
        expect(call[0]).not.toHaveProperty('seed')
        expect(call[0]).not.toHaveProperty('top_p')
      }
    }
  })
})
