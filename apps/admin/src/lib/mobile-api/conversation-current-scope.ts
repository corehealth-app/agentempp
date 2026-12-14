/** Actual existing-account Auth and profile-epoch observations only. A request
 * cannot renew a lease, bootstrap a patient or grant scope from historical IDs. */
import { isDeepStrictEqual } from 'node:util'
import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import type { MobileAuthContext, MobileAuthDependencies, MobilePatient } from './auth'
import { detachConversationContinuationReadJson } from './conversation-meal-continuation-read-contracts'
import { freezeInterpretation } from './conversation-meal-interpretation-contracts'
import {
  conversationJournalInstant,
  conversationJournalUUID,
} from './conversation-meal-journal-store'
import {
  type CurrentClinicalStateSource,
  captureCurrentClinicalState,
  currentClinicalError,
  readCurrentClinicalState,
} from './current-clinical-state'
import { extractBearerToken, MobileApiError } from './http'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'
import { createMobileAuthDependencies } from './supabase-auth'
import { createSupabaseCurrentClinicalStateSource } from './supabase-current-clinical-state'

export type ConversationReadonlyAuth = Pick<
  MobileAuthDependencies,
  'verifyAccessToken' | 'loadPatient'
> & { isAdmin(authUserId: string): Promise<boolean> }
type ReadonlyAuth = ConversationReadonlyAuth
export interface ConversationCurrentScopeDependencies {
  readonly auth?: ReadonlyAuth
  readonly clinical?: CurrentClinicalStateSource
  /** The caller's mapping ports must be independent, read-only lookups. */
  readonly parallelMappingReads?: boolean
  /** Only for concurrent reads within one original request scope. */
  readonly sharePendingObservation?: boolean
  /** MOBILE_FLOW_FAST_PARALLEL_RECHECK: the second mapping check overlaps the
   * clinical read. Failures keep the sequential precedence. Absent is OFF. */
  readonly parallelRecheck?: boolean
  /** MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP: admin, patient and clinical state in
   * one SQL call. The token is still checked by Auth, before and after the
   * call, or once when the port sets `singleToken`. */
  readonly singleTrip?: ConversationScopeSingleTripPort
  /** MOBILE_FLOW_FAST_SCOPE_REUSE_FEEDBACK: the request's last fresh
   * observation, for a "before" check of a child service. Absent is OFF. */
  readonly recentObservation?: ConversationRecentObservationPort
}
export type ConversationScopeState = ReturnType<typeof readCurrentClinicalState>
export interface ConversationRecentObservationPort {
  /** The observation that just completed for this exact identity, if it began
   * within the window and the request is still open; throws once it is closed. */
  take(binding: ConversationScopeSingleTripRequest): ConversationScopeState | undefined
  started(): number
  remember(state: ConversationScopeState, startedAt: number): void
}
export interface ConversationScopeSingleTripRequest {
  readonly authUserId: string
  readonly ownerId: string
  readonly epoch: string
}
export interface ConversationScopeSingleTripPort {
  /** With `token` (singleToken only), the port must call and await it once its
   * own read has settled, before it returns or latches a refusal of its own: a
   * refused token always comes first. */
  observe(
    request: Readonly<ConversationScopeSingleTripRequest>,
    token?: () => Promise<unknown>,
  ): Promise<unknown>
  /** MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN: one token check per observation
   * instead of one before and one after the SQL call. The check that stays is
   * the second one: after the call, or overlapping it only where
   * `parallelRecheck` already overlaps it. Absent is OFF. */
  readonly singleToken?: boolean
}
const singleTripSchema = z
  .object({
    schema: z.literal('conversation.scope-observation.v1'),
    admin: z.unknown(),
    patient: z.unknown(),
    clinical: z.unknown(),
    admin_after: z.unknown(),
    patient_after: z.unknown(),
  })
  .strict()
/** Decode the one-call observation in the same order as the separate reads:
 * admin, patient, clinical, then the second admin and patient reads. */
