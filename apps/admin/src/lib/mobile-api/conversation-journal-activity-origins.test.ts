/** W10: "fiz 40 min de musculação e 18 min de bike" (P08-067, frase exata)
 * became two workouts. The journal ties the extra one to its message only for
 * a client that asks; everyone else receives byte-identical pages. The page,
 * reconciles and origins are actual local PostgreSQL envelopes
 * (supabase/tests/conversation_journal_activity_origins.sql, `-v capture=1`). */
import { writeFileSync } from 'node:fs'
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import iosFixture from '../../../../ios/BodyFlow/BodyFlowTests/Fixtures/ConversationJournalV3ActivityGroupsFixture.json'
import { journalAuth, journalClinical } from './__fixtures__/conversation-journal'
import {
  CONVERSATION_JOURNAL_ACTIVITIES_HEADER,
  CONVERSATION_JOURNAL_ACTIVITY_ORIGINS_RPC,
  conversationJournalActivitiesRequested,
  parseConversationJournalActivityOrigins,
} from './conversation-journal-activity-origins'
import { createConversationJournalV3Service } from './conversation-journal-v3-service'
import { MobileApiError } from './http'
import golden from './testing/conversation-journal-activity-origins-pg-golden.json'

type Page = typeof golden.page
function harness(
  options: { page?: Page; origins?: (args: Record<string, unknown>) => unknown } = {},
) {
  const page = options.page ?? golden.page,
    original = journalAuth(),
    who = {
      ...original,
      userId: golden.ids.owner_id,
      identity: { ...original.identity, email: 'synthetic-journal-w10@example.invalid' },
      patient: { ...original.patient, id: golden.ids.owner_id },
    },
    state = journalClinical(page.observed_at)
  state.user_id = state.health_state.user_id = who.userId
  state.epoch = page.epoch
  const rpc = vi.fn(async (name: string, args: Record<string, unknown>) => {
      if (name === 'read_conversation_journal_page_v4') return { data: page, error: null }
      if (name === CONVERSATION_JOURNAL_ACTIVITY_ORIGINS_RPC)
        return options.origins ? options.origins(args) : { data: golden.origins, error: null }
      if (name === 'reconcile_conversation_workout') {
        const actual = golden.reconciles.find((r) => r.command_id === args.p_command_id)
        if (!actual) throw new Error('No fabricated workout reconcile')
        return { data: actual.response, error: null }
      }
      if (
        [
          'read_mobile_registration_feedback_v3',
          'capture_mobile_registration_feedback_v3',
          'read_conversation_meal_feedback_source',
          'read_conversation_meal_feedback_v2',
        ].includes(name)
      )
        return { data: null, error: { code: 'SYNTHETIC_OPTIONAL_RECEIPT_ABSENT' } }
      throw new Error(`GET cannot invoke ${name}`)
    }),
    service = createConversationJournalV3Service(
      { rpc, from: vi.fn() } as unknown as ServiceClient,
      {
        auth: {
          verifyAccessToken: async () => who.identity,
          loadPatient: async () => who.patient,
          isAdmin: async () => false,
        },
        clinical: { capture: async () => state },
      },
    )
  const originCalls = () =>
    rpc.mock.calls.filter(([name]) => name === CONVERSATION_JOURNAL_ACTIVITY_ORIGINS_RPC)
  return { who, rpc, service, originCalls }
}
const ids = golden.ids,
  extraEvent = `workout/${ids.extra}`,
  messageEvent = `intake/${ids.intake_id}`
/** Page 1 of a limit-1 read: the extra workout (sealed after its message was
 * admitted) comes first, and its message is only on the next page. */
