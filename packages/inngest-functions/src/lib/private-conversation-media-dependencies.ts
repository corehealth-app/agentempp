import { createPrivateMediaCatalogV2, PrivateMediaCatalogError } from '@mpp/core/conversation-media'
import { conversationPhotoWorkerEnabled } from '@mpp/core/conversation-photo-purpose'
import type { ServiceClient } from '@mpp/db'
import {
  buildVisionReadingRow,
  conversationImageFailureCategory,
  createVisionCallRecorder,
  GeminiVision,
  GroqSTT,
  OpenRouterSTT,
  scheduleVisionObservabilityWrite,
  visionObservabilityEnabled,
  visionObservabilityVersions,
} from '@mpp/providers'
import type { PrivateConversationMediaProcessingPorts } from '../functions/private-conversation-media-processing.js'
import { loadVisionConfig } from './runtime-config.js'

/** Which provider transcribes conversation audio. Groq unless the deploy sets
 * CONVERSATION_AUDIO_TRANSCRIBER=openrouter, which reuses the OpenRouter key
 * the photo reading already has (23/12/2026: the Groq account answers 429). */
export function conversationAudioTranscriber(
  env: Readonly<Record<string, string | undefined>> = process.env,
): 'groq' | 'openrouter' {
  return env.CONVERSATION_AUDIO_TRANSCRIBER === 'openrouter' ? 'openrouter' : 'groq'
}

/** Explicit private policy in the existing qualified staging worker only.
 * This never widens any older/default production function set. */
export function privateConversationMediaWorkerEnabled(
  env: Readonly<Record<string, string | undefined>> = process.env,
): boolean {
  const target = env.SUPABASE_URL ?? env.NEXT_PUBLIC_SUPABASE_URL
  return (
    env.MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED === 'true' &&
    env.INNGEST_FUNCTION_SET === 'media-conversation-staging' &&
    (target === 'https://xitugspwfxkcluxvrdeg.supabase.co' ||
      target === 'https://xitugspwfxkcluxvrdeg.supabase.co/')
  )
}

/** Uses the existing server client and approved providers/config. No legacy
 * catalog fallback, factual writer, new credentials or schedule is composed. */
