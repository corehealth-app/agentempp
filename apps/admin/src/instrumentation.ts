import { installQaOpenRouterKey } from './lib/mobile-api/qa-openrouter-key'

export function register() {
  if (process.env.NEXT_RUNTIME === 'nodejs') installQaOpenRouterKey(process.env)
}