export function parseConversationScopeSingleTrip(
  raw: unknown,
  authUserId: string,
  ownerId: string,
): { readonly clinical: unknown; readonly recheck: () => void } {
  let value: z.infer<typeof singleTripSchema>
  try {
    value = singleTripSchema.parse(snapshot(raw))
  } catch {
    throw failure(503, 'conversation_scope_unavailable')
  }
  const mapping = (admin: unknown, rawPatient: unknown) => {
    assertConversationReadonlyNonAdmin(admin)
    const p = parseConversationReadonlyPatient(rawPatient, authUserId)
    if (p.id !== ownerId || p.authUserId !== authUserId)
      throw failure(409, 'conversation_patient_changed')
  }
  mapping(value.admin, value.patient)
  if (value.clinical === null || value.clinical === undefined)
    throw failure(503, 'conversation_scope_unavailable')
  return Object.freeze({
    clinical: value.clinical,
    recheck: () => mapping(value.admin_after, value.patient_after),
  })
}
/** Every refusal a one-call observation can carry, in the order of the
 * separate reads: admin, patient, the clinical capture checks, then admin and
 * patient again. The request runtime runs this inside its own sticky latch, so
 * a refusal first seen by a child service still closes the whole request, as
 * the separate admin/patient/clinical ports did. The scope decodes the same
 * value again afterwards; the checks are pure and give the same answer. */
export async function verifyConversationScopeSingleTrip(
  raw: unknown,
  binding: Readonly<ConversationScopeSingleTripRequest>,
): Promise<void> {
  const decoded = parseConversationScopeSingleTrip(raw, binding.authUserId, binding.ownerId)
  await captureCurrentClinicalState(
    { capture: async () => decoded.clinical },
    { userId: binding.ownerId, mode: 'profile', expectedEpoch: binding.epoch },
  )
  decoded.recheck()
}
/** Service-role transport for `observe_conversation_scope_v1`. The SQL errors
 * keep the clinical capture contract (40001 changed, 55P03 busy). */
export function createSupabaseConversationScopeSingleTrip(
  db: ServiceClient,
): ConversationScopeSingleTripPort {
  const rpc = db.rpc.bind(db) as unknown as (
    name: 'observe_conversation_scope_v1',
    args: Record<string, unknown>,
  ) => PromiseLike<unknown>
  return Object.freeze({
    async observe(request: Readonly<ConversationScopeSingleTripRequest>) {
      let response: unknown
      try {
        response = await rpc('observe_conversation_scope_v1', {
          p_auth_user_id: request.authUserId,
          p_owner_id: request.ownerId,
          p_expected_epoch: request.epoch,
        })
      } catch {
        throw currentClinicalError('unavailable')
      }
      if (
        !response ||
        typeof response !== 'object' ||
        Array.isArray(response) ||
        !Object.hasOwn(response, 'data') ||
        !Object.hasOwn(response, 'error')
      )
        throw currentClinicalError('invalid_response')
      const envelope = response as { data: unknown; error: unknown }
      if (envelope.error !== null) {
        const code =
          envelope.error &&
          typeof envelope.error === 'object' &&
          Object.hasOwn(envelope.error, 'code')
            ? (envelope.error as { code: unknown }).code
            : null
        if (code === '40001') throw currentClinicalError('changed')
        if (code === '55P03') throw currentClinicalError('busy')
        throw currentClinicalError('unavailable')
      }
      return envelope.data
    },
  })
}
const identitySchema = z
  .object({
    id: conversationJournalUUID,
    email: z.string().nullable(),
    emailConfirmedAt: z.string().nullable(),
  })
  .strict()
const patientSchema = z
  .object({
    id: conversationJournalUUID,
    authUserId: conversationJournalUUID,
    email: z.string().nullable(),
    name: z.string().nullable(),
    locale: z.string().nullable(),
    timezone: z.string().nullable(),
    country: z.string().nullable(),
    countryConfirmed: z.boolean(),
    status: z.string(),
  })
  .strict()
