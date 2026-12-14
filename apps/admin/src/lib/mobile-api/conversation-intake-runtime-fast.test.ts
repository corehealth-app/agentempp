/** "Flow mais rápido" (09/12/2026): request runtime server keys, all OFF by
 * default. Revocation or an account switch between two operations is still
 * refused with each key on. Same SDK/Auth/clinical boundaries as the main
 * runtime test; all stores, scope, driver and services are the real ones. */
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { replyFixture } from './__fixtures__/conversation-meal-reply'
import type { ConversationReadonlyAuth } from './conversation-current-scope'
import {
  bindConversationIntake,
  type ConversationIntakeRoutingDecision,
} from './conversation-intake-contracts'
import {
  createConversationIntakeRuntime,
  createFencedRpc,
  createScopeReuse,
  PUBLIC_CATALOG_RPC,
} from './conversation-intake-runtime'
import { bindConversationWorkoutCommand, workoutDigest } from './conversation-workout-contracts'
import type { CurrentClinicalStateSource } from './current-clinical-state'

const intakeId = 'c3cc0000-0000-4000-8000-000000000039'
type Fast = NonNullable<Parameters<typeof createConversationIntakeRuntime>[3]['fast']>
const allOff: Fast = {
  catalogRead: false,
  parallelRecheck: false,
  scopeReuse: false,
  scopeSingleTrip: false,
  scopeSingleToken: false,
}
/** The single token check only exists on top of the one SQL call. */
const withKey = (key: keyof Fast): Fast => ({
  ...allOff,
  ...(key === 'scopeSingleToken' ? { scopeSingleTrip: true } : {}),
  [key]: true,
})
const staging: Fast = {
  ...allOff,
  catalogRead: true,
  parallelRecheck: true,
  scopeReuse: true,
  scopeSingleTrip: true,
}