export function createPrivateMediaProcessingDependencies(
  client: ServiceClient,
  env: Readonly<Record<string, string | undefined>> = process.env,
  options: { providerFetch?: typeof globalThis.fetch } = {},
): PrivateConversationMediaProcessingPorts {
  function current() {
    if (!privateConversationMediaWorkerEnabled(env)) throw new PrivateMediaCatalogError()
  }
  function photoCurrent() {
    current()
    if (!conversationPhotoWorkerEnabled(env)) throw new PrivateMediaCatalogError()
  }
  current()
  const api = client as unknown as {
    rpc(
      name: string,
      args: Record<string, unknown>,
    ): {
      abortSignal(
        signal: AbortSignal,
      ): PromiseLike<{ data: unknown; error: { code?: string } | null }>
    }
  }
  const catalog = createPrivateMediaCatalogV2(async (name, args) => {
    current()
    const reply = await api.rpc(name, args).abortSignal(AbortSignal.timeout(15_000))
    current()
    return { data: reply.data, error: reply.error ? { code: reply.error.code } : null }
  })
  return {
    catalog: {
      ...catalog,
      async claimProcessing(scope, requestId) {
        const claim = await catalog.claimProcessing(scope, requestId)
        if (claim.action === 'claimed' && claim.asset.identity.kind === 'conversation_photo')
          photoCurrent()
        return claim
      },
    },
    now: () => {
      current()
      return new Date()
    },
    storage: {
      async download(bucketId, objectPath) {
        current()
        if (bucketId === 'meal-photos') photoCurrent()
        const { data, error } = await client.storage.from(bucketId).download(objectPath)
        current()
        if (bucketId === 'meal-photos') photoCurrent()
        if (error || !data) throw new PrivateMediaCatalogError()
        const bytes = new Uint8Array(await data.arrayBuffer())
        current()
        return bytes
      },
    },
    providers: {
      async analyzeImage(input) {
        photoCurrent()
        const apiKey = env.OPENROUTER_API_KEY
        if (!apiKey) throw new PrivateMediaCatalogError()
        const config = await loadVisionConfig(client)
        photoCurrent()
        // Observabilidade: o gravador repassa a mesma chamada e lê uma cópia da
        // resposta. Desligado, o fetch configurado segue exatamente como antes.
        const observe = visionObservabilityEnabled(env) && input.observation !== undefined
        const recorder = observe
          ? createVisionCallRecorder(options.providerFetch ?? globalThis.fetch)
          : null
        const providerFetch = recorder?.fetch ?? options.providerFetch
        const vision = new GeminiVision({
          ...(providerFetch ? { fetch: providerFetch } : {}),
          apiKey,
          heliconeApiKey: env.HELICONE_API_KEY,
          // The retired Gemini 2.5 route has no endpoints. Only this photo
          // worker needs the replacement. Keep other configured models.
          model:
            config.model === 'google/gemini-2.5-flash' ? 'google/gemini-3.8-flash' : config.model,
          nutritionLabelModel: config.nutrition_label_model,
          prompts: config.prompts,
        })
        const record = (result: unknown, errorCategory: string | null) => {
          if (!recorder || !input.observation) return
          const observation = input.observation
          scheduleVisionObservabilityWrite('vision_readings', async () => {
            const row = buildVisionReadingRow(
              {
                channel: 'app',
                attachmentId: observation.assetId,
                userId: observation.userId,
                imageBytes: input.bytes,
                imageMime: input.mimeType,
                caption: input.contextText,
                catalogVersion: env.VISION_OBSERVABILITY_CATALOG_VERSION ?? null,
                versions: visionObservabilityVersions(env, {
                  vision_model_config: config.model,
                  nutrition_label_model: config.nutrition_label_model,
                }),
                calls: await recorder.calls(),
                result,
                errorCategory,
              },
              { userHashSalt: env.VISION_OBSERVABILITY_USER_SALT ?? 'performe-vision' },
            )
            const { error } = await (
              client as unknown as {
                from(table: string): {
                  insert(row: unknown): PromiseLike<{ error: { code?: string } | null }>
                }
              }
            )
              .from('vision_readings')
              .insert(row)
            if (error) throw new Error(`insert_failed:${error.code ?? 'unknown'}`)
          })
        }
        let result: unknown
        try {
          result = await vision.analyzeConversationImage(
            `data:${input.mimeType};base64,${Buffer.from(input.bytes).toString('base64')}`,
            {
              userMessage: input.contextText ?? undefined,
              purposeEnabled: () =>
                privateConversationMediaWorkerEnabled(env) && conversationPhotoWorkerEnabled(env),
            },
          )
        } catch (error) {
          record(null, conversationImageFailureCategory(error).category)
          throw error
        }
        record(result, null)
        photoCurrent()
        return result
      },
      async transcribeAudio(input) {
        current()
        if (conversationAudioTranscriber(env) === 'openrouter') {
          const openRouterKey = env.OPENROUTER_API_KEY
          if (!openRouterKey) throw new PrivateMediaCatalogError()
          const result = await new OpenRouterSTT({
            apiKey: openRouterKey,
            ...(options.providerFetch ? { fetch: options.providerFetch } : {}),
            ...(env.CONVERSATION_AUDIO_TRANSCRIBER_MODEL
              ? { model: env.CONVERSATION_AUDIO_TRANSCRIBER_MODEL }
              : {}),
          }).transcribe({ audio: input.bytes, mimeType: input.mimeType, language: 'pt' })
          current()
          return result
        }
        const apiKey = env.GROQ_API_KEY
        if (!apiKey) throw new PrivateMediaCatalogError()
        const extensions: Record<string, string> = {
          'audio/mpeg': 'mp3',
          'audio/mp4': 'm4a',
          'audio/x-m4a': 'm4a',
          'audio/aac': 'aac',
          'audio/wav': 'wav',
          'audio/x-wav': 'wav',
          'audio/ogg': 'ogg',
        }
        const stt = new GroqSTT({
          apiKey,
          ...(options.providerFetch ? { fetch: options.providerFetch } : {}),
        })
        const result = await stt.transcribe({
          audio: input.bytes,
          mimeType: input.mimeType,
          filename: `bodyflow-audio.${extensions[input.mimeType] ?? 'bin'}`,
          language: 'pt',
        })
        current()
        return result
      },
    },
  }
}
