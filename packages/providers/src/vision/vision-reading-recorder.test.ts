import { describe, expect, it, vi } from 'vitest'
import { GeminiVision } from './gemini.js'
import {
  buildVisionReadingRow,
  createVisionCallRecorder,
  flushVisionObservabilityWrites,
  imageDimensions,
  scheduleVisionObservabilityWrite,
  sha256Hex,
} from './vision-reading-recorder.js'

const mealAnswer = JSON.stringify({
  items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }],
  nutrition_label_visible: false,
})

/** OpenRouter sintético: classificação e depois a refeição. */
function openRouterFetch() {
  const answers = ['meal', mealAnswer]
  let n = 0
  return vi.fn(async (_url: unknown, _init?: RequestInit) => {
    const content = answers[n] ?? 'unexpected'
    n += 1
    return new Response(
      JSON.stringify({
        id: `gen-synthetic-${n}`,
        model: 'google/gemini-3.8-flash',
        provider: 'Google Vertex',
        choices: [{ index: 0, finish_reason: 'stop', message: { role: 'assistant', content } }],
        usage: { prompt_tokens: 1200 + n, completion_tokens: 40 + n, cost: 0.0025 },
      }),
      { status: 200, headers: { 'content-type': 'application/json' } },
    )
  })
}

const jpeg = new Uint8Array([
  0xff, 0xd8, 0xff, 0xe0, 0x00, 0x04, 0x00, 0x00, 0xff, 0xc0, 0x00, 0x11, 0x08, 0x02, 0xd0, 0x04,
  0x00, 0x03, 0x01, 0x22, 0x00,
])
const image = `data:image/jpeg;base64,${Buffer.from(jpeg).toString('base64')}`

async function read(fetchImpl: typeof fetch, caption?: string) {
  const vision = new GeminiVision({
    apiKey: 'synthetic-vision-key',
    model: 'google/gemini-3.8-flash',
    fetch: fetchImpl,
  })
  return vision.analyzeConversationImage(image, {
    purposeEnabled: () => true,
    ...(caption ? { userMessage: caption } : {}),
  })
}