function harness(fast?: Fast, now?: (rpcNames: readonly string[]) => number) {
  const f = replyFixture(),
    command = bindConversationIntake(f.auth.userId, `cintake1:${intakeId}`, {
      intake_protocol: 'conversation.intake.v1',
      intake_id: intakeId,
      source: { channel: 'text', text: 'Fiz 30 minutos de caminhada.' },
    }),
    lookup = {
      ownerId: command.ownerId,
      intakeId: command.intakeId,
      inputHash: command.inputHash,
      epoch: f.identity.epoch,
    },
    trace: string[] = [],
    authPort = {
      verifyAccessToken: vi.fn<ConversationReadonlyAuth['verifyAccessToken']>(async () => {
        trace.push('token')
        return f.auth.identity
      }),
      loadPatient: vi.fn<ConversationReadonlyAuth['loadPatient']>(async () => {
        trace.push('patient')
        return f.auth.patient
      }),
      isAdmin: vi.fn<ConversationReadonlyAuth['isAdmin']>(async () => {
        trace.push('admin')
        return false
      }),
    },
    capture = vi.fn<CurrentClinicalStateSource['capture']>(async () => {
      trace.push('clinical')
      return f.profile
    }),
    binding = {
      owner_id: lookup.ownerId,
      intake_id: intakeId,
      input_hash: command.inputHash,
      epoch: lookup.epoch,
      admitted_at: '2026-11-05T12:00:00.000001Z',
    },
    context = {
      schema: 'conversation.intake-source.v1',
      ...binding,
      source_input: command.input,
      captured_at: '2026-11-05T12:00:00.000002Z',
      time_zone: 'UTC',
      local_date: '2026-11-05',
      media: null,
    },
    sourceHash = 'a'.repeat(64),
    claimId = 'c3cc0000-0000-4000-8000-000000000041',
    childId = 'c3cc0000-0000-4000-8000-000000000040'
  let admitted = false,
    captured = false,
    claimed = false,
    sealed: unknown = null
  const decision = {
      schema: 'conversation.intake-routing.v1' as const,
      kind: 'workout.report' as const,
      reason: 'performed_activity',
    },
    child = bindConversationWorkoutCommand(lookup.ownerId, `cmsg1:${childId}`, {
      command_protocol: 'conversation.command.v1',
      command_id: childId,
      kind: 'workout.report',
      source: { channel: 'text', text: 'Fiz 30 minutos de caminhada.' },
    }),
    selection = {
      schema: 'conversation.intake-selection.v1',
      intake: binding,
      source_hash: sourceHash,
      decision_hash: workoutDigest(decision),
      decision,
      selected_at: '2026-11-05T12:00:00.000004Z',
      command: {
        kind: child.command.kind,
        owner_id: child.ownerId,
        command_id: child.commandId,
        input_hash: child.inputHash,
        epoch: lookup.epoch,
        admitted_at: '2026-11-05T12:00:00.000003Z',
        input: child.command,
      },
    }
  const route = vi.fn(async (): Promise<ConversationIntakeRoutingDecision> => decision),
    single = { adminAfter: false },
    rpc = vi.fn(async (name: string, args: Record<string, unknown>) => {
      if (name === 'observe_conversation_scope_v1') {
        trace.push('single')
        expect(args).toEqual({
          p_auth_user_id: f.auth.authUserId,
          p_owner_id: lookup.ownerId,
          p_expected_epoch: lookup.epoch,
        })
        return {
          data: {
            schema: 'conversation.scope-observation.v1',
            admin: false,
            patient: f.auth.patient,
            clinical: f.profile,
            admin_after: single.adminAfter,
            patient_after: f.auth.patient,
          },
          error: null,
        }
      }
      trace.push(`rpc:${name}`)
      if (name === 'read_conversation_intake')
        return {
          data: admitted
            ? {
                action: 'available',
                intake: binding,
                source_input: command.input,
                source_hash: captured ? sourceHash : null,
                claimed,
                selection: sealed,
              }
            : { action: 'absent' },
          error: null,
        }
      if (name === 'admit_conversation_intake') {
        admitted = true
        return { data: { action: 'admitted', intake: binding }, error: null }
      }
      if (name === 'capture_conversation_intake_source') {
        captured = true
        return { data: { action: 'captured', source_hash: sourceHash, context }, error: null }
      }
      if (name === 'claim_conversation_intake_routing') {
        claimed = true
        return { data: { action: 'claimed', claim_id: claimId }, error: null }
      }
      if (name === 'seal_conversation_intake_routing') {
        sealed = selection
        return { data: { action: 'sealed', selection }, error: null }
      }
      if (name === 'reconcile_conversation_workout')
        return { data: { action: 'absent' }, error: null }
      throw new Error(`SDK boundary unavailable: ${name}`)
    }),
    physicalNames = () =>
      rpc.mock.calls
        .map(([name]) => name)
        .filter((name) => name !== 'observe_conversation_scope_v1'),
    api = createConversationIntakeRuntime({ rpc } as unknown as ServiceClient, f.auth, lookup, {
      createRouter: () => ({ route }),
      enabled: () => true,
      mealEnabled: () => true,
      workoutEnabled: () => true,
      auth: authPort,
      clinical: { capture },
      ...(fast ? { fast } : {}),
      ...(now ? { now: () => now(physicalNames()) } : {}),
    })
  return { ...f, command, lookup, authPort, capture, route, rpc, api, trace, physicalNames, single }
}
const count = (trace: readonly string[], step: string) => trace.filter((s) => s === step).length

