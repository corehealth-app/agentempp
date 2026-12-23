/**
 * Transcrição de áudio por um modelo com entrada de áudio na OpenRouter.
 *
 * Alternativa à Groq para o worker de mídia do staging, usando a mesma chave
 * da OpenRouter que a leitura de foto já usa. Devolve o mesmo formato do
 * `GroqSTT`; quem chama escolhe o provedor.
 */
import OpenAI from 'openai'
import type { STTConfig, TranscribeParams, TranscribeResult } from './groq.js'

export const OPENROUTER_STT_DEFAULT_MODEL = 'google/gemini-3.8-flash'
const NO_SPEECH = '[sem fala]'

const formats: Record<string, string> = {
  'audio/mpeg': 'mp3',
  'audio/mp3': 'mp3',
  'audio/mp4': 'm4a',
  'audio/x-m4a': 'm4a',
  'audio/m4a': 'm4a',
  'audio/aac': 'aac',
  'audio/wav': 'wav',
  'audio/x-wav': 'wav',
  'audio/ogg': 'ogg',
  'audio/flac': 'flac',
}

/** The model heard no speech, or answered with nothing usable. */
export class OpenRouterTranscriptionEmptyError extends Error {
  readonly category = 'provider_transcript_empty'
  constructor() {
    super('openrouter transcription empty')
  }
}

export function openRouterAudioFormat(mimeType: string | undefined): string | null {
  return formats[(mimeType ?? '').toLowerCase().split(';')[0]?.trim() ?? ''] ?? null
}

export class OpenRouterSTT {
  private client: OpenAI
  private model: string

  constructor(cfg: STTConfig & { model?: string }) {
    this.client = new OpenAI({
      ...(cfg.fetch ? { fetch: cfg.fetch } : {}),
      apiKey: cfg.apiKey,
      baseURL: cfg.baseURL ?? 'https://openrouter.ai/api/v1',
      timeout: 30_000,
      maxRetries: 1,
    })
    this.model = cfg.model ?? OPENROUTER_STT_DEFAULT_MODEL
  }

  async transcribe(p: TranscribeParams): Promise<TranscribeResult> {
    const start = Date.now()
    const format = openRouterAudioFormat(p.mimeType)
    if (!format) throw new OpenRouterTranscriptionEmptyError()
    const bytes =
      p.audio instanceof Blob
        ? new Uint8Array(await p.audio.arrayBuffer())
        : new Uint8Array(p.audio as Uint8Array)
    const language = p.language ?? 'pt'
    const instruction =
      `Transcreva literalmente a fala deste áudio${language === 'pt' ? ' em português do Brasil' : ''}. ` +
      'Responda somente com o texto falado, sem aspas, comentários, rótulos ou tradução. ' +
      `Se não houver fala, responda exatamente ${NO_SPEECH}.` +
      (p.prompt ? ` Contexto: ${p.prompt}` : '')
    const response = await this.client.chat.completions.create({
      model: this.model,
      temperature: p.temperature ?? 0,
      messages: [
        {
          role: 'user',
          content: [
            { type: 'text', text: instruction },
            {
              type: 'input_audio',
              input_audio: { data: Buffer.from(bytes).toString('base64'), format },
            },
          ] as unknown as OpenAI.Chat.Completions.ChatCompletionContentPart[],
        },
      ],
    })
    const text = (response.choices[0]?.message?.content ?? '').trim()
    if (!text || text === NO_SPEECH) throw new OpenRouterTranscriptionEmptyError()
    return { text, language, latencyMs: Date.now() - start }
  }
}
