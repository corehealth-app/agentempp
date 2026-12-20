import { expect, it, vi } from 'vitest'

// A direct media transport must load the processing algorithm without creating
// an Inngest client, registering jobs or composing legacy message/clinical IO.
vi.mock('../client.js', () => {
  throw new Error('Scheduler runtime loaded by private media processing')
})

it('can inspect an unavailable source without loading the scheduler or calling any IO', async () => {
  const { processPrivateConversationMedia } = await import(
    './private-conversation-media-processing.js'
  )
  const storage = { download: vi.fn() }
  const providers = { analyzeImage: vi.fn(), transcribeAudio: vi.fn() }
  const findOwned = vi.fn(),
    completeProcessing = vi.fn(),
    failProcessing = vi.fn()
  await expect(
    processPrivateConversationMedia(
      {
        catalog: {
          claimProcessing: vi.fn().mockResolvedValue({
            schema: 'conversation.media-processing-claim.v2',
            action: 'unavailable',
          }),
          findOwned,
          completeProcessing,
          failProcessing,
        },
        storage,
        providers,
        now: () => new Date('2026-11-18T03:00:00Z'),
      },
      {
        userId: 'c3672000-0000-4000-8000-000000000001',
        assetId: 'c3672000-0000-4000-8000-000000000002',
        requestId: 'a'.repeat(64),
      },
    ),
  ).resolves.toEqual({ status: 'skipped' })
  for (const operation of [
    storage.download,
    providers.analyzeImage,
    providers.transcribeAudio,
    findOwned,
    completeProcessing,
    failProcessing,
  ])
    expect(operation).not.toHaveBeenCalled()
})

it('composes the existing private provider ports without a scheduler and enforces live revocation', async () => {
  const { createPrivateMediaProcessingDependencies } = await import(
    '../lib/private-conversation-media-dependencies.js'
  )
  const { createClient } = await import('@supabase/supabase-js')
  const client = createClient('https://xitugspwfxkcluxvrdeg.supabase.co', 'synthetic-key')
  const env = {
    SUPABASE_URL: 'https://xitugspwfxkcluxvrdeg.supabase.co',
    INNGEST_FUNCTION_SET: 'media-conversation-staging',
    MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED: 'true',
  }
  const deps = createPrivateMediaProcessingDependencies(client, env)
  expect(Number.isFinite(deps.now().getTime())).toBe(true)
  env.MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED = 'false'
  expect(() => deps.now()).toThrow('Private media')
})

it.each([
  [[], 'google/gemini-3.8-flash'],
  [[{ key: 'vision.model', value: 'google/gemini-2.5-flash' }], 'google/gemini-3.8-flash'],
  [[{ key: 'vision.model', value: 'anthropic/claude-sonnet-4.6' }], 'anthropic/claude-sonnet-4.6'],
] as const)('uses a reachable model for private Flow photos (%j)', async (rows, expectedModel) => {
  const { createPrivateMediaProcessingDependencies } = await import(
    '../lib/private-conversation-media-dependencies.js'
  )
  const { resetRuntimeConfigCaches } = await import('../lib/runtime-config.js')
  const { createClient } = await import('@supabase/supabase-js')
  resetRuntimeConfigCaches()
  const providerFetch = vi
    .fn<typeof fetch>()
    .mockImplementation(async () => Response.json({ choices: [{ message: { content: 'other' } }] }))
  const client = createClient('https://xitugspwfxkcluxvrdeg.supabase.co', 'synthetic-key', {
    global: {
      fetch: async (url) => Response.json(String(url).includes('/global_config?') ? rows : []),
    },
  })
  const deps = createPrivateMediaProcessingDependencies(
    client,
    {
      SUPABASE_URL: 'https://xitugspwfxkcluxvrdeg.supabase.co',
      INNGEST_FUNCTION_SET: 'media-conversation-staging',
      MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED: 'true',
      MOBILE_CONVERSATION_PHOTOS_ENABLED: 'true',
      OPENROUTER_API_KEY: 'synthetic-key',
    },
    { providerFetch },
  )
  await expect(
    deps.providers.analyzeImage({
      bytes: new Uint8Array([255, 216, 255, 224]),
      mimeType: 'image/jpeg',
      contextText: null,
    }),
  ).resolves.toMatchObject({ status: 'unsupported', classification: 'other' })
  expect(providerFetch).toHaveBeenCalledOnce()
  const [url, options] = providerFetch.mock.calls[0] ?? []
  expect(String(url)).toBe('https://openrouter.ai/api/v1/chat/completions')
  expect(JSON.parse(String(options?.body))).toMatchObject({ model: expectedModel })
})

type FetchBody = Record<string, unknown> & { model: string; messages: Array<{ content: unknown }> }

const MEAL_JSON = (name: string, grams: number) =>
  JSON.stringify({
    items: [{ name, quantity_g_estimate: grams, confidence: 0.9 }],
    meal_context: 'almoço',
    nutrition_label_visible: false,
  })

/** Fake OpenRouter: classifier → 'meal'; meal reading → per-model JSON/failure. */
function fakeProvider(byModel: Record<string, string | Error> = {}) {
  const requests: FetchBody[] = []
  const fetchFn = vi.fn<typeof fetch>().mockImplementation(async (_url, options) => {
    const body = JSON.parse(String(options?.body)) as FetchBody
    requests.push(body)
    const isClassifier = !('response_format' in body) && Number(body.max_tokens) <= 512
    if (isClassifier) return Response.json({ choices: [{ message: { content: 'meal' } }] })
    const planned = byModel[body.model] ?? MEAL_JSON('arroz branco', 150)
    if (planned instanceof Error) throw planned
    return Response.json({ choices: [{ message: { content: planned } }] })
  })
  return { requests, fetchFn }
}