describe('fast keys of the request runtime', () => {
  it('keys off: same result and the same ordered trace as the base commit', async () => {
    const base = harness(),
      off = harness(allOff)
    const a = await base.api.submit(base.command),
      b = await off.api.submit(off.command)
    expect(b).toEqual(a)
    expect(off.trace).toEqual(base.trace)
    // Recorded by running this same test against the base commit cd3da3de.
    expect(base.physicalNames()).toEqual([
      'read_conversation_intake',
      'admit_conversation_intake',
      'capture_conversation_intake_source',
      'claim_conversation_intake_routing',
      'seal_conversation_intake_routing',
      'read_conversation_workout_preparation',
    ])
    expect({
      length: base.trace.length,
      token: count(base.trace, 'token'),
      admin: count(base.trace, 'admin'),
      patient: count(base.trace, 'patient'),
      clinical: count(base.trace, 'clinical'),
    }).toEqual(BASE_TRACE)
  })

  it('reuse on: same result and physical calls, fewer observations', async () => {
    const off = harness(allOff),
      on = harness({ ...allOff, scopeReuse: true }, () => 0)
    expect(await on.api.submit(on.command)).toEqual(await off.api.submit(off.command))
    expect(on.physicalNames()).toEqual(off.physicalNames())
    expect(count(on.trace, 'clinical')).toBeLessThan(count(off.trace, 'clinical'))
  })

  // The clock is read when a fresh check starts and when a "before" check
  // looks at the remembered one. After the first physical call, the first
  // read starts its fresh "after" check; the second read is the "before"
  // check of the next operation: revoke the token exactly there.
  function revokedBetweenOperations(fast: Fast, late = false) {
    let reads = 0
    const h = harness(fast, (names) => {
      if (names.length !== 1) return 0
      reads += 1
      if (reads === 2) {
        h.authPort.verifyAccessToken.mockResolvedValue(null)
        return late ? 500 : 200
      }
      return 0
    })
    return h
  }

  it('reuse on: a token revoked between two operations is refused; nothing is returned and nothing else runs', async () => {
    const h = revokedBetweenOperations({ ...allOff, scopeReuse: true })
    await expect(h.api.submit(h.command)).rejects.toMatchObject({ code: 'invalid_access_token' })
    // The second call started on the check that had just ended (inside the
    // 200 ms window). Its own fresh "after" check refused the request.
    expect(h.physicalNames()).toEqual(['read_conversation_intake', 'admit_conversation_intake'])
    await expect(h.api.read()).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toHaveLength(2)
    expect(h.route).not.toHaveBeenCalled()
  })

  it('reuse on: past the 200 ms window the next operation never starts', async () => {
    const h = revokedBetweenOperations({ ...allOff, scopeReuse: true }, true)
    await expect(h.api.submit(h.command)).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toEqual(['read_conversation_intake'])
  })

  it('reuse off: the same revocation never starts the next operation', async () => {
    const h = harness(allOff)
    const physical = h.rpc.getMockImplementation() as NonNullable<
      ReturnType<typeof h.rpc.getMockImplementation>
    >
    h.rpc.mockImplementation(async (name, args) => {
      const response = await physical(name, args)
      // The after-check of this first call still passes: revoke on its
      // second token read (the one after the clinical read).
      if (name === 'read_conversation_intake') {
        let reads = 0
        h.authPort.verifyAccessToken.mockImplementation(async () => {
          reads += 1
          return reads <= 2 ? h.auth.identity : null
        })
      }
      return response
    })
    await expect(h.api.submit(h.command)).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toEqual(['read_conversation_intake'])
  })

  it.each([
    'parallelRecheck',
    'scopeReuse',
    'catalogRead',
    'scopeSingleTrip',
    'scopeSingleToken',
  ] as const)('%s on: an account switch between operations is refused and latched', async (key) => {
    const h = harness(withKey(key), () => 0)
    const physical = h.rpc.getMockImplementation() as NonNullable<
      ReturnType<typeof h.rpc.getMockImplementation>
    >
    h.rpc.mockImplementation(async (name, args) => {
      const response = await physical(name, args)
      if (name === 'admit_conversation_intake') {
        h.authPort.loadPatient.mockResolvedValue({ ...h.auth.patient, id: h.auth.authUserId })
        h.single.adminAfter = true
      }
      return response
    })
    await expect(h.api.submit(h.command)).rejects.toMatchObject({
      code:
        key === 'scopeSingleTrip' || key === 'scopeSingleToken'
          ? 'patient_admin_account_conflict'
          : 'conversation_patient_changed',
    })
    expect(h.physicalNames()).toEqual(['read_conversation_intake', 'admit_conversation_intake'])
    h.authPort.loadPatient.mockResolvedValue(h.auth.patient)
    h.single.adminAfter = false
    await expect(h.api.read()).rejects.toBeDefined()
    expect(h.physicalNames()).toHaveLength(2)
  })

  it.each([
    'parallelRecheck',
    'scopeReuse',
    'catalogRead',
    'scopeSingleTrip',
    'scopeSingleToken',
  ] as const)('%s on: a token revoked during a physical call is refused and latched', async (key) => {
    const h = harness(withKey(key), () => 0)
    const physical = h.rpc.getMockImplementation() as NonNullable<
      ReturnType<typeof h.rpc.getMockImplementation>
    >
    h.rpc.mockImplementation(async (name, args) => {
      const response = await physical(name, args)
      if (name === 'capture_conversation_intake_source')
        h.authPort.verifyAccessToken.mockResolvedValue(null)
      return response
    })
    await expect(h.api.submit(h.command)).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toEqual([
      'read_conversation_intake',
      'admit_conversation_intake',
      'capture_conversation_intake_source',
    ])
    h.authPort.verifyAccessToken.mockResolvedValue(h.auth.identity)
    await expect(h.api.read()).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.route).not.toHaveBeenCalled()
  })

  it('single trip on: one SQL observation per lane check, same result, fewer reads', async () => {
    const off = harness(allOff),
      on = harness({ ...allOff, scopeSingleTrip: true })
    expect(await on.api.submit(on.command)).toEqual(await off.api.submit(off.command))
    expect(on.physicalNames()).toEqual(off.physicalNames())
    expect(count(on.trace, 'single')).toBeGreaterThan(0)
    const reads = (trace: string[]) =>
      count(trace, 'admin') + count(trace, 'patient') + count(trace, 'clinical')
    expect(reads(on.trace)).toBeLessThan(reads(off.trace))
  })

  it('single token alone changes nothing: without the one SQL call the order is the base one', async () => {
    const off = harness(allOff),
      on = harness({ ...allOff, scopeSingleToken: true })
    expect(await on.api.submit(on.command)).toEqual(await off.api.submit(off.command))
    expect(on.trace).toEqual(off.trace)
  })

  it('single token on: same result and calls, one token check less per SQL observation', async () => {
    const two = harness({ ...allOff, scopeSingleTrip: true }),
      one = harness(withKey('scopeSingleToken'))
    expect(await one.api.submit(one.command)).toEqual(await two.api.submit(two.command))
    expect(one.physicalNames()).toEqual(two.physicalNames())
    expect(count(one.trace, 'single')).toBe(count(two.trace, 'single'))
    expect(count(two.trace, 'token') - count(one.trace, 'token')).toBe(count(one.trace, 'single'))
  })

  it('single token on: an "after" check starts its token check only when the operation has ended', async () => {
    const h = harness(withKey('scopeSingleToken')),
      physical = h.rpc.getMockImplementation() as NonNullable<
        ReturnType<typeof h.rpc.getMockImplementation>
      >
    h.rpc.mockImplementation(async (name, args) => {
      if (name === 'observe_conversation_scope_v1') return physical(name, args)
      const checks = h.authPort.verifyAccessToken.mock.calls.length
      await new Promise((resolve) => setTimeout(resolve, 2))
      expect(h.authPort.verifyAccessToken.mock.calls.length).toBe(checks)
      const response = await physical(name, args)
      h.trace.push(`end:${name}`)
      return response
    })
    await h.api.submit(h.command)
    for (const [i, step] of h.trace.entries())
      if (step.startsWith('end:')) expect(h.trace.slice(i + 1, i + 3)).toEqual(['single', 'token'])
  })

  it('every session key together, as on staging: same result and calls, fewer token checks', async () => {
    const off = harness(allOff),
      two = harness(staging, () => 0),
      all = harness({ ...staging, scopeSingleToken: true }, () => 0)
    const expected = await off.api.submit(off.command)
    expect(await two.api.submit(two.command)).toEqual(expected)
    expect(await all.api.submit(all.command)).toEqual(expected)
    expect(all.physicalNames()).toEqual(off.physicalNames())
    expect(count(all.trace, 'token')).toBeLessThan(count(two.trace, 'token'))
    const revoked = harness({ ...staging, scopeSingleToken: true }, () => 0),
      physical = revoked.rpc.getMockImplementation() as NonNullable<
        ReturnType<typeof revoked.rpc.getMockImplementation>
      >
    revoked.rpc.mockImplementation(async (name, args) => {
      if (name === 'admit_conversation_intake')
        revoked.authPort.verifyAccessToken.mockResolvedValue(null as never)
      return physical(name, args)
    })
    await expect(revoked.api.submit(revoked.command)).rejects.toMatchObject({
      code: 'invalid_access_token',
    })
    expect(revoked.physicalNames().at(-1)).toBe('admit_conversation_intake')
  })

  it('single token on: a token revoked between two operations never starts the next one', async () => {
    const h = harness(withKey('scopeSingleToken')),
      physical = h.rpc.getMockImplementation() as NonNullable<
        ReturnType<typeof h.rpc.getMockImplementation>
      >
    h.rpc.mockImplementation(async (name, args) => {
      const response = await physical(name, args)
      // The "after" check of this operation passes; the next one is refused.
      if (name === 'read_conversation_intake')
        h.authPort.verifyAccessToken
          .mockResolvedValueOnce(h.auth.identity)
          .mockResolvedValue(null as never)
      return response
    })
    await expect(h.api.submit(h.command)).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toEqual(['read_conversation_intake'])
  })

  it.each([
    ['SQL refuses first', 10],
    ['Auth refuses first', 0],
  ])('single token on: with two refusals the app gets the token one, for good (%s)', async (_name, ms) => {
    const h = harness(withKey('scopeSingleToken'))
    h.single.adminAfter = true
    h.authPort.verifyAccessToken.mockImplementationOnce(
      () => new Promise((resolve) => setTimeout(() => resolve(null), ms)),
    )
    await expect(h.api.read()).rejects.toMatchObject({ status: 401, code: 'invalid_access_token' })
    h.single.adminAfter = false
    await expect(h.api.read()).rejects.toMatchObject({ code: 'invalid_access_token' })
    expect(h.physicalNames()).toEqual([])
  })

  it('single trip on: an admin seen by the SQL call after the clinical read is refused and latched', async () => {
    const h = harness({ ...allOff, scopeSingleTrip: true })
    h.single.adminAfter = true
    await expect(h.api.read()).rejects.toMatchObject({ code: 'patient_admin_account_conflict' })
    h.single.adminAfter = false
    await expect(h.api.read()).rejects.toMatchObject({ code: 'patient_admin_account_conflict' })
    expect(h.physicalNames()).toEqual([])
  })
})

