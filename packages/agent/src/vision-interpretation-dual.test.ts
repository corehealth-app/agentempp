import type {
  ConversationImageResult,
  MealReadingTrace,
  PersonalPortionScope,
} from '@mpp/providers'
import {
  MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT,
  SHARED_DISH_SERVING_CONTEXT,
  UNVERIFIED_SERVING_CONTEXT,
} from '@mpp/providers/vision/conversation-photo-serving'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  type ConversationImageReader,
  type MealInterpretationFlags,
  readConversationImage,
  SECONDARY_READ_GRACE_MS,
} from './vision-interpretation.js'

type Item = { name: string; g: number; c: number }

const SCOPE_CONTEXT: Record<PersonalPortionScope, string> = {
  single: 'almoço',
  multiple: MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT,
  shared: SHARED_DISH_SERVING_CONTEXT,
  unclear: UNVERIFIED_SERVING_CONTEXT,
}

/** Imita `analyzeConversationImage`: fora de `single`, confianças zeradas. */
function reading(model: string, scope: PersonalPortionScope, items: Item[], extra = {}) {
  const zeroed = scope !== 'single'
  const result: ConversationImageResult = {
    schema: 'conversation.image-result.v1',
    status: 'ready',
    classification: 'meal',
    analysis: {
      type: 'meal',
      items: items.map((i) => ({
        name: i.name,
        quantity_g_estimate: i.g,
        confidence: zeroed || /\bou\b/.test(i.name) ? 0 : i.c,
      })),
      meal_context: SCOPE_CONTEXT[scope],
      nutrition_label_visible: false,
      ...extra,
    },
  }
  const trace: MealReadingTrace = {
    model,
    personal_portion_scope: scope,
    items: items.map((i) => ({ name: i.name, quantity_g_estimate: i.g, model_confidence: i.c })),
  }
  return { result, trace }
}

function reader(
  r: { result: ConversationImageResult; trace: MealReadingTrace | null },
  opts: {
    fail?: boolean
    never?: boolean
    judge?: ConversationImageReader['judgeMealReadings']
  } = {},
): ConversationImageReader & { analyzeConversationImage: ReturnType<typeof vi.fn> } {
  return {
    analyzeConversationImage: vi.fn(
      async (
        _url: string,
        o: Parameters<ConversationImageReader['analyzeConversationImage']>[1] = {},
      ) => {
        if (opts.never) return new Promise<never>(() => {})
        if (opts.fail) throw Object.assign(new Error('boom'), { status: 502 })
        if (r.trace) o.onMealReading?.(r.trace)
        return structuredClone(r.result)
      },
    ),
    ...(opts.judge ? { judgeMealReadings: opts.judge } : {}),
  }
}

const dual = (
  portionRule: 'cautious' | 'confident' = 'cautious',
  judge = false,
  more: Partial<MealInterpretationFlags> = {},
): MealInterpretationFlags => ({
  strictContract: true,
  canonicalNames: false,
  gramsRange: false,
  dualRead: { secondModel: 'second/model', portionRule, judge },
  ...more,
})

const run = (
  primary: ConversationImageReader,
  secondary: ConversationImageReader | null,
  flags: MealInterpretationFlags,
) =>
  readConversationImage({
    imageUrl: 'data:image/jpeg;base64,x',
    purposeEnabled: () => true,
    primary,
    secondary,
    flags,
  })

const itemsOf = (r: ConversationImageResult) =>
  r.status === 'ready' && r.analysis.type === 'meal' ? r.analysis.items : []
const contextOf = (r: ConversationImageResult) =>
  r.status === 'ready' && r.analysis.type === 'meal' ? r.analysis.meal_context : undefined

