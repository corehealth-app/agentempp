/** "Flow mais rápido": MOBILE_FLOW_FAST_PARALLEL_RECHECK and
 * MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP keep every refusal of the observation. */
import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import { replyFixture } from './__fixtures__/conversation-meal-reply'
import {
  createConversationCurrentScope,
  createSupabaseConversationScopeSingleTrip,
  parseConversationScopeSingleTrip,
  verifyConversationScopeSingleTrip,
} from './conversation-current-scope'

type Mode = { parallelRecheck?: boolean; singleTrip?: boolean; singleToken?: boolean }
function setup(mode: Mode = {}) {
  const f = replyFixture(),
    binding = { authUserId: f.auth.authUserId, ownerId: f.auth.userId, epoch: f.identity.epoch },
    trace: string[] = [],
    auth = {
      verifyAccessToken: vi.fn(async () => {
        trace.push('token')
        return f.auth.identity
      }),
      loadPatient: vi.fn(async () => {
        trace.push('patient')
        return f.auth.patient
      }),
      isAdmin: vi.fn(async () => {
        trace.push('admin')
        return false
      }),
    },
    capture = vi.fn(async () => {
      trace.push('clinical')
      return f.profile
    }),
    sql = {
      admin: false as unknown,
      patient: f.auth.patient as unknown,
      clinical: f.profile as unknown,
      admin_after: false as unknown,
      patient_after: f.auth.patient as unknown,
    },
    single = {
      observe: vi.fn(async () => {
        trace.push('single')
        return { schema: 'conversation.scope-observation.v1', ...sql }
      }),
    },
    scope = createConversationCurrentScope({} as ServiceClient, f.auth, binding, {
      auth,
      clinical: { capture },
      parallelMappingReads: true,
      ...(mode.parallelRecheck ? { parallelRecheck: true } : {}),
      ...(mode.singleTrip
        ? { singleTrip: mode.singleToken ? { ...single, singleToken: true } : single }
        : {}),
    })
  return { ...f, binding, authPort: auth, capture, single, sql, scope, trace }
}

/** The same valid profile, seen a second later: going back to the original one
 * is then a backwards clock, and nothing else about it is invalid. */
const later = (profile: ReturnType<typeof setup>['profile']) => {
  // The profile clock has six decimals.
  const observed_at = new Date(Date.parse(profile.observed_at) + 1000)
    .toISOString()
    .replace('Z', '000Z')
  return {
    ...profile,
    observed_at,
    safety: profile.safety && { ...profile.safety, observed_at },
  }
}

describe('MOBILE_FLOW_FAST_PARALLEL_RECHECK', () => {
  it('off: the second mapping check starts only after the clinical read', async () => {
    const f = setup()
    expect(await f.scope.observe(f.binding)).toEqual(f.profile)
    expect(f.trace.indexOf('clinical')).toBeLessThan(f.trace.lastIndexOf('token'))
    expect(f.trace.filter((s) => s === 'token')).toHaveLength(2)
  })

  it('on: the second check overlaps the clinical read and both must finish', async () => {
    const f = setup({ parallelRecheck: true })
    let release = () => {}
    const blocked = new Promise<void>((resolve) => {
      release = resolve
    })
    f.capture.mockImplementationOnce(async () => {
      f.trace.push('clinical')
      await blocked
      return f.profile
    })
    let settled = false
    const pending = f.scope.observe(f.binding).finally(() => {
      settled = true
    })
    await vi.waitFor(() => expect(f.authPort.verifyAccessToken).toHaveBeenCalledTimes(2))
    await vi.waitFor(() => expect(f.authPort.loadPatient).toHaveBeenCalledTimes(2))
    expect(settled).toBe(false)
    release()
    expect(await pending).toEqual(f.profile)
    expect(f.capture).toHaveBeenCalledOnce()
  })

  it.each([
    ['admin', 'patient_admin_account_conflict'],
    ['mapping', 'conversation_patient_changed'],
    ['token', 'invalid_access_token'],
  ] as const)('on: a %s change seen by the second check is still refused and latched', async (what, code) => {
    const f = setup({ parallelRecheck: true })
    if (what === 'admin')
      f.authPort.isAdmin.mockResolvedValueOnce(false).mockResolvedValueOnce(true)
    if (what === 'mapping')
      f.authPort.loadPatient
        .mockResolvedValueOnce(f.auth.patient)
        .mockResolvedValueOnce({ ...f.auth.patient, id: f.auth.authUserId })
    if (what === 'token')
      f.authPort.verifyAccessToken
        .mockResolvedValueOnce(f.auth.identity)
        .mockResolvedValueOnce(null as never)
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({ code })
    f.authPort.isAdmin.mockResolvedValue(false)
    f.authPort.loadPatient.mockResolvedValue(f.auth.patient)
    f.authPort.verifyAccessToken.mockResolvedValue(f.auth.identity)
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({ code })
    expect(f.capture).toHaveBeenCalledOnce()
  })

  it('on: a clinical failure keeps its precedence over a failing second check', async () => {
    const f = setup({ parallelRecheck: true })
    f.capture.mockResolvedValueOnce({ ...f.profile, epoch: f.auth.authUserId })
    f.authPort.isAdmin.mockResolvedValueOnce(false).mockResolvedValueOnce(true)
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({
      code: 'mobile_current_clinical_invalid_response',
    })
  })

  it('on: a backwards profile clock is still refused', async () => {
    const f = setup({ parallelRecheck: true })
    f.capture.mockResolvedValueOnce(later(f.profile))
    expect(await f.scope.check()).toBe(true)
    await expect(f.scope.observe()).rejects.toMatchObject({ code: 'conversation_scope_changed' })
    expect(await f.scope.check()).toBe(false)
  })
})

