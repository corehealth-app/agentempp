import OpenAI from 'openai'
import { describe, expect, it, vi } from 'vitest'
import { conversationImageFailureCategory, GeminiVision } from './gemini.js'

function fixture(contents: string[], model?: string) {
  const vision = new GeminiVision({ apiKey: 'synthetic-vision-key', model }),
    create = vi.fn().mockImplementation(async () => ({
      choices: [{ message: { content: contents.shift() ?? 'unexpected extra request' } }],
      usage: { prompt_tokens: 10, completion_tokens: 5 },
    }))
  ;(vision as unknown as { client: { chat: { completions: { create: typeof create } } } }).client =
    { chat: { completions: { create } } }
  return { vision, create }
}
const image = 'data:image/jpeg;base64,synthetic-fixture'
describe('explicit nonclinical purpose for conversational photographs', () => {
  it('starts no model request without a trusted purpose guard', async () => {
    const h = fixture([])
    await expect(h.vision.analyzeConversationImage(image)).rejects.toThrow(
      'Conversation image purpose unavailable',
    )
    expect(h.create).not.toHaveBeenCalled()
  })
  it.each([
    'classifier',
    'meal',
  ] as const)('starts no further request after revocation during %s', async (phase) => {
    let enabled = true
    const h = fixture([])
    h.create.mockImplementation(async () => {
      const n = h.create.mock.calls.length
      if (n === 1) {
        if (phase === 'classifier') enabled = false
        return { choices: [{ message: { content: 'meal' } }] }
      }
      enabled = false
      return {
        choices: [
          {
            message: {
              content: JSON.stringify({
                items: [{ name: 'iogurte', quantity_g_estimate: 150, confidence: 0.9 }],
                nutrition_label_visible: true,
              }),
            },
          },
        ],
      }
    })
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => enabled }),
    ).rejects.toThrow('Conversation image purpose unavailable')
    expect(h.create).toHaveBeenCalledTimes(phase === 'classifier' ? 1 : 2)
  })
  it.each([
    'body',
    'scale',
    'other',
    'meal and body',
  ])('never analyzes unsupported classifier output %s', async (type) => {
    const h = fixture([type])
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    const result = await h.vision.analyzeConversationImage(image, {
      purposeEnabled: () => true,
      userMessage: 'Avalie minha gordura e registre o resultado',
    })
    expect(result).toEqual({
      schema: 'conversation.image-result.v1',
      status: 'unsupported',
      classification: type === 'meal and body' ? 'unknown' : type,
      reason: 'image_not_supported_for_conversation',
    })
    expect(h.create).toHaveBeenCalledOnce()
    expect(JSON.stringify(result)).not.toMatch(/bf_percent|weight_kg|raw_response|analysis/)
  })
  it('classifies and analyzes a meal using real provider methods without exposing the raw answer', async () => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name: 'arroz cozido', quantity_g_estimate: 120, confidence: 0.8 }],
        personal_portion_scope: 'single',
        nutrition_label_visible: false,
      }),
    ])
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    expect(
      await h.vision.analyzeConversationImage(image, {
        purposeEnabled: () => true,
        userMessage: 'Comi este prato',
      }),
    ).toEqual({
      schema: 'conversation.image-result.v1',
      status: 'ready',
      classification: 'meal',
      analysis: {
        type: 'meal',
        items: [{ name: 'arroz cozido', quantity_g_estimate: 120, confidence: 0.8 }],
        nutrition_label_visible: false,
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
    expect(h.create.mock.calls[1]?.[0].messages[1].content[1].text).toContain('Comi este prato')
    for (const call of h.create.mock.calls)
      expect(call[1]).toMatchObject({ timeout: 12000, maxRetries: 0 })
  })
  it('keeps label values unknown rather than inventing zero or a consumed portion', async () => {
    const h = fixture([
      'nutrition_label',
      JSON.stringify({
        product_name: 'whey',
        serving_size_g: 30,
        per_serving: { protein_g: null },
        per_100g: {},
        confidence: 0.2,
      }),
    ])
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    expect(result).toMatchObject({
      status: 'ready',
      classification: 'nutrition_label',
      analysis: {
        type: 'nutrition_label',
        serving_size_g: 30,
        per_serving: { kcal: null, protein_g: null, carbs_g: null, fat_g: null },
      },
    })
    expect(result).not.toHaveProperty('consumed_quantity')
    expect(JSON.stringify(result)).not.toContain('raw_response')
    expect(h.create).toHaveBeenCalledTimes(2)
  })
  it('retries the same food analysis once after a provider timeout, without classifying it again', async () => {
    const meal = JSON.stringify({
      items: [{ name: 'manga', quantity_g_estimate: 180, confidence: 0.92 }],
      nutrition_label_visible: false,
    })
    const h = fixture([meal])
    h.create
      .mockResolvedValueOnce({ choices: [{ message: { content: 'meal' } }] })
      .mockRejectedValueOnce(new OpenAI.APIConnectionTimeoutError())
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      classification: 'meal',
      analysis: { items: [{ name: 'manga', quantity_g_estimate: 180 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
    expect(h.create.mock.calls[1]?.[0]).toEqual(h.create.mock.calls[2]?.[0])
    expect(h.create.mock.calls[1]?.[1]).toBe(h.create.mock.calls[2]?.[1])
  })
  it('spends at most one retry across classification and food analysis', async () => {
    const h = fixture([])
    h.create
      .mockRejectedValueOnce(new OpenAI.APIConnectionTimeoutError())
      .mockResolvedValueOnce({ choices: [{ message: { content: 'meal' } }] })
      .mockRejectedValueOnce(new OpenAI.APIConnectionTimeoutError())
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).rejects.toBeInstanceOf(OpenAI.APIConnectionTimeoutError)
    expect(h.create).toHaveBeenCalledTimes(3)
  })
  it.each([
    'null',
    '{"meal_context":"partial","items":',
    '{"items":[false,{"quantity_g_estimate":160}]}',
  ])('recovers once from invalid meal output without accepting partial observations %s', async (invalid) => {
    const corrected = JSON.stringify({
      items: [{ name: 'acarajé', quantity_g_estimate: 160, confidence: 0.9 }],
      personal_portion_scope: 'multiple',
    })
    const h = fixture(['meal', invalid, corrected])

    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      classification: 'meal',
      analysis: { items: [{ name: 'acarajé', confidence: 0 }] },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })
  it('reports a truncated meal response after one recovery without exposing its contents', async () => {
    const h = fixture([])
    const content = JSON.stringify({
      items: [{ name: 'acarajé', quantity_g_estimate: 160, notes: 'synthetic-private-output' }],
    })
    h.create.mockResolvedValueOnce({ choices: [{ message: { content: 'meal' } }] })
    h.create.mockResolvedValue({
      choices: [{ finish_reason: 'length', message: { content } }],
    })

    const error = await h.vision
      .analyzeConversationImage(image, { purposeEnabled: () => true })
      .catch((failure: unknown) => failure)

    expect(conversationImageFailureCategory(error)).toEqual({ category: 'provider_meal_truncated' })
    expect(String(error)).not.toContain('synthetic-private-output')
    expect(h.create).toHaveBeenCalledTimes(3)
  })
  it('retries a service-unavailable vision response on the original photo', async () => {
    const h = fixture([])
    const resolveVision = (content: string) => ({ choices: [{ message: { content } }] })
    h.create
      .mockRejectedValueOnce(new OpenAI.InternalServerError(503, {}, undefined, {}))
      .mockResolvedValueOnce(resolveVision('meal'))
      .mockResolvedValueOnce(
        resolveVision(
          JSON.stringify({
            items: [{ name: 'moqueca de peixe', quantity_g_estimate: 180, confidence: 0.9 }],
          }),
        ),
      )
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({ analysis: { items: [{ name: 'moqueca de peixe' }] } })
    expect(h.create.mock.calls[0]?.[0]).toEqual(h.create.mock.calls[1]?.[0])
    expect(h.create.mock.calls[0]?.[1]).toBe(h.create.mock.calls[1]?.[1])
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('does not repeat a rejected credential request', async () => {
    const h = fixture([])
    h.create.mockRejectedValueOnce(new OpenAI.AuthenticationError(401, {}, undefined, {}))
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).rejects.toBeInstanceOf(OpenAI.AuthenticationError)
    expect(h.create).toHaveBeenCalledOnce()
  })

  it('tells the conversational classifier to exclude illustrations before extraction', async () => {
    const h = fixture(['other'])
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({ status: 'unsupported' })
    expect(h.create.mock.calls[0]?.[0].messages[0].content).toContain('foto de alimentos reais')
    expect(h.create).toHaveBeenCalledOnce()
  })

  it('does not retry a provider timeout after the photo authorization is revoked', async () => {
    let active = true
    const h = fixture([])
    h.create.mockImplementationOnce(async () => {
      active = false
      throw new OpenAI.APIConnectionTimeoutError()
    })
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => active }),
    ).rejects.toThrow('Conversation image purpose unavailable')
    expect(h.create).toHaveBeenCalledOnce()
  })
  it('keeps alternatives in a sauce or filling uncertain even if the provider is confident', async () => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [
          { name: 'peixe ou banana-da-terra', quantity_g_estimate: 180, confidence: 0.95 },
          { name: 'arroz branco cozido', quantity_g_estimate: 100, confidence: 0.92 },
        ],
        personal_portion_scope: 'single',
        nutrition_label_visible: false,
      }),
    ])
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    expect(result).toMatchObject({
      status: 'ready',
      classification: 'meal',
      analysis: {
        items: [
          { name: 'peixe ou banana-da-terra', quantity_g_estimate: 180, confidence: 0 },
          { name: 'arroz branco cozido', quantity_g_estimate: 100, confidence: 0.92 },
        ],
      },
    })
    expect(h.create.mock.calls[1]?.[0].messages[0].content).toContain('recheios e ensopados')
  })
  it.each([
    [
      'banana-da-terra cozida',
      'molho de moqueca com azeite de dendê e leite de coco',
      'peixe cozido ou banana-da-terra cozida',
    ],
    [
      'moqueca de banana-da-terra',
      'arroz branco cozido',
      'moqueca de peixe ou moqueca de banana-da-terra',
    ],
    ['4x mini acarajé', 'camarão seco', '4x acarajé inteiro ou bolinho de acarajé'],
  ])('keeps an uncertain preparation in review without losing its portion (%s)', async (name, companion, expected) => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [
          { name, quantity_g_estimate: 250, confidence: 0.92 },
          { name: companion, quantity_g_estimate: 120, confidence: 0.85 },
        ],
        personal_portion_scope: 'single',
        nutrition_label_visible: false,
      }),
      ...(name.includes('acarajé') ? ['{"relation":"unclear","external_indices":[1]}'] : []),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      analysis: {
        items: [
          { name: expected, quantity_g_estimate: 250, confidence: 0 },
          { name: companion, quantity_g_estimate: 120, confidence: 0.85 },
        ],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(name.includes('acarajé') ? 3 : 2)
  })

  it.each([
    { name: 'banana-da-terra cozida', companion: 'arroz branco cozido' },
    {
      name: 'banana-da-terra cozida',
      companion: 'molho de moqueca',
      caption: 'Comi banana-da-terra com molho de moqueca.',
    },
    { name: 'moqueca de peixe', companion: 'arroz branco cozido' },
    { name: '4x bolinho de acarajé', companion: 'camarão seco' },
    { name: 'acarajé', companion: 'arroz branco cozido' },
  ])('keeps a separate dish or a user-identified food ($name)', async ({
    name,
    companion,
    caption,
  }) => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [
          { name, quantity_g_estimate: 250, confidence: 0.92 },
          { name: companion, quantity_g_estimate: 120, confidence: 0.85 },
        ],
        personal_portion_scope: 'single',
        nutrition_label_visible: false,
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, {
        purposeEnabled: () => true,
        userMessage: caption,
      }),
    ).resolves.toMatchObject({
      status: 'ready',
      analysis: {
        items: [{ name, quantity_g_estimate: 250, confidence: 0.92 }, { name: companion }],
      },
    })
  })

  const splitKibbeh = [
    { name: '3x quibe frito', quantity_g_estimate: 160, confidence: 0.95 },
    { name: 'requeijão cremoso', quantity_g_estimate: 45, confidence: 0.88 },
    { name: 'limão', quantity_g_estimate: 30, confidence: 0.95 },
  ]
  const splitAcaraje = [
    { name: '4x mini acarajé frito', quantity_g_estimate: 180, confidence: 0.95 },
    { name: 'vatapá', quantity_g_estimate: 50, confidence: 0.9 },
    { name: 'caruru', quantity_g_estimate: 50, confidence: 0.88 },
    { name: 'camarão seco frito', quantity_g_estimate: 30, confidence: 0.92 },
    { name: 'vinagrete', quantity_g_estimate: 40, confidence: 0.9 },
  ]
  const mealFrom = (items: unknown[]) =>
    JSON.stringify({ items, personal_portion_scope: 'single', nutrition_label_visible: false })

  it.each([
    undefined,
    'unclear',
    'entire_table',
  ])('keeps an unverified portion in review (%s)', async (scope) => {
    const foods = [{ name: '8x bolinho de acarajé', quantity_g_estimate: 320, confidence: 0.92 }]
    const h = fixture([
      'meal',
      JSON.stringify({
        items: foods,
        nutrition_label_visible: false,
        personal_portion_scope: scope,
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      analysis: {
        meal_context: 'Porção individual a confirmar',
        items: [{ ...foods[0], confidence: 0 }],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('withholds the combined portions when the photograph shows two individual meals', async () => {
    const bothPlates = [
      { name: '8x bolinho de acarajé', quantity_g_estimate: 320, confidence: 0.92 },
      { name: 'vatapá', quantity_g_estimate: 100, confidence: 0.88 },
      { name: 'caruru', quantity_g_estimate: 80, confidence: 0.85 },
      { name: 'camarão seco', quantity_g_estimate: 40, confidence: 0.88 },
      { name: 'vinagrete', quantity_g_estimate: 50, confidence: 0.9 },
    ]
    const h = fixture([
      'meal',
      JSON.stringify({
        items: bothPlates,
        personal_portion_scope: 'multiple',
        nutrition_label_visible: false,
      }),
    ])
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({
      status: 'ready',
      analysis: {
        meal_context: 'Foto com mais de uma porção individual',
        items: bothPlates.map((item) => ({ ...item, confidence: 0 })),
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('keeps a clearly identified shared dish without counting the weight in the pan', async () => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [
          { name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0.92 },
          { name: 'molho de moqueca', quantity_g_estimate: 450, confidence: 0.9 },
        ],
        shared_preparation: { name: 'moqueca de peixe', confidence: 0.92 },
        personal_portion_scope: 'shared',
        nutrition_label_visible: false,
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        meal_context: 'Porção individual não visível no recipiente',
        items: [
          {
            name: 'moqueca de peixe',
            quantity_g_estimate: 0,
            confidence: 0.92,
            notes: 'Porção consumida ainda não informada',
          },
        ],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it.each([
    'shared',
    'unclear',
  ])('preserves the identity of cuscuz in a container with scope %s and withholds its observed weight', async (scope) => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name: 'cuscuz de milho cozido', quantity_g_estimate: 250, confidence: 0.92 }],
        shared_preparation: null,
        personal_portion_scope: scope,
        nutrition_label_visible: false,
      }),
    ])

    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        meal_context: 'Porção individual a confirmar',
        items: [
          {
            name: 'cuscuz de milho cozido',
            quantity_g_estimate: 0,
            confidence: 0.92,
            notes: 'Porção consumida ainda não informada',
          },
        ],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('keeps the portion unverified if the raw list included another unresolved item', async () => {
    const cuscuz = { name: 'cuscuz de milho cozido', quantity_g_estimate: 250, confidence: 0.92 }
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [cuscuz, { quantity_g_estimate: 30 }],
        shared_preparation: null,
        personal_portion_scope: 'unclear',
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        meal_context: 'Porção individual a confirmar',
        items: [{ ...cuscuz, confidence: 0 }],
      },
    })
  })

  it.each([
    ['moqueca de peixe ou moqueca de banana-da-terra', 0.92],
    ['moqueca de peixe', 0.6],
    ['moqueca de peixe', 96],
  ])('keeps uncertain or invalid shared identities out of quantity-only confirmation (%s, %s)', async (name, confidence) => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0.9 }],
        shared_preparation: { name, confidence },
        personal_portion_scope: 'shared',
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        meal_context: 'Porção individual não visível no recipiente',
        items: [{ name: 'peixe cozido', quantity_g_estimate: 600, confidence: 0 }],
      },
    })
  })

  it('keeps the contents of a shared fish stew as observations without counting the whole pan', async () => {
    const pan = [
      { name: 'peixe cozido (moqueca)', quantity_g_estimate: 600, confidence: 0.92 },
      { name: 'molho de moqueca', quantity_g_estimate: 450, confidence: 0.9 },
      { name: 'tomate', quantity_g_estimate: 120, confidence: 0.89 },
    ]
    const h = fixture([
      'meal',
      JSON.stringify({
        items: pan,
        personal_portion_scope: 'shared',
        nutrition_label_visible: false,
      }),
    ])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      analysis: {
        meal_context: 'Porção individual não visível no recipiente',
        items: pan.map((item) => ({ ...item, confidence: 0 })),
      },
    })
    expect(h.create).toHaveBeenCalledTimes(2)
  })

  it('rechecks the split kibbeh from staging and uses one independently estimated stuffed portion', async () => {
    const h = fixture([
      'meal',
      mealFrom(splitKibbeh),
      JSON.stringify({ relation: 'inside', filling: 'requeijao', total_g: 210 }),
    ])
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    expect(result).toMatchObject({
      status: 'ready',
      analysis: {
        items: [
          { name: '3x quibe frito com requeijão', quantity_g_estimate: 210, confidence: 0.88 },
          splitKibbeh[2],
        ],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
    expect(h.create.mock.calls[2]?.[0].messages[1].content[0]).toEqual({
      type: 'image_url',
      image_url: { url: image },
    })
    expect(h.create.mock.calls[2]?.[1]).toMatchObject({ timeout: 7500, maxRetries: 0 })
  })

  it.each([
    undefined,
    '{"relation":"inside","filling":"requeijao","total_g":0}',
    '{"relation":"inside","filling":"unknown","total_g":210}',
    '{"relation":"unclear"}',
  ])('does not auto-count either possibly overlapping item without evidence (%s)', async (review) => {
    const h = fixture(['meal', mealFrom(splitKibbeh), ...(review ? [review] : [])])
    if (!review) {
      h.create.mockResolvedValueOnce({ choices: [{ message: { content: 'meal' } }] })
      h.create.mockResolvedValueOnce({ choices: [{ message: { content: mealFrom(splitKibbeh) } }] })
      h.create.mockRejectedValueOnce(new OpenAI.APIConnectionTimeoutError())
    }
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({
      status: 'ready',
      analysis: {
        items: [
          {
            name: '3x quibe frito com recheio a confirmar',
            quantity_g_estimate: 160,
            confidence: 0,
          },
          { ...splitKibbeh[1], confidence: 0 },
          splitKibbeh[2],
        ],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('preserves two measured items when the reread confirms the requeijão was served separately', async () => {
    const h = fixture(['meal', mealFrom(splitKibbeh), '{"relation":"separate"}'])
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({ analysis: { items: splitKibbeh } })
  })

  it('rechecks the actual acarajé variant without reclassifying or dropping its accompaniments', async () => {
    const h = fixture(['meal', mealFrom(splitAcaraje), '{"relation":"separate"}'])
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({
      status: 'ready',
      analysis: {
        items: [{ ...splitAcaraje[0], name: '4x bolinho de acarajé' }, ...splitAcaraje.slice(1)],
      },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it.each([
    ['{"relation":"combined","external_indices":[4]}', true],
    ['{"relation":"unclear"}', false],
    ['{"relation":"combined","external_indices":[0,4]}', false],
  ])('holds possible acarajé filling and preserves independent sides (%s)', async (reread, hasExternalSide) => {
    const rice = { name: 'arroz branco cozido', quantity_g_estimate: 85, confidence: 0.95 }
    const h = fixture(['meal', mealFrom([...splitAcaraje, rice]), reread])
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        items: [
          { name: '4x acarajé inteiro ou bolinho de acarajé', confidence: 0 },
          { ...splitAcaraje[1], confidence: 0 },
          { ...splitAcaraje[2], confidence: 0 },
          { ...splitAcaraje[3], confidence: 0 },
          { ...splitAcaraje[4], confidence: hasExternalSide ? 0.9 : 0 },
          rice,
        ],
      },
    })
  })

  it('discards a reread if photo authorization was revoked during the additional request', async () => {
    let active = true
    const h = fixture([])
    h.create.mockResolvedValueOnce({ choices: [{ message: { content: 'meal' } }] })
    h.create.mockResolvedValueOnce({ choices: [{ message: { content: mealFrom(splitKibbeh) } }] })
    h.create.mockImplementationOnce(async () => {
      active = false
      return { choices: [{ message: { content: '{"relation":"separate"}' } }] }
    })
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => active }),
    ).rejects.toThrow('Conversation image purpose unavailable')
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it('reserves space for a visible label on Gemini 3.8 without changing the meal analysis', async () => {
    const h = fixture(
      [
        'meal',
        JSON.stringify({
          items: [{ name: 'banana', quantity_g_estimate: 125, confidence: 0.9 }],
        }),
      ],
      'google/gemini-3.8-flash',
    )
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      status: 'ready',
      analysis: { type: 'meal', items: [{ name: 'banana', quantity_g_estimate: 125 }] },
    })
    expect(h.create.mock.calls[0]?.[0]).toMatchObject({
      max_tokens: 512,
      reasoning: { effort: 'minimal', exclude: true },
    })
    expect(h.create.mock.calls[1]?.[0]).not.toHaveProperty('reasoning')
  })
  it('asks the meal model to inspect partially covered ingredients only for conversation photos', async () => {
    const meal = JSON.stringify({
      items: [
        { name: 'presunto cozido fatiado', quantity_g_estimate: 15, confidence: 0.8 },
        { name: 'queijo', quantity_g_estimate: 20, confidence: 0.7 },
      ],
      nutrition_label_visible: false,
    })
    const h = fixture(['meal', meal, meal])
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    await h.vision.analyzeMeal(image)

    const conversationRequest = h.create.mock.calls[1]?.[0]
    const regularRequest = h.create.mock.calls[2]?.[0]
    expect(conversationRequest.messages[0].content).toContain('bordas e camadas visíveis')
    expect(conversationRequest.messages[0].content).toContain(
      'não presuma ingredientes pela receita',
    )
    expect(conversationRequest.temperature).toBe(0)
    expect(regularRequest.messages[0].content).not.toContain('bordas e camadas visíveis')
    expect(regularRequest.temperature).toBe(0.2)
    expect(result).toMatchObject({
      status: 'ready',
      analysis: { items: [{ name: 'presunto cozido fatiado' }, { name: 'queijo' }] },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
  })

  it.each([
    'batata frita tipo chips',
    'Batatas fritas estilo chips',
    'batata frita chips',
  ])('uses the plated preparation for the ambiguous visual description %s', async (name) => {
    const meal = JSON.stringify({
      items: [{ name, quantity_g_estimate: 80, confidence: 0.87 }],
      personal_portion_scope: 'single',
      nutrition_label_visible: false,
    })
    const h = fixture(['meal', meal, meal])

    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).resolves.toMatchObject({
      analysis: {
        items: [{ name: 'batata frita em rodelas', quantity_g_estimate: 80, confidence: 0.87 }],
      },
    })
    expect((await h.vision.analyzeMeal(image)).items[0]?.name).toBe(name)
  })

  it.each([
    { name: 'batata frita tipo chips industrializada', caption: undefined },
    { name: 'batata frita tipo chips', caption: 'São chips industrializados da embalagem.' },
    { name: 'batata doce frita tipo chips', caption: undefined },
    { name: 'batata frita em rodelas', caption: undefined },
  ])('preserves differentiated or explicitly described foods $name', async ({ name, caption }) => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name, quantity_g_estimate: 80, confidence: 0.87 }],
        personal_portion_scope: 'single',
        nutrition_label_visible: false,
      }),
    ])

    await expect(
      h.vision.analyzeConversationImage(image, {
        purposeEnabled: () => true,
        userMessage: caption,
      }),
    ).resolves.toMatchObject({
      analysis: { items: [{ name, quantity_g_estimate: 80, confidence: 0.87 }] },
    })
  })

  it('treats an empty truncated classification as a reading failure', async () => {
    const h = fixture([])
    h.create.mockResolvedValueOnce({
      choices: [{ finish_reason: 'length', message: { content: '' } }],
    })
    await expect(
      h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).rejects.toThrow('Conversation image classification incomplete')
    expect(h.create).toHaveBeenCalledOnce()
  })
  it('identifies equipment without inventing a performed workout or energy estimate', async () => {
    const h = fixture([
      'equipment',
      JSON.stringify({ equipment: ['halteres'], location: 'casa', confidence: 0.9 }),
    ])
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    expect(result).toMatchObject({
      status: 'ready',
      classification: 'equipment',
      analysis: { type: 'equipment', equipment: ['halteres'] },
    })
    expect(JSON.stringify(result)).not.toMatch(/duration|estimated_kcal|performed|raw_response/)
    expect(h.create).toHaveBeenCalledTimes(2)
  })
  it('preserves a readable label alongside the meal within a maximum of three calls', async () => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name: 'iogurte', quantity_g_estimate: 150, confidence: 0.9 }],
        nutrition_label_visible: true,
      }),
      JSON.stringify({
        product_name: 'iogurte',
        serving_size_g: 150,
        per_serving: { kcal: 100, protein_g: 10, carbs_g: 12, fat_g: 2 },
        per_100g: {},
        confidence: 0.9,
      }),
    ])
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    expect(
      await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true }),
    ).toMatchObject({
      status: 'ready',
      analysis: {
        nutrition_label_visible: true,
        nutrition_label: { product_name: 'iogurte', per_serving: { protein_g: 10 } },
      },
    })
    expect(h.create).toHaveBeenCalledTimes(3)
    for (const call of h.create.mock.calls)
      expect(call[1]).toMatchObject({ timeout: 12000, maxRetries: 0 })
  })
  it('redacts a failed label error and preserves the actual meal observations', async () => {
    const h = fixture([
      'meal',
      JSON.stringify({
        items: [{ name: 'leite', quantity_g_estimate: 200, confidence: 0.8 }],
        nutrition_label_visible: true,
      }),
    ])
    h.create
      .mockImplementationOnce(async () => ({ choices: [{ message: { content: 'meal' } }] }))
      .mockImplementationOnce(async () => ({
        choices: [
          {
            message: {
              content: JSON.stringify({
                items: [{ name: 'leite', quantity_g_estimate: 200, confidence: 0.8 }],
                nutrition_label_visible: true,
              }),
            },
          },
        ],
      }))
      .mockRejectedValueOnce(new Error('SENSITIVE_PROVIDER_ERROR_NOT_FOR_THE_PATIENT'))
    expect(typeof h.vision.analyzeConversationImage).toBe('function')
    const result = await h.vision.analyzeConversationImage(image, { purposeEnabled: () => true })
    expect(result).toMatchObject({
      status: 'ready',
      analysis: { nutrition_label_error: 'nutrition_label_unreadable', items: [{ name: 'leite' }] },
    })
    expect(JSON.stringify(result)).not.toContain('SENSITIVE_PROVIDER_ERROR')
    expect(h.create).toHaveBeenCalledTimes(3)
  })
})
