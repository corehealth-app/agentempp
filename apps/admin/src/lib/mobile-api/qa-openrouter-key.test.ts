import { describe, expect, it } from 'vitest'
import { installQaOpenRouterKey } from './qa-openrouter-key'

const qaKey = `sk-or-v1-${'a'.repeat(64)}`
const staging = 'https://xitugspwfxkcluxvrdeg.supabase.co'
const original = 'test-original-key'
const preview = {
  PERFORME_QA_OPENROUTER_OVERRIDE: '1',
  PERFORME_OPENROUTER_QA_RC_KEY: qaKey,
  VERCEL_ENV: 'preview',
  VERCEL_URL: 'agentempp-mobile-bff-staging-test123-gestao-9664s-projects.vercel.app',
  NEXT_PUBLIC_SUPABASE_URL: staging,
  OPENROUTER_API_KEY: original,
}

describe('Performe staging OpenRouter key', () => {
  it.each([
    'mobile-bff',
    'media-worker',
  ])('loads the temporary key for the %s preview', (service) => {
    const env = {
      ...preview,
      VERCEL_URL: `agentempp-${service}-staging-test123-gestao-9664s-projects.vercel.app`,
    }
    installQaOpenRouterKey(env)
    expect(env.OPENROUTER_API_KEY).toBe(qaKey)
  })

  it('preserves the usual key when the deployment does not opt in', () => {
    const env = { ...preview, PERFORME_QA_OPENROUTER_OVERRIDE: '0' }
    installQaOpenRouterKey(env)
    expect(env.OPENROUTER_API_KEY).toBe(original)
  })

  it.each([
    { VERCEL_ENV: 'production' },
    { VERCEL_URL: 'another-project-test123-gestao-9664s-projects.vercel.app' },
    { SUPABASE_URL: 'https://xuxehkhdvjivitduarvb.supabase.co' },
    { NEXT_PUBLIC_SUPABASE_URL: 'https://xuxehkhdvjivitduarvb.supabase.co' },
    { PERFORME_OPENROUTER_QA_RC_KEY: '' },
  ])('refuses unsafe or missing preview configuration', (change) => {
    const env = { ...preview, ...change }
    expect(() => installQaOpenRouterKey(env)).toThrow(
      'Performe QA OpenRouter configuration unavailable',
    )
    expect(env.OPENROUTER_API_KEY).toBe(original)
  })
})