describe('leitura dupla e fusão', () => {
  afterEach(() => {
    vi.useRealTimers()
  })

  it('concordância: média das gramas e menor confiança', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: 'Arroz', g: 160, c: 0.8 }])),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0.8 },
    ])
    expect(out.trace.agreement).toEqual([{ name: 'arroz', status: 'agreed' }])
    expect(out.trace.readings).toHaveLength(2)
    expect(out.trace.secondary_error).toBeNull()
    expect(out.trace.portion_scope_final).toBe('single')
  })

  it('item só de um modelo fica em dúvida', async () => {
    const out = await run(
      reader(
        reading('a', 'single', [
          { name: 'arroz', g: 150, c: 0.9 },
          { name: 'feijão', g: 100, c: 0.9 },
        ]),
      ),
      reader(
        reading('b', 'single', [
          { name: 'arroz', g: 150, c: 0.9 },
          { name: 'salada', g: 50, c: 0.9 },
        ]),
      ),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0.9 },
      { name: 'feijão', quantity_g_estimate: 100, confidence: 0.5 },
    ])
    // Item só do secundário fica fora dos itens; só aparece no traço.
    expect(out.trace.agreement).toEqual([
      { name: 'arroz', status: 'agreed' },
      { name: 'feijão', status: 'only_primary' },
      { name: 'salada', status: 'only_secondary' },
    ])
  })

  it('contagem diferente: um item só, o do primário, em dúvida', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'bolinho de acarajé', g: 180, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: '8x bolinho de acarajé', g: 480, c: 0.9 }])),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'bolinho de acarajé', quantity_g_estimate: 180, confidence: 0.5 },
    ])
    expect(out.trace.agreement).toEqual([{ name: 'bolinho de acarajé', status: 'count_disagree' }])
  })

  it('nome inteiro igual casa antes do mesmo alimento com contagem', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'ovo cozido', g: 50, c: 0.9 }])),
      reader(
        reading('b', 'single', [
          { name: '2x ovo cozido', g: 100, c: 0.9 },
          { name: 'ovo cozido', g: 50, c: 0.8 },
        ]),
      ),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'ovo cozido', quantity_g_estimate: 50, confidence: 0.8 },
    ])
    expect(out.trace.agreement).toEqual([
      { name: 'ovo cozido', status: 'agreed' },
      { name: '2x ovo cozido', status: 'only_secondary' },
    ])
  })

  it('mesma contagem: concorda e faz a média', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: '2x ovo frito', g: 100, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: '2x ovo frito', g: 110, c: 0.85 }])),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: '2x ovo frito', quantity_g_estimate: 105, confidence: 0.85 },
    ])
    expect(out.trace.agreement).toEqual([{ name: '2x ovo frito', status: 'agreed' }])
  })

  it('gramas mais que o dobro ficam em dúvida', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 100, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: 'arroz', g: 250, c: 0.9 }])),
      dual(),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 100, confidence: 0.5 },
    ])
    expect(out.trace.agreement).toEqual([{ name: 'arroz', status: 'grams_disagree' }])
  })

  it('gramas zero não viram média', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 0, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: 'arroz', g: 150, c: 0.9 }])),
      dual(),
    )
    expect(itemsOf(out.result)[0]?.quantity_g_estimate).toBe(0)
    const reverse = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 150, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: 'arroz', g: 0, c: 0.9 }])),
      dual(),
    )
    expect(itemsOf(reverse.result)[0]?.quantity_g_estimate).toBe(0)
  })

  it('cautelosa: single + shared zera tudo e usa a constante', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])),
      reader(reading('b', 'shared', [{ name: 'arroz', g: 160, c: 0.8 }])),
      dual('cautious'),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0 },
    ])
    expect(contextOf(out.result)).toBe(SHARED_DISH_SERVING_CONTEXT)
    expect(out.trace.portion_scope_final).toBe('shared')
  })

  it('cautelosa: escopo ausente conta como unclear', async () => {
    const secondary = reading('b', 'single', [{ name: 'arroz', g: 160, c: 0.8 }])
    secondary.trace.personal_portion_scope = null
    const out = await run(
      reader(reading('a', 'multiple', [{ name: 'arroz', g: 140, c: 0.9 }])),
      reader(secondary),
      dual('cautious'),
    )
    expect(contextOf(out.result)).toBe(UNVERIFIED_SERVING_CONTEXT)
    expect(itemsOf(out.result)[0]?.confidence).toBe(0)
  })

  it('confiante: vale o escopo do primário', async () => {
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])),
      reader(reading('b', 'shared', [{ name: 'arroz', g: 160, c: 0.8 }])),
      dual('confident'),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0.8 },
    ])
    expect(contextOf(out.result)).toBe('almoço')
    expect(out.trace.portion_scope_final).toBe('single')
  })

  it('escopo final igual ao primário mantém o zero e o contexto do primário', async () => {
    const out = await run(
      reader(reading('a', 'shared', [{ name: 'arroz', g: 140, c: 0.9 }])),
      reader(reading('b', 'single', [{ name: 'arroz', g: 160, c: 0.8 }])),
      dual('confident'),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0 },
    ])
    expect(contextOf(out.result)).toBe(SHARED_DISH_SERVING_CONTEXT)
  })

  it('secundário falha: resultado idêntico ao primário', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const out = await run(reader(primary), reader(primary, { fail: true }), dual())
    expect(out.result).toEqual(primary.result)
    expect(out.trace.secondary_error).toMatch(/^secondary_failed/)
    expect(out.trace.readings).toEqual([primary.trace])
    expect(out.trace.agreement).toEqual([])
  })

  it('secundário estoura o tempo: resultado idêntico ao primário', async () => {
    vi.useFakeTimers()
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const pending = run(reader(primary), reader(primary, { never: true }), dual())
    let settled = false
    void pending.then(() => {
      settled = true
    })
    await vi.advanceTimersByTimeAsync(SECONDARY_READ_GRACE_MS - 1)
    expect(settled).toBe(false)
    await vi.advanceTimersByTimeAsync(1)
    const out = await pending
    expect(SECONDARY_READ_GRACE_MS).toBe(3000)
    expect(out.result).toEqual(primary.result)
    expect(out.trace.secondary_error).toBe('secondary_timeout')
  })

  it('secundário que estourou o tempo é cancelado', async () => {
    vi.useFakeTimers()
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const secondary = reader(primary, { never: true })
    const pending = run(reader(primary), secondary, dual())
    await vi.advanceTimersByTimeAsync(SECONDARY_READ_GRACE_MS)
    await pending
    const signal = secondary.analyzeConversationImage.mock.calls[0]?.[1]?.signal
    expect(signal).toBeInstanceOf(AbortSignal)
    expect(signal?.aborted).toBe(true)
  })

  it('primário com rótulo nutricional: a secundária é cancelada sem esperar', async () => {
    const primary = reading('a', 'single', [{ name: 'iogurte', g: 170, c: 0.9 }], {
      nutrition_label_visible: true,
    })
    const secondary = reader(primary, { never: true })
    const out = await run(reader(primary), secondary, dual())
    expect(out.trace.secondary_error).toBe('primary_nutrition_label')
    expect(secondary.analyzeConversationImage.mock.calls[0]?.[1]?.signal?.aborted).toBe(true)
  })

  it('primário falhou: a secundária é cancelada', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const secondary = reader(primary, { never: true })
    await expect(run(reader(primary, { fail: true }), secondary, dual())).rejects.toThrow()
    expect(secondary.analyzeConversationImage.mock.calls[0]?.[1]?.signal?.aborted).toBe(true)
  })

  it('o sinal de quem chama cancela a secundária', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const secondary = reader(primary, { never: true })
    const cancel = new AbortController()
    vi.useFakeTimers()
    const pending = readConversationImage({
      imageUrl: 'data:image/jpeg;base64,x',
      purposeEnabled: () => true,
      primary: reader(primary),
      secondary,
      flags: dual(),
      signal: cancel.signal,
    })
    await vi.advanceTimersByTimeAsync(0)
    const signal = secondary.analyzeConversationImage.mock.calls[0]?.[1]?.signal
    expect(signal?.aborted).toBe(false)
    cancel.abort()
    expect(signal?.aborted).toBe(true)
    await vi.advanceTimersByTimeAsync(SECONDARY_READ_GRACE_MS)
    await pending
  })

  it('zero da releitura de composição sobrevive à fusão (fica em dúvida)', async () => {
    // A releitura de composição zera a confiança no RESULTADO; o traço guarda
    // a confiança de antes dela.
    const primary = reading('a', 'single', [
      { name: '2x quibe frito', g: 180, c: 0.9 },
      { name: 'requeijão', g: 30, c: 0.9 },
    ])
    const meal = primary.result.status === 'ready' ? primary.result.analysis : null
    if (meal?.type !== 'meal') throw new Error('fixture')
    meal.items = meal.items.map((i) => ({ ...i, confidence: 0 }))
    const secondary = reading('b', 'single', [
      { name: '2x quibe frito', g: 180, c: 0.9 },
      { name: 'requeijão', g: 30, c: 0.9 },
    ])
    const out = await run(reader(primary), reader(secondary), dual())
    expect(itemsOf(out.result).map((i) => i.confidence)).toEqual([0, 0])
  })

  it('secundário vazio: vale o primário', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const out = await run(reader(primary), reader(reading('b', 'single', [])), dual())
    expect(out.result).toEqual(primary.result)
    expect(out.trace.secondary_error).toBe('secondary_empty')
  })

  it('secundário não é refeição: vale o primário', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])
    const other: ConversationImageResult = {
      schema: 'conversation.image-result.v1',
      status: 'unsupported',
      classification: 'body',
      reason: 'image_not_supported_for_conversation',
    }
    const out = await run(reader(primary), reader({ result: other, trace: null }), dual())
    expect(out.result).toEqual(primary.result)
    expect(out.trace.secondary_error).toBe('secondary_not_meal')
  })

  it('rótulo nutricional: sem fusão', async () => {
    const labelled = reading('a', 'single', [{ name: 'iogurte', g: 170, c: 0.9 }], {
      nutrition_label_visible: true,
    })
    const plain = reading('b', 'single', [{ name: 'iogurte', g: 100, c: 0.9 }])
    const out = await run(reader(labelled), reader(plain), dual())
    expect(out.result).toEqual(labelled.result)
    expect(out.trace.secondary_error).toBe('primary_nutrition_label')

    const viaSecondary = await run(
      reader(plain),
      reader(
        reading('b', 'single', [{ name: 'iogurte', g: 170, c: 0.9 }], {
          nutrition_label_visible: true,
        }),
      ),
      dual(),
    )
    expect(viaSecondary.result).toEqual(plain.result)
    expect(viaSecondary.trace.secondary_error).toBe('secondary_nutrition_label')
  })

  it('primário não é refeição: sem fusão', async () => {
    const label: ConversationImageResult = {
      schema: 'conversation.image-result.v1',
      status: 'ready',
      classification: 'nutrition_label',
      analysis: {
        type: 'nutrition_label',
        product_name: null,
        serving_size_g: null,
        per_serving: { kcal: 1, protein_g: 1, carbs_g: 1, fat_g: 1 },
        per_100g: { kcal: 1, protein_g: 1, carbs_g: 1, fat_g: 1 },
        confidence: 0.9,
      },
    }
    const out = await run(
      reader({ result: label, trace: null }),
      reader(reading('b', 'single', [{ name: 'arroz', g: 140, c: 0.9 }])),
      dual(),
    )
    expect(out.result).toEqual(label)
    expect(out.trace.secondary_error).toBe('primary_not_meal')
  })

  it('contagem e alternativa preservadas na fusão', async () => {
    const out = await run(
      reader(
        reading('a', 'single', [
          { name: '2x banana fatiada', g: 200, c: 0.9 },
          { name: 'peixe ou banana-da-terra', g: 150, c: 0.8 },
        ]),
      ),
      reader(
        reading('b', 'single', [
          { name: '2x banana em rodelas', g: 220, c: 0.85 },
          { name: 'peixe ou banana-da-terra', g: 160, c: 0.9 },
        ]),
      ),
      dual('cautious', false, { canonicalNames: true, gramsRange: true }),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: '2x banana', quantity_g_estimate: 210, confidence: 0.85 },
      { name: 'peixe ou banana-da-terra', quantity_g_estimate: 155, confidence: 0 },
    ])
    expect(out.trace.agreement.map((a) => a.status)).toEqual(['agreed', 'agreed'])
    expect(out.trace.adjustments).toEqual([
      {
        index: 0,
        name_original: '2x banana fatiada',
        quantity_g_original: null,
        grams_bound: null,
      },
    ])
  })

  it('confiança do traço casa pelo nome, não pela posição', async () => {
    const primary = reading('a', 'single', [
      { name: 'arroz', g: 140, c: 0.9 },
      { name: 'feijão', g: 100, c: 0.7 },
    ])
    // O traço vem em outra ordem: casar por índice trocaria as confianças.
    primary.trace.items.reverse()
    const out = await run(
      reader(primary),
      reader(
        reading('b', 'single', [
          { name: 'feijão', g: 100, c: 0.95 },
          { name: 'arroz', g: 140, c: 0.95 },
        ]),
      ),
      dual(),
    )
    expect(itemsOf(out.result).map((i) => i.confidence)).toEqual([0.9, 0.7])
  })

  it('juiz só roda com discordância', async () => {
    const judge = vi.fn()
    const out = await run(
      reader(reading('a', 'single', [{ name: 'arroz', g: 140, c: 0.9 }]), { judge }),
      reader(reading('b', 'single', [{ name: 'arroz', g: 160, c: 0.8 }])),
      dual('cautious', true),
    )
    expect(judge).not.toHaveBeenCalled()
    expect(out.trace.judge_used).toBe(false)
  })

  it('juiz substitui a fusão quando há discordância', async () => {
    const judgeTrace: MealReadingTrace = {
      model: 'a',
      personal_portion_scope: 'single',
      items: [{ name: 'arroz branco', quantity_g_estimate: 130, model_confidence: 0.85 }],
    }
    const judge = vi.fn(async () => judgeTrace)
    const primary = reading('a', 'single', [
      { name: 'arroz', g: 140, c: 0.9 },
      { name: 'feijão', g: 100, c: 0.9 },
    ])
    const secondary = reading('b', 'single', [{ name: 'arroz', g: 120, c: 0.9 }])
    const out = await run(
      reader(primary, { judge }),
      reader(secondary),
      dual('cautious', true, { canonicalNames: true }),
    )
    expect(judge).toHaveBeenCalledWith(
      'data:image/jpeg;base64,x',
      [primary.trace, secondary.trace],
      expect.objectContaining({ signal: expect.any(AbortSignal) }),
    )
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz branco cozido', quantity_g_estimate: 130, confidence: 0.85 },
    ])
    expect(out.trace.judge_used).toBe(true)
    expect(out.trace.readings).toHaveLength(3)
  })

  it('juiz não altera gramas zero', async () => {
    const judge = vi.fn(async () => ({
      model: 'a',
      personal_portion_scope: 'single' as const,
      items: [
        { name: 'arroz', quantity_g_estimate: 150, model_confidence: 0.9 },
        { name: 'feijão', quantity_g_estimate: 90, model_confidence: 0.9 },
      ],
    }))
    const out = await run(
      reader(
        reading('a', 'single', [
          { name: 'arroz', g: 0, c: 0.9 },
          { name: 'feijão', g: 100, c: 0.9 },
        ]),
        { judge },
      ),
      reader(reading('b', 'single', [{ name: 'arroz', g: 150, c: 0.9 }])),
      dual('cautious', true),
    )
    expect(out.trace.judge_used).toBe(true)
    expect(itemsOf(out.result).map((i) => i.quantity_g_estimate)).toEqual([0, 90])
  })

  it('juiz falha: fica a fusão', async () => {
    const judge = vi.fn(async () => {
      throw new Error('judge down')
    })
    const out = await run(
      reader(
        reading('a', 'single', [
          { name: 'arroz', g: 140, c: 0.9 },
          { name: 'feijão', g: 100, c: 0.9 },
        ]),
        { judge },
      ),
      reader(reading('b', 'single', [{ name: 'arroz', g: 160, c: 0.8 }])),
      dual('cautious', true),
    )
    expect(judge).toHaveBeenCalledOnce()
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz', quantity_g_estimate: 150, confidence: 0.8 },
      { name: 'feijão', quantity_g_estimate: 100, confidence: 0.5 },
    ])
    expect(out.trace.judge_used).toBe(false)
  })

  it('sem dualRead: uma leitura e só pós-processamento', async () => {
    const primary = reading('a', 'single', [{ name: 'arroz branco', g: 140, c: 0.9 }])
    const secondary = reader(reading('b', 'single', [{ name: 'arroz', g: 160, c: 0.8 }]))
    const out = await run(reader(primary), secondary, {
      strictContract: true,
      canonicalNames: true,
      gramsRange: false,
      dualRead: null,
    })
    expect(secondary.analyzeConversationImage).not.toHaveBeenCalled()
    expect(itemsOf(out.result)).toEqual([
      { name: 'arroz branco cozido', quantity_g_estimate: 140, confidence: 0.9 },
    ])
    expect(out.trace.readings).toEqual([primary.trace])
    expect(out.trace.adjustments).toHaveLength(1)
    expect(out.trace.secondary_error).toBeNull()
    expect(out.trace.judge_used).toBe(false)
    expect(out.trace.portion_scope_final).toBe('single')
  })

  it('sem nenhuma chave: resultado do primário intacto', async () => {
    const primary = reading('a', 'unclear', [{ name: 'arroz branco', g: 140, c: 0.9 }])
    const out = await run(reader(primary), null, {
      strictContract: false,
      canonicalNames: false,
      gramsRange: false,
      dualRead: null,
    })
    expect(out.result).toEqual(primary.result)
  })
})
