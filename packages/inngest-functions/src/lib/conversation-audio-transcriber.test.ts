import { describe, expect, it } from 'vitest'
import { conversationAudioTranscriber } from './private-conversation-media-dependencies.js'

describe('conversation audio transcriber choice', () => {
  it('keeps Groq unless the deploy explicitly chooses OpenRouter', () => {
    expect(conversationAudioTranscriber({})).toBe('groq')
    expect(conversationAudioTranscriber({ CONVERSATION_AUDIO_TRANSCRIBER: 'groq' })).toBe('groq')
    expect(conversationAudioTranscriber({ CONVERSATION_AUDIO_TRANSCRIBER: 'OPENROUTER' })).toBe(
      'groq',
    )
    expect(conversationAudioTranscriber({ CONVERSATION_AUDIO_TRANSCRIBER: 'openrouter' })).toBe(
      'openrouter',
    )
  })
})
