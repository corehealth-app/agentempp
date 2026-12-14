/** MOBILE_FLOW_FAST_EDUCATION_AFTER_REPLY (14/12/2026): the reply does not wait
 * for the model comment. The real composition, scope, clinical mask and bubbles
 * run here; only Auth, SQL, the model and Next's `after()` are replaced. */
import {
  parseFeedbackV3Registration,
  prepareRegistrationFeedbackV3,
} from '@mpp/agent/registration-feedback-v3'
import type { ServiceClient } from '@mpp/db'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { publicFeedbackV3Fixture } from './__fixtures__/conversation-feedback-v3-presentation'
import { replyFixture } from './__fixtures__/conversation-meal-reply'
import { clinical } from './__fixtures__/feedback-v2-source'
import { bindConversationCommand } from './conversation-command-contracts'
import { runWithConversationFeedbackPresentation } from './conversation-feedback-presentation-selection'
import type {
  ConversationFeedbackPresentation,
  ConversationFeedbackPresentationV2Proof,
} from './conversation-feedback-presentation-v2'
import { createConversationFeedbackPublicComposition } from './conversation-feedback-public-composition'
import type { ConversationFeedbackV3OriginalBridge } from './conversation-feedback-v3-original-bridge'
import {
  bindConversationWorkoutCommand,
  parseConversationWorkoutSource,
} from './conversation-workout-contracts'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { readCurrentClinicalState } from './current-clinical-state'
import { REGISTRATION_EDUCATION_V2_ENV } from './registration-education-v2'
import workoutGolden from './testing/conversation-workout-pg-golden.json'

const { after, complete, jobs } = vi.hoisted(() => {
  const jobs: (() => Promise<void>)[] = []
  return {
    jobs,
    after: vi.fn((job: () => Promise<void>) => {
      jobs.push(job)
    }),
    complete: vi.fn(),
  }
})
vi.mock('next/server', async (load) => ({ ...(await load<object>()), after }))
vi.mock('@mpp/providers/llm', () => ({
  OpenRouterLLM: class {
    complete = complete
  },
}))

type Kind = 'texto' | 'foto' | 'resposta' | 'treino'
const MEAL_TEXT = 'O leite integral trouxe proteína para o café da manhã.'
const WORKOUT_TEXT = 'Bom ritmo: esse treino conta para a sua semana.'
const REPLY_TEXT = 'O arroz branco foi a base de energia deste almoço.'
const commentFor = (kind: Kind) =>
  kind === 'treino' ? WORKOUT_TEXT : kind === 'resposta' ? REPLY_TEXT : MEAL_TEXT
const answer = (content: string) => ({
  content,
  toolCalls: [],
  promptTokens: 1,
  completionTokens: 1,
  totalTokens: 2,
  costUsd: null,
  model: 'anthropic/claude-haiku-4.5',
  finishReason: 'stop',
  latencyMs: 1,
})
const later = (at: string, seconds: number) =>
  new Date(Date.parse(at) + seconds * 1000).toISOString().replace('Z', '001Z')