/** Same ANY-admin membership exclusion as bootstrap_patient_profile, using
 * a read only; no patient bootstrap or role/provenance shortcut. */
export function createConversationReadonlyAuth(db: ServiceClient): ReadonlyAuth {
  const auth = createMobileAuthDependencies(db),
    from = db.from.bind(db)
  return Object.freeze({
    verifyAccessToken: auth.verifyAccessToken.bind(auth),
    loadPatient: auth.loadPatient.bind(auth),
    async isAdmin(id: string) {
      const { data, error } = await from('admin_users').select('id').eq('id', id).maybeSingle()
      if (error) throw failure(503, 'patient_profile_unavailable')
      return data !== null
    },
  })
}
async function nonAdmin(auth: ReadonlyAuth, user: string) {
  assertConversationReadonlyNonAdmin(await auth.isAdmin(user))
}
/** Pure shared SDK decoders. They establish no fresh observation by themselves. */
export function assertConversationReadonlyNonAdmin(value: unknown): void {
  if (value === true) throw failure(403, 'patient_admin_account_conflict')
  if (value !== false) throw failure(503, 'patient_profile_unavailable')
}
function failure(status: number, code: string): MobileApiError {
  return new MobileApiError(status, code, 'The original authenticated patient scope is unavailable')
}
function snapshot<T>(raw: T): T {
  return freezeInterpretation(detachConversationContinuationReadJson(raw) as T)
}
async function verified(auth: ReadonlyAuth, token: string) {
  let raw: unknown
  try {
    raw = await auth.verifyAccessToken(token)
  } catch {
    throw failure(401, 'invalid_access_token')
  }
  return parseConversationReadonlyIdentity(raw)
}
export function parseConversationReadonlyIdentity(raw: unknown) {
  if (raw === null) throw failure(401, 'invalid_access_token')
  const identity = identitySchema.parse(snapshot(raw))
  if (!identity.email || !identity.emailConfirmedAt) throw failure(403, 'email_not_confirmed')
  return identity
}
async function patient(auth: ReadonlyAuth, user: string): Promise<MobilePatient> {
  let raw: unknown
  try {
    raw = await auth.loadPatient(user)
  } catch {
    throw failure(503, 'patient_profile_unavailable')
  }
  return parseConversationReadonlyPatient(raw, user)
}
export function parseConversationReadonlyPatient(raw: unknown, user: string): MobilePatient {
  if (raw === null) throw failure(403, 'patient_profile_unavailable')
  const value = patientSchema.parse(snapshot(raw))
  if (value.authUserId !== user) throw failure(409, 'conversation_patient_changed')
  if (value.status !== 'active') throw failure(403, 'patient_account_inactive')
  return value
}
export async function authenticateConversationPatientReadonly(
  request: Request,
  dependencies: ReadonlyAuth,
): Promise<MobileAuthContext> {
  const token = extractBearerToken(request.headers)
  if (!token) throw failure(401, 'missing_access_token')
  const ports = Object.freeze({
      verifyAccessToken: dependencies.verifyAccessToken.bind(dependencies),
      loadPatient: dependencies.loadPatient.bind(dependencies),
      isAdmin: dependencies.isAdmin.bind(dependencies),
    }),
    identity = await verified(ports, token)
  await nonAdmin(ports, identity.id)
  const owner = await patient(ports, identity.id)
  return snapshot({
    accessToken: token,
    authUserId: identity.id,
    userId: owner.id,
    identity,
    patient: owner,
  })
}
export interface ConversationCurrentScopeBinding {
  readonly authUserId: string
  readonly ownerId: string
  readonly epoch: string
}
/** One serial, sticky observation lane shared by root commands and linked
 * replies. Additional immutable caller identity can be bound without inventing
 * a reply. No bootstrap, token renewal, historical authority or writer exists. */