describe('fenced meal RPC seam (MOBILE_FLOW_FAST_CATALOG_READ)', () => {
  function seam(catalogRead: boolean) {
    const steps: string[] = [],
      physical = vi.fn(async (name: string, _args?: unknown) => {
        steps.push(`rpc:${name}`)
        if (name === 'boom') throw new Error('SDK failure')
        return { data: [], error: null }
      }),
      observe = vi.fn(async (phase?: 'before') => {
        steps.push(phase ?? 'after')
      }),
      refuse = vi.fn(() => {}),
      call = createFencedRpc(physical, observe, {
        catalogRead,
        refuse,
        forget: () => {},
        snapshot: structuredClone,
      })
    return { steps, physical, observe, refuse, call }
  }
  it('off: the catalog search is fenced like every other RPC', async () => {
    const s = seam(false)
    await s.call(PUBLIC_CATALOG_RPC, { search_term: 'ovo' })
    expect(s.steps).toEqual(['before', `rpc:${PUBLIC_CATALOG_RPC}`, 'after'])
    expect(s.refuse).not.toHaveBeenCalled()
  })
  it('on: only the public catalog search skips the fences', async () => {
    const s = seam(true)
    await s.call(PUBLIC_CATALOG_RPC, { search_term: 'ovo' })
    await s.call('commit_conversation_meal', {})
    expect(s.steps).toEqual([
      `rpc:${PUBLIC_CATALOG_RPC}`,
      'before',
      'rpc:commit_conversation_meal',
      'after',
    ])
    expect(s.refuse).toHaveBeenCalledTimes(2)
  })
  it('on: a closed request still refuses the catalog search before any IO', async () => {
    const s = seam(true)
    s.refuse.mockImplementation(() => {
      throw new Error('closed')
    })
    await expect(s.call(PUBLIC_CATALOG_RPC, {})).rejects.toThrow('closed')
    expect(s.physical).not.toHaveBeenCalled()
  })
  it('a failing RPC still gets its fresh after-check', async () => {
    const s = seam(true)
    await expect(s.call('boom', {})).rejects.toThrow('SDK failure')
    expect(s.steps).toEqual(['before', 'rpc:boom', 'after'])
  })
  it('passes the original arguments as detached copies', async () => {
    const s = seam(true),
      args = { search_term: 'ovo' }
    await s.call(PUBLIC_CATALOG_RPC, args)
    expect(s.physical.mock.calls[0]?.[1]).toEqual(args)
    expect(s.physical.mock.calls[0]?.[1]).not.toBe(args)
  })
})