function workoutFixture() {
  const golden = workoutGolden.workout_actual_golden[1]
  if (!golden) throw new Error('Missing workout golden')
  const context = golden.source.context,
    command = bindConversationWorkoutCommand(
      context.owner_id,
      `cmsg1:${context.command_id}`,
      context.source_input,
    ),
    proof: ConversationFeedbackPresentationV2Proof = {
      kind: 'workout.report',
      source: parseConversationWorkoutSource(command, golden.source),
      prepared: golden.preparation.prepared,
      effect: golden.effect,
    },
    who = structuredClone(replyFixture().auth),
    receipt = golden.effect.receipt,
    state = clinical()
  who.userId = who.patient.id = context.owner_id
  state.user_id = state.health_state.user_id = context.owner_id
  state.epoch = receipt.epoch
  state.date = state.safety.date = receipt.local_date
  return {
    who,
    proof,
    state,
    registrationId: receipt.registration_id,
    localDate: receipt.local_date,
    committedAt: receipt.committed_at,
    registration: { kind: 'workout', log_id: receipt.workout_id, ...receipt.activity },
  }
}
function mealFixture(kind: 'texto' | 'foto' | 'resposta') {
  const f = publicFeedbackV3Fixture(kind === 'resposta' ? 'linked' : 'root')
  let { proof } = f
  if (kind === 'foto') {
    if (proof.kind !== 'meal.report') throw new Error('Expected a root meal')
    const previous = proof.command as ReturnType<typeof bindConversationCommand>,
      command = bindConversationCommand(previous.ownerId, `cmsg1:${previous.commandId}`, {
        command_protocol: 'conversation.command.v1',
        command_id: previous.commandId,
        kind: 'meal.report',
        meal_type: 'cafe',
        source: {
          channel: 'media',
          media_asset_id: '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f77',
          user_action: 'register_consumed_meal',
        },
      })
    proof = {
      ...proof,
      command,
      serverBinding: { ...(proof.serverBinding as object), input_hash: command.inputHash },
      receipt: { ...(proof.receipt as object), input_hash: command.inputHash },
    }
  }
  const receipt = f.receipt as typeof f.receipt & { committed_at?: string }
  return {
    who: f.who,
    proof,
    state: f.state,
    registrationId: receipt.registration_id,
    localDate: receipt.local_date,
    committedAt: receipt.committed_at ?? receipt.consumed_at,
    registration: f.canonical.registration,
  }
}

function currentState(raw: unknown, owner: string) {
  const state = structuredClone(readCurrentClinicalState(raw, owner))
  if (!state.safety) throw new Error('Expected a complete clinical state')
  return { ...state, safety: state.safety }
}
type Entry = Record<string, unknown> & { text: string | null }
function setup(kind: Kind, options: { afterReply?: boolean; age?: number } = {}) {
  const f = kind === 'treino' ? workoutFixture() : mealFixture(kind),
    state = currentState(f.state, f.who.userId)
  f.who.patient.timezone = 'UTC'
  state.observed_at = state.safety.observed_at = later(f.committedAt, options.age ?? 1)
  const canonical = prepareRegistrationFeedbackV3({
      registrationId: f.registrationId,
      localDate: f.localDate,
      locale: 'pt-BR',
      registration: parseFeedbackV3Registration(f.registration),
      officialDay: null,
      policy: projectCurrentClinicalPublicPolicy(state),
    }),
    table = new Map<string, Entry>(),
    current = {
      identity: f.who.identity as typeof f.who.identity | null,
      patient: f.who.patient,
      admin: false,
      state,
    },
    rpc = vi.fn(async (name: string, args: Record<string, unknown>) => {
      if (name === 'read_registration_education_v2') {
        const [key] = args.p_keys as { registration_id: string }[]
        const entry = table.get(key?.registration_id ?? '')
        return { data: entry ? [entry] : [], error: null }
      }
      if (name === 'read_recent_registration_education_v2') return { data: [], error: null }
      if (name === 'record_registration_education_v2') {
        const id = String(args.p_registration_id),
          existing = table.get(id)
        if (existing) return { data: { action: 'existing', entry: existing }, error: null }
        const entry = {
          origin: args.p_origin,
          registration_id: id,
          catalog_version: 'registration.education.v2',
          ...(args.p_entry as object),
        } as unknown as Entry
        table.set(id, entry)
        return { data: { action: 'recorded', entry }, error: null }
      }
      throw new Error(`Unexpected RPC ${name}`)
    }),
    names = () => rpc.mock.calls.map(([name]) => name),
    read = async () => canonical,
    original = {
      ensureRoot: read,
      readRoot: read,
      ensureReply: read,
      readReply: read,
      ensureWorkout: read,
      readWorkout: read,
    } as unknown as ConversationFeedbackV3OriginalBridge,
    epoch = state.epoch as string,
    request = (history = false) =>
      createConversationFeedbackPublicComposition(
        { rpc, from: vi.fn() } as unknown as ServiceClient,
        f.who,
        epoch,
        {
          original,
          auth: {
            verifyAccessToken: async () => current.identity,
            loadPatient: async () => current.patient,
            isAdmin: async () => current.admin,
          },
          clinical: { capture: async () => structuredClone(current.state) },
          ...(options.afterReply === false ? {} : { educationAfterReply: true }),
          ...(history ? { educationReadOnly: true } : {}),
        },
      ),
    card = async (history = false) => {
      const value = (await runWithConversationFeedbackPresentation(
        new Headers({ 'X-Conversation-Feedback-Presentation': '3' }),
        () => request(history).readHistorical({ auth: f.who, proof: f.proof }),
      )) as ConversationFeedbackPresentation | null
      if (value?.schema !== 'conversation.feedback-presentation.v3') throw new Error('Expected v3')
      const education = value.sections.find((section) => section.key === 'education')
      if (!education) throw new Error('Expected the comment bubble')
      return {
        text: education.text,
        status: (education.facts as { status: string }).status,
        record: value.sections.filter((section) => section.key !== 'education'),
      }
    }
  return { f, state, canonical, current, table, rpc, names, card }
}
async function runJobs() {
  for (const job of jobs.splice(0)) await job()
}

