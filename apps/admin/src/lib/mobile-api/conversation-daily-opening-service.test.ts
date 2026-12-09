/** C5: the daily opening is built once per local day from the closed
 * yesterday, respects the current clinical policy and never blocks the app. */

import type { DailyOpeningYesterday } from '@mpp/agent/daily-opening'
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { replyFixture } from './__fixtures__/conversation-meal-reply'
import { clinical, owner } from './__fixtures__/feedback-v2-source'
import { createConversationDailyOpeningRoute } from './conversation-daily-opening-route'
import {
  type ConversationDailyOpeningPorts,
  createConversationDailyOpeningService,
  createSupabaseConversationDailyOpeningPorts,
  type DailyOpeningFacts,
  dailyOpeningProviderMessageId,
  dailyOpeningVisibility,
  type StoredDailyOpening,
} from './conversation-daily-opening-service'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { readCurrentClinicalState } from './current-clinical-state'
import type { MobileRouteRuntime } from './route'

function auth() {
  const a = structuredClone(replyFixture().auth)
  a.userId = owner
  a.patient.id = owner
  a.patient.name = 'Roberto Silva'
  return a
}
const YESTERDAY: DailyOpeningYesterday = {
  local_date: '2026-11-02',
  day_closed: true,
  day_status: 'complete',
  current_protocol: 'recomposicao',
  calories_consumed: 1446,
  calories_target: 1843,
  daily_balance: -397,
  exercise_calories: 0,
  exercise_energy_complete: true,
}
const FACTS: DailyOpeningFacts = {
  yesterday: YESTERDAY,
  designDeficit: 500,
  today: { calories_kcal: 1843, protein_g: 149 },
  progress: { deficit_block: 5100, blocks_completed: 0 },
  blockCompletedYesterday: false,
}
function ports(over: { state?: ReturnType<typeof clinical>; facts?: DailyOpeningFacts } = {}) {
  const rows = new Map<string, unknown>()
  const p = {
    captureClinical: vi.fn(async (id: string) =>
      readCurrentClinicalState(over.state ?? clinical(), id),
    ),
    readFacts: vi.fn(async () => over.facts ?? FACTS),
    readStored: vi.fn(
      async (_owner: string, id: string): Promise<StoredDailyOpening | null> =>
        (rows.get(id) as StoredDailyOpening | undefined) ?? null,
    ),
    insert: vi.fn(async (_owner: string, id: string, stored: StoredDailyOpening) => {
      if (rows.has(id)) return false
      rows.set(id, structuredClone(stored))
      return true
    }),
  } satisfies ConversationDailyOpeningPorts
  return { p, rows }
}
const at = (iso: string) => () => new Date(iso)
function withPolicy(
  change: (policy: ReturnType<typeof projectCurrentClinicalPublicPolicy>) => void,
): typeof projectCurrentClinicalPublicPolicy {
  return (state) => {
    const policy = structuredClone(projectCurrentClinicalPublicPolicy(state))
    change(policy)
    return policy
  }
}