function extraAlonePage(): Page {
  const page = golden.page,
    item = page.items.find((i) => i.event_id === extraEvent),
    workout = page.workouts.find((w) => w.binding.command_id === ids.extra)
  if (!item || !workout) throw new Error('golden changed')
  return {
    ...page,
    items: [item],
    intakes: [],
    workouts: [workout],
    meal_page: { ...page.meal_page, threads: [], items: [] },
    has_more: true,
    next_cursor: { at: item.at, id: item.event_id },
  } as unknown as Page
}
async function publicPages() {
  const plain = harness(),
    grouped = harness(),
    alone = harness({ page: extraAlonePage() })
  return {
    without_header: await plain.service.read(plain.who, {
      epoch: ids.epoch,
      limit: 25,
      cursor: null,
    }),
    with_header: await grouped.service.read(grouped.who, {
      epoch: ids.epoch,
      limit: 25,
      cursor: null,
      workoutActivities: true,
    }),
    with_header_extra_alone_limit_1: await alone.service.read(alone.who, {
      epoch: ids.epoch,
      limit: 1,
      cursor: null,
      workoutActivities: true,
    }),
  }
}

describe('W10 journal activity groups', () => {
  it('without the request the page is byte-identical to the one before this change', async () => {
    const h = harness(),
      value = await h.service.read(h.who, { epoch: ids.epoch, limit: 25, cursor: null })
    expect(JSON.stringify(value)).toBe(JSON.stringify(golden.public_without_header))
    expect(JSON.stringify(value)).not.toContain('activity_group')
    expect(h.originCalls()).toHaveLength(0)
  })

  it('an explicit false is the same as no request', async () => {
    const h = harness(),
      value = await h.service.read(h.who, {
        epoch: ids.epoch,
        limit: 25,
        cursor: null,
        workoutActivities: false,
      })
    expect(JSON.stringify(value)).toBe(JSON.stringify(golden.public_without_header))
    expect(h.originCalls()).toHaveLength(0)
  })

  it('P08-067: with the request both workouts name the same message, 0 and 1 of 2', async () => {
    const h = harness(),
      value = await h.service.read(h.who, {
        epoch: ids.epoch,
        limit: 25,
        cursor: null,
        workoutActivities: true,
      })
    const message = value.items.find((e) => e.event_id === messageEvent),
      extra = value.items.find((e) => e.event_id === extraEvent)
    expect(message?.input).toEqual({
      channel: 'text',
      text: 'fiz 40 min de musculação e 18 min de bike',
    })
    expect(message?.lineage.command_id).toBe(ids.primary)
    expect(message?.activity_group).toEqual({ intake_id: ids.intake_id, index: 0, count: 2 })
    expect(message?.outcome.record).toMatchObject({
      kind: 'workout',
      activity: { workout_type: 'musculacao', duration_min: 40 },
    })
    expect(extra?.kind).toBe('workout')
    expect(extra?.lineage.command_id).toBe(ids.extra)
    expect(extra?.activity_group).toEqual({ intake_id: ids.intake_id, index: 1, count: 2 })
    expect(extra?.outcome.record).toMatchObject({
      kind: 'workout',
      activity: { workout_type: 'bicicleta', duration_min: 18 },
    })
    // The single-activity message and the meal stay without the field.
    expect(
      value.items
        .filter((e) => e.activity_group)
        .map((e) => e.event_id)
        .sort(),
    ).toEqual([extraEvent, messageEvent].sort())
    // Only the extra is asked for; the message is known from its selection.
    expect(h.originCalls()).toEqual([
      [
        CONVERSATION_JOURNAL_ACTIVITY_ORIGINS_RPC,
        { p_user_id: ids.owner_id, p_expected_epoch: ids.epoch, p_command_ids: [ids.extra] },
      ],
    ])
    // Removing the new field gives back exactly the old bytes.
    const stripped = {
      ...value,
      items: value.items.map(({ activity_group: _group, ...rest }) => rest),
    }
    expect(JSON.stringify(stripped)).toBe(JSON.stringify(golden.public_without_header))
  })

  it('the extra alone on a page still names its message (the message is on the next page)', async () => {
    const h = harness({ page: extraAlonePage() }),
      value = await h.service.read(h.who, {
        epoch: ids.epoch,
        limit: 1,
        cursor: null,
        workoutActivities: true,
      })
    expect(value.items).toHaveLength(1)
    expect(value.items[0]?.activity_group).toEqual({
      intake_id: ids.intake_id,
      index: 1,
      count: 2,
    })
    expect(value.has_more).toBe(true)
  })

  it('a page without split workouts never calls the new RPC, even when asked', async () => {
    const page = golden.page,
      keep = page.items.filter((i) => i.event_id === `intake/${ids.single_intake_id}`),
      alone = {
        ...page,
        items: keep,
        intakes: page.intakes.filter((i) => i.intake.intake_id === ids.single_intake_id),
        workouts: page.workouts.filter((w) => w.binding.command_id === ids.single),
        meal_page: { ...page.meal_page, threads: [], items: [] },
      } as unknown as Page,
      h = harness({ page: alone }),
      value = await h.service.read(h.who, {
        epoch: ids.epoch,
        limit: 25,
        cursor: null,
        workoutActivities: true,
      })
    expect(value.items).toHaveLength(1)
    expect(value.items[0]?.activity_group).toBeUndefined()
    expect(h.originCalls()).toHaveLength(0)
  })

  const refusals: [string, (args: Record<string, unknown>) => unknown, number, string][] = [
    [
      'event_conflict',
      () => ({ data: { action: 'event_conflict' }, error: null }),
      503,
      'conversation_journal_unavailable',
    ],
    [
      'stale_epoch',
      () => ({ data: { action: 'stale_epoch' }, error: null }),
      409,
      'conversation_journal_changed',
    ],
    [
      'database error (migration missing)',
      () => ({ data: null, error: { code: 'PGRST202' } }),
      503,
      'conversation_journal_unavailable',
    ],
    [
      'wrong position',
      () => ({
        data: {
          ...golden.origins,
          origins: [{ ...golden.origins.origins[0], index: 0 }],
        },
        error: null,
      }),
      503,
      'conversation_journal_unavailable',
    ],
    [
      'another message',
      () => ({
        data: {
          ...golden.origins,
          origins: [{ ...golden.origins.origins[0], intake_id: ids.single_intake_id }],
        },
        error: null,
      }),
      503,
      'conversation_journal_unavailable',
    ],
    [
      'another owner',
      () => ({ data: { ...golden.origins, owner_id: ids.intake_id }, error: null }),
      503,
      'conversation_journal_unavailable',
    ],
    [
      'thrown',
      () => {
        throw new Error('network')
      },
      503,
      'conversation_journal_unavailable',
    ],
  ]
  for (const [label, origins, status, code] of refusals)
    it(`refuses the whole page when the origins read is ${label}`, async () => {
      const h = harness({ origins }),
        read = h.service.read(h.who, {
          epoch: ids.epoch,
          limit: 25,
          cursor: null,
          workoutActivities: true,
        })
      await expect(read).rejects.toBeInstanceOf(MobileApiError)
      await expect(read).rejects.toMatchObject({ status, code })
    })

  // The case the RPC exists for: the message is NOT on the page, so only the
  // derived id can catch an answer that points the extra at another message.
  for (const [label, swap] of [
    ['another message', { intake_id: ids.single_intake_id }],
    ['another primary', { primary_command_id: ids.single }],
  ] as const)
    it(`refuses ${label} for an extra alone on its page`, async () => {
      const h = harness({
          page: extraAlonePage(),
          origins: () => ({
            data: { ...golden.origins, origins: [{ ...golden.origins.origins[0], ...swap }] },
            error: null,
          }),
        }),
        read = h.service.read(h.who, {
          epoch: ids.epoch,
          limit: 1,
          cursor: null,
          workoutActivities: true,
        })
      await expect(read).rejects.toMatchObject({
        status: 503,
        code: 'conversation_journal_unavailable',
      })
    })
})

