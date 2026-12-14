/** One stored comment for the app that is waiting for it: the real scope,
 * clinical mask and SQL port; only Auth, SQL and the clinical source are fake. */
import type { ServiceClient } from '@mpp/db'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { journalAuth, journalClinical } from './__fixtures__/conversation-journal'
import { writerEpoch, writerOwner } from './__fixtures__/conversation-meal-writer'
import { createConversationRegistrationCommentService } from './conversation-registration-comment-service'
import { FLOW_FAST_KEYS } from './flow-fast-keys'
import { REGISTRATION_EDUCATION_V2_ENV } from './registration-education-v2'

const registrationId = '10000000-0000-4000-8000-0000000000c1'
const TEXT = 'O arroz com o feijão segura a fome até o jantar.'
const entry = (origin = 'pending_registration', source = 'model') => ({
  origin,
  registration_id: registrationId,
  catalog_version: 'registration.education.v2',
  source,
  text: source === 'model' ? TEXT : null,
  model: 'anthropic/claude-haiku-4.5',
  prompt_version: 'flow-education.v1',
  refusal: source === 'model' ? null : 'unsolicited_suggestion',
})
function setup(stored: unknown[] = []) {
  const original = journalAuth(),
    who = {
      ...original,
      identity: { ...original.identity, email: 'synthetic-comment@example.invalid' },
    },
    state = structuredClone(journalClinical()),
    current = {
      identity: who.identity as typeof who.identity | null,
      patient: who.patient,
      admin: false,
      state,
    },
    rpc = vi.fn(async (_name: string, _args: Record<string, unknown>) => ({
      data: stored as unknown,
      error: null as unknown,
    })),
    read = (kind: 'meal' | 'workout' = 'meal') =>
      createConversationRegistrationCommentService({ rpc } as unknown as ServiceClient, {
        auth: {
          verifyAccessToken: async () => current.identity,
          loadPatient: async () => current.patient,
          isAdmin: async () => current.admin,
        },
        clinical: { capture: async () => structuredClone(current.state) },
      }).read(who, { epoch: writerEpoch, registrationId, kind })
  return { who, current, rpc, read }
}

beforeEach(() => {
  vi.stubEnv(REGISTRATION_EDUCATION_V2_ENV, 'true')
  vi.stubEnv('OPENROUTER_API_KEY', 'unit-test-only')
  vi.stubEnv(FLOW_FAST_KEYS.educationAfterReply, 'true')
})
afterEach(() => vi.unstubAllEnvs())

describe('the comment of one registration', () => {
  it.each([
    ['meal', 'pending_registration'],
    ['workout', 'conversation_workout'],
  ] as const)('%s: the stored comment, with one read of the owner own key', async (kind, origin) => {
    const h = setup([entry(origin)])
    expect(await h.read(kind)).toEqual({
      schema: 'conversation.registration-comment.v1',
      auth_user_id: h.who.authUserId,
      owner_id: writerOwner,
      epoch: writerEpoch,
      observed_at: h.current.state.observed_at,
      registration_id: registrationId,
      kind,
      status: 'available',
      text: TEXT,
    })
    expect(h.rpc.mock.calls).toEqual([
      [
        'read_registration_education_v2',
        { p_user_id: writerOwner, p_keys: [{ origin, registration_id: registrationId }] },
      ],
    ])
  })
  it('a refused comment is final: the app shows the text it already has', async () => {
    const h = setup([entry('pending_registration', 'reviewed_template')])
    expect(await h.read()).toMatchObject({ status: 'fixed', text: null })
  })
  it('nothing stored yet is pending, and only under the key that makes the reply go first', async () => {
    expect(await setup().read()).toMatchObject({ status: 'pending', text: null })
    vi.stubEnv(FLOW_FAST_KEYS.educationAfterReply, 'false')
    expect(await setup().read()).toMatchObject({ status: 'fixed', text: null })
    // A stored comment still shows, as in the history.
    expect(await setup([entry()]).read()).toMatchObject({ status: 'available', text: TEXT })
  })
  it('comments off: the fixed text, without reading anything', async () => {
    vi.stubEnv(REGISTRATION_EDUCATION_V2_ENV, 'false')
    const h = setup([entry()])
    expect(await h.read()).toMatchObject({ status: 'fixed', text: null })
    expect(h.rpc).not.toHaveBeenCalled()
  })
  it('a row of another registration or origin is never shown', async () => {
    const other = { ...entry(), registration_id: '10000000-0000-4000-8000-0000000000c2' }
    expect((await setup([other]).read()).text).toBeNull()
    expect((await setup([entry('conversation_workout')]).read()).text).toBeNull()
  })
  it('a failed read is an error, never an answer', async () => {
    const h = setup()
    h.rpc.mockResolvedValue({ data: null, error: { message: 'down' } })
    await expect(h.read()).rejects.toThrow()
  })
})

describe('the same fences as the history', () => {
  it('a paused guidance hides a stored comment', async () => {
    const h = setup([entry()])
    Object.assign(h.current.state.health_state, {
      safety_revision: '1',
      hold_active: true,
      hide_protein: true,
      last_declared_at: h.current.state.observed_at,
      items: [{ code: 'professional_diet', declared_at: h.current.state.observed_at }],
    })
    Object.assign(h.current.state.safety ?? {}, { hold_active: true, hide_protein: true })
    const value = await h.read()
    expect(value).toMatchObject({ status: 'restricted', text: null })
    expect(JSON.stringify(value)).not.toContain(TEXT)
  })
  type Change = (h: ReturnType<typeof setup>) => void
  const changes: [string, number, Change][] = [
    ['the session was revoked', 401, (h) => (h.current.identity = null)],
    [
      'the account changed',
      409,
      (h) => (h.current.patient = { ...h.current.patient, id: registrationId }),
    ],
    ['the account became an admin', 403, (h) => (h.current.admin = true)],
    [
      // The clinical read itself refuses another epoch.
      'the epoch changed',
      500,
      (h) => (h.current.state.epoch = '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f99'),
    ],
  ]
  it.each(changes)('%s while it was read: nothing leaves', async (_name, status, change) => {
    const h = setup()
    h.rpc.mockImplementation(async () => {
      change(h)
      return { data: [entry()], error: null }
    })
    await expect(h.read()).rejects.toMatchObject({ status })
  })
})
