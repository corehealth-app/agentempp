import { AsyncLocalStorage } from 'node:async_hooks'

type Measurement = { count: number; ms: number }
const profiles = new AsyncLocalStorage<Map<string, Measurement>>()

export function photoIntakeProfileEnabled() {
  return process.env.VERCEL_ENV === 'preview' && process.env.MOBILE_FLOW_INTAKE_PROFILE === '1'
}

function operation(path: string) {
  if (path.startsWith('/auth/v1/')) return 'auth'
  const match = /^\/rest\/v1\/(?:rpc\/)?([a-z][a-z0-9_]{0,95})$/u.exec(path)
  return match?.[1] ?? 'other'
}

export const profilePhotoIntakeFetch: typeof fetch = async (input, init) => {
  const profile = profiles.getStore()
  if (!profile) return fetch(input, init)

  const url = new URL(input instanceof Request ? input.url : input)
  const name = operation(url.pathname)
  const start = performance.now()
  try {
    return await fetch(input, init)
  } finally {
    const value = profile.get(name) ?? { count: 0, ms: 0 }
    value.count += 1
    value.ms += performance.now() - start
    profile.set(name, value)
  }
}

export function profilePhotoIntake(
  enabled: boolean,
  handler: (request: Request) => Promise<Response>,
) {
  if (!enabled) return handler
  return async (request: Request) => {
    const profile = new Map<string, Measurement>()
    const start = performance.now()
    try {
      return await profiles.run(profile, () => handler(request))
    } finally {
      const calls = Array.from(profile, ([op, value]) => ({
        op,
        count: value.count,
        ms: Math.round(value.ms),
      }))
      console.info(
        '[mobile-api] flow_intake_profile',
        JSON.stringify({
          total_ms: Math.round(performance.now() - start),
          calls,
        }),
      )
    }
  }
}