beforeEach(() => {
  vi.stubEnv(REGISTRATION_EDUCATION_V2_ENV, 'true')
  vi.stubEnv('OPENROUTER_API_KEY', 'unit-test-only')
  vi.spyOn(console, 'info').mockImplementation(() => {})
  jobs.length = 0
  after.mockClear()
  complete.mockReset()
})
afterEach(() => {
  vi.unstubAllEnvs()
  vi.restoreAllMocks()
  after.mockImplementation((job: () => Promise<void>) => {
    jobs.push(job)
  })
})

describe('the reply comes before the comment', () => {
  it.each([
    'texto',
    'foto',
    'resposta',
    'treino',
  ] as const)('%s: the card is complete, the comment is pending and arrives later', async (kind) => {
    const h = setup(kind)
    complete.mockResolvedValue(answer(commentFor(kind)))
    const reply = await h.card()
    // Nothing of the model was awaited; the fixed text stays as the reserve.
    expect(complete).not.toHaveBeenCalled()
    expect(reply.status).toBe('pending')
    expect(reply.text.length).toBeGreaterThan(0)
    expect(reply.text).not.toBe(commentFor(kind))
    // The app closed right after sending: only the server job runs.
    await runJobs()
    expect(complete).toHaveBeenCalledTimes(1)
    const history = await h.card(true)
    expect(history).toMatchObject({ status: 'available', text: commentFor(kind) })
    // The numbers were already final in the reply.
    expect(history.record).toEqual(reply.record)
    expect([...h.table.values()]).toMatchObject([
      { origin: kind === 'treino' ? 'conversation_workout' : 'pending_registration' },
    ])
  })

  it('key off: the comment is written before the reply, as before', async () => {
    const h = setup('texto', { afterReply: false })
    complete.mockResolvedValue(answer(MEAL_TEXT))
    expect(await h.card()).toMatchObject({ status: 'available', text: MEAL_TEXT })
    expect(after).not.toHaveBeenCalled()
  })

  it('where nothing can run after the reply, the comment is written before it', async () => {
    const h = setup('texto')
    after.mockImplementation(() => {
      throw new Error('`after` was called outside a request scope')
    })
    complete.mockResolvedValue(answer(MEAL_TEXT))
    expect(await h.card()).toMatchObject({ status: 'available', text: MEAL_TEXT })
    expect(h.names()).toContain('record_registration_education_v2')
  })

  it('a resend past the window of the history waits for its comment: both answer the same', async () => {
    const h = setup('texto', { age: 60 })
    complete.mockResolvedValue(answer(MEAL_TEXT))
    expect(await h.card()).toMatchObject({ status: 'available', text: MEAL_TEXT })
    expect(after).not.toHaveBeenCalled()
    expect(await h.card(true)).toMatchObject({ status: 'available', text: MEAL_TEXT })
  })

  it('a resend with the same key writes one comment only', async () => {
    const h = setup('texto')
    complete.mockResolvedValue(answer(MEAL_TEXT))
    expect((await h.card()).status).toBe('pending')
    expect((await h.card()).status).toBe('pending')
    expect(after).toHaveBeenCalledTimes(1)
    await runJobs()
    expect(await h.card()).toMatchObject({ status: 'available', text: MEAL_TEXT })
    expect(complete).toHaveBeenCalledTimes(1)
    expect(after).toHaveBeenCalledTimes(1)
  })

  it('a resend served by another instance first: its stored comment stays, no second model call', async () => {
    const h = setup('texto')
    await h.card()
    h.table.set(h.f.registrationId, {
      origin: 'pending_registration',
      registration_id: h.f.registrationId,
      catalog_version: 'registration.education.v2',
      source: 'model',
      text: 'O leite integral veio do outro envio.',
      model: 'anthropic/claude-haiku-4.5',
      prompt_version: 'v',
      refusal: null,
    })
    await runJobs()
    expect(complete).not.toHaveBeenCalled()
    expect((await h.card(true)).text).toBe('O leite integral veio do outro envio.')
  })

  it('the history says pending for a moment, never writes, and then keeps the fixed text', async () => {
    const recent = setup('texto', { age: 20 }),
      old = setup('texto', { age: 60 })
    const reply = await recent.card(true)
    expect(reply.status).toBe('pending')
    expect(await old.card(true)).toMatchObject({ status: 'available', text: reply.text })
    expect(after).not.toHaveBeenCalled()
    expect(complete).not.toHaveBeenCalled()
    expect(recent.names()).toEqual(['read_registration_education_v2'])
    const off = setup('texto', { age: 20, afterReply: false })
    expect((await off.card(true)).status).toBe('available')
  })

  it('a failed model call stores nothing and the fixed text stays', async () => {
    const h = setup('texto')
    complete.mockRejectedValue(new Error('down'))
    const reply = await h.card()
    await expect(runJobs()).resolves.toBeUndefined()
    expect(h.table.size).toBe(0)
    h.current.state.observed_at = h.current.state.safety.observed_at = later(h.f.committedAt, 60)
    expect(await h.card(true)).toMatchObject({ status: 'available', text: reply.text })
  })
})

