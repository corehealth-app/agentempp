import { describe, expect, it } from 'vitest'
import { conversationImageFailureCategory } from '../vision/gemini.js'
import {
  OPENROUTER_STT_DEFAULT_MODEL,
  OpenRouterSTT,
  OpenRouterTranscriptionEmptyError,
  openRouterAudioFormat,
} from './openrouter.js'

function fakeFetch(content: string | null, status = 200) {
  const calls: { url: string; body: Record<string, unknown> }[] = []
  const fetch = (async (url: string | URL, init?: RequestInit) => {
    calls.push({ url: String(url), body: JSON.parse(String(init?.body)) })
    return new Response(
      JSON.stringify(
        status === 200
          ? {
              id: 'x',
              object: 'chat.completion',
              created: 0,
              model: 'm',
              choices: [
                { index: 0, finish_reason: 'stop', message: { role: 'assistant', content } },
              ],
            }
          : { error: { message: 'limit', code: status } },
      ),
      { status, headers: { 'content-type': 'application/json' } },
    )
  }) as typeof globalThis.fetch
  return { fetch, calls }
}

describe('OpenRouterSTT', () => {
  it('sends the audio as input_audio to the default model and returns the spoken text', async () => {
    const { fetch, calls } = fakeFetch('  Fiz 30 minutos de caminhada hoje de manhã \n')
    const stt = new OpenRouterSTT({ apiKey: 'k', fetch })
    const result = await stt.transcribe({
      audio: new Uint8Array([1, 2, 3]),
      mimeType: 'audio/mp4',
      language: 'pt',
    })
    expect(result.text).toBe('Fiz 30 minutos de caminhada hoje de manhã')
    expect(result.language).toBe('pt')
    expect(calls[0]?.url).toBe('https://openrouter.ai/api/v1/chat/completions')
    expect(calls[0]?.body.model).toBe(OPENROUTER_STT_DEFAULT_MODEL)
    expect(calls[0]?.body.temperature).toBe(0)
    const content = (calls[0]?.body.messages as { content: Record<string, unknown>[] }[])[0]
      ?.content
    expect(content?.[1]).toEqual({
      type: 'input_audio',
      input_audio: { data: Buffer.from([1, 2, 3]).toString('base64'), format: 'm4a' },
    })
  })
  it('uses a configured model', async () => {
    const { fetch, calls } = fakeFetch('oi')
    await new OpenRouterSTT({
      apiKey: 'k',
      fetch,
      model: 'mistralai/voxtral-small-24b-2507',
    }).transcribe({ audio: new Uint8Array([1]), mimeType: 'audio/mpeg' })
    expect(calls[0]?.body.model).toBe('mistralai/voxtral-small-24b-2507')
  })
  it.each([
    '',
    '   ',
    '[sem fala]',
  ])('refuses an empty answer %j instead of recording nothing', async (answer) => {
    const { fetch } = fakeFetch(answer)
    const error = await new OpenRouterSTT({ apiKey: 'k', fetch })
      .transcribe({ audio: new Uint8Array([1]), mimeType: 'audio/mp4' })
      .catch((e: unknown) => e)
    expect(error).toBeInstanceOf(OpenRouterTranscriptionEmptyError)
    expect(conversationImageFailureCategory(error)).toEqual({
      category: 'provider_transcript_empty',
    })
  })
  it('never sends an unknown audio format', async () => {
    const { fetch, calls } = fakeFetch('oi')
    await expect(
      new OpenRouterSTT({ apiKey: 'k', fetch }).transcribe({
        audio: new Uint8Array([1]),
        mimeType: 'application/octet-stream',
      }),
    ).rejects.toBeInstanceOf(OpenRouterTranscriptionEmptyError)
    expect(calls).toHaveLength(0)
  })
  it('reports the upstream HTTP status, as the worker log expects', async () => {
    const { fetch } = fakeFetch(null, 402)
    const error = await new OpenRouterSTT({ apiKey: 'k', fetch })
      .transcribe({ audio: new Uint8Array([1]), mimeType: 'audio/mp4' })
      .catch((e: unknown) => e)
    expect(conversationImageFailureCategory(error)).toEqual({
      category: 'provider_http',
      status: 402,
    })
  })
  it('maps the app audio types', () => {
    expect(openRouterAudioFormat('audio/mp4')).toBe('m4a')
    expect(openRouterAudioFormat('audio/x-m4a')).toBe('m4a')
    expect(openRouterAudioFormat('audio/mpeg')).toBe('mp3')
    expect(openRouterAudioFormat('audio/wav; codecs=1')).toBe('wav')
    expect(openRouterAudioFormat(undefined)).toBeNull()
  })
})
