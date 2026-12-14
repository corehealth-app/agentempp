/**
 * Audit 2026-12-14 — o "bom dia" fechava o dia pelo caminho antigo.
 *
 * Caso real (staging): 09/12 foi fechado em 10/12 14:48:38 UTC por
 * `GET /conversation/daily-opening`, antes do `/today`, sem gravar o
 * comprovante clínico (`private.mobile_clinical_closed_day_evidence`). Sem
 * comprovante, o Flow não mostra o balanço daquele dia.
 */
import { DayCloseMemoryDb } from '@mpp/agent/testing/day-close-memory-db'
import type { ServiceClient } from '@mpp/db'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { clinical, owner } from './__fixtures__/feedback-v2-source'
import type { MobileAuthContext } from './auth'
import { createClinicalCloseDaysEffect } from './clinical-close-days-effect'
import {
  clinicalCloseCommandSchema,
  clinicalClosedResultSchema,
  clinicalCloseError,
} from './clinical-day-close-contracts'
import type { createClinicalDayCloseService } from './clinical-day-close-service'
import { createConversationDailyOpeningRoute } from './conversation-daily-opening-route'
import type { ConversationDailyOpeningPorts } from './conversation-daily-opening-service'
import {
  type ClinicalHttpDependencies,
  createCurrentClinicalGetRoute,
} from './current-clinical-http'
import type { createCurrentClinicalReadModel } from './current-clinical-read-model'
import type { CurrentClinicalRuntimeSelection } from './current-clinical-runtime-switch'
import { readCurrentClinicalState } from './current-clinical-state'
import { MobileApiError } from './http'
import type { MobileRouteRuntime } from './route'

const YESTERDAY = '2026-12-09'
const NOW = new Date('2026-12-10T14:48:38Z')
const ZONE = 'America/Sao_Paulo'
const ON = {
  MOBILE_DAY_CLOSE_FROM: '2026-11-01',
  MOBILE_DAY_CLOSE_PROJECT_REF: 'xitugspwfxkcluxvrdeg',
  NEXT_PUBLIC_SUPABASE_URL: 'https://xitugspwfxkcluxvrdeg.supabase.co',
}
const CURRENT: CurrentClinicalRuntimeSelection = {
  mode: 'current',
  storageOrigin: ON.NEXT_PUBLIC_SUPABASE_URL,
}
const auth = (): MobileAuthContext => ({
  userId: owner,
  authUserId: 'b3b01000-0000-4000-8000-000000003801',
  accessToken: 'synthetic-only',
  identity: {
    id: 'b3b01000-0000-4000-8000-000000003801',
    email: null,
    emailConfirmedAt: null,
  },
  patient: {
    id: owner,
    authUserId: 'b3b01000-0000-4000-8000-000000003801',
    email: null,
    name: null,
    locale: 'pt-BR',
    timezone: ZONE,
    country: 'BR',
    countryConfirmed: true,
    status: 'active',
  },
})
/** The shared clinical fixture at the instant and in the zone of the real case. */
function decemberTenth() {
  const state = clinical()
  const now = { observed_at: '2026-12-10T14:48:38.000001Z', date: '2026-12-10', timezone: ZONE }
  return {
    ...state,
    ...now,
    body: { ...state.body, timezone: ZONE },
    safety: { ...state.safety, ...now },
  }
}
const closedResult = (date: string) =>
  clinicalClosedResultSchema.parse({
    date,
    closed: true,
    dryRun: false,
    late: true,
    detail: {
      caloriesConsumed: 1500,
      exerciseCalories: 0,
      storedCaloriesTarget: 2000,
      caloriesTarget: 2000,
      storedProteinTarget: 130,
      proteinTarget: 130,
      dayStatus: 'complete',
      xpEarned: 15,
      blockCredit: 1000,
      newBadges: [],
      progress: {
        xpTotal: 15,
        level: 1,
        currentStreak: 1,
        longestStreak: 1,
        blocksCompleted: 0,
        deficitBlock: 1000,
        badgesEarned: [],
        lastActiveDate: date,
      },
    },
  })

