import { createHash, randomUUID } from 'node:crypto'

/**
 * Observabilidade da leitura de foto (vision_reading.v1).
 *
 * Somente medição. Nada aqui altera a requisição enviada ao modelo nem a
 * resposta entregue ao SDK: o `fetch` gravador repassa a mesma chamada e lê
 * uma cópia (`clone`) da resposta em paralelo. Qualquer falha de gravação é
 * engolida e apenas logada, sem dado pessoal.
 */

export const VISION_READING_SCHEMA = 'vision_reading.v1' as const
export type VisionReadingChannel = 'app' | 'whatsapp_legado' | 'n8n' | 'qa'
export type VisionCallStage = 'classify' | 'meal' | 'reread' | 'other'

export interface VisionCallRecord {
  index: number
  stage: VisionCallStage
  url_path: string
  started_at: string
  latency_ms: number
  http_status: number | null
  error: string | null
  request: {
    model: string | null
    temperature: number | null
    top_p: number | null
    seed: number | null
    max_tokens: number | null
    response_format: string | null
    reasoning: unknown
    system_prompt_sha256: string | null
    system_prompt: string | null
    user_text_sha256: string | null
    image_count: number
  }
  generation_id: string | null
  model_effective: string | null
  provider_upstream: string | null
  finish_reason: string | null
  tokens_in: number | null
  tokens_out: number | null
  cost_usd: number | null
  /** Resposta completa do provedor, antes de qualquer normalização. */
  response_body: unknown
}

export function sha256Hex(value: Uint8Array | string): string {
  return createHash('sha256').update(value).digest('hex')
}

function finiteOrNull(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null
}

function stringOrNull(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null
}

/** Largura e altura de JPEG, PNG ou WebP lidas do cabeçalho; `null` se não reconhecido. */
export function imageDimensions(bytes: Uint8Array): { width: number; height: number } | null {
  try {
    if (
      bytes.length >= 24 &&
      bytes[0] === 0x89 &&
      bytes[1] === 0x50 &&
      bytes[2] === 0x4e &&
      bytes[3] === 0x47
    ) {
      const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
      return { width: view.getUint32(16), height: view.getUint32(20) }
    }
    if (bytes.length >= 4 && bytes[0] === 0xff && bytes[1] === 0xd8) {
      let offset = 2
      while (offset + 9 < bytes.length) {
        if (bytes[offset] !== 0xff) {
          offset += 1
          continue
        }
        const marker = bytes[offset + 1] ?? 0
        if (marker === 0xd8 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
          offset += 2
          continue
        }
        const length = ((bytes[offset + 2] ?? 0) << 8) | (bytes[offset + 3] ?? 0)
        const isSof =
          marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc
        if (isSof) {
          const height = ((bytes[offset + 5] ?? 0) << 8) | (bytes[offset + 6] ?? 0)
          const width = ((bytes[offset + 7] ?? 0) << 8) | (bytes[offset + 8] ?? 0)
          return width > 0 && height > 0 ? { width, height } : null
        }
        if (length < 2) return null
        offset += 2 + length
      }
      return null
    }
    if (
      bytes.length >= 30 &&
      String.fromCharCode(...bytes.slice(0, 4)) === 'RIFF' &&
      String.fromCharCode(...bytes.slice(8, 12)) === 'WEBP'
    ) {
      const chunk = String.fromCharCode(...bytes.slice(12, 16))
      if (chunk === 'VP8X') {
        const w = 1 + ((bytes[24] ?? 0) | ((bytes[25] ?? 0) << 8) | ((bytes[26] ?? 0) << 16))
        const h = 1 + ((bytes[27] ?? 0) | ((bytes[28] ?? 0) << 8) | ((bytes[29] ?? 0) << 16))
        return { width: w, height: h }
      }
      if (chunk === 'VP8 ') {
        const w = ((bytes[26] ?? 0) | ((bytes[27] ?? 0) << 8)) & 0x3fff
        const h = ((bytes[28] ?? 0) | ((bytes[29] ?? 0) << 8)) & 0x3fff
        return { width: w, height: h }
      }
    }
  } catch {
    return null
  }
  return null
}

interface ParsedRequest {
  request: VisionCallRecord['request']
  stage: VisionCallStage
}

