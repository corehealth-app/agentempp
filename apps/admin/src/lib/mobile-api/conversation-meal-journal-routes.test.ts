import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { journalAuth, journalClinical } from './__fixtures__/conversation-journal'
import { writerEpoch, writerOwner } from './__fixtures__/conversation-meal-writer'
import { createConversationMealJournalRoutes } from './conversation-meal-journal-routes'
import type { MobileRouteRuntime } from './route'

function setup() {
  const read = vi.fn().mockResolvedValue({
      schema: 'conversation.journal-page.v1',
      auth_user_id: journalAuth().authUserId,
      owner_id: writerOwner,
      epoch: writerEpoch,
      observed_at: journalClinical().observed_at,
      items: [],
      has_more: false,
      next_cursor: null,
    }),
    service = vi.fn(() => ({ read })),
    enabled = vi.fn(() => true),
    runtime: MobileRouteRuntime = {
      createServiceClient: () => ({}) as ServiceClient,
      authenticate: vi.fn(async () => journalAuth()),
      authorizeEntitlement: vi.fn(async () => {}),
      createRequestId: () => 'journal-route-test',
    }
  return {
    read,
    service,
    enabled,
    runtime,
    routes: createConversationMealJournalRoutes({ enabled, service }, runtime),
  }
}
function request(query = '', headers: Record<string, string> = {}) {
  return new Request(`https://app.invalid/api/mobile/v1/conversation/journal${query}`, {
    headers: {
      'X-Conversation-Owner': writerOwner,
      'X-Conversation-Epoch': writerEpoch,
      ...headers,
    },
  })
}
describe('read-only authenticated conversation journal GET', () => {
  it('negotiates presentation2 only on actual journal2 and keeps legacy journal literal', async () => {
    const f = setup(),
      read2 = vi.fn().mockResolvedValue({ schema: 'conversation.journal-page.v2' }),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, service: f.service, version2Service: () => ({ read: read2 }) },
        f.runtime,
      )
    const r = await routes.GET(
      request('?version=2', { 'X-Conversation-Feedback-Presentation': '2' }),
    )
    expect(r.headers.get('X-Conversation-Feedback-Presentation')).toBe('2')
    expect(r.headers.get('Vary')).toBe('Authorization, X-Conversation-Feedback-Presentation')
    expect(read2).toHaveBeenCalledWith(
      journalAuth(),
      { epoch: writerEpoch, limit: 10, cursor: null },
      '2',
    )
    const old = await routes.GET(request('', { 'X-Conversation-Feedback-Presentation': '2' }))
    expect(old.headers.get('X-Conversation-Feedback-Presentation')).toBeNull()
    expect(f.read).toHaveBeenCalledWith(journalAuth(), {
      epoch: writerEpoch,
      limit: 10,
      cursor: null,
    })
  })
  it('selects journal3 additively with readonly Auth and a final original identity check', async () => {
    const f = setup(),
      read3 = vi.fn().mockResolvedValue({
        schema: 'conversation.journal-page.v3',
        mode: 'historical',
        items: [],
      }),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, service: f.service, version3Service: () => ({ read: read3 }) },
        f.runtime,
      ),
      response = await routes.GET(request('?version=3&limit=2&cursor=opaque'))
    expect(response.status).toBe(200)
    expect(read3).toHaveBeenCalledWith(journalAuth(), {
      epoch: writerEpoch,
      limit: 2,
      cursor: 'opaque',
    })
    expect(f.read).not.toHaveBeenCalled()
    expect(f.runtime.authenticate).toHaveBeenCalledTimes(2)
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect((await response.json()).data.schema).toBe('conversation.journal-page.v3')
  })
  it('passes the split-workout request to journal3 only when asked, and echoes it (W10)', async () => {
    const f = setup(),
      read3 = vi.fn().mockResolvedValue({
        schema: 'conversation.journal-page.v3',
        mode: 'historical',
        items: [],
      }),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, service: f.service, version3Service: () => ({ read: read3 }) },
        f.runtime,
      ),
      asked = await routes.GET(
        request('?version=3&limit=2', { 'X-Conversation-Workout-Activities': '1' }),
      ),
      plain = await routes.GET(request('?version=3&limit=2'))
    expect(read3).toHaveBeenNthCalledWith(1, journalAuth(), {
      epoch: writerEpoch,
      limit: 2,
      cursor: null,
      workoutActivities: true,
    })
    expect(read3).toHaveBeenNthCalledWith(2, journalAuth(), {
      epoch: writerEpoch,
      limit: 2,
      cursor: null,
    })
    expect(asked.headers.get('X-Conversation-Workout-Activities')).toBe('1')
    expect(plain.headers.get('X-Conversation-Workout-Activities')).toBeNull()
    for (const r of [asked, plain])
      expect(r.headers.get('vary')).toBe(
        'Authorization, X-Conversation-Turns, X-Conversation-Workout-Activities',
      )
    const legacy = await routes.GET(
      request('?version=2', { 'X-Conversation-Workout-Activities': '1' }),
    )
    expect(legacy.headers.get('X-Conversation-Workout-Activities')).toBeNull()
  })
  it('uses actual Auth/entitlement, owner/epoch preconditions and the standard no-store envelope', async () => {
    const f = setup(),
      response = await f.routes.GET(request('?limit=2&cursor=opaque'))
    expect(response.status).toBe(200)
    expect(f.runtime.authenticate).toHaveBeenCalledTimes(1)
    expect(f.runtime.authorizeEntitlement).toHaveBeenCalledTimes(1)
    expect(f.read).toHaveBeenCalledWith(journalAuth(), {
      epoch: writerEpoch,
      limit: 2,
      cursor: 'opaque',
    })
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect(response.headers.get('vary')).toBe('Authorization')
    expect((await response.json()).meta).toEqual({
      api_version: 'v1',
      request_id: 'journal-route-test',
    })
    expect(Object.keys(f.routes)).toEqual(['GET'])
  })
  it('defaults to ten without cursor or any command hash requirement', async () => {
    const f = setup()
    expect((await f.routes.GET(request())).status).toBe(200)
    expect(f.read).toHaveBeenCalledWith(journalAuth(), {
      epoch: writerEpoch,
      limit: 10,
      cursor: null,
    })
  })
  it.each([
    '?limit=0',
    '?limit=26',
    '?limit=1.5',
    '?limit=01',
    '?limit=',
    '?limit=1&limit=2',
    '?cursor=a&cursor=b',
    '?cursor=',
    '?unknown=a',
  ])('rejects closed query %s before service composition', async (query) => {
    const f = setup()
    expect((await f.routes.GET(request(query))).status).toBe(422)
    expect(f.service).not.toHaveBeenCalled()
  })
  it('answers only the comment of one registration, with readonly Auth and the final check', async () => {
    const f = setup(),
      comment = vi.fn().mockResolvedValue({ schema: 'conversation.registration-comment.v1' }),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, service: f.service, commentService: () => ({ read: comment }) },
        f.runtime,
      ),
      response = await routes.GET(request(`?comment=${writerOwner}&kind=meal`))
    expect(response.status).toBe(200)
    expect((await response.json()).data.schema).toBe('conversation.registration-comment.v1')
    expect(comment.mock.calls).toEqual([
      [journalAuth(), { epoch: writerEpoch, registrationId: writerOwner, kind: 'meal' }],
    ])
    expect(f.read).not.toHaveBeenCalled()
    expect(f.runtime.authenticate).toHaveBeenCalledTimes(2)
    expect(f.runtime.authorizeEntitlement).toHaveBeenCalledTimes(1)
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect(response.headers.get('vary')).toBe('Authorization')
  })
  it('keeps the comment away from an account that changed while it was read', async () => {
    const f = setup(),
      comment = vi.fn().mockResolvedValue({ text: 'never leaves' }),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, commentService: () => ({ read: comment }) },
        {
          ...f.runtime,
          authenticate: vi
            .fn()
            .mockResolvedValueOnce(journalAuth())
            .mockResolvedValue({ ...journalAuth(), accessToken: 'another' }),
        },
      ),
      response = await routes.GET(request(`?comment=${writerOwner}&kind=workout`))
    expect(response.status).toBe(409)
    expect(await response.text()).not.toContain('never leaves')
  })
  it.each([
    `?comment=${writerOwner}`,
    '?comment=&kind=meal',
    '?comment=not-a-uuid&kind=meal',
    `?comment=${writerOwner}&kind=water`,
    `?comment=${writerOwner}&kind=meal&limit=1`,
    `?comment=${writerOwner}&kind=meal&version=3`,
    `?comment=${writerOwner}&comment=${writerOwner}&kind=meal`,
    '?kind=meal',
  ])('rejects closed comment query %s before any service', async (query) => {
    const f = setup(),
      comment = vi.fn(),
      routes = createConversationMealJournalRoutes(
        { enabled: () => true, service: f.service, commentService: () => ({ read: comment }) },
        f.runtime,
      )
    expect((await routes.GET(request(query))).status).toBe(422)
    expect(comment).not.toHaveBeenCalled()
    expect(f.service).not.toHaveBeenCalled()
  })
  it('rejects an old patient header before any journal or clinical service', async () => {
    const f = setup()
    expect(
      (await f.routes.GET(request('', { 'X-Conversation-Owner': journalAuth().authUserId })))
        .status,
    ).toBe(409)
    expect(f.service).not.toHaveBeenCalled()
  })
  it.each([
    'X-Conversation-Owner',
    'X-Conversation-Epoch',
  ])('requires actual %s precondition', async (key) => {
    const f = setup()
    expect((await f.routes.GET(request('', { [key]: '' }))).status).toBe(422)
    expect(f.service).not.toHaveBeenCalled()
  })
  it('keeps capability disabled without falling back to old messages', async () => {
    const f = setup()
    f.enabled.mockReturnValue(false)
    expect((await f.routes.GET(request())).status).toBe(503)
    expect(f.service).not.toHaveBeenCalled()
  })
})
