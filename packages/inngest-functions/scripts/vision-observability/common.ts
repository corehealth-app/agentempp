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

/**
 * Cliente só de leitura para o cálculo da bateria: qualquer insert/update/
 * upsert/delete vira no-op. O cálculo lê catálogo e correções, mas não grava
 * eventos nem diário de uma conta de QA sintética.
 */
export function readOnlyClient(client: SupabaseClient): SupabaseClient {
  const blocked = new Set(['insert', 'update', 'upsert', 'delete'])
  const wrapBuilder = (builder: object): object =>
    new Proxy(builder, {
      get(target, prop, receiver) {
        if (typeof prop === 'string' && blocked.has(prop))
          return () => Promise.resolve({ data: null, error: null })
        return Reflect.get(target, prop, receiver)
      },
    })
  return new Proxy(client, {
    get(target, prop, receiver) {
      if (prop === 'from')
        return (table: string) => wrapBuilder(target.from(table) as unknown as object)
      if (prop === 'rpc') {
        return (name: string, args?: Record<string, unknown>) => {
          if (name !== 'search_food_trgm' && !name.startsWith('search_'))
            throw new Error(`RPC bloqueada na bateria: ${name}`)
          return target.rpc(name, args)
        }
      }
      return Reflect.get(target, prop, receiver)
    },
  }) as SupabaseClient
}

export function arg(name: string, fallback?: string): string | undefined {
  const index = process.argv.indexOf(`--${name}`)
  if (index === -1) return fallback
  return process.argv[index + 1] ?? fallback
}

export function flag(name: string): boolean {
  return process.argv.includes(`--${name}`)
}
