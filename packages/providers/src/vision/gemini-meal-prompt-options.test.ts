import { describe, expect, it, vi } from 'vitest'
import {
  CONVERSATION_VISION_SAMPLING,
  GeminiVision,
  conversationSamplingForModel,
} from './gemini.js'

const MEAL = JSON.stringify({
  items: [{ name: 'maçã', quantity_g_estimate: 150, confidence: 0.98 }],
  meal_context: 'lanche',
  nutrition_label_visible: false,
  shared_preparation: null,
  personal_portion_scope: 'all',
})

function fixture(opts: { appendix?: string; model?: string } = {}) {
  const vision = new GeminiVision({
    apiKey: 'synthetic-vision-key',
    model: opts.model ?? 'google/gemini-3.8-flash',
    ...(opts.appendix !== undefined ? { conversationMealPromptAppendix: opts.appendix } : {}),
  })
  const replies = ['meal', MEAL]
  const create = vi.fn().mockImplementation(async () => ({
    choices: [{ message: { content: replies.shift() ?? 'extra' }, finish_reason: 'stop' }],
    usage: { prompt_tokens: 10, completion_tokens: 5 },
  }))
  ;(vision as unknown as { client: { chat: { completions: { create: typeof create } } } }).client =
    { chat: { completions: { create } } }
  return { vision, create }
}
const image = 'data:image/jpeg;base64,synthetic-fixture'
const systemOf = (call: unknown[]) =>
  (call[0] as { messages: Array<{ role: string; content: string }> }).messages[0]!.content

async function prompts(opts: { appendix?: string; model?: string } = {}) {
  const { vision, create } = fixture(opts)
  await vision.analyzeConversationImage(image, { purposeEnabled: () => true })
  return create.mock.calls
}

describe('opções do prompt da refeição do Flow', () => {
  it('anexa o apêndice só na refeição do Flow', async () => {
    const calls = await prompts({ appendix: '# APENDICE-XYZ' })
    expect(systemOf(calls[0]!)).not.toContain('APENDICE-XYZ')
    expect(systemOf(calls[1]!)).toContain('APENDICE-XYZ')
  })

  it('sem apêndice o prompt é o de hoje', async () => {
    const base = await prompts()
    const empty = await prompts({ appendix: '' })
    expect(systemOf(empty[1]!)).toBe(systemOf(base[1]!))
    const withIt = await prompts({ appendix: 'X' })
    expect(systemOf(withIt[1]!)).toBe(`${systemOf(base[1]!)}\n\nX`)
  })

  it('anthropic não recebe seed nem top_p', () => {
    const a = conversationSamplingForModel('anthropic/claude-sonnet-5.5')
    expect(a).toEqual({ temperature: 0 })
    expect('seed' in a).toBe(false)
    expect('top_p' in a).toBe(false)
    expect(conversationSamplingForModel('google/gemini-3.8-flash')).toEqual(CONVERSATION_VISION_SAMPLING)
    expect(conversationSamplingForModel('openai/gpt-6.2-sol')).toEqual(CONVERSATION_VISION_SAMPLING)
  })
})