describe('C5 daily opening service', () => {
  it('builds the opening once for the local day and replays it on the next open', async () => {
    const { p, rows } = ports()
    const service = createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z'))
    const first = await service.read(auth(), 'request-id')
    expect(first?.text.split('\n').slice(0, 2)).toEqual([
      'Bom dia, Roberto!',
      'Seu déficit de ontem foi de 897 kcal.',
    ])
    expect([...rows.keys()]).toEqual([dailyOpeningProviderMessageId(owner, '2026-11-03')])
    expect(p.readFacts).toHaveBeenCalledWith(
      owner,
      '2026-11-03',
      '2026-11-02',
      'UTC',
      new Date('2026-11-03T10:00:00Z'),
    )
    const second = await service.read(auth(), 'request-id')
    expect(second).toEqual(first)
    expect(p.readFacts).toHaveBeenCalledTimes(1)
  })
  it('a concurrent open that lost the insert returns the stored winner', async () => {
    const { p, rows } = ports()
    const first = await createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z')).read(
      auth(),
      'request-id',
    )
    const winner = rows.get(
      dailyOpeningProviderMessageId(owner, '2026-11-03'),
    ) as StoredDailyOpening
    rows.clear()
    p.insert.mockImplementationOnce(async (_o, id) => {
      rows.set(id, winner)
      return false
    })
    p.readStored.mockResolvedValueOnce(null)
    const value = await createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z')).read(
      auth(),
      'request-id',
    )
    expect(value).toEqual(first)
  })
  it('before 5h an unclosed yesterday is not frozen into the day', async () => {
    const facts = { ...FACTS, yesterday: { ...YESTERDAY, day_closed: false } }
    const early = ports({ facts })
    expect(
      await createConversationDailyOpeningService(early.p, at('2026-11-03T03:00:00Z')).read(
        auth(),
        'request-id',
      ),
    ).toBeNull()
    expect(early.p.insert).not.toHaveBeenCalled()
    const later = ports({ facts })
    const value = await createConversationDailyOpeningService(
      later.p,
      at('2026-11-03T08:00:00Z'),
    ).read(auth(), 'request-id')
    // After 05:00 it is answered, but never stored while yesterday is open.
    expect(value?.facts.yesterday.verdict).toBe('not_closed')
    expect(later.p.insert).not.toHaveBeenCalled()
  })
  it('the 05:00 wait looks at the real verdict even when the balance is hidden', async () => {
    const facts = { ...FACTS, yesterday: { ...YESTERDAY, day_closed: false } }
    const { p } = ports({ facts })
    const hideCalories = withPolicy((policy) => {
      policy.hide.calories = true
    })
    expect(
      await createConversationDailyOpeningService(p, at('2026-11-03T03:00:00Z'), hideCalories).read(
        auth(),
        'request-id',
      ),
    ).toBeNull()
    expect(p.insert).not.toHaveBeenCalled()
  })
  it('a later read under a stricter policy rebuilds the stored text with less', async () => {
    const { p } = ports()
    const first = await createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z')).read(
      auth(),
      'request-id',
    )
    expect(first?.text).toContain('897')
    const paused = withPolicy((policy) => {
      policy.pause_weight_loss_guidance = true
    })
    const second = await createConversationDailyOpeningService(
      p,
      at('2026-11-03T11:00:00Z'),
      paused,
    ).read(auth(), 'request-id')
    expect(second?.text.split('\n')).toEqual([
      'Bom dia, Roberto!',
      'Quando quiser, me envie sua primeira refeição.',
    ])
    expect(p.readFacts).toHaveBeenCalledTimes(1)
    // The same policy as at storage replays the stored bytes.
    const third = await createConversationDailyOpeningService(p, at('2026-11-03T12:00:00Z')).read(
      auth(),
      'request-id',
    )
    expect(third).toEqual(first)
  })
  it('a protocol changed since the close keeps the number of yesterday out', async () => {
    const { p } = ports({ facts: { ...FACTS, designDeficit: null } })
    const value = await createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z')).read(
      auth(),
      'request-id',
    )
    expect(value?.facts.yesterday.verdict).toBe('hidden')
    expect(value?.text).not.toContain('897')
    expect(value?.text).not.toContain('397')
  })
  it('refuses a clinical state of another owner', async () => {
    const { p } = ports()
    p.captureClinical.mockResolvedValueOnce(readCurrentClinicalState(clinical(), owner))
    const other = auth()
    other.userId = '20000000-0000-4000-8000-000000000002'
    await expect(
      createConversationDailyOpeningService(p, at('2026-11-03T10:00:00Z')).read(
        other,
        'request-id',
      ),
    ).rejects.toThrow()
  })
})

describe('C5 daily opening route', () => {
  const runtime = (): MobileRouteRuntime => ({
    authenticate: vi.fn().mockResolvedValue(auth()),
    authorizeEntitlement: vi.fn().mockResolvedValue(undefined),
    createServiceClient: vi.fn().mockReturnValue({} as ServiceClient),
    createRequestId: vi.fn().mockReturnValue('request-id'),
  })
  const get = () => new Request('https://example.test/api/mobile/v1/conversation/daily-opening')
  it('is off by default and reads nothing', async () => {
    const { p } = ports()
    const closeDays = vi.fn(async () => undefined)
    const route = createConversationDailyOpeningRoute({
      runtime: runtime(),
      ports: () => p,
      env: {},
      closeDays,
    })
    const response = await route(get())
    expect(response.status).toBe(200)
    expect((await response.json()).data).toEqual({ daily_opening: null })
    expect(response.headers.get('Cache-Control')).toBe('no-store')
    expect(p.captureClinical).not.toHaveBeenCalled()
    expect(closeDays).not.toHaveBeenCalled()
  })
  it('closes open days first, then answers the opening when the flag is on', async () => {
    const { p } = ports()
    const order: string[] = []
    p.captureClinical.mockImplementationOnce(async (id: string) => {
      order.push('read')
      return readCurrentClinicalState(clinical(), id)
    })
    const route = createConversationDailyOpeningRoute({
      runtime: runtime(),
      ports: () => p,
      env: { MOBILE_CONVERSATION_DAILY_OPENING_ENABLED: 'true' },
      clock: at('2026-11-03T10:00:00Z'),
      closeDays: async () => {
        order.push('close')
      },
    })
    const body = await (await route(get())).json()
    expect(order).toEqual(['close', 'read'])
    expect(body.data.daily_opening).toMatchObject({
      schema: 'conversation.daily-opening.v1',
      local_date: '2026-11-03',
    })
  })
  it('a failed read never blocks the conversation', async () => {
    const { p } = ports()
    p.readFacts.mockRejectedValueOnce(new Error('db down'))
    const spy = vi.spyOn(console, 'error').mockImplementation(() => undefined)
    const route = createConversationDailyOpeningRoute({
      runtime: runtime(),
      ports: () => p,
      env: { MOBILE_CONVERSATION_DAILY_OPENING_ENABLED: 'true' },
      clock: at('2026-11-03T10:00:00Z'),
      closeDays: async () => undefined,
    })
    const response = await route(get())
    expect(response.status).toBe(200)
    expect((await response.json()).data).toEqual({ daily_opening: null })
    spy.mockRestore()
  })
})

