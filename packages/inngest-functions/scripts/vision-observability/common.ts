import { createClient, type SupabaseClient } from '@supabase/supabase-js'

/** Único alvo permitido: Supabase de homologação (`bodyflow-staging`). */
export const STAGING_SUPABASE_URL = 'https://xitugspwfxkcluxvrdeg.supabase.co'

export function stagingClient(): SupabaseClient {
  const url = (process.env.SUPABASE_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL ?? '').replace(
    /\/$/,
    '',
  )
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY
  if (url !== STAGING_SUPABASE_URL)
    throw new Error(`Recusado: SUPABASE_URL não é a homologação (${STAGING_SUPABASE_URL}).`)
  if (!key) throw new Error('SUPABASE_SERVICE_ROLE_KEY ausente.')
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } })
}

export { readOnlyClient } from '../../src/lib/vision-battery.js'

export function arg(name: string, fallback?: string): string | undefined {
  const index = process.argv.indexOf(`--${name}`)
  if (index === -1) return fallback
  return process.argv[index + 1] ?? fallback
}

export function flag(name: string): boolean {
  return process.argv.includes(`--${name}`)
}