describe('MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP', () => {
  it('reads token, one SQL call, token: no separate admin, patient or clinical read', async () => {
    const f = setup({ singleTrip: true })
    expect(await f.scope.observe(f.binding)).toEqual(f.profile)
    expect(f.trace).toEqual(['token', 'single', 'token'])
    expect(f.single.observe).toHaveBeenCalledWith({
      authUserId: f.auth.authUserId,
      ownerId: f.auth.userId,
      epoch: f.identity.epoch,
    })
  })

  it('with the parallel recheck too, the last token check overlaps the SQL call', async () => {
    const f = setup({ singleTrip: true, parallelRecheck: true })
    expect(await f.scope.observe(f.binding)).toEqual(f.profile)
    expect([...f.trace].sort()).toEqual(['single', 'token', 'token'])
    expect(f.trace[0]).toBe('token')
  })

  it.each([
    ['admin', { admin: true }, 'patient_admin_account_conflict'],
    ['admin after', { admin_after: true }, 'patient_admin_account_conflict'],
    ['missing patient', { patient: null }, 'patient_profile_unavailable'],
    ['another owner', 'owner', 'conversation_patient_changed'],
    ['owner after', 'owner_after', 'conversation_patient_changed'],
    ['inactive', 'inactive', 'patient_account_inactive'],
    ['stale epoch', 'epoch', 'conversation_epoch_changed'],
    ['no clinical state', { clinical: null }, 'conversation_scope_unavailable'],
  ] as const)('refuses and latches: %s', async (_name, change, code) => {
    const f = setup({ singleTrip: true })
    if (change === 'owner') f.sql.patient = { ...f.auth.patient, id: f.auth.authUserId }
    else if (change === 'owner_after')
      f.sql.patient_after = { ...f.auth.patient, id: f.auth.authUserId }
    else if (change === 'inactive') f.sql.patient = { ...f.auth.patient, status: 'blocked' }
    else if (change === 'epoch') f.sql.clinical = { ...f.profile, epoch: f.auth.authUserId }
    else Object.assign(f.sql, change)
    const failure = f.scope.observe(f.binding)
    if (change === 'epoch') await expect(failure).rejects.toBeDefined()
    else await expect(failure).rejects.toMatchObject({ code })
    Object.assign(f.sql, {
      admin: false,
      admin_after: false,
      patient: f.auth.patient,
      patient_after: f.auth.patient,
      clinical: f.profile,
    })
    expect(await f.scope.check(f.binding)).toBe(false)
    expect(f.single.observe).toHaveBeenCalledOnce()
  })

  it('a token revoked after the SQL call is refused and latched', async () => {
    const f = setup({ singleTrip: true })
    f.authPort.verifyAccessToken
      .mockResolvedValueOnce(f.auth.identity)
      .mockResolvedValueOnce(null as never)
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({
      code: 'invalid_access_token',
    })
    f.authPort.verifyAccessToken.mockResolvedValue(f.auth.identity)
    expect(await f.scope.check(f.binding)).toBe(false)
  })

  it('a revoked token never reaches the SQL call', async () => {
    const f = setup({ singleTrip: true })
    f.authPort.verifyAccessToken.mockResolvedValueOnce(null as never)
    expect(await f.scope.check(f.binding)).toBe(false)
    expect(f.single.observe).not.toHaveBeenCalled()
  })

  it.each([
    ['admin', { admin: true }],
    ['missing patient', { patient: null }],
    ['inactive patient', { patient: 'inactive' }],
    ['missing clinical', { clinical: null }],
    ['invalid clinical', { clinical: { version: 1 } }],
    ['admin after the clinical read', { admin_after: true }],
    ['inactive patient after the clinical read', { patient_after: 'inactive' }],
    ['admin before and after', { admin: true, admin_after: true }],
    ['bad clinical and admin after', { clinical: { version: 1 }, admin_after: true }],
  ])('the request latch sees the same first refusal as the scope: %s', async (_name, change) => {
    const h = setup({ singleTrip: true }),
      inactive = { ...h.auth.patient, status: 'inactive' }
    for (const [key, value] of Object.entries(change))
      (h.sql as Record<string, unknown>)[key] = value === 'inactive' ? inactive : value
    const raw = await h.single.observe(),
      latched = await verifyConversationScopeSingleTrip(raw, h.binding).then(
        () => null,
        (error: { code?: string }) => error.code,
      ),
      scoped = await h.scope.observe().then(
        () => null,
        (error: { code?: string }) => error.code,
      )
    expect(latched).not.toBeNull()
    expect(latched).toBe(scoped)
  })

  it('the request latch accepts a valid one-call observation', async () => {
    const h = setup({ singleTrip: true })
    await expect(
      verifyConversationScopeSingleTrip(await h.single.observe(), h.binding),
    ).resolves.toBeUndefined()
  })

  it('decodes the exact SQL row shape of observe_conversation_scope_v1', () => {
    const f = replyFixture(),
      p = f.auth.patient,
      row = {
        schema: 'conversation.scope-observation.v1',
        admin: false,
        patient: {
          id: p.id,
          authUserId: p.authUserId,
          email: p.email,
          name: p.name,
          locale: p.locale,
          timezone: p.timezone,
          country: p.country,
          countryConfirmed: p.countryConfirmed,
          status: p.status,
        },
        clinical: f.profile,
        admin_after: false,
        patient_after: { ...p },
      }
    const value = parseConversationScopeSingleTrip(row, p.authUserId, p.id)
    expect(value.clinical).toEqual(f.profile)
    expect(() => value.recheck()).not.toThrow()
    expect(() =>
      parseConversationScopeSingleTrip({ ...row, extra: true }, p.authUserId, p.id),
    ).toThrowError(expect.objectContaining({ code: 'conversation_scope_unavailable' }))
  })

  it.each([
    [{ code: '40001' }, 'mobile_current_clinical_changed'],
    [{ code: '55P03' }, 'mobile_current_clinical_busy'],
    [{ code: 'XX000' }, 'mobile_current_clinical_unavailable'],
  ])('keeps the clinical SQL error contract: %o', async (error, code) => {
    const rpc = vi.fn(async () => ({ data: null, error }))
    const port = createSupabaseConversationScopeSingleTrip({ rpc } as unknown as ServiceClient)
    const f = replyFixture()
    await expect(
      port.observe({
        authUserId: f.auth.authUserId,
        ownerId: f.auth.userId,
        epoch: f.identity.epoch,
      }),
    ).rejects.toMatchObject({ code })
    expect(rpc).toHaveBeenCalledWith('observe_conversation_scope_v1', {
      p_auth_user_id: f.auth.authUserId,
      p_owner_id: f.auth.userId,
      p_expected_epoch: f.identity.epoch,
    })
  })
})

