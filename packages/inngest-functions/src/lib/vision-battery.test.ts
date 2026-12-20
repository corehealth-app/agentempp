import { beforeEach, describe, expect, it, vi } from 'vitest'
import { resetRuntimeConfigCaches } from './runtime-config.js'
import { BATTERY_SECOND_MODELS, handleBatteryRequest, runBatteryReading } from './vision-battery.js'

const TOKEN = 'battery-token-synthetic'
const previewEnv = { VERCEL_ENV: 'preview', VISION_BATTERY_TOKEN: TOKEN }
const IMAGE = Buffer.from([255, 216, 255, 224]).toString('base64')

const catalogue = [
  {
    id: 379,
    name_pt: 'Maçã, Fuji, com casca, crua',
    category: 'frutas',
    similarity: 0.6,
    country_code: 'BR',
    kcal_per_100g: 55.52,
    protein_g: 0.3,
    carbs_g: 15,
    fat_g: 0,
    fiber_g: 1.3,
  },
]

/** Fake Supabase: reads answer, every write is recorded and rejected. */
function fakeClient() {
  const writes: string[] = []
  const chain = () => {
    const q = Promise.resolve({ data: [], error: null }) as Promise<unknown> &
      Record<string, unknown>
    for (const m of [
      'select',
      'eq',
      'or',
      'neq',
      'order',
      'limit',
      'in',
      'gt',
      'gte',
      'ilike',
      'like',
    ])
      q[m] = () => q
    q.maybeSingle = async () => ({ data: null, error: null })
    for (const m of ['insert', 'update', 'upsert']) {
      q[m] = () => {
        writes.push(m)
        return Promise.reject(new Error(`write rejected: ${m}`))
      }
    }
    return q
  }
  const client = {
    rpc: async () => ({ data: structuredClone(catalogue), error: null }),
    from: () => chain(),
  }
  return { client: client as never, writes }
}

type FetchBody = Record<string, unknown> & { model: string }
function fakeProvider() {
  const requests: FetchBody[] = []
  const fetchFn = vi.fn<typeof fetch>().mockImplementation(async (_url, options) => {
    const body = JSON.parse(String(options?.body)) as FetchBody
    requests.push(body)
    const isClassifier = !('response_format' in body) && Number(body.max_tokens) <= 512
    const content = isClassifier
      ? 'meal'
      : JSON.stringify({
          items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.9 }],
          meal_context: 'almoço',
          nutrition_label_visible: false,
        })
    return Response.json({ choices: [{ message: { content } }] })
  })
  return { requests, fetchFn }
}

const body = (extra: Record<string, unknown> = {}) => ({
  image_base64: IMAGE,
  mime: 'image/jpeg',
  level: '0',
  repeat: 2,
  photo_file: 'arroz.jpg',
  ...extra,
})

function request(payload: unknown, headers: Record<string, string> = {}) {
  return new Request('https://preview.example/api/internal/vision-battery', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: JSON.stringify(payload),
  })
}

function setup(env: Record<string, string | undefined> = previewEnv) {
  const { client, writes } = fakeClient()
  const provider = fakeProvider()
  const createDeps = vi.fn(() => ({
    client,
    calcClient: client,
    fetch: provider.fetchFn,
  }))
  const handle = (req: Request) =>
    handleBatteryRequest(req, { env: { OPENROUTER_API_KEY: 'synthetic', ...env }, createDeps })
  return { handle, provider, createDeps, writes, client }
}

beforeEach(() => resetRuntimeConfigCaches())