export function createConversationCurrentScope<Scope extends ConversationCurrentScopeBinding>(
  db: ServiceClient,
  originalAuth: MobileAuthContext,
  rawScope: Scope,
  dependencies: ConversationCurrentScopeDependencies = {},
) {
  const auth = snapshot(originalAuth),
    owner = authenticatedReevaluationOwner(auth),
    expectedScope = snapshot(rawScope)
  if (owner !== expectedScope.ownerId || auth.authUserId !== expectedScope.authUserId)
    throw failure(409, 'conversation_patient_changed')
  conversationJournalUUID.parse(expectedScope.epoch)
  const a = dependencies.auth ?? createConversationReadonlyAuth(db),
    ports = Object.freeze({
      verifyAccessToken: a.verifyAccessToken.bind(a),
      loadPatient: a.loadPatient.bind(a),
      isAdmin: a.isAdmin.bind(a),
    }),
    c = dependencies.clinical ?? createSupabaseCurrentClinicalStateSource(db),
    capture = c.capture.bind(c),
    clinical = Object.freeze({
      async capture(request: Parameters<typeof capture>[0]) {
        return snapshot(await capture(request))
      },
    }),
    parallelMappingReads = dependencies.parallelMappingReads === true,
    sharePendingObservation = dependencies.sharePendingObservation === true,
    parallelRecheck = dependencies.parallelRecheck === true,
    singleTrip = dependencies.singleTrip
      ? Object.freeze({
          observe: dependencies.singleTrip.observe.bind(dependencies.singleTrip),
        })
      : null,
    singleToken = singleTrip !== null && dependencies.singleTrip?.singleToken === true,
    recent = dependencies.recentObservation
      ? Object.freeze({
          take: dependencies.recentObservation.take.bind(dependencies.recentObservation),
          started: dependencies.recentObservation.started.bind(dependencies.recentObservation),
          remember: dependencies.recentObservation.remember.bind(dependencies.recentObservation),
        })
      : null
  let closed: MobileApiError | null = null,
    previous: bigint | null = null
  const checkToken = async () => {
    const current = await verified(ports, auth.accessToken)
    if (current.id !== auth.authUserId || current.id !== auth.identity.id)
      throw failure(409, 'conversation_patient_changed')
    return current
  }
  const checkMapping = async () => {
    const current = await checkToken()
    let p: MobilePatient
    if (parallelMappingReads) {
      const [, verifiedPatient] = await Promise.all([
        nonAdmin(ports, current.id),
        patient(ports, current.id),
      ])
      p = verifiedPatient
    } else {
      await nonAdmin(ports, current.id)
      p = await patient(ports, current.id)
    }
    if (p.id !== owner || p.authUserId !== auth.authUserId)
      throw failure(409, 'conversation_patient_changed')
  }
  // The clinical part of an observation: the same capture, epoch and clock
  // checks whether it comes from its own read or from the single SQL call.
  async function observeClinical(token?: () => Promise<unknown>) {
    let source: Parameters<typeof captureCurrentClinicalState>[0] = clinical,
      recheck: (() => void) | null = null
    if (singleTrip) {
      const request = {
          authUserId: auth.authUserId,
          ownerId: owner,
          epoch: expectedScope.epoch,
        },
        raw = await (token ? singleTrip.observe(request, token) : singleTrip.observe(request))
      const decoded = parseConversationScopeSingleTrip(raw, auth.authUserId, owner)
      source = { capture: async () => decoded.clinical }
      recheck = decoded.recheck
    }
    const state = readCurrentClinicalState(
      await captureCurrentClinicalState(source, {
        userId: owner,
        mode: 'profile',
        expectedEpoch: expectedScope.epoch,
      }),
      owner,
    )
    if (state.epoch !== expectedScope.epoch) throw failure(409, 'conversation_epoch_changed')
    const at = conversationJournalInstant(state.observed_at)
    if (previous !== null && at < previous) throw failure(409, 'conversation_scope_changed')
    // The SQL call already read admin and patient again after the clinical
    // state, inside the same call; only the token remains for Auth.
    recheck?.()
    return { state, at }
  }
  // One token check for the whole observation: the first one is dropped, since
  // a token still valid at the second check was valid at the first. Starting
  // it before the SQL call ends would let an operation start after a token
  // revoked during that call, so it only overlaps where parallelRecheck does.
  // Its refusal comes before any refusal of the SQL call, and whatever that
  // call answered is then discarded.
  async function observeWithOneToken() {
    let pending: ReturnType<typeof checkToken> | null = null
    const token = () => {
      pending ??= checkToken()
      return pending
    }
    // The rejection is read below; this only keeps it from being unhandled.
    if (parallelRecheck) token().catch(() => {})
    const [main] = await Promise.allSettled([observeClinical(token)])
    await token()
    if (main.status === 'rejected') throw main.reason
    return main.value
  }
  async function observeNow(scope?: Scope) {
    if (closed) throw closed
    try {
      if (scope !== undefined && !isDeepStrictEqual(snapshot(scope), expectedScope))
        throw failure(409, 'conversation_scope_changed')
      if (singleToken) {
        const observed = await observeWithOneToken()
        previous = observed.at
        return observed.state
      }
      // With the single SQL call, admin and patient are read inside it.
      if (singleTrip) await checkToken()
      else await checkMapping()
      const second = singleTrip ? checkToken : checkMapping
      let observed: Awaited<ReturnType<typeof observeClinical>>
      if (parallelRecheck) {
        // Both must succeed. A clinical failure keeps its precedence over a
        // failure of the second check, exactly as in the sequential order.
        const [main, after] = await Promise.allSettled([observeClinical(), second()])
        if (main.status === 'rejected') throw main.reason
        if (after.status === 'rejected') throw after.reason
        observed = main.value
      } else {
        observed = await observeClinical()
        await second()
      }
      previous = observed.at
      return observed.state
    } catch (error) {
      closed =
        error instanceof MobileApiError ? error : failure(503, 'conversation_scope_unavailable')
      throw closed
    }
  }
  let lane: Promise<void> = Promise.resolve(),
    queued: ReturnType<typeof observeNow> | null = null
  /** A "before" check only: the same checks of a fresh one that can be done
   * without asking again. Anything else, or any doubt, asks again. */
  function reuse(wanted: Scope | undefined): ConversationScopeState | undefined {
    if (!recent || closed) return undefined
    if (wanted !== undefined && !isDeepStrictEqual(wanted, expectedScope)) return undefined
    let state: ConversationScopeState | undefined
    try {
      state = recent.take({
        authUserId: auth.authUserId,
        ownerId: owner,
        epoch: expectedScope.epoch,
      })
    } catch {
      return undefined
    }
    if (!state || state.epoch !== expectedScope.epoch) return undefined
    const at = conversationJournalInstant(state.observed_at)
    if (previous !== null && at < previous) return undefined
    previous = at
    return state
  }
  function observe(scope?: Scope, phase?: 'before'): Promise<ConversationScopeState> {
    let wanted: Scope | undefined
    try {
      wanted = scope === undefined ? undefined : snapshot(scope)
    } catch {
      closed = failure(503, 'conversation_scope_unavailable')
      return Promise.reject(closed)
    }
    const known = phase === 'before' ? reuse(wanted) : undefined
    if (known) return Promise.resolve(known)
    const share =
      sharePendingObservation && (wanted === undefined || isDeepStrictEqual(wanted, expectedScope))
    if (share && queued) return queued
    const work = lane.then(() => {
      // Stop accepting waiters before the first Auth read begins. A read that
      // finishes during this observation must get its own later post-check.
      if (queued === work) queued = null
      if (!recent) return observeNow(wanted)
      const startedAt = recent.started()
      return observeNow(wanted).then((state) => {
        recent.remember(state, startedAt)
        return state
      })
    })
    queued = share ? work : null
    lane = work.then(
      () => undefined,
      () => undefined,
    )
    return work
  }
  return Object.freeze({
    observe,
    async check(scope?: Scope, phase?: 'before') {
      try {
        await observe(scope, phase)
        return true
      } catch {
        return false
      }
    },
  })
}