describe('MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN', () => {
  const on = { singleTrip: true, singleToken: true } as const
  function held<T>(value: T) {
    let release = () => {}
    const gate = new Promise<void>((resolve) => {
      release = resolve
    })
    return { release: () => release(), read: () => gate.then(() => value) }
  }

  it('alone: checks the token once, only after the SQL call has answered', async () => {
    const f = setup(on),
      sql = held(await f.single.observe())
    f.single.observe.mockClear()
    f.trace.length = 0
    f.single.observe.mockImplementationOnce(() => {
      f.trace.push('single')
      return sql.read()
    })
    const pending = f.scope.observe(f.binding)
    await new Promise((resolve) => setTimeout(resolve, 5))
    expect(f.trace).toEqual(['single'])
    sql.release()
    expect(await pending).toEqual(f.profile)
    expect(f.trace).toEqual(['single', 'token'])
  })

  // Review of 14/12/2026: overlapping them let a write start after a token
  // revoked during a slow SQL call, in scopes that never had that gap.
  it('alone: a token revoked during a slow SQL call is refused by the same observation', async () => {
    const f = setup(on),
      sql = held(await f.single.observe())
    f.single.observe.mockImplementationOnce(sql.read)
    const pending = f.scope.observe(f.binding)
    await new Promise((resolve) => setTimeout(resolve, 5))
    f.authPort.verifyAccessToken.mockResolvedValue(null as never)
    sql.release()
    await expect(pending).rejects.toMatchObject({ status: 401, code: 'invalid_access_token' })
  })

  it('with parallelRecheck: checks the token once, overlapping the SQL call', async () => {
    const f = setup({ ...on, parallelRecheck: true }),
      token = held(f.auth.identity)
    f.authPort.verifyAccessToken.mockImplementationOnce(() => {
      f.trace.push('token')
      return token.read()
    })
    let settled = false
    const pending = f.scope.observe(f.binding).finally(() => {
      settled = true
    })
    // The SQL call starts while Auth still holds its answer.
    await vi.waitFor(() => expect(f.single.observe).toHaveBeenCalledOnce())
    await new Promise((resolve) => setTimeout(resolve, 5))
    expect(settled).toBe(false)
    token.release()
    expect(await pending).toEqual(f.profile)
    expect(f.trace).toEqual(['token', 'single'])
  })

  it('each observation starts its own token check, never one already in flight', async () => {
    const f = setup({ ...on, parallelRecheck: true }),
      first = held(f.auth.identity)
    f.authPort.verifyAccessToken.mockImplementationOnce(first.read)
    const a = f.scope.observe(f.binding),
      b = f.scope.observe(f.binding)
    await new Promise((resolve) => setTimeout(resolve, 5))
    expect(f.authPort.verifyAccessToken).toHaveBeenCalledOnce()
    f.authPort.verifyAccessToken.mockResolvedValue(null as never)
    first.release()
    await expect(a).resolves.toEqual(f.profile)
    await expect(b).rejects.toMatchObject({ code: 'invalid_access_token' })
  })

  it.each([
    ['before the read: Auth refuses first', 0, 10],
    ['during the read: both answer together', 5, 5],
    ['Auth refuses after the read has answered', 10, 0],
  ])('with parallelRecheck, refuses and latches a token revoked %s', async (_name, authMs, sqlMs) => {
    const f = setup({ ...on, parallelRecheck: true }),
      delayed = <T>(ms: number, value: T) =>
        new Promise<T>((resolve) => setTimeout(() => resolve(value), ms)),
      answer = await f.single.observe()
    f.single.observe.mockClear()
    f.authPort.verifyAccessToken.mockImplementationOnce(() => delayed(authMs, null as never))
    f.single.observe.mockImplementationOnce(() => delayed(sqlMs, answer))
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({
      status: 401,
      code: 'invalid_access_token',
    })
    expect(await f.scope.check(f.binding)).toBe(false)
    expect(f.single.observe).toHaveBeenCalledOnce()
    expect(f.authPort.verifyAccessToken).toHaveBeenCalledOnce()
  })

  it('refuses and latches a token of another account', async () => {
    const f = setup(on)
    f.authPort.verifyAccessToken.mockResolvedValueOnce({ ...f.auth.identity, id: f.auth.userId })
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({
      code: 'conversation_patient_changed',
    })
    expect(await f.scope.check(f.binding)).toBe(false)
  })

  it.each([
    ['SQL refuses first', 10],
    ['Auth refuses first', 0],
  ])('with two refusals, the token one wins as it did before: %s', async (_name, authMs) => {
    for (const parallelRecheck of [false, true]) {
      const f = setup({ ...on, parallelRecheck })
      f.sql.admin = true
      f.authPort.verifyAccessToken.mockImplementationOnce(
        () => new Promise((resolve) => setTimeout(() => resolve(null as never), authMs)),
      )
      await expect(f.scope.observe(f.binding)).rejects.toMatchObject({
        code: 'invalid_access_token',
      })
    }
  })

  it('a port that fails without waiting for the token still yields to its refusal', async () => {
    const f = setup(on)
    f.single.observe.mockRejectedValueOnce(new Error('synthetic SQL failure'))
    f.authPort.verifyAccessToken.mockResolvedValueOnce(null as never)
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({ code: 'invalid_access_token' })
  })

  it.each([
    ['admin', { admin: true }, 'patient_admin_account_conflict'],
    ['admin after', { admin_after: true }, 'patient_admin_account_conflict'],
    ['missing patient', { patient: null }, 'patient_profile_unavailable'],
    ['no clinical state', { clinical: null }, 'conversation_scope_unavailable'],
  ])('a valid token does not hide an SQL refusal: %s', async (_name, change, code) => {
    const f = setup(on),
      off = setup({ singleTrip: true })
    Object.assign(f.sql, change)
    Object.assign(off.sql, change)
    await expect(off.scope.observe(off.binding)).rejects.toMatchObject({ code })
    await expect(f.scope.observe(f.binding)).rejects.toMatchObject({ code })
    expect(await f.scope.check(f.binding)).toBe(false)
  })

  it('a backwards profile clock is still refused', async () => {
    const f = setup(on)
    f.sql.clinical = later(f.profile)
    expect(await f.scope.check()).toBe(true)
    f.sql.clinical = f.profile
    await expect(f.scope.observe()).rejects.toMatchObject({ code: 'conversation_scope_changed' })
  })
})