describe('battery gate', () => {
  it.each([
    ['fora de preview', { VERCEL_ENV: 'production', VISION_BATTERY_TOKEN: TOKEN }, TOKEN],
    ['sem VERCEL_ENV', { VISION_BATTERY_TOKEN: TOKEN }, TOKEN],
    ['sem código configurado', { VERCEL_ENV: 'preview' }, 'qualquer'],
    ['com código configurado vazio', { VERCEL_ENV: 'preview', VISION_BATTERY_TOKEN: '' }, ''],
    ['com código errado', previewEnv, `${TOKEN}x`],
    ['com código de outro tamanho', previewEnv, 'x'],
  ])('404 %s, sem criar cliente nem chamar o provedor', async (_name, env, sent) => {
    const t = setup(env)
    const res = await t.handle(request(body(), { 'x-vision-battery-token': sent }))
    expect(res.status).toBe(404)
    expect(await res.text()).toBe('')
    expect(t.createDeps).not.toHaveBeenCalled()
    expect(t.provider.fetchFn).not.toHaveBeenCalled()
  })

  it('404 sem o cabeçalho, mesmo com corpo inválido (o código vem antes de ler o corpo)', async () => {
    const t = setup()
    const res = await t.handle(
      new Request('https://preview.example/x', { method: 'POST', body: 'not json' }),
    )
    expect(res.status).toBe(404)
    expect(t.createDeps).not.toHaveBeenCalled()
  })

  it('400 com nível inválido, depois do código', async () => {
    const t = setup()
    const res = await t.handle(request(body({ level: '9' }), { 'x-vision-battery-token': TOKEN }))
    expect(res.status).toBe(400)
    expect(t.provider.fetchFn).not.toHaveBeenCalled()
  })

  it('400 num nível de leitura dupla sem modelo secundário', async () => {
    const t = setup()
    const res = await t.handle(request(body({ level: '4a' }), { 'x-vision-battery-token': TOKEN }))
    expect(res.status).toBe(400)
    expect(t.provider.fetchFn).not.toHaveBeenCalled()
  })

  it.each([
    '',
    '   ',
    5,
    null,
    'vendor/second-model',
    'openai/gpt-4o',
  ])('400 nos níveis de leitura dupla com second_model %j', async (second) => {
    const t = setup()
    for (const level of ['4a', '4b', '5']) {
      const res = await t.handle(
        request(body({ level, second_model: second }), { 'x-vision-battery-token': TOKEN }),
      )
      expect(res.status).toBe(400)
    }
    expect(t.provider.fetchFn).not.toHaveBeenCalled()
  })

  it('aceita só os dois candidatos a segundo modelo da spec', async () => {
    expect(BATTERY_SECOND_MODELS).toEqual(['anthropic/claude-sonnet-5.5', 'openai/gpt-6.2-sol'])
  })

  it('500 registra a causa sem o código de acesso', async () => {
    const t = setup({ ...previewEnv, OPENROUTER_API_KEY: '' })
    const spy = vi.spyOn(console, 'error').mockImplementation(() => {})
    const res = await t.handle(request(body(), { 'x-vision-battery-token': TOKEN }))
    expect(res.status).toBe(500)
    const logged = JSON.stringify(spy.mock.calls)
    expect(logged).toContain('OPENROUTER_API_KEY')
    expect(logged).not.toContain(TOKEN)
    spy.mockRestore()
  })

  it('200 com o código certo devolve a linha com outcomes e repeat/photo_file nos versions', async () => {
    const t = setup()
    const res = await t.handle(request(body(), { 'x-vision-battery-token': TOKEN }))
    expect(res.status).toBe(200)
    const row = (await res.json()) as Record<string, any>
    expect(row.schema).toBe('vision_reading.v1')
    expect(row.channel).toBe('qa')
    expect(row.versions).toMatchObject({ level: '0', repeat: 2, photo_file: 'arroz.jpg' })
    expect(row.outcomes).toHaveLength(1)
    expect(t.writes).toEqual([])
  })
})