describe('scope reuse window (MOBILE_FLOW_FAST_SCOPE_REUSE)', () => {
  function reuse(enabled: boolean) {
    let t = 0
    const value = createScopeReuse<string>({ enabled, now: () => t, windowMs: 200 })
    return {
      value,
      at(ms: number) {
        t = ms
      },
    }
  }
  it('off: never reuses', () => {
    const r = reuse(false)
    r.value.remember('state', r.value.started())
    expect(r.value.take('before')).toBeUndefined()
  })
  it('on: answers one "before" within 200 ms, once', () => {
    const r = reuse(true)
    r.value.remember('state', r.value.started())
    r.at(200)
    expect(r.value.take('before')).toBe('state')
    expect(r.value.take('before')).toBeUndefined()
  })
  it('on: never answers an "after" check, and that check consumes it', () => {
    const r = reuse(true)
    r.value.remember('state', r.value.started())
    expect(r.value.take()).toBeUndefined()
    expect(r.value.take('before')).toBeUndefined()
  })
  it('on: expires after the window and when the clock goes backwards', () => {
    const r = reuse(true)
    r.value.remember('state', r.value.started())
    r.at(201)
    expect(r.value.take('before')).toBeUndefined()
    r.at(1000)
    r.value.remember('state', r.value.started())
    r.at(999)
    expect(r.value.take('before')).toBeUndefined()
  })
  it('on: the window counts from when the observation started, not when it ended', () => {
    const r = reuse(true)
    const startedAt = r.value.started()
    r.at(150)
    r.value.remember('state', startedAt)
    r.at(201)
    expect(r.value.take('before')).toBeUndefined()
  })
  it('on: a child service may look more than once, inside the same window and until it is forgotten', () => {
    const r = reuse(true)
    expect(r.value.look()).toBeUndefined()
    r.value.remember('state', r.value.started())
    r.at(200)
    expect([r.value.look(), r.value.look()]).toEqual(['state', 'state'])
    r.at(201)
    expect(r.value.look()).toBeUndefined()
    r.at(200)
    r.value.forget()
    expect(r.value.look()).toBeUndefined()
    const off = reuse(false)
    off.value.remember('state', off.value.started())
    expect(off.value.look()).toBeUndefined()
  })
  it('on: any activity in between forgets it', () => {
    const r = reuse(true)
    r.value.remember('state', r.value.started())
    r.value.forget()
    expect(r.value.take('before')).toBeUndefined()
  })
})

const BASE_TRACE = { length: 132, token: 36, admin: 36, patient: 36, clinical: 18 }