function harness() {
  // The original closer, if anything called it, would find its switch on.
  for (const [name, value] of Object.entries(ON)) vi.stubEnv(name, value)
  const db = new DayCloseMemoryDb()
  db.addAccount({
    userId: owner,
    profile: { current_protocol: 'recomposicao', deficit_level: 500 },
  })
  db.registerMeal({
    userId: owner,
    date: YESTERDAY,
    consumedAt: `${YESTERDAY}T15:00:00Z`,
    kcal: 1500,
    proteinG: 100,
    mealType: 'almoco',
    caloriesTarget: 2000,
    proteinTarget: 130,
  })
  // Any write of the original closer is a failure of this test.
  db.failWith = (operation) => (operation.kind === 'select' ? null : 'Legacy writer forbidden')
  const steps: string[] = []
  const evidence: string[] = []
  // Stands for apply_mobile_clinical_day_close: closes the row AND proves it.
  const run = vi.fn<ReturnType<typeof createClinicalDayCloseService>['run']>(async (_a, input) => {
    const command = clinicalCloseCommandSchema.parse(input)
    if (command.date === null)
      return { kind: 'unchanged', reset: { applied: false, reason: 'unchanged' } }
    steps.push(`close ${command.date}`)
    const row = db.tables.daily_snapshots.find(({ date }) => date === command.date)
    if (row) Object.assign(row, { day_closed: true, day_status: 'complete', daily_balance: -500 })
    for (const progress of db.tables.user_progress) progress.last_active_date = command.date
    evidence.push(command.date)
    return closedResult(command.date)
  })
  const admission = { owner } as Awaited<
    ReturnType<ReturnType<typeof createCurrentClinicalReadModel>['preflight']>
  >
  const preflight = vi.fn(async (_auth: MobileAuthContext, _url: string, _endpoint: string) => {
    steps.push('admission')
    return admission
  })
  const today = vi.fn(async () => ({ current_protocol: 'recomposicao' }))
  const dependencies = {
    createReadModel: () =>
      ({ preflight, today }) as unknown as ReturnType<typeof createCurrentClinicalReadModel>,
    applyDaily: vi.fn(async () => {
      steps.push('today target')
    }),
    closeDays: createClinicalCloseDaysEffect({ env: ON, now: NOW, createService: () => ({ run }) }),
  } satisfies ClinicalHttpDependencies
  const ports = {
    captureClinical: async (id) => readCurrentClinicalState(decemberTenth(), id),
    async readFacts(id, _today, yesterday) {
      const row = db.snapshot(id, yesterday)
      steps.push(`read ${yesterday} ${row?.day_closed ? 'closed' : 'open'}`)
      return {
        yesterday: {
          local_date: yesterday,
          day_closed: row?.day_closed === true,
          day_status: String(row?.day_status),
          current_protocol: 'recomposicao',
          calories_consumed: 1500,
          calories_target: 2000,
          daily_balance: row?.day_closed ? -500 : null,
          exercise_calories: 0,
          exercise_energy_complete: true,
        },
        designDeficit: 500,
        today: { calories_kcal: 2000, protein_g: 130 },
        progress: { deficit_block: 1000, blocks_completed: 0 },
        blockCompletedYesterday: false,
      }
    },
    readStored: async () => null,
    insert: async () => true,
  } satisfies ConversationDailyOpeningPorts
  const runtime: MobileRouteRuntime = {
    authenticate: async () => auth(),
    authorizeEntitlement: async () => {},
    createServiceClient: () => db.client,
    createRequestId: () => 'request-daily-opening',
  }
  const legacy = vi.fn(async () => {
    steps.push('legacy close')
  })
  const opening = (
    selection: CurrentClinicalRuntimeSelection,
    over: Partial<ClinicalHttpDependencies> = {},
  ) =>
    createConversationDailyOpeningRoute({
      runtime,
      ports: () => ports,
      env: { MOBILE_CONVERSATION_DAILY_OPENING_ENABLED: 'true' },
      clock: () => NOW,
      closeDays: legacy,
      selection: () => selection,
      clinical: () => ({ ...dependencies, ...over }),
    })(new Request('https://bodyflow.test/api/mobile/v1/conversation/daily-opening'))
  const todayRoute = () =>
    createCurrentClinicalGetRoute(
      'today',
      runtime,
      dependencies,
      () => false,
    )(new Request('https://bodyflow.test/api/mobile/v1/today?clinical_policy=current_clinical_v1'))
  return {
    db,
    run,
    steps,
    evidence,
    preflight,
    dependencies,
    legacy,
    ports,
    runtime,
    opening,
    todayRoute,
  }
}
afterEach(() => {
  vi.restoreAllMocks()
  vi.unstubAllEnvs()
})