async function runObservedWorker(extraEnv: Record<string, string>, providerFetch: typeof fetch) {
  const { createPrivateMediaProcessingDependencies } = await import(
    '../lib/private-conversation-media-dependencies.js'
  )
  const { resetRuntimeConfigCaches } = await import('../lib/runtime-config.js')
  const { flushVisionObservabilityWrites } = await import('@mpp/providers')
  const { createClient } = await import('@supabase/supabase-js')
  resetRuntimeConfigCaches()
  const rows: Array<Record<string, any>> = []
  const client = createClient('https://xitugspwfxkcluxvrdeg.supabase.co', 'synthetic-key', {
    global: {
      fetch: async (url, init) => {
        if (String(url).includes('/vision_readings') && init?.method === 'POST') {
          rows.push(JSON.parse(String(init.body)))
          return new Response(null, { status: 201 })
        }
        return Response.json([])
      },
    },
  })
  const deps = createPrivateMediaProcessingDependencies(
    client,
    {
      SUPABASE_URL: 'https://xitugspwfxkcluxvrdeg.supabase.co',
      INNGEST_FUNCTION_SET: 'media-conversation-staging',
      MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED: 'true',
      MOBILE_CONVERSATION_PHOTOS_ENABLED: 'true',
      OPENROUTER_API_KEY: 'synthetic-key',
      VISION_OBSERVABILITY_ENABLED: 'true',
      ...extraEnv,
    },
    { providerFetch },
  )
  const result = await deps.providers.analyzeImage({
    bytes: new Uint8Array([255, 216, 255, 224]),
    mimeType: 'image/jpeg',
    contextText: null,
    observation: {
      assetId: 'c3672000-0000-4000-8000-000000000002',
      userId: 'c3672000-0000-4000-8000-000000000001',
    },
  } as never)
  await flushVisionObservabilityWrites(2000)
  return { result, rows }
}

const DUAL_ENV = { VISION_DUAL_READ: 'true', VISION_SECOND_READER_MODEL: 'openai/gpt-5-mini' }

it('sem chaves o worker chama a leitura como hoje', async () => {
  const { GeminiVision } = await import('@mpp/providers')
  const worker = fakeProvider()
  const { result, rows } = await runObservedWorker({}, worker.fetchFn)
  // Pre-Task-5 behaviour: one GeminiVision, built from the same config, called directly.
  const legacy = fakeProvider()
  const direct = await new GeminiVision({
    fetch: legacy.fetchFn,
    apiKey: 'synthetic-key',
    model: 'google/gemini-3.8-flash',
  }).analyzeConversationImage('data:image/jpeg;base64,/9j/4A==', {
    purposeEnabled: () => true,
  })
  expect(result).toEqual(direct)
  expect(result).toMatchObject({ status: 'ready' })
  // Request bodies are identical to the direct (pre-Task-5) call: prompts,
  // response_format, sampling, models.
  expect(worker.requests).toEqual(legacy.requests)
  expect(worker.requests.map((r) => r.model)).toEqual(
    Array(worker.requests.length).fill('google/gemini-3.8-flash'),
  )
  expect(worker.requests.length).toBeGreaterThanOrEqual(2)
  // No canonical-names appendix and no second model on the default path.
  const wire = JSON.stringify(worker.requests)
  expect(wire).not.toContain('Use exatamente estes nomes')
  expect(wire).not.toContain('Exemplo de resposta')
  // The default path still records the trace: single reading, flags all off.
  expect(rows).toHaveLength(1)
  expect(rows[0]?.versions.interpretation).toMatchObject({
    level_flags: {
      strictContract: false,
      canonicalNames: false,
      gramsRange: false,
      dualRead: null,
    },
    readings: [{ model: 'google/gemini-3.8-flash' }],
    adjustments: [],
    agreement: [],
    secondary_error: null,
    judge_used: false,
  })
})

it('com VISION_DUAL_READ e modelo secundário há duas leituras', async () => {
  const worker = fakeProvider({
    'google/gemini-3.8-flash': MEAL_JSON('arroz branco', 150),
    'openai/gpt-5-mini': MEAL_JSON('arroz branco', 160),
  })
  const { result, rows } = await runObservedWorker(DUAL_ENV, worker.fetchFn)
  expect(result).toMatchObject({ status: 'ready' })
  expect(new Set(worker.requests.map((r) => r.model))).toEqual(
    new Set(['google/gemini-3.8-flash', 'openai/gpt-5-mini']),
  )
  const trace = rows[0]?.versions.interpretation
  expect(trace.level_flags.dualRead).toMatchObject({ secondModel: 'openai/gpt-5-mini' })
  expect(trace.readings.map((r: { model: string }) => r.model).sort()).toEqual([
    'google/gemini-3.8-flash',
    'openai/gpt-5-mini',
  ])
  expect(trace.secondary_error).toBeNull()
  expect(trace.agreement).toEqual([{ name: 'arroz branco', status: expect.any(String) }])
})

it('se o modelo secundário falha, a leitura primária segue intacta e o rastro registra o erro', async () => {
  const baseline = await runObservedWorker({}, fakeProvider().fetchFn)
  const worker = fakeProvider({ 'openai/gpt-5-mini': new Error('boom') })
  const { result, rows } = await runObservedWorker(DUAL_ENV, worker.fetchFn)
  expect(result).toEqual(baseline.result)
  const trace = rows[0]?.versions.interpretation
  expect(trace.secondary_error).toEqual(expect.any(String))
  expect(trace.secondary_error).not.toBe('')
  expect(trace.readings.map((r: { model: string }) => r.model)).toEqual(['google/gemini-3.8-flash'])
})