/** A declared professional diet: the guidance is paused, saving is not. */
function pause(h: ReturnType<typeof setup>) {
  const { state } = h.current
  Object.assign(state.health_state, {
    safety_revision: '1',
    hold_active: true,
    hide_protein: true,
    last_declared_at: state.observed_at,
    items: [{ code: 'professional_diet', declared_at: state.observed_at }],
  })
  Object.assign(state.safety, { hold_active: true, hide_protein: true })
}
describe('account, session and clinical policy are checked again before the comment', () => {
  it('a paused account is never pending and never gets a comment, in the reply or in the history', async () => {
    const h = setup('texto')
    pause(h)
    expect((await h.card()).status).not.toBe('pending')
    expect((await h.card(true)).status).not.toBe('pending')
    expect(after).not.toHaveBeenCalled()
    expect(h.rpc).not.toHaveBeenCalled()
  })
  const changes: Record<string, (h: ReturnType<typeof setup>) => void> = {
    'the account changed': (h) => {
      h.current.patient = { ...h.current.patient, id: h.f.who.authUserId }
    },
    'the session was revoked': (h) => {
      h.current.identity = null
    },
    'the account became an admin': (h) => {
      h.current.admin = true
    },
    'the registration epoch changed': (h) => {
      h.current.state.epoch = '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f99'
    },
    'the guidance was paused': pause,
  }
  it.each(
    Object.entries(changes),
  )('%s before the model call: not called, not stored', async (_name, change) => {
    const h = setup('texto')
    complete.mockResolvedValue(answer(MEAL_TEXT))
    expect((await h.card()).status).toBe('pending')
    change(h)
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    await runJobs()
    expect(info.mock.calls.at(-1)?.[1]).toMatchObject({ outcome: 'refused' })
    info.mockRestore()
    expect(complete).not.toHaveBeenCalled()
    expect(h.table.size).toBe(0)
  })
  it.each(
    Object.entries(changes),
  )('%s during the model call: not stored', async (_name, change) => {
    const h = setup('texto')
    complete.mockImplementation(async () => {
      change(h)
      return answer(MEAL_TEXT)
    })
    await h.card()
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    await runJobs()
    expect(info.mock.calls.at(-1)?.[1]).toMatchObject({ outcome: 'refused' })
    info.mockRestore()
    expect(complete).toHaveBeenCalledTimes(1)
    expect(h.names()).not.toContain('record_registration_education_v2')
    expect(h.table.size).toBe(0)
  })
})