describe('vision_reading.v1 recorder', () => {
  it('returns exactly the same reading with and without the recorder', async () => {
    const plain = await read(openRouterFetch() as unknown as typeof fetch)
    const base = openRouterFetch()
    const recorder = createVisionCallRecorder(base as unknown as typeof fetch)
    const observed = await read(recorder.fetch)
    expect(observed).toEqual(plain)
    // A requisição enviada é a mesma, sem cópia nem alteração.
    expect(base).toHaveBeenCalledTimes(2)
  })

  it('captures model, provider, generation id, parameters and the raw answer per call', async () => {
    const recorder = createVisionCallRecorder(openRouterFetch() as unknown as typeof fetch)
    await read(recorder.fetch, 'uma maçã do Roberto')
    const calls = await recorder.calls()
    expect(calls.map((c) => c.stage)).toEqual(['classify', 'meal'])
    const meal = calls[1]
    expect(meal).toMatchObject({
      generation_id: 'gen-synthetic-2',
      model_effective: 'google/gemini-3.8-flash',
      provider_upstream: 'Google Vertex',
      http_status: 200,
      tokens_in: 1202,
      tokens_out: 42,
      cost_usd: 0.0025,
      finish_reason: 'stop',
      request: {
        model: 'google/gemini-3.8-flash',
        temperature: 0,
        max_tokens: 2048,
        response_format: 'json_object',
        image_count: 1,
      },
    })
    expect(meal?.request.system_prompt).toEqual(expect.any(String))
    expect(meal?.request.system_prompt_sha256).toBe(sha256Hex(meal?.request.system_prompt ?? ''))
    expect(
      (meal?.response_body as { choices: { message: { content: string } }[] }).choices[0],
    ).toMatchObject({ message: { content: mealAnswer } })
    // Nem a imagem nem a legenda (possível dado pessoal) entram no registro.
    const serialized = JSON.stringify(calls)
    expect(serialized).not.toContain('base64')
    expect(serialized).not.toContain('Roberto')
  })

  it('builds the event row with hashes, normalized items and the main call', async () => {
    const recorder = createVisionCallRecorder(openRouterFetch() as unknown as typeof fetch)
    const result = await read(recorder.fetch, 'uma maçã')
    const row = buildVisionReadingRow(
      {
        readingId: '00000000-0000-4000-8000-000000000001',
        channel: 'qa',
        attachmentId: '00000000-0000-4000-8000-000000000002',
        userId: '00000000-0000-4000-8000-000000000003',
        imageBytes: jpeg,
        imageMime: 'image/jpeg',
        caption: 'uma maçã',
        catalogVersion: 'catalog-r1',
        versions: { freeze_label: 'bateria-1' },
        calls: await recorder.calls(),
        result,
      },
      { userHashSalt: 'test-salt', now: new Date('2026-12-08T12:00:00Z') },
    )
    expect(row).toMatchObject({
      schema: 'vision_reading.v1',
      channel: 'qa',
      image_sha256: sha256Hex(jpeg),
      image_bytes: jpeg.byteLength,
      image_w: 1024,
      image_h: 720,
      caption_present: true,
      caption_hash: sha256Hex('uma maçã'),
      catalog_version: 'catalog-r1',
      model_requested: 'google/gemini-3.8-flash',
      model_effective: 'google/gemini-3.8-flash',
      provider_upstream: 'Google Vertex',
      openrouter_generation_id: 'gen-synthetic-2',
      temperature: 0,
      fallback_used: false,
      retries: 0,
      classification: 'meal',
      result_status: 'ready',
      cost_usd: 0.005,
    })
    // Itens como o pipeline normalizou (o bruto continua em vision_raw_json).
    const normalized = (result as { analysis: { items: { confidence: number }[] } }).analysis
      .items[0]
    expect(row.items).toEqual([
      { label: 'maçã', label_confidence: normalized?.confidence, grams_estimated: 150 },
    ])
    expect(row.user_hash).toMatch(/^[a-f0-9]{64}$/)
    expect(row.user_hash).not.toContain('00000000')
    expect(row.prompt_version).toMatch(/^[a-f0-9]{64}$/)
    expect(row.vision_raw_json).toMatchObject({ id: 'gen-synthetic-2' })
  })

  it('records a failed provider call and still rethrows the original error', async () => {
    const failing = vi.fn(async () => {
      throw new TypeError('network down')
    })
    const recorder = createVisionCallRecorder(failing as unknown as typeof fetch)
    await expect(
      recorder.fetch('https://openrouter.ai/api/v1/chat/completions', {
        method: 'POST',
        body: JSON.stringify({ model: 'm', messages: [] }),
      }),
    ).rejects.toThrow('network down')
    const [call] = await recorder.calls()
    expect(call).toMatchObject({ http_status: null, error: 'TypeError' })
  })

  it('passes non-completion requests through untouched and unrecorded', async () => {
    const base = vi.fn(async () => new Response('ok'))
    const recorder = createVisionCallRecorder(base as unknown as typeof fetch)
    await recorder.fetch('https://openrouter.ai/api/v1/models')
    expect(base).toHaveBeenCalledOnce()
    expect(await recorder.calls()).toEqual([])
  })

  it('reads JPEG and PNG dimensions and ignores unknown formats', () => {
    expect(imageDimensions(jpeg)).toEqual({ width: 1024, height: 720 })
    const png = new Uint8Array(24)
    png.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
    new DataView(png.buffer).setUint32(16, 640)
    new DataView(png.buffer).setUint32(20, 480)
    expect(imageDimensions(png)).toEqual({ width: 640, height: 480 })
    expect(imageDimensions(new Uint8Array([1, 2, 3]))).toBeNull()
  })

  it('never throws from a failed background write and flush is bounded', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    scheduleVisionObservabilityWrite('test', async () => {
      throw new Error('db down')
    })
    scheduleVisionObservabilityWrite('slow', () => new Promise(() => {}))
    const started = Date.now()
    await flushVisionObservabilityWrites(50)
    expect(Date.now() - started).toBeLessThan(1000)
    expect(warn).toHaveBeenCalledWith('[vision-observability] write failed', {
      label: 'test',
      error: 'Error',
    })
    warn.mockRestore()
  })
})