function summarizeRequest(body: unknown): ParsedRequest {
  const empty: VisionCallRecord['request'] = {
    model: null,
    temperature: null,
    top_p: null,
    seed: null,
    max_tokens: null,
    response_format: null,
    reasoning: null,
    system_prompt_sha256: null,
    system_prompt: null,
    user_text_sha256: null,
    image_count: 0,
  }
  if (typeof body !== 'string') return { request: empty, stage: 'other' }
  let parsed: Record<string, unknown>
  try {
    parsed = JSON.parse(body) as Record<string, unknown>
  } catch {
    return { request: empty, stage: 'other' }
  }
  const messages = Array.isArray(parsed.messages) ? parsed.messages : []
  let systemPrompt: string | null = null
  const userTexts: string[] = []
  let imageCount = 0
  for (const message of messages) {
    if (!message || typeof message !== 'object') continue
    const { role, content } = message as { role?: unknown; content?: unknown }
    if (role === 'system' && typeof content === 'string') systemPrompt = content
    if (role !== 'user') continue
    if (typeof content === 'string') userTexts.push(content)
    if (Array.isArray(content)) {
      for (const part of content) {
        if (!part || typeof part !== 'object') continue
        const typed = part as { type?: unknown; text?: unknown }
        if (typed.type === 'image_url') imageCount += 1
        if (typed.type === 'text' && typeof typed.text === 'string') userTexts.push(typed.text)
      }
    }
  }
  const responseFormat =
    parsed.response_format && typeof parsed.response_format === 'object'
      ? stringOrNull((parsed.response_format as { type?: unknown }).type)
      : null
  const maxTokens = finiteOrNull(parsed.max_tokens)
  // A chamada de refeição é a única que manda texto junto com a imagem.
  const stage: VisionCallStage =
    userTexts.length > 0
      ? 'meal'
      : responseFormat === null
        ? 'classify'
        : maxTokens === 512
          ? 'reread'
          : 'other'
  return {
    stage,
    request: {
      model: stringOrNull(parsed.model),
      temperature: finiteOrNull(parsed.temperature),
      top_p: finiteOrNull(parsed.top_p),
      seed: finiteOrNull(parsed.seed),
      max_tokens: maxTokens,
      response_format: responseFormat,
      reasoning: parsed.reasoning ?? null,
      system_prompt_sha256: systemPrompt === null ? null : sha256Hex(systemPrompt),
      system_prompt: systemPrompt,
      // A legenda pode conter dado pessoal: só o hash.
      user_text_sha256: userTexts.length ? sha256Hex(userTexts.join('\n')) : null,
      image_count: imageCount,
    },
  }
}

function urlPath(input: unknown): string {
  try {
    const raw =
      typeof input === 'string'
        ? input
        : input instanceof URL
          ? input.href
          : (input as { url?: string })?.url
    return raw ? new URL(raw).pathname : ''
  } catch {
    return ''
  }
}

export interface VisionCallRecorder {
  readonly fetch: typeof globalThis.fetch
  /** Espera as cópias das respostas já iniciadas e devolve as chamadas em ordem. */
  calls(): Promise<VisionCallRecord[]>
}