describe('battery OpenRouter key', () => {
  const keys = {
    OPENROUTER_API_KEY: 'default-key-synthetic',
    PERFORME_OPENROUTER_QA_RC_KEY: 'qa-key-synthetic',
  }
  const auth = (t: ReturnType<typeof setup>) =>
    t.provider.fetchFn.mock.calls.map(([, init]) => new Headers(init?.headers).get('authorization'))
  const send = (t: ReturnType<typeof setup>, extra: Record<string, unknown> = {}) =>
    t.handle(request(body(extra), { 'x-vision-battery-token': TOKEN }))

  it("'qa' usa a chave de QA em todas as chamadas", async () => {
    const t = setup({ ...previewEnv, ...keys, VISION_BATTERY_OPENROUTER_KEY: 'qa' })
    const res = await send(t, { level: '4a', second_model: 'anthropic/claude-sonnet-5.5' })
    expect(res.status).toBe(200)
    expect(((await res.json()) as any).versions.battery_key).toBe('qa')
    expect(auth(t).length).toBeGreaterThan(2)
    expect(new Set(auth(t))).toEqual(new Set(['Bearer qa-key-synthetic']))
  })

  it('padrão usa OPENROUTER_API_KEY', async () => {
    for (const value of [undefined, 'other']) {
      const t = setup({ ...previewEnv, ...keys, VISION_BATTERY_OPENROUTER_KEY: value })
      const res = await send(t)
      expect(((await res.json()) as any).versions.battery_key).toBe('default')
      expect(new Set(auth(t))).toEqual(new Set(['Bearer default-key-synthetic']))
    }
  })

  it("'qa' sem a chave dá 500, sem chamar o provedor, e o log não traz chave", async () => {
    for (const qa of [undefined, '']) {
      const t = setup({
        ...previewEnv,
        ...keys,
        PERFORME_OPENROUTER_QA_RC_KEY: qa,
        VISION_BATTERY_OPENROUTER_KEY: 'qa',
      })
      const spy = vi.spyOn(console, 'error').mockImplementation(() => {})
      const res = await send(t)
      expect(res.status).toBe(500)
      expect(t.provider.fetchFn).not.toHaveBeenCalled()
      const logged = JSON.stringify(spy.mock.calls)
      expect(logged).toContain('PERFORME_OPENROUTER_QA_RC_KEY')
      expect(logged).not.toContain('default-key-synthetic')
      expect(logged).not.toContain('qa-key-synthetic')
      spy.mockRestore()
    }
  })
})

describe('runBatteryReading', () => {
  async function run(input: Record<string, unknown>) {
    const t = setup()
    const row = await runBatteryReading(input as never, {
      env: { OPENROUTER_API_KEY: 'synthetic' },
      client: t.client,
      calcClient: t.client,
      fetch: t.provider.fetchFn,
    })
    return { row: row as Record<string, any>, ...t }
  }

  it('nível 0 lê como o worker sem chaves', async () => {
    const { row, provider, writes } = await run(body())
    expect(provider.requests).toHaveLength(2)
    expect(provider.requests.every((r) => r.model === 'google/gemini-3.8-flash')).toBe(true)
    expect(provider.requests.some((r) => (r.response_format as any)?.type === 'json_schema')).toBe(
      false,
    )
    expect(row.outcomes).toHaveLength(1)
    expect(row.outcomes[0]).toMatchObject({ status: 'calculated' })
    expect(writes).toEqual([])
  })

  it('nível 1 liga o contrato estrito', async () => {
    const { provider } = await run(body({ level: '1' }))
    expect(provider.requests.some((r) => (r.response_format as any)?.type === 'json_schema')).toBe(
      true,
    )
  })

  it('nível 4a chama o modelo secundário literalmente e guarda o rastro', async () => {
    const { row, provider } = await run(
      body({ level: '4a', second_model: 'anthropic/claude-sonnet-5.5' }),
    )
    const models = provider.requests.map((r) => r.model)
    expect(models).toContain('anthropic/claude-sonnet-5.5')
    expect(models).toContain('google/gemini-3.8-flash')
    expect((row.versions as any).interpretation.level_flags.dualRead.secondModel).toBe(
      'anthropic/claude-sonnet-5.5',
    )
  })

  it('o cálculo usa cliente só de leitura: nenhuma tentativa de escrita', async () => {
    const { writes, row } = await run(body({ level: '3' }))
    expect(row.outcomes[0].status).toBe('calculated')
    expect(writes).toEqual([])
  })
})
