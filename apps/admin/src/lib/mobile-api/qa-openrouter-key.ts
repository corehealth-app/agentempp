const stagingDatabase = 'https://xitugspwfxkcluxvrdeg.supabase.co'
const stagingDeployment =
  /^agentempp-(mobile-bff|media-worker)-staging-[a-z0-9]+-gestao-9664s-projects\.vercel\.app$/u

export function installQaOpenRouterKey(env: Record<string, string | undefined>): void {
  if (env.PERFORME_QA_OPENROUTER_OVERRIDE !== '1') return

  const databaseUrls = [env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_URL].filter(
    (url) => url !== undefined,
  )
  const temporaryKey = env.PERFORME_OPENROUTER_QA_RC_KEY?.trim() ?? ''
  if (
    env.VERCEL_ENV !== 'preview' ||
    !stagingDeployment.test(env.VERCEL_URL ?? '') ||
    databaseUrls.length === 0 ||
    databaseUrls.some((url) => url.replace(/\/$/u, '') !== stagingDatabase) ||
    !/^sk-or-v1-[A-Za-z0-9_-]{40,120}$/u.test(temporaryKey)
  ) {
    throw new Error('Performe QA OpenRouter configuration unavailable')
  }

  // Both dedicated preview servers continue using the existing provider clients.
  env.OPENROUTER_API_KEY = temporaryKey
}