describe('iOS public fixture', () => {
  it('ConversationJournalV3ActivityGroupsFixture.json is the actual service output', async () => {
    const pages = await publicPages()
    if (process.env.W10_WRITE_IOS_FIXTURE === '1')
      writeFileSync(
        new URL(
          '../../../../ios/BodyFlow/BodyFlowTests/Fixtures/ConversationJournalV3ActivityGroupsFixture.json',
          import.meta.url,
        ),
        `${JSON.stringify(
          {
            schema: 'w10.public-journal-activity-groups.v1',
            evidence:
              'Final conversation-journal-v3-service output over the actual rollback SQL page, reconciles and origins of supabase/tests/conversation_journal_activity_origins.sql (P08-067 exact phrase, synthetic ids), with synthetic unit Auth/current policy. Not HTTP/device QA.',
            request_header: { name: CONVERSATION_JOURNAL_ACTIVITIES_HEADER, value: '1' },
            ...pages,
          },
          null,
          2,
        )}\n`,
      )
    expect(JSON.parse(JSON.stringify(pages))).toEqual({
      without_header: iosFixture.without_header,
      with_header: iosFixture.with_header,
      with_header_extra_alone_limit_1: iosFixture.with_header_extra_alone_limit_1,
    })
    expect(JSON.stringify(pages.without_header)).toBe(JSON.stringify(iosFixture.without_header))
    expect(iosFixture.request_header).toEqual({
      name: 'X-Conversation-Workout-Activities',
      value: '1',
    })
  })
})