describe('C5 Supabase ports', () => {
  function db(insertError: { code: string } | null) {
    const inserted: unknown[] = []
    const client = {
      from: vi.fn(() => ({
        insert: vi.fn(async (row: unknown) => {
          inserted.push(row)
          return { error: insertError }
        }),
      })),
      rpc: vi.fn(),
    }
    return { client: client as unknown as ServiceClient, inserted }
  }
  const opening = {
    schema: 'conversation.daily-opening.v1' as const,
    local_date: '2026-11-03',
    text: 'Bom dia!',
    facts: {
      yesterday: { local_date: null, verdict: 'not_closed' as const, kcal: null },
      today: { calories_kcal: null, protein_g: null },
      block: null,
      incentive_id: null,
    },
  }
  it('stores one Flow assistant message with the opening in its payload', async () => {
    const { client, inserted } = db(null)
    const id = dailyOpeningProviderMessageId(owner, '2026-11-03')
    expect(id).toBe(`mobile_flow/${owner}/daily-opening/2026-11-03/assistant`)
    expect(
      await createSupabaseConversationDailyOpeningPorts(client).insert(
        owner,
        id,
        { opening, input: { stored: 'input' } },
        new Date('2026-11-03T10:00:00Z'),
        'request-id',
      ),
    ).toBe(true)
    expect(inserted[0]).toMatchObject({
      user_id: owner,
      direction: 'out',
      role: 'assistant',
      provider: 'mobile_flow',
      provider_message_id: id,
      content: 'Bom dia!',
      raw_payload: {
        conversation_id: 'flow',
        kind: 'daily_opening',
        request_id: 'request-id',
        daily_opening: opening,
        daily_opening_input: { stored: 'input' },
      },
    })
  })
  it('a unique violation means another open already stored it', async () => {
    const { client } = db({ code: '23505' })
    expect(
      await createSupabaseConversationDailyOpeningPorts(client).insert(
        owner,
        'x',
        { opening, input: {} },
        new Date(),
        'request-id',
      ),
    ).toBe(false)
  })
  it('any other error throws', async () => {
    const { client } = db({ code: '42501' })
    await expect(
      createSupabaseConversationDailyOpeningPorts(client).insert(
        owner,
        'x',
        { opening, input: {} },
        new Date(),
        'request-id',
      ),
    ).rejects.toThrow()
  })
})

describe('C5 visibility follows the current clinical policy (same rules as the v2/v3 mask)', () => {
  const policy = () =>
    structuredClone(projectCurrentClinicalPublicPolicy(readCurrentClinicalState(clinical(), owner)))
  it('shows everything on a complete, unrestricted plan', () => {
    expect(dailyOpeningVisibility(policy())).toEqual({
      calories_target: true,
      protein_target: true,
      yesterday_balance: true,
      block: true,
      incentive: true,
    })
  })
  it('a pause hides every number and the weight-loss encouragement', () => {
    const p = policy()
    p.pause_weight_loss_guidance = true
    expect(Object.values(dailyOpeningVisibility(p)).every((v) => v === false)).toBe(true)
  })
  it('an incomplete assessment hides targets, balance and block', () => {
    const p = policy()
    p.assessment = 'incomplete'
    expect(dailyOpeningVisibility(p)).toMatchObject({
      calories_target: false,
      protein_target: false,
      yesterday_balance: false,
      block: false,
    })
  })
  it.each([
    ['calories', { calories_target: false, yesterday_balance: false }],
    ['protein', { protein_target: false }],
    ['balance', { yesterday_balance: false }],
    ['budget', { yesterday_balance: false }],
    ['block', { block: false }],
    ['objective', { block: false }],
  ] as const)('hide.%s', (flag, hidden) => {
    const p = policy()
    p.hide[flag] = true
    const v = dailyOpeningVisibility(p)
    expect(v).toMatchObject(hidden)
    expect(v.incentive).toBe(false)
  })
})