/** Envolve o `fetch` do SDK. A chamada original segue intacta. */
export function createVisionCallRecorder(
  baseFetch: typeof globalThis.fetch = globalThis.fetch,
): VisionCallRecorder {
  const records: Promise<VisionCallRecord | null>[] = []
  let counter = 0
  const recordingFetch = (async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const path = urlPath(input)
    if (!path.endsWith('/chat/completions')) return baseFetch(input, init)
    const index = counter++
    const startedAt = new Date()
    const started = performance.now()
    let summary: ParsedRequest
    try {
      summary = summarizeRequest(init?.body)
    } catch {
      summary = summarizeRequest(undefined)
    }
    let response: Response
    try {
      response = await baseFetch(input, init)
    } catch (error) {
      records.push(
        Promise.resolve({
          index,
          stage: summary.stage,
          url_path: path,
          started_at: startedAt.toISOString(),
          latency_ms: Math.round(performance.now() - started),
          http_status: null,
          error: error instanceof Error ? error.name : 'fetch_error',
          request: summary.request,
          generation_id: null,
          model_effective: null,
          provider_upstream: null,
          finish_reason: null,
          tokens_in: null,
          tokens_out: null,
          cost_usd: null,
          response_body: null,
        }),
      )
      throw error
    }
    let copy: Response | null = null
    try {
      copy = response.clone()
    } catch {
      copy = null
    }
    records.push(
      (async (): Promise<VisionCallRecord | null> => {
        let body: unknown = null
        try {
          const text = copy ? await copy.text() : ''
          try {
            body = text ? JSON.parse(text) : null
          } catch {
            body = { unparsed_text: text.slice(0, 20000) }
          }
        } catch {
          body = null
        }
        const latency = Math.round(performance.now() - started)
        const b = (body && typeof body === 'object' ? body : {}) as Record<string, unknown>
        const usage = (b.usage && typeof b.usage === 'object' ? b.usage : {}) as Record<
          string,
          unknown
        >
        const choices = Array.isArray(b.choices) ? b.choices : []
        const first = (choices[0] ?? {}) as { finish_reason?: unknown }
        return {
          index,
          stage: summary.stage,
          url_path: path,
          started_at: startedAt.toISOString(),
          latency_ms: latency,
          http_status: response.status,
          error: response.ok ? null : `http_${response.status}`,
          request: summary.request,
          generation_id: stringOrNull(b.id),
          model_effective: stringOrNull(b.model),
          provider_upstream: stringOrNull(b.provider),
          finish_reason: stringOrNull(first.finish_reason),
          tokens_in: finiteOrNull(usage.prompt_tokens),
          tokens_out: finiteOrNull(usage.completion_tokens),
          cost_usd: finiteOrNull(usage.cost),
          response_body: body,
        }
      })().catch(() => null),
    )
    return response
  }) as typeof globalThis.fetch
  return {
    fetch: recordingFetch,
    async calls() {
      const settled = await Promise.all(records)
      return settled
        .filter((record): record is VisionCallRecord => record !== null)
        .sort((a, b) => a.index - b.index)
    },
  }
}

export interface VisionReadingNormalizedItem {
  label: string | null
  label_confidence: number | null
  grams_estimated: number | null
}

/** Projeta os itens normalizados de `conversation.image-result.v1` (ou de um
 * `VisionMealAnalysis`) sem depender do esquema estrito. */
export function normalizedVisionItems(result: unknown): {
  classification: string | null
  status: string | null
  items: VisionReadingNormalizedItem[]
} {
  const r = (result && typeof result === 'object' ? result : {}) as Record<string, unknown>
  const analysis = (r.analysis && typeof r.analysis === 'object' ? r.analysis : r) as Record<
    string,
    unknown
  >
  const rawItems = Array.isArray(analysis.items) ? analysis.items : []
  return {
    classification: stringOrNull(r.classification) ?? stringOrNull(analysis.type),
    status: stringOrNull(r.status),
    items: rawItems.map((raw) => {
      const item = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>
      return {
        label: stringOrNull(item.name),
        label_confidence: finiteOrNull(item.confidence),
        grams_estimated: finiteOrNull(item.quantity_g_estimate),
      }
    }),
  }
}

export interface VisionReadingInput {
  readingId?: string
  channel: VisionReadingChannel
  attachmentId?: string | null
  commandId?: string | null
  registrationId?: string | null
  userId?: string | null
  appBuild?: string | null
  imageBytes: Uint8Array
  imageMime?: string | null
  caption?: string | null
  catalogVersion?: string | null
  versions?: Record<string, unknown>
  calls: VisionCallRecord[]
  result?: unknown
  errorCategory?: string | null
}

/** Hash do usuário com sal de ambiente: estável entre leituras, não reversível. */
export function visionUserHash(userId: string, salt: string): string {
  return sha256Hex(`${salt}:${userId}`)
}