describe('daily opening of 2026-12-10 with 2026-12-09 still open', () => {
  it('closes 09/12 through the clinical path before /today, with its proof', async () => {
    const h = harness()
    vi.spyOn(console, 'info').mockImplementation(() => {})
    const response = await h.opening(CURRENT)
    expect(response.status).toBe(200)
    const { daily_opening } = (await response.json()).data
    expect(daily_opening).toMatchObject({ local_date: '2026-12-10' })
    // The exact sequence of GET /today, then the read of the closed day.
    expect(h.steps).toEqual([
      'admission',
      'today target',
      `close ${YESTERDAY}`,
      `read ${YESTERDAY} closed`,
    ])
    expect(h.evidence).toEqual([YESTERDAY])
    expect(h.legacy).not.toHaveBeenCalled()
    expect(h.db.writes).toEqual([])
    // The app's plain URL must not make an account on hold refuse the close.
    expect(h.preflight.mock.calls[0]?.slice(1)).toEqual([
      'https://bodyflow.test/api/mobile/v1/conversation/daily-opening?clinical_policy=current_clinical_v1',
      'today',
    ])

    // /today arrives later: nothing is left to close, and no error.
    expect((await h.todayRoute()).status).toBe(200)
    expect(h.evidence).toEqual([YESTERDAY])
  })

  it.each([
    'busy',
    'changed',
    'unavailable',
  ] as const)('a close refused to the end (%s): no error for the person and no original closer', async (kind) => {
    const h = harness()
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    h.run.mockRejectedValue(clinicalCloseError(kind))
    const response = await h.opening(CURRENT)
    expect(response.status).toBe(200)
    expect((await response.json()).data.daily_opening).toMatchObject({ local_date: '2026-12-10' })
    expect(h.steps.at(-1)).toBe(`read ${YESTERDAY} open`)
    // One more try after a conflict, none after a real failure.
    expect(h.run).toHaveBeenCalledTimes(kind === 'unavailable' ? 1 : 2)
    expect(h.legacy).not.toHaveBeenCalled()
    expect(h.db.writes).toEqual([])
    expect(logged).toHaveBeenCalledWith('[mobile-api] daily_opening_close_failed', {
      request_id: 'request-daily-opening',
      scope: 'mobile_api_v1',
      error_name: 'UnknownError',
      error_code: `mobile_clinical_close_${kind}`,
    })
  })

  it.each([
    'busy',
    'changed',
  ] as const)('the opening and /today together: whoever gets %s tries once more and both answer', async (kind) => {
    vi.spyOn(console, 'info').mockImplementation(() => {})
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    for (const route of ['opening', 'today'] as const)
      for (const step of ['daily', 'close'] as const) {
        const h = harness()
        if (step === 'close') h.run.mockRejectedValueOnce(clinicalCloseError(kind))
        else
          h.dependencies.applyDaily.mockRejectedValueOnce(
            new MobileApiError(409, `mobile_clinical_daily_${kind}`, 'private text'),
          )
        const response = await (route === 'opening' ? h.opening(CURRENT) : h.todayRoute())
        expect(response.status).toBe(200)
        expect(h.evidence).toEqual([YESTERDAY])
        expect(h.db.writes).toEqual([])
      }
    expect(JSON.stringify(logged.mock.calls)).not.toContain('daily_opening_close_failed')
  })

  it('the mounted route takes the same decision as /today, from the environment', async () => {
    const h = harness()
    vi.stubEnv('MOBILE_CURRENT_CLINICAL_PROJECT_REF', 'xitugspwfxkcluxvrdeg')
    vi.spyOn(console, 'error').mockImplementation(() => {})
    const rpc = vi.fn(async (_name: string) => ({ data: null, error: { code: 'XX000' } }))
    const client = { from: h.db.client.from.bind(h.db.client), rpc } as unknown as ServiceClient
    const route = () =>
      createConversationDailyOpeningRoute({
        runtime: { ...h.runtime, createServiceClient: () => client },
        ports: () => h.ports,
        env: { MOBILE_CONVERSATION_DAILY_OPENING_ENABLED: 'true' },
        clock: () => NOW,
        closeDays: h.legacy,
      })(new Request('https://bodyflow.test/api/mobile/v1/conversation/daily-opening'))
    expect((await route()).status).toBe(200)
    expect(rpc.mock.calls[0]?.[0]).toMatch(/clinical/u)
    expect(h.legacy).not.toHaveBeenCalled()

    vi.stubEnv('MOBILE_CURRENT_CLINICAL_PROJECT_REF', '')
    rpc.mockClear()
    expect((await route()).status).toBe(200)
    expect(rpc).not.toHaveBeenCalled()
    expect(h.legacy).toHaveBeenCalledTimes(1)
  })

  it('a day /today has just closed is not an error', async () => {
    const h = harness()
    vi.spyOn(console, 'info').mockImplementation(() => {})
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    h.run.mockResolvedValueOnce({
      date: YESTERDAY,
      closed: false,
      late: true,
      skipReason: 'already_closed',
    } as never)
    expect((await h.opening(CURRENT)).status).toBe(200)
    expect(h.legacy).not.toHaveBeenCalled()
    expect(logged).not.toHaveBeenCalled()
  })

  it.each([
    'admission',
    'today target',
  ] as const)('a refused %s is contained, and the day is left for /today', async (step) => {
    const h = harness()
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    const refusal = new MobileApiError(409, 'mobile_clinical_daily_busy', 'private text')
    if (step === 'admission') h.preflight.mockRejectedValue(refusal)
    else h.dependencies.applyDaily.mockRejectedValue(refusal)
    const response = await h.opening(CURRENT)
    expect(response.status).toBe(200)
    expect((await response.json()).data.daily_opening).not.toBeNull()
    expect(h.run).not.toHaveBeenCalled()
    expect(h.legacy).not.toHaveBeenCalled()
    expect(logged).toHaveBeenCalledWith(
      '[mobile-api] daily_opening_close_failed',
      expect.objectContaining({ error_code: 'mobile_clinical_daily_busy' }),
    )
    expect(JSON.stringify(logged.mock.calls)).not.toContain('private text')
  })

  it('outside the clinical mode nothing changes; a bad clinical target closes nothing', async () => {
    const legacy = harness()
    expect((await legacy.opening({ mode: 'legacy' })).status).toBe(200)
    expect(legacy.steps).toEqual(['legacy close', `read ${YESTERDAY} open`])
    const unavailable = harness()
    expect((await unavailable.opening({ mode: 'unavailable' })).status).toBe(200)
    expect(unavailable.steps).toEqual([`read ${YESTERDAY} open`])
  })

  it('logs the closed code and the SQLSTATE of a failed close, never the database text', async () => {
    const h = harness()
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    // Synthetic message; the code is the duplicate key found behind 10/12 14:39 UTC.
    const rpc = vi.fn(async () => ({
      data: null,
      error: { code: '23505', message: `Key (user_id)=(${owner}) already exists`, details: owner },
    }))
    const client = { from: h.db.client.from.bind(h.db.client), rpc } as unknown as ServiceClient
    const closeDays = createClinicalCloseDaysEffect({ env: ON, now: NOW })
    const response = await h.opening(CURRENT, {
      closeDays: (scope) => closeDays({ ...scope, supabase: client }),
    })
    expect(response.status).toBe(200)
    const closed = { error_code: 'mobile_clinical_close_unavailable', sqlstate: '23505' }
    expect(logged).toHaveBeenCalledWith(
      '[mobile-api] day_close_failed',
      expect.objectContaining(closed),
    )
    expect(logged).toHaveBeenCalledWith(
      '[mobile-api] daily_opening_close_failed',
      expect.objectContaining({ ...closed, request_id: 'request-daily-opening' }),
    )
    expect(JSON.stringify(logged.mock.calls)).not.toContain(owner)
    expect(await response.text()).not.toContain('23505')
  })
})
