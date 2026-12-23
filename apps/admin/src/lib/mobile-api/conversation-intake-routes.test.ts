import { CHAT_RECORD_CORRECTION_REPLY } from '@mpp/agent/chat-record-correction'
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { candidateAuth } from './__fixtures__/conversation-candidate'
import { writerEpoch } from './__fixtures__/conversation-meal-writer'
import { bindConversationIntake } from './conversation-intake-contracts'
import {
  CONVERSATION_MEAL_DATES_HEADER,
  conversationIntakesEnabled,
  createConversationIntakeRoutes,
} from './conversation-intake-routes'
import { MobileApiError } from './http'
import type { MobileRouteRuntime } from './route'

const bound = bindConversationIntake(
    candidateAuth.userId,
    'cintake1:198c0000-0000-4000-8000-000000000001',
    {
      intake_protocol: 'conversation.intake.v1',
      intake_id: '198c0000-0000-4000-8000-000000000001',
      source: { channel: 'text', text: 'Fiz 30 minutos de caminhada leve' },
    },
  ),
  url = 'https://app.invalid/api/mobile/v1/conversation/intakes'
const identity = {
  ownerId: bound.ownerId,
  intakeId: bound.intakeId,
  inputHash: bound.inputHash,
  epoch: writerEpoch,
}
function fixture() {
  const submit = vi.fn().mockResolvedValue({
      schema: 'conversation.intake-result.v1',
      status: 'pending',
      lookup: identity,
      intake: null,
      reason: 'intake_pending',
    }),
    read = vi.fn().mockResolvedValue({
      schema: 'conversation.intake-result.v1',
      status: 'absent',
      lookup: identity,
    }),
    sessionRead = vi.fn().mockResolvedValue({
      schema: 'conversation.intake-session.v1',
      auth_user_id: candidateAuth.authUserId,
      owner_id: bound.ownerId,
      epoch: writerEpoch,
      observed_at: '2026-11-05T10:00:00Z',
      intake_protocol: 'conversation.intake.v1',
    }),
    service = vi.fn(() => ({ submit, read })),
    session = vi.fn(() => ({ read: sessionRead })),
    enabled = vi.fn(() => true),
    db = {} as ServiceClient
  const runtime: MobileRouteRuntime = {
    createServiceClient: () => db,
    authenticate: vi.fn(async () => candidateAuth),
    authorizeEntitlement: vi.fn(async () => {}),
    createRequestId: () => 'intake-route-test',
  }
  return {
    submit,
    read,
    sessionRead,
    service,
    session,
    enabled,
    runtime,
    db,
    routes: createConversationIntakeRoutes({ service, session, enabled }, runtime),
  }
}
function request(method = 'POST', body: unknown = bound.input, extra: Record<string, string> = {}) {
  return new Request(method === 'GET' ? `${url}/${bound.intakeId}` : url, {
    method,
    headers: {
      'Content-Type': 'application/json',
      'Idempotency-Key': `cintake1:${bound.intakeId}`,
      'X-Conversation-Owner': bound.ownerId,
      'X-Conversation-Epoch': writerEpoch,
      'X-Conversation-Input-Hash': bound.inputHash,
      ...extra,
    },
    ...(method === 'GET' ? {} : { body: JSON.stringify(body) }),
  })
}
describe('genuine neutral intake authenticated HTTP routes', () => {
  it.each([
    'POST',
    'GET',
  ] as const)('negotiates earlier-meal receipt support on %s', async (method) => {
    const h = fixture()
    const req = request(method, bound.input, { [CONVERSATION_MEAL_DATES_HEADER]: '1' })
    const response =
      method === 'POST'
        ? await h.routes.POST(req)
        : await h.routes.GET(req, { params: Promise.resolve({ intakeId: bound.intakeId }) })
    expect(h.service).toHaveBeenCalledWith(h.db, candidateAuth, identity, false, true)
    expect(response.headers.get(CONVERSATION_MEAL_DATES_HEADER)).toBe('1')
    expect(response.headers.get('Vary')).toBe(`Authorization, ${CONVERSATION_MEAL_DATES_HEADER}`)
    expect(response.headers.get('Cache-Control')).toBe('no-store')
  })
  it('só entrega a proposta de água ao app que pediu, no envio e na leitura', async () => {
    const proposal = {
      schema: 'conversation.intake-result.v1',
      status: 'not_recorded',
      reason: 'hydration_proposal',
      turn_reply: {
        schema: 'conversation.turn-reply.v1',
        text: 'Entendi: 500 ml de água. Confira e salve.',
      },
      measurement: {
        schema: 'conversation.measurement-proposal.v1',
        kind: 'hydration',
        amount_ml: 500,
      },
    }
    const params = { params: Promise.resolve({ intakeId: bound.intakeId }) }
    try {
      vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
      const h = fixture()
      h.submit.mockResolvedValue(proposal)
      h.read.mockResolvedValue(proposal)
      const turnsOnly = { 'X-Conversation-Turns': '1' }
      const both = { ...turnsOnly, 'X-Conversation-Measurements': '1' }
      const replay = await (await h.routes.POST(request('POST', bound.input, turnsOnly))).json()
      expect(replay.data).not.toHaveProperty('measurement')
      expect(replay.data.turn_reply).toEqual(proposal.turn_reply)
      const oldRead = await (
        await h.routes.GET(request('GET', bound.input, turnsOnly), params)
      ).json()
      expect(oldRead.data).not.toHaveProperty('measurement')
      const newRead = await h.routes.GET(request('GET', bound.input, both), params)
      expect(newRead.headers.get('X-Conversation-Measurements')).toBe('1')
      expect((await newRead.json()).data.measurement).toEqual(proposal.measurement)
    } finally {
      vi.unstubAllEnvs()
    }
  })
  it('liga água e peso só com respostas da conversa, o cabeçalho do app e a chave', async () => {
    try {
      vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
      const both = { 'X-Conversation-Turns': '1', 'X-Conversation-Measurements': '1' }
      vi.stubEnv('MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED', 'false')
      const off = fixture()
      const refused = await off.routes.POST(request('POST', bound.input, both))
      expect(refused.headers.get('X-Conversation-Measurements')).toBeNull()
      expect(off.service).toHaveBeenCalledWith(off.db, candidateAuth, identity, true)

      vi.stubEnv('MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED', 'true')
      const withoutTurns = fixture()
      await withoutTurns.routes.POST(
        request('POST', bound.input, { 'X-Conversation-Measurements': '1' }),
      )
      expect(withoutTurns.service).toHaveBeenCalledWith(withoutTurns.db, candidateAuth, identity)

      const on = fixture()
      const selected = await on.routes.POST(request('POST', bound.input, both))
      expect(on.service).toHaveBeenCalledWith(on.db, candidateAuth, identity, true, false, true)
      expect(on.submit).toHaveBeenCalledWith(bound, 'legacy', 'legacy', true)
      expect(selected.headers.get('X-Conversation-Measurements')).toBe('1')
      expect(selected.headers.get('Vary')).toBe(
        'Authorization, X-Conversation-Turns, X-Conversation-Turn-Drafts, X-Conversation-Turn-Corrections, X-Conversation-Measurements',
      )
    } finally {
      vi.unstubAllEnvs()
    }
  })
  it('requires the enabled server capability and exact request before selecting turn replies', async () => {
    try {
      vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'false')
      const legacy = fixture()
      const make = () => request('POST', bound.input, { 'X-Conversation-Turns': '1' })
      const refused = await legacy.routes.POST(make())
      expect(refused.headers.get('X-Conversation-Turns')).toBeNull()
      expect(legacy.submit).toHaveBeenCalledWith(bound, 'legacy')

      vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
      const candidate = fixture()
      const selected = await candidate.routes.POST(make())
      expect(selected.headers.get('X-Conversation-Turns')).toBe('1')
      expect(selected.headers.get('Vary')).toBe(
        'Authorization, X-Conversation-Turns, X-Conversation-Turn-Drafts, X-Conversation-Turn-Corrections',
      )
      expect(selected.headers.get('X-Conversation-Turn-Drafts')).toBeNull()
      expect(selected.headers.get('X-Conversation-Turn-Corrections')).toBeNull()
      expect(candidate.submit).toHaveBeenCalledWith(bound, 'legacy', 'legacy', true)
    } finally {
      vi.unstubAllEnvs()
    }
  })
  describe('plan draft in the conversation reply (X-Conversation-Turn-Drafts)', () => {
    const binding = {
      owner_id: bound.ownerId,
      intake_id: bound.intakeId,
      input_hash: bound.inputHash,
      epoch: writerEpoch,
      admitted_at: '2026-12-09T13:00:00Z',
    }
    const draftId = '198c0000-0000-4000-8000-0000000000d1'
    function answered() {
      return {
        schema: 'conversation.intake-result.v1',
        status: 'not_recorded',
        intake: binding,
        source_hash: 'a'.repeat(64),
        decision_hash: 'b'.repeat(64),
        reason: 'question',
        turn_reply: {
          schema: 'conversation.turn-reply.v1',
          text: "Sua sugestão está pronta em 'Revisar sugestão'.",
        },
      }
    }
    function withDrafts(findForTurn: (owner: string, turn: string) => Promise<unknown>) {
      const h = fixture()
      h.submit.mockResolvedValue(answered())
      h.read.mockResolvedValue(answered())
      const lookup = { findForTurn: vi.fn(findForTurn) }
      const turnDrafts = vi.fn(() => lookup as never)
      const routes = createConversationIntakeRoutes(
        { service: h.service, session: h.session, enabled: h.enabled, turnDrafts },
        h.runtime,
      )
      return { ...h, routes, lookup, turnDrafts }
    }
    async function call(
      routes: ReturnType<typeof createConversationIntakeRoutes>,
      method: 'POST' | 'GET',
      extra: Record<string, string>,
    ) {
      const req = request(method, bound.input, extra)
      return method === 'POST'
        ? routes.POST(req)
        : routes.GET(req, { params: Promise.resolve({ intakeId: bound.intakeId }) })
    }

    it.each([
      'POST',
      'GET',
    ] as const)('carries the draft this turn created as turn-reply v2 on %s', async (method) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        vi.stubEnv('MOBILE_CONVERSATION_FLOW_AGENT_REPLIES', 'true')
        const h = withDrafts(async () => ({ id: draftId, domain: 'nutrition' }))
        const response = await call(h.routes, method, {
          'X-Conversation-Turns': '1',
          'X-Conversation-Turn-Drafts': '1',
        })
        const body = await response.json()
        expect(response.headers.get('X-Conversation-Turn-Drafts')).toBe('1')
        expect(body.data.turn_reply).toEqual({
          schema: 'conversation.turn-reply.v2',
          text: "Sua sugestão está pronta em 'Revisar sugestão'.",
          draft: { id: draftId, domain: 'nutrition' },
        })
        expect(h.turnDrafts).toHaveBeenCalledWith(h.db, candidateAuth.userId)
        expect(h.lookup.findForTurn).toHaveBeenCalledWith(
          candidateAuth.userId,
          `mobile_flow/${candidateAuth.userId}/intake/${writerEpoch}/${bound.intakeId}`,
        )
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it('answers draft null when the lookup fails or finds nothing', async () => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        vi.stubEnv('MOBILE_CONVERSATION_FLOW_AGENT_REPLIES', 'true')
        for (const find of [async () => null, async () => Promise.reject(new Error('down'))]) {
          const h = withDrafts(find)
          const body = await (
            await call(h.routes, 'POST', {
              'X-Conversation-Turns': '1',
              'X-Conversation-Turn-Drafts': '1',
            })
          ).json()
          expect(body.data.turn_reply.schema).toBe('conversation.turn-reply.v2')
          expect(body.data.turn_reply.draft).toBeNull()
        }
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it.each([
      ['the Flow replies are off', {}, {}],
      [
        'the reason has a fixed reply',
        { MOBILE_CONVERSATION_FLOW_AGENT_REPLIES: 'true' },
        { reason: 'greeting_only' },
      ],
      [
        'the reply was restricted by the clinical policy',
        { MOBILE_CONVERSATION_FLOW_AGENT_REPLIES: 'true' },
        {
          turn_reply: {
            schema: 'conversation.turn-reply.v1',
            text: 'Posso conversar sobre sua rotina de forma geral. As orientações ligadas às suas metas estão limitadas no momento.',
          },
        },
      ],
    ] as const)('offers no draft and skips the lookup when %s', async (_label, env, change) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        for (const [key, value] of Object.entries(env)) vi.stubEnv(key, value)
        const h = withDrafts(async () => ({ id: draftId, domain: 'training' }))
        h.submit.mockResolvedValue({ ...answered(), ...change })
        const body = await (
          await call(h.routes, 'POST', {
            'X-Conversation-Turns': '1',
            'X-Conversation-Turn-Drafts': '1',
          })
        ).json()
        expect(body.data.turn_reply.schema).toBe('conversation.turn-reply.v2')
        expect(body.data.turn_reply.draft).toBeNull()
        expect(h.lookup.findForTurn).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it('answers without the draft when the lookup is slow', async () => {
      vi.useFakeTimers()
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        vi.stubEnv('MOBILE_CONVERSATION_FLOW_AGENT_REPLIES', 'true')
        const h = withDrafts(() => new Promise<never>(() => undefined))
        const pending = call(h.routes, 'POST', {
          'X-Conversation-Turns': '1',
          'X-Conversation-Turn-Drafts': '1',
        })
        await vi.advanceTimersByTimeAsync(3_000)
        const body = await (await pending).json()
        expect(body.data.turn_reply.draft).toBeNull()
      } finally {
        vi.useRealTimers()
        vi.unstubAllEnvs()
      }
    })

    it('keeps v1 byte for byte for clients that do not ask, or without turn replies', async () => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withDrafts(async () => ({ id: draftId, domain: 'training' }))
        const v1 = await (await call(h.routes, 'POST', { 'X-Conversation-Turns': '1' })).json()
        expect(v1.data.turn_reply).toEqual(answered().turn_reply)
        const noTurns = await call(h.routes, 'POST', { 'X-Conversation-Turn-Drafts': '1' })
        expect(noTurns.headers.get('X-Conversation-Turn-Drafts')).toBeNull()
        expect((await noTurns.json()).data.turn_reply).toEqual(answered().turn_reply)
        expect(h.lookup.findForTurn).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })
  })
  // C4 (W5) golden: 16/07/2026 11:05, the second message of the correction.
  describe('correction proposal in the conversation reply (X-Conversation-Turn-Corrections)', () => {
    const binding = {
      owner_id: bound.ownerId,
      intake_id: bound.intakeId,
      input_hash: bound.inputHash,
      epoch: writerEpoch,
      admitted_at: '2026-12-09T13:00:00Z',
    }
    const turnId = `mobile_flow/${candidateAuth.userId}/intake/${writerEpoch}/${bound.intakeId}`
    function corrected(change: Record<string, unknown> = {}) {
      return {
        schema: 'conversation.intake-result.v1',
        status: 'not_recorded',
        intake: binding,
        source_hash: 'a'.repeat(64),
        decision_hash: 'b'.repeat(64),
        reason: 'correction_request',
        turn_reply: { schema: 'conversation.turn-reply.v1', text: CHAT_RECORD_CORRECTION_REPLY },
        ...change,
      }
    }
    function withCorrections(
      findText: (owner: string, id: string) => Promise<string | null>,
      env: Record<string, string> = { MOBILE_CONVERSATION_CORRECTION_PROPOSALS: 'true' },
      result = corrected(),
      spoken?: (intake: unknown) => Promise<string | null>,
    ) {
      const h = fixture()
      h.submit.mockResolvedValue(result)
      h.read.mockResolvedValue(result)
      const drafts = { findForTurn: vi.fn(async () => null) }
      const inbound = {
        findText: vi.fn(findText),
        ...(spoken ? { findSpokenText: vi.fn(spoken) } : {}),
      }
      const turnInbound = vi.fn(() => inbound)
      const routes = createConversationIntakeRoutes(
        {
          service: h.service,
          session: h.session,
          enabled: h.enabled,
          turnDrafts: () => drafts as never,
          turnInbound,
          env: { MOBILE_CONVERSATION_TURN_REPLIES_ENABLED: 'true', ...env },
        },
        h.runtime,
      )
      return { ...h, routes, inbound, turnInbound, drafts }
    }
    const all = {
      'X-Conversation-Turns': '1',
      'X-Conversation-Turn-Drafts': '1',
      'X-Conversation-Turn-Corrections': '1',
    }
    async function call(
      routes: ReturnType<typeof createConversationIntakeRoutes>,
      method: 'POST' | 'GET',
      extra: Record<string, string> = all,
    ) {
      const req = request(method, bound.input, extra)
      return method === 'POST'
        ? routes.POST(req)
        : routes.GET(req, { params: Promise.resolve({ intakeId: bound.intakeId }) })
    }

    it.each([
      'POST',
      'GET',
    ] as const)('"Digo, salame por calabresa" gets turn-reply v3 with the swap on %s', async (method) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(async () => 'Digo, salame por calabresa')
        const response = await call(h.routes, method)
        expect(response.headers.get('X-Conversation-Turn-Corrections')).toBe('1')
        expect((await response.json()).data.turn_reply).toEqual({
          schema: 'conversation.turn-reply.v3',
          text: CHAT_RECORD_CORRECTION_REPLY,
          draft: null,
          correction: {
            schema: 'conversation.correction-proposal.v1',
            kind: 'replace',
            from: 'salame',
            to: 'calabresa',
            meal_type: null,
          },
        })
        expect(h.turnInbound).toHaveBeenCalledWith(h.db)
        expect(h.inbound.findText).toHaveBeenCalledWith(candidateAuth.userId, turnId)
        expect(h.drafts.findForTurn).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it('the first message names the dinner and ignores the sentence after it', async () => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(
          async () =>
            'Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi q estava escrito pepperoni',
        )
        const body = await (await call(h.routes, 'POST')).json()
        expect(body.data.turn_reply.correction).toEqual({
          schema: 'conversation.correction-proposal.v1',
          kind: 'replace',
          from: 'pepperoni',
          to: 'calabresa',
          meal_type: 'jantar',
        })
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it.each([
      ['the words are not one swap', async (): Promise<string | null> => 'apaga o lanche da tarde'],
      [
        'the turn was audio without a caption',
        async (): Promise<string | null> => 'Mensagem de áudio',
      ],
      ['the input row is missing', async (): Promise<string | null> => null],
      ['the lookup fails', (): Promise<string | null> => Promise.reject(new Error('down'))],
    ] as const)('answers v3 with correction null when %s', async (_label, find) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(find)
        const body = await (await call(h.routes, 'POST')).json()
        expect(body.data.turn_reply.schema).toBe('conversation.turn-reply.v3')
        expect(body.data.turn_reply.correction).toBeNull()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    // C4, correção falada: a mesma frase do 16/07 dita num áudio sem legenda.
    // > RC C4 — o grupo não tem print de correção falada; esta é a frase
    // > digitada do 16/07 como variante falada (pendência da audit 2026-12-09).
    it.each([
      'POST',
      'GET',
    ] as const)('a voice note "Digo, salame por calabresa" gets the swap from its transcript on %s', async (method) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(
          async () => 'Mensagem de áudio',
          undefined,
          undefined,
          async () => 'Digo, salame por calabresa',
        )
        const body = await (await call(h.routes, method)).json()
        expect(body.data.turn_reply.correction).toEqual({
          schema: 'conversation.correction-proposal.v1',
          kind: 'replace',
          from: 'salame',
          to: 'calabresa',
          meal_type: null,
        })
        expect(h.inbound.findSpokenText).toHaveBeenCalledWith(binding)
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it.each([
      ['the transcript is not a swap', async (): Promise<string | null> => 'comi uma maçã'],
      ['there is no readable transcript', async (): Promise<string | null> => null],
      [
        'the transcript lookup fails',
        (): Promise<string | null> => Promise.reject(new Error('down')),
      ],
    ] as const)('a voice note answers correction null when %s', async (_label, spoken) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(async () => 'Mensagem de áudio', undefined, undefined, spoken)
        const body = await (await call(h.routes, 'POST')).json()
        expect(body.data.turn_reply.correction).toBeNull()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it('typed words never read the transcript', async () => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const spoken = async () => 'Digo, salame por calabresa'
        const h = withCorrections(async () => 'apaga o lanche', undefined, undefined, spoken)
        const body = await (await call(h.routes, 'POST')).json()
        expect(body.data.turn_reply.correction).toBeNull()
        expect(h.inbound.findSpokenText).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it.each([
      ['another reason', corrected({ reason: 'question' })],
      [
        'a reply restricted by the clinical policy',
        corrected({
          turn_reply: {
            schema: 'conversation.turn-reply.v1',
            text: 'Posso conversar sobre sua rotina de forma geral. As orientações ligadas às suas metas estão limitadas no momento.',
          },
        }),
      ],
    ] as const)('never reads the words for %s', async (_label, result) => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const h = withCorrections(
          async () => 'Digo, salame por calabresa',
          { MOBILE_CONVERSATION_CORRECTION_PROPOSALS: 'true' },
          result,
        )
        const body = await (await call(h.routes, 'POST')).json()
        expect(body.data.turn_reply.schema).toBe('conversation.turn-reply.v3')
        expect(body.data.turn_reply.correction).toBeNull()
        expect(h.inbound.findText).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })

    it('keeps v2 when the server key is off or the client asks only for drafts', async () => {
      try {
        vi.stubEnv('MOBILE_CONVERSATION_TURN_REPLIES_ENABLED', 'true')
        const off = withCorrections(async () => 'Digo, salame por calabresa', {})
        const offResponse = await call(off.routes, 'POST')
        expect(offResponse.headers.get('X-Conversation-Turn-Corrections')).toBeNull()
        expect((await offResponse.json()).data.turn_reply.schema).toBe('conversation.turn-reply.v2')
        const on = withCorrections(async () => 'Digo, salame por calabresa')
        const draftsOnly = await (
          await call(on.routes, 'POST', {
            'X-Conversation-Turns': '1',
            'X-Conversation-Turn-Drafts': '1',
          })
        ).json()
        expect(draftsOnly.data.turn_reply).toEqual({
          schema: 'conversation.turn-reply.v2',
          text: CHAT_RECORD_CORRECTION_REPLY,
          draft: null,
        })
        // Without the draft header the correction header alone selects nothing.
        const alone = await (
          await call(on.routes, 'POST', {
            'X-Conversation-Turns': '1',
            'X-Conversation-Turn-Corrections': '1',
          })
        ).json()
        expect(alone.data.turn_reply).toEqual(corrected().turn_reply)
        expect(off.inbound.findText).not.toHaveBeenCalled()
        expect(on.inbound.findText).not.toHaveBeenCalled()
      } finally {
        vi.unstubAllEnvs()
      }
    })
  })
  it.each([
    'POST',
    'GET',
  ] as const)('negotiates media provenance separately from factual authority on %s', async (method) => {
    const h = fixture(),
      req = request(method, bound.input, { 'X-Conversation-Media-Provenance': '1' }),
      response =
        method === 'POST'
          ? await h.routes.POST(req)
          : await h.routes.GET(req, { params: Promise.resolve({ intakeId: bound.intakeId }) })
    expect(response.headers.get('X-Conversation-Media-Provenance')).toBe('1')
    expect(response.headers.get('X-Conversation-Protocol')).toBe('intake-v1')
    expect(response.headers.get('Vary')).toBe('Authorization, X-Conversation-Media-Provenance')
    expect(response.headers.get('Cache-Control')).toBe('no-store')
    if (method === 'POST') expect(h.submit).toHaveBeenCalledWith(bound, 'legacy', '1')
    else expect(h.read).toHaveBeenCalledWith('legacy', '1')
  })
  it.each([
    '',
    '2',
    'true',
    '1, 1',
  ])('refuses unsupported media provenance %j before runtime construction', async (value) => {
    const h = fixture(),
      req = request('POST', bound.input, { 'X-Conversation-Media-Provenance': value })
    expect((await h.routes.POST(req)).status).toBe(422)
    expect(h.service).not.toHaveBeenCalled()
  })
  it('binds the original neutral body without a meal/workout kind or fabricated typed identity', async () => {
    const h = fixture(),
      response = await h.routes.POST(request())
    expect(response.status).toBe(202)
    expect(response.headers.get('X-Conversation-Protocol')).toBe('intake-v1')
    expect(response.headers.get('Cache-Control')).toBe('no-store')
    expect(response.headers.get('Vary')).toBe('Authorization')
    expect(h.runtime.authenticate).toHaveBeenCalledTimes(1)
    expect(h.runtime.authorizeEntitlement).toHaveBeenCalledTimes(1)
    expect(h.service).toHaveBeenCalledWith(h.db, candidateAuth, identity)
    expect(h.submit).toHaveBeenCalledWith(bound, 'legacy')
    expect(h.read).not.toHaveBeenCalled()
    expect(h.session).not.toHaveBeenCalled()
  })
  it('GET observes only the original neutral lookup and never submits', async () => {
    const h = fixture(),
      response = await h.routes.GET(request('GET'), {
        params: Promise.resolve({ intakeId: bound.intakeId }),
      })
    expect(response.status).toBe(200)
    expect(h.service).toHaveBeenCalledWith(h.db, candidateAuth, identity)
    expect(h.read).toHaveBeenCalledWith('legacy')
    expect(h.submit).not.toHaveBeenCalled()
    expect(h.session).not.toHaveBeenCalled()
  })
  it('discovers a genuine neutral session without constructing any command runtime', async () => {
    const h = fixture(),
      response = await h.routes.SESSION(new Request(`${url}/session`))
    expect(response.status).toBe(200)
    expect(response.headers.get('X-Conversation-Protocol')).toBe('intake-v1')
    expect((await response.json()).data.schema).toBe('conversation.intake-session.v1')
    expect(h.sessionRead).toHaveBeenCalledWith(candidateAuth)
    expect(h.service).not.toHaveBeenCalled()
  })
  it.each([
    'POST',
    'GET',
    'SESSION',
  ] as const)('refuses %s with capability off before constructing either service', async (method) => {
    const h = fixture()
    h.enabled.mockReturnValue(false)
    const response =
      method === 'GET'
        ? await h.routes.GET(request('GET'), {
            params: Promise.resolve({ intakeId: bound.intakeId }),
          })
        : await h.routes[method](request(method === 'SESSION' ? 'GET' : 'POST'))
    expect(response.status).toBe(503)
    expect(h.service).not.toHaveBeenCalled()
    expect(h.session).not.toHaveBeenCalled()
  })
  it.each([
    401, 402,
  ])('preserves Auth and entitlement refusal %s before construction', async (status) => {
    const h = fixture(),
      deny = async () => {
        throw new MobileApiError(status, 'access_denied', 'Access required')
      }
    if (status === 401) h.runtime.authenticate = deny
    else h.runtime.authorizeEntitlement = deny
    const routes = createConversationIntakeRoutes(
      { service: h.service, session: h.session, enabled: h.enabled },
      h.runtime,
    )
    expect((await routes.POST(request())).status).toBe(status)
    expect(h.service).not.toHaveBeenCalled()
    expect(h.session).not.toHaveBeenCalled()
  })
  it.each([
    'owner_id',
    'epoch',
    'kind',
    'estimated_kcal',
    'receipt',
    'feedback',
    'selection',
  ])('refuses client authority field %s before runtime construction', async (field) => {
    const h = fixture()
    expect(
      (await h.routes.POST(request('POST', { ...bound.input, [field]: 'untrusted' }))).status,
    ).toBe(422)
    expect(h.service).not.toHaveBeenCalled()
  })
  it.each([
    '',
    'cmsg1:198c0000-0000-4000-8000-000000000001',
    'cintake1:198c0000-0000-4000-8000-000000000002',
  ])('refuses mismatched or typed key %s', async (key) => {
    const h = fixture()
    expect(
      (await h.routes.POST(request('POST', bound.input, { 'Idempotency-Key': key }))).status,
    ).toBe(422)
    expect(h.service).not.toHaveBeenCalled()
  })
  it('requires patient mapping rather than accepting Auth subject as the owner', async () => {
    const h = fixture(),
      wrong = '198c0000-0000-4000-8000-000000000099'
    expect(
      (await h.routes.POST(request('POST', bound.input, { 'X-Conversation-Owner': wrong }))).status,
    ).toBe(409)
    expect(
      (
        await h.routes.GET(request('GET', undefined, { 'X-Conversation-Owner': wrong }), {
          params: Promise.resolve({ intakeId: bound.intakeId }),
        })
      ).status,
    ).toBe(409)
    expect(h.service).not.toHaveBeenCalled()
  })
  it.each([
    'X-Conversation-Owner',
    'X-Conversation-Epoch',
    'X-Conversation-Input-Hash',
  ])('refuses missing/malformed %s on GET', async (header) => {
    const h = fixture()
    expect(
      (
        await h.routes.GET(request('GET', undefined, { [header]: '' }), {
          params: Promise.resolve({ intakeId: bound.intakeId }),
        })
      ).status,
    ).toBe(422)
    expect(h.service).not.toHaveBeenCalled()
  })
  it('rejects duplicate JSON keys before any command or provider construction', async () => {
    const h = fixture(),
      original = request(),
      req = new Request(original.url, {
        method: 'POST',
        headers: original.headers,
        body: `{"intake_protocol":"conversation.intake.v1","intake_id":"${bound.intakeId}","source":{"channel":"text","text":"Comi arroz","text":"Vou comer arroz"}}`,
      })
    const response = await h.routes.POST(req)
    // Duplicate keys are invalid JSON in the established bounded parser.
    expect(response.status).toBe(400)
    expect((await response.json()).error.code).toBe('invalid_json')
    expect(h.service).not.toHaveBeenCalled()
  })
  it.each([
    'POST',
    'GET',
  ] as const)('negotiates presentation2 only and preserves variance for %s', async (method) => {
    const h = fixture(),
      req = request(method, bound.input, { 'X-Conversation-Feedback-Presentation': '2' }),
      response =
        method === 'POST'
          ? await h.routes.POST(req)
          : await h.routes.GET(req, { params: Promise.resolve({ intakeId: bound.intakeId }) })
    expect(response.headers.get('X-Conversation-Feedback-Presentation')).toBe('2')
    expect(response.headers.get('Vary')).toBe('Authorization, X-Conversation-Feedback-Presentation')
    expect(response.headers.get('Cache-Control')).toBe('no-store')
    expect(method === 'POST' ? h.submit.mock.calls[0]?.[1] : h.read.mock.calls[0]?.[0]).toBe('2')
  })
  it.each([
    [{ status: 'pending' }, 202],
    [{ status: 'held' }, 202],
    [{ status: 'selected', result: { status: 'pending' } }, 202],
    [{ status: 'selected', result: { status: 'saved' } }, 200],
    [{ status: 'clarification_required' }, 200],
    [{ status: 'not_recorded' }, 200],
    [{ status: 'absent' }, 200],
  ] as const)('does not mistake a selected or held parent for a completed HTTP effect: %j', async (value, status) => {
    const h = fixture()
    h.submit.mockResolvedValue(value)
    expect((await h.routes.POST(request())).status).toBe(status)
  })
})
describe('trusted neutral intake capability', () => {
  const staging = {
    NEXT_PUBLIC_SUPABASE_URL: 'https://xitugspwfxkcluxvrdeg.supabase.co',
    MOBILE_CURRENT_CLINICAL_PROJECT_REF: 'xitugspwfxkcluxvrdeg',
    MOBILE_WORKOUT_REGISTRATION_PROJECT_REF: 'xitugspwfxkcluxvrdeg',
    MOBILE_CONVERSATION_COMMANDS_ENABLED: 'true',
    MOBILE_CONVERSATION_WORKOUT_COMMANDS_ENABLED: 'true',
  }
  it('keeps neutral transport off despite existing meal/workout capabilities', () => {
    expect(conversationIntakesEnabled(staging)).toBe(false)
  })
  it('requires its own opt-in and all real typed capabilities on the exact staging target', () => {
    const enabled = { ...staging, MOBILE_CONVERSATION_INTAKES_ENABLED: 'true' }
    expect(conversationIntakesEnabled(enabled)).toBe(true)
    for (const field of Object.keys(enabled))
      expect(conversationIntakesEnabled({ ...enabled, [field]: '' })).toBe(false)
    expect(
      conversationIntakesEnabled({
        ...enabled,
        NEXT_PUBLIC_SUPABASE_URL: 'https://xuxehkhdvjivitduarvb.supabase.co',
      }),
    ).toBe(false)
  })
})