export function buildVisionReadingRow(
  input: VisionReadingInput,
  options: { userHashSalt: string; now?: Date },
): Record<string, unknown> {
  const calls = input.calls
  const mealCalls = calls.filter((call) => call.stage === 'meal')
  const main = mealCalls.at(-1) ?? calls.at(-1) ?? null
  const retries = (['classify', 'meal'] as const).reduce(
    (sum, stage) => sum + Math.max(0, calls.filter((c) => c.stage === stage).length - 1),
    0,
  )
  const prompts = [
    ...new Set(calls.map((c) => c.request.system_prompt_sha256).filter((h): h is string => !!h)),
  ].sort()
  const dims = imageDimensions(input.imageBytes)
  const caption = input.caption?.trim() ? input.caption : null
  const normalized = normalizedVisionItems(input.result)
  const costs = calls.map((c) => c.cost_usd).filter((c): c is number => c !== null)
  return {
    reading_id: input.readingId ?? randomUUID(),
    schema: VISION_READING_SCHEMA,
    registration_id: input.registrationId ?? null,
    command_id: input.commandId ?? null,
    attachment_id: input.attachmentId ?? null,
    user_hash: input.userId ? visionUserHash(input.userId, options.userHashSalt) : null,
    channel: input.channel,
    app_build: input.appBuild ?? null,
    created_at: (options.now ?? new Date()).toISOString(),
    image_sha256: sha256Hex(input.imageBytes),
    image_bytes: input.imageBytes.byteLength,
    image_mime: input.imageMime ?? null,
    image_w: dims?.width ?? null,
    image_h: dims?.height ?? null,
    caption_present: caption !== null,
    caption_hash: caption === null ? null : sha256Hex(caption),
    // Hash do conjunto de prompts de sistema efetivamente enviados + esquema.
    prompt_version: prompts.length
      ? sha256Hex(`conversation.image-result.v1|${prompts.join('|')}`)
      : null,
    catalog_version: input.catalogVersion ?? null,
    versions: input.versions ?? {},
    model_requested: main?.request.model ?? null,
    model_effective: main?.model_effective ?? null,
    provider_upstream: main?.provider_upstream ?? null,
    openrouter_generation_id: main?.generation_id ?? null,
    temperature: main?.request.temperature ?? null,
    top_p: main?.request.top_p ?? null,
    seed: main?.request.seed ?? null,
    max_tokens: main?.request.max_tokens ?? null,
    response_format: main?.request.response_format ?? null,
    fallback_used:
      main?.model_effective && main.request.model
        ? main.model_effective !== main.request.model
        : null,
    retries,
    http_status: main?.http_status ?? null,
    latency_ms: main?.latency_ms ?? null,
    tokens_in: main?.tokens_in ?? null,
    tokens_out: main?.tokens_out ?? null,
    cost_usd: costs.length ? costs.reduce((a, b) => a + b, 0) : null,
    calls,
    vision_raw_json: main?.response_body ?? null,
    classification: normalized.classification,
    result_status: normalized.status,
    items: normalized.items,
    error_category: input.errorCategory ?? null,
  }
}

// ---- Gravação em segundo plano ------------------------------------------------

const pending = new Set<Promise<void>>()

/** Agenda uma gravação sem bloquear o chamador. Falha só gera log. */
export function scheduleVisionObservabilityWrite(label: string, task: () => Promise<void>): void {
  const run = (async () => {
    try {
      await task()
    } catch (error) {
      console.warn('[vision-observability] write failed', {
        label,
        error: error instanceof Error ? error.name : 'unknown',
      })
    }
  })()
  pending.add(run)
  void run.finally(() => pending.delete(run))
}

/** Dá às gravações pendentes até `timeoutMs` para terminar. Nunca lança. */
export async function flushVisionObservabilityWrites(timeoutMs = 3000): Promise<void> {
  if (pending.size === 0) return
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    await Promise.race([
      Promise.allSettled([...pending]),
      new Promise<void>((resolve) => {
        timer = setTimeout(resolve, timeoutMs)
      }),
    ])
  } catch {
    // Observabilidade nunca derruba o fluxo.
  } finally {
    if (timer) clearTimeout(timer)
  }
}

export function visionObservabilityEnabled(
  env: Readonly<Record<string, string | undefined>> = process.env,
): boolean {
  return env.VISION_OBSERVABILITY_ENABLED === 'true'
}

export function visionObservabilityVersions(
  env: Readonly<Record<string, string | undefined>> = process.env,
  extra: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    worker_sha: env.VERCEL_GIT_COMMIT_SHA ?? env.GIT_COMMIT_SHA ?? null,
    deployment_id: env.VERCEL_DEPLOYMENT_ID ?? null,
    freeze_label: env.VISION_OBSERVABILITY_FREEZE_LABEL ?? null,
    ...extra,
  }
}