describe('origins reader and header', () => {
  const expected = { ownerId: ids.owner_id, epoch: ids.epoch, commandIds: [ids.extra] }
  it('reads the actual envelope', () => {
    const value = parseConversationJournalActivityOrigins(golden.origins, expected)
    expect(value.action).toBe('available')
    if (value.action === 'available')
      expect(value.origins.get(ids.extra)).toEqual({
        group: { intake_id: ids.intake_id, index: 1, count: 2 },
        primaryCommandId: ids.primary,
      })
  })
  it('passes refusals through', () => {
    for (const action of ['absent', 'stale_epoch', 'event_conflict'] as const)
      expect(parseConversationJournalActivityOrigins({ action }, expected)).toEqual({ action })
  })
  it('rejects anything not exactly asked for', () => {
    const o = golden.origins.origins[0]
    for (const raw of [
      { ...golden.origins, origins: [] },
      { ...golden.origins, origins: [o, o] },
      { ...golden.origins, origins: [{ ...o, command_id: ids.primary }] },
      { ...golden.origins, origins: [{ ...o, index: 2 }] },
      { ...golden.origins, origins: [{ ...o, primary_command_id: ids.single }] },
      { ...golden.origins, origins: [{ ...o, intake_id: ids.single_intake_id }] },
      { ...golden.origins, origins: [{ ...o, primary_command_id: undefined }] },
      { ...golden.origins, origins: [{ ...o, count: 5 }] },
      { ...golden.origins, origins: [{ ...o, text: 'x' }] },
      { ...golden.origins, epoch: ids.owner_id },
      { ...golden.origins, schema: 'conversation.journal-activity-origins.v2' },
      { ...golden.origins, extra: true },
      { action: 'absent', extra: true },
      null,
    ])
      expect(() => parseConversationJournalActivityOrigins(raw, expected)).toThrow()
  })
  it('is asked only by the exact header value', () => {
    expect(CONVERSATION_JOURNAL_ACTIVITIES_HEADER).toBe('X-Conversation-Workout-Activities')
    const h = (v: string | null) => ({ get: () => v })
    expect(conversationJournalActivitiesRequested(h('1'))).toBe(true)
    for (const v of [null, '', '0', 'true', ' 1', '2'])
      expect(conversationJournalActivitiesRequested(h(v))).toBe(false)
  })
})
