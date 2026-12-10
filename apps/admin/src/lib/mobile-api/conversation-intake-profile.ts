import { AsyncLocalStorage } from 'node:async_hooks'
import { enabledFlowFastKeys } from './flow-fast-keys'

/**
 * Perfil de tempo de uma requisição de intake, só em preview e só com
 * `MOBILE_FLOW_INTAKE_PROFILE=1`. Uma linha `[mobile-api] flow_intake_profile`
 * por requisição, somente com números, nomes de operação e ids técnicos:
 * nenhum texto do paciente, corpo de pedido ou resposta.
 *
 * - `calls`: por operação de banco/Auth, quantas idas, ms somados e em que
 *   momento da requisição a primeira começou e a última terminou. O nome das
 *   RPCs marca as etapas (admit, capture, claim, seal, …).
 * - `gaps`: os maiores intervalos sem nenhuma ida ao banco em andamento. É
 *   onde ficam as chamadas de modelo (roteador, intérprete) e o cálculo.
 * - `tail_ms`: do fim da última ida ao banco até a resposta.
 */
type Measurement = { count: number; ms: number; first: number; last: number }
type Gap = { after: string; before: string; at: number; ms: number }
type Profile = {
  start: number
  ops: Map<string, Measurement>
  gaps: Gap[]
  active: number
  lastEnd: number | null
  lastOp: string
}
const profiles = new AsyncLocalStorage<Profile>()

const GAP_FLOOR_MS = 200
const GAP_LIMIT = 12
let warm = false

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
  if (profile.active === 0 && profile.lastEnd !== null) {
    const idle = start - profile.lastEnd
    if (idle >= GAP_FLOOR_MS)
      profile.gaps.push({
        after: profile.lastOp,
        before: name,
        at: profile.lastEnd - profile.start,
        ms: idle,
      })
  }
  profile.active += 1
  try {
    return await fetch(input, init)
  } finally {
    const end = performance.now()
    const value = profile.ops.get(name) ?? {
      count: 0,
      ms: 0,
      first: start - profile.start,
      last: 0,
    }
    value.count += 1
    value.ms += end - start
    value.last = end - profile.start
    profile.ops.set(name, value)
    profile.active -= 1
    profile.lastEnd = end
    profile.lastOp = name
  }
}

/** Só o formato técnico do id de correlação chega ao log; o resto é descartado. */
function correlation(request: Request) {
  const value = request.headers.get('x-request-id')
  // Mesmo formato que `createRequestId` aceita em `route.ts`.
  return value && /^[A-Za-z0-9._:-]{8,128}$/u.test(value) ? value : null
}

/** Caminho sem ids: `/api/mobile/v1/conversation/intakes/:id`. */
function route(request: Request) {
  try {
    return new URL(request.url).pathname.replace(
      /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/giu,
      ':id',
    )
  } catch {
    return null
  }
}

export function profilePhotoIntake<Rest extends unknown[]>(
  enabled: boolean,
  handler: (request: Request, ...rest: Rest) => Promise<Response>,
) {
  if (!enabled) return handler
  return async (request: Request, ...rest: Rest) => {
    const cold = !warm
    warm = true
    const profile: Profile = {
      start: performance.now(),
      ops: new Map(),
      gaps: [],
      active: 0,
      lastEnd: null,
      lastOp: '',
    }
    let status: number | null = null
    try {
      const response = await profiles.run(profile, () => handler(request, ...rest))
      status = response.status
      return response
    } finally {
      const end = performance.now()
      const calls = Array.from(profile.ops, ([op, value]) => ({
        op,
        count: value.count,
        ms: Math.round(value.ms),
        first_ms: Math.round(value.first),
        last_ms: Math.round(value.last),
      }))
      const gaps = profile.gaps
        .sort((a, b) => b.ms - a.ms)
        .slice(0, GAP_LIMIT)
        .sort((a, b) => a.at - b.at)
        .map((gap) => ({
          after: gap.after,
          before: gap.before,
          at_ms: Math.round(gap.at),
          ms: Math.round(gap.ms),
        }))
      console.info(
        '[mobile-api] flow_intake_profile',
        JSON.stringify({
          total_ms: Math.round(end - profile.start),
          method: request.method,
          route: route(request),
          status,
          request_id: correlation(request),
          region: process.env.VERCEL_REGION ?? null,
          deployment: process.env.VERCEL_DEPLOYMENT_ID ?? null,
          cold,
          // "Flow mais rápido": which server keys were on for this request.
          fast: enabledFlowFastKeys(),
          db_count: calls.reduce((sum, call) => sum + call.count, 0),
          db_ms: calls.reduce((sum, call) => sum + call.ms, 0),
          tail_ms: profile.lastEnd === null ? null : Math.round(end - profile.lastEnd),
          calls,
          gaps,
        }),
      )
    }
  }
}
