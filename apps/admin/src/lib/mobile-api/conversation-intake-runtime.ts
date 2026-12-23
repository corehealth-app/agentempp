/** Private request-bound composition only. No route, session, provider factory,
 * environment flag or public activation is installed by this leaf. */
import { isDeepStrictEqual } from 'node:util'
import type { ServiceClient } from '@mpp/db'
import type { MobileAuthContext } from './auth'
import {
  assertConversationReadonlyNonAdmin,
  type ConversationCurrentScopeDependencies,
  type ConversationRecentObservationPort,
  type ConversationScopeSingleTripPort,
  type ConversationScopeState,
  createConversationCurrentScope,
  createConversationReadonlyAuth,
  createSupabaseConversationScopeSingleTrip,
  parseConversationReadonlyIdentity,
  parseConversationReadonlyPatient,
  verifyConversationScopeSingleTrip,
} from './conversation-current-scope'
import type { ConversationFeedbackPresentationNegotiation } from './conversation-feedback-presentation-negotiation'
import { createConversationFeedbackPublicComposition } from './conversation-feedback-public-composition'
import { createConversationFeedbackV3OriginalBridge } from './conversation-feedback-v3-original-bridge'
import {
  type BoundConversationIntake,
  pinConversationIntake,
} from './conversation-intake-contracts'
import {
  type ConversationIntakeDriverPorts,
  type ConversationIntakeLookup,
  createConversationIntakeDriver,
} from './conversation-intake-driver'
import type { ConversationIntakeMediaNegotiation } from './conversation-intake-media-negotiation'
import {
  type ConversationIntakeRecoveryRPCPort,
  createConversationIntakeRecoveryStore,
} from './conversation-intake-recovery-store'
import {
  type ConversationIntakeRPCName,
  type ConversationIntakeRPCPort,
  type ConversationScopeCheckPhase,
  createConversationIntakeStore,
} from './conversation-intake-store'
import { conversationMealCommandsEnabled } from './conversation-meal-command-routes'
import { createConversationMealCommandService } from './conversation-meal-command-service'
import { createSupabaseConversationTurnReplies } from './conversation-turn-replies'
import { conversationIntakeAdmissionName } from './conversation-workout-activities-selection'
import { conversationWorkoutCommandsEnabled } from './conversation-workout-command-routes'
import { createConversationWorkoutCommandService } from './conversation-workout-command-service'
import { workoutHash, workoutSnapshot, workoutUUID } from './conversation-workout-contracts'
import { captureCurrentClinicalState } from './current-clinical-state'
import { FLOW_FAST_SCOPE_REUSE_WINDOW_MS, flowFastKeyEnabled } from './flow-fast-keys'
import { MobileApiError } from './http'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'
import { createSupabaseCurrentClinicalStateSource } from './supabase-current-clinical-state'
import { createVersionedConversationIntakePort } from './versioned-conversation-intake-port'

export interface ConversationIntakeRuntimePorts extends ConversationCurrentScopeDependencies {
  readonly createRouter: ConversationIntakeDriverPorts['createRouter']
  /** Trusted server policy only. Absence is OFF; no request/header chooses it. */
  readonly enabled?: () => boolean
  readonly mealEnabled?: () => boolean
  readonly workoutEnabled?: () => boolean
  readonly mediaEnabled?: () => boolean
  /** Atomic catalog dispatcher capability, selected by server policy only. */
  readonly privateMediaCatalogEnabled?: () => boolean
  readonly turnRepliesEnabled?: boolean
  readonly earlierMealReceiptsSupported?: boolean
  /** "Flow mais rápido" keys (flow-fast-keys.ts). Each is read once, when the
   * request runtime is built; absent means the server key. All OFF by default. */
  readonly fast?: {
    readonly catalogRead?: boolean
    readonly parallelRecheck?: boolean
    readonly scopeReuse?: boolean
    readonly scopeSingleTrip?: boolean
    /** Only with scopeSingleTrip. */
    readonly scopeSingleToken?: boolean
    /** Only with scopeReuse and scopeSingleTrip. */
    readonly scopeReuseFeedback?: boolean
    readonly educationAfterReply?: boolean
  }
  /** Monotonic clock for the reuse window; tests only. */
  readonly now?: () => number
}
// The food catalog is public reference data (verified foods, no patient
// data, read only). With MOBILE_FLOW_FAST_CATALOG_READ this search skips the
// observation fences; every patient read or write keeps its own.
export const PUBLIC_CATALOG_RPC = 'search_food_trgm'
/** MOBILE_FLOW_FAST_SCOPE_REUSE: remembers the fresh observation that just
 * completed. In this runtime it answers at most ONE later "before" check (the
 * nested reads of one operation may look at it, see look()), and only within
 * the window, counted from when that observation STARTED (so before its first
 * Auth call). Any port or physical activity in between forgets it, so only
 * the immediately preceding event can be reused. "After" checks are always
 * fresh. Accepted risk, documented in docs/mobile/flow-fluidez-servidor.md:
 * a revocation inside the window lets one operation run (and write); its
 * fresh "after" check refuses and latches the request, so nothing is
 * returned and nothing else runs. */
export function createScopeReuse<State>(options: {
  readonly enabled: boolean
  readonly now: () => number
  readonly windowMs: number
}) {
  let recent: { state: State; at: number } | null = null
  return Object.freeze({
    forget() {
      recent = null
    },
    take(phase?: ConversationScopeCheckPhase): State | undefined {
      const value = recent
      recent = null
      if (!options.enabled || phase !== 'before' || !value) return undefined
      const elapsed = options.now() - value.at
      return elapsed >= 0 && elapsed <= options.windowMs ? value.state : undefined
    },
    /** For the nested "before" checks of one same operation in a child
     * service: the same window, but looking does not consume it. The next
     * physical activity still forgets it. */
    look(): State | undefined {
      if (!options.enabled || !recent) return undefined
      const elapsed = options.now() - recent.at
      return elapsed >= 0 && elapsed <= options.windowMs ? recent.state : undefined
    },
    /** Called right before a fresh observation starts. */
    started(): number {
      return options.enabled ? options.now() : 0
    },
    remember(state: State, startedAt: number) {
      recent = options.enabled ? { state, at: startedAt } : null
    },
  })
}
/** The meal service's RPC seam: every call is fenced by a fresh observation
 * before and after, including on errors. With catalogRead, only the public
 * catalog search skips the fences; it is still refused once the request is
 * closed (refuse() before and after). */
export function createFencedRpc<Call extends (...parameters: never[]) => PromiseLike<unknown>>(
  physical: Call,
  observe: (phase?: ConversationScopeCheckPhase) => Promise<unknown>,
  options: {
    readonly catalogRead: boolean
    readonly refuse: () => void
    readonly forget: () => void
    readonly snapshot: <T>(value: T) => T
  },
) {
  return async (...parameters: Parameters<Call>) => {
    const [name, rawArgs, rawOptions] = parameters as unknown as [unknown, unknown, unknown],
      args = rawArgs === undefined ? undefined : options.snapshot(rawArgs),
      callOptions = rawOptions === undefined ? undefined : options.snapshot(rawOptions)
    const call = physical as unknown as (...values: unknown[]) => PromiseLike<unknown>
    const run = () => {
      options.forget()
      return parameters.length > 2
        ? call(name, args, callOptions)
        : parameters.length > 1
          ? call(name, args)
          : call(name)
    }
    if (options.catalogRead && name === PUBLIC_CATALOG_RPC) {
      options.refuse()
      const value = options.snapshot(await run())
      options.refuse()
      return value
    }
    await observe('before')
    try {
      const value = options.snapshot(await run())
      await observe()
      return value
    } catch (error) {
      await observe()
      throw error
    }
  }
}
function unavailable() {
  return new MobileApiError(503, 'conversation_intake_unavailable', 'Intake is unavailable')
}
function changed() {
  return new MobileApiError(409, 'conversation_intake_changed', 'Original intake has changed')
}
function authFailure(status: number, code: string) {
  return new MobileApiError(status, code, 'Original authenticated scope is unavailable')
}
// Preserve the existing observer's typed mandatory failures even when a child
// service owns an internal scope. An ordinary SDK failure is still reconciled
// by the driver's existing read-only recovery, without another submit.
const scopeRefusalCodes = new Set([
  'missing_access_token',
  'invalid_access_token',
  'email_not_confirmed',
  'patient_admin_account_conflict',
  'patient_profile_unavailable',
  'patient_account_inactive',
  'conversation_patient_changed',
  'conversation_scope_changed',
  'conversation_epoch_changed',
  'conversation_scope_unavailable',
  'mobile_current_clinical_invalid_response',
  'mobile_current_clinical_unavailable',
  'mobile_current_clinical_changed',
  'mobile_current_clinical_busy',
])
export function createConversationIntakeRuntime(
  db: ServiceClient,
  originalAuth: MobileAuthContext,
  originalLookup: ConversationIntakeLookup,
  ports: ConversationIntakeRuntimePorts,
) {
  const enabled = ports.enabled?.bind(ports) ?? (() => false),
    mealEnabled = ports.mealEnabled?.bind(ports) ?? conversationMealCommandsEnabled,
    workoutEnabled = ports.workoutEnabled?.bind(ports) ?? conversationWorkoutCommandsEnabled,
    trustedMediaEnabled = ports.mediaEnabled?.bind(ports) ?? (() => false),
    trustedPrivateCatalogEnabled = ports.privateMediaCatalogEnabled?.bind(ports) ?? (() => false),
    privateCatalogBound = trustedPrivateCatalogEnabled() === true
  let closed: MobileApiError | null = null,
    mediaAuthorityRequired = false
  function available() {
    if (closed) throw closed
    try {
      if (enabled() !== true || mealEnabled() !== true || workoutEnabled() !== true)
        throw unavailable()
      if (mediaAuthorityRequired && trustedMediaEnabled() !== true) throw unavailable()
      if (mediaAuthorityRequired && privateCatalogBound && trustedPrivateCatalogEnabled() !== true)
        throw unavailable()
    } catch {
      closed = unavailable()
      throw closed
    }
  }
  available()
  if (typeof ports.createRouter !== 'function') throw unavailable()
  const makeRouter = ports.createRouter.bind(ports),
    auth = workoutSnapshot(originalAuth),
    id = workoutSnapshot(originalLookup),
    owner = authenticatedReevaluationOwner(auth)
  if (
    !isDeepStrictEqual(Object.keys(id).sort(), ['epoch', 'inputHash', 'intakeId', 'ownerId']) ||
    owner !== id.ownerId
  )
    throw changed()
  workoutUUID.parse(id.ownerId)
  workoutUUID.parse(id.intakeId)
  workoutHash.parse(id.inputHash)
  workoutUUID.parse(id.epoch)
  const fast = Object.freeze({
      catalogRead: ports.fast?.catalogRead ?? flowFastKeyEnabled('catalogRead'),
      parallelRecheck: ports.fast?.parallelRecheck ?? flowFastKeyEnabled('parallelRecheck'),
      scopeReuse: ports.fast?.scopeReuse ?? flowFastKeyEnabled('scopeReuse'),
      scopeSingleTrip: ports.fast?.scopeSingleTrip ?? flowFastKeyEnabled('scopeSingleTrip'),
      scopeSingleToken: ports.fast?.scopeSingleToken ?? flowFastKeyEnabled('scopeSingleToken'),
      scopeReuseFeedback:
        ports.fast?.scopeReuseFeedback ?? flowFastKeyEnabled('scopeReuseFeedback'),
      educationAfterReply:
        ports.fast?.educationAfterReply ?? flowFastKeyEnabled('educationAfterReply'),
    }),
    now = ports.now?.bind(ports) ?? (() => performance.now())
  // MOBILE_FLOW_FAST_SCOPE_REUSE: the fresh observation that just completed,
  // usable once as the next "before" within the window. Any other port or
  // physical activity forgets it, so only the immediately preceding event
  // can be reused.
  const reuse = createScopeReuse<
      Awaited<ReturnType<ReturnType<typeof createConversationCurrentScope>['observe']>>
    >({ enabled: fast.scopeReuse, now, windowMs: FLOW_FAST_SCOPE_REUSE_WINDOW_MS }),
    forget = reuse.forget
  const a = ports.auth ?? createConversationReadonlyAuth(db),
    verifyAccessToken = a.verifyAccessToken.bind(a),
    loadPatient = a.loadPatient.bind(a),
    isAdmin = a.isAdmin.bind(a),
    c = ports.clinical ?? createSupabaseCurrentClinicalStateSource(db),
    capture = c.capture.bind(c),
    dependencies = Object.freeze({
      auth: Object.freeze({
        async verifyAccessToken(token: string) {
          forget()
          return checkedAuth(async () => {
            if (token !== auth.accessToken) throw changed()
            let raw: unknown
            try {
              raw = workoutSnapshot(await verifyAccessToken(token))
            } catch {
              throw authFailure(401, 'invalid_access_token')
            }
            const value = parseConversationReadonlyIdentity(raw)
            if (value.id !== auth.authUserId) throw changed()
            return workoutSnapshot(value)
          })
        },
        async loadPatient(subject: string) {
          forget()
          return checkedAuth(async () => {
            if (subject !== auth.authUserId) throw changed()
            let raw: unknown
            try {
              raw = workoutSnapshot(await loadPatient(subject))
            } catch {
              throw authFailure(503, 'patient_profile_unavailable')
            }
            const value = parseConversationReadonlyPatient(raw, subject)
            if (value.id !== owner) throw authFailure(409, 'conversation_patient_changed')
            return workoutSnapshot(value)
          })
        },
        async isAdmin(subject: string) {
          forget()
          return checkedAuth(async () => {
            if (subject !== auth.authUserId) throw changed()
            let value: boolean
            try {
              value = await isAdmin(subject)
            } catch {
              throw authFailure(503, 'patient_profile_unavailable')
            }
            assertConversationReadonlyNonAdmin(value)
            return false
          })
        },
      }),
      clinical: Object.freeze({
        async capture(request: Parameters<typeof capture>[0]) {
          forget()
          if (closed) throw closed
          try {
            available()
            if (
              request.userId !== id.ownerId ||
              request.mode !== 'profile' ||
              request.expectedEpoch !== id.epoch
            )
              throw changed()
            // The real typed services keep their own child scope. Share this
            // sticky capability/clinical boundary too, so their internal RPC
            // guards cannot continue after a refusal inside the child service.
            const state = workoutSnapshot(await captureCurrentClinicalState({ capture }, request))
            available()
            return state
          } catch (error) {
            closed ??= error instanceof MobileApiError ? error : unavailable()
            throw closed
          }
        },
      }),
    }),
    scopeDependencies = Object.freeze({ ...dependencies, parallelMappingReads: true }),
    binding = workoutSnapshot({ authUserId: auth.authUserId, ...id }),
    singleTrip: ConversationScopeSingleTripPort | null = fast.scopeSingleTrip
      ? (() => {
          const port = createSupabaseConversationScopeSingleTrip(db),
            observeScope = port.observe.bind(port)
          return Object.freeze({
            ...(fast.scopeSingleToken ? { singleToken: true } : {}),
            async observe(
              request: Parameters<ConversationScopeSingleTripPort['observe']>[0],
              token?: () => Promise<unknown>,
            ) {
              forget()
              if (closed) throw closed
              try {
                available()
                if (
                  request.authUserId !== auth.authUserId ||
                  request.ownerId !== id.ownerId ||
                  request.epoch !== id.epoch
                )
                  throw changed()
                let raw: unknown
                if (token) {
                  // MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN: nothing of the read is
                  // used or latched before Auth answers. A refused token closes
                  // the request first, with the error the app expects.
                  const [read] = await Promise.allSettled([observeScope(request)])
                  await token()
                  if (read.status === 'rejected') throw read.reason
                  raw = read.value
                } else raw = await observeScope(request)
                const value = workoutSnapshot(raw)
                // Latch here every refusal the separate admin, patient and
                // clinical ports latched, also for child-service scopes that
                // swallow their own failures.
                await verifyConversationScopeSingleTrip(value, request)
                available()
                return value
              } catch (error) {
                closed ??= error instanceof MobileApiError ? error : unavailable()
                throw closed
              }
            },
          })
        })()
      : null,
    // This request's own lane takes every option. The meal and feedback
    // child services take only the one-call observation (same reads, same
    // order, same errors); their observations stay sequential and unshared. With
    // scopeSingleToken their one token check comes after the SQL call.
    lane = createConversationCurrentScope(db, auth, binding, {
      ...scopeDependencies,
      ...(fast.parallelRecheck ? { parallelRecheck: true } : {}),
      ...(singleTrip ? { singleTrip } : {}),
    }),
    // MOBILE_FLOW_FAST_SCOPE_REUSE_FEEDBACK: the meal receipt and its card ask
    // the same question of the same account many times in a row. Their "before"
    // checks may use the fresh check that just ended, under the same window and
    // the same latch as this lane; every "after" check is still a new one. The
    // receipt reads go through the original client and do not forget it by
    // themselves, but each one ends with a fresh check, which does.
    recentObservation: ConversationRecentObservationPort | null =
      fast.scopeReuse && fast.scopeReuseFeedback && singleTrip
        ? Object.freeze({
            take(request: Parameters<ConversationRecentObservationPort['take']>[0]) {
              if (closed) throw closed
              available()
              if (
                request.authUserId !== auth.authUserId ||
                request.ownerId !== id.ownerId ||
                request.epoch !== id.epoch
              )
                return undefined
              return reuse.look()
            },
            started: () => reuse.started(),
            remember(state: ConversationScopeState, startedAt: number) {
              if (!closed) reuse.remember(state, startedAt)
            },
          })
        : null,
    childScopeDependencies = Object.freeze({
      ...scopeDependencies,
      ...(singleTrip ? { singleTrip } : {}),
      ...(recentObservation ? { recentObservation } : {}),
    })
  async function checkedAuth<T>(read: () => Promise<T>): Promise<T> {
    available()
    try {
      const value = workoutSnapshot(await read())
      available()
      return value
    } catch (error) {
      closed ??=
        error instanceof MobileApiError ? error : authFailure(503, 'conversation_scope_unavailable')
      throw closed
    }
  }
  async function observe(identity: ConversationIntakeLookup, phase?: ConversationScopeCheckPhase) {
    if (closed) throw closed
    try {
      if (!isDeepStrictEqual(workoutSnapshot(identity), id)) throw changed()
      available()
      const recent = reuse.take(phase)
      if (recent !== undefined) {
        available()
        return recent
      }
      const startedAt = reuse.started(),
        state = workoutSnapshot(await lane.observe(binding))
      available()
      reuse.remember(state, startedAt)
      return state
    } catch (error) {
      forget()
      closed ??= error instanceof MobileApiError ? error : unavailable()
      throw closed
    }
  }
  async function typed<T>(call: () => PromiseLike<T>): Promise<T> {
    try {
      const result = workoutSnapshot(await call())
      if (closed) throw closed
      return result
    } catch (error) {
      if (closed) throw closed
      if (error instanceof MobileApiError && scopeRefusalCodes.has(error.code)) closed = error
      throw closed ?? error
    }
  }
  // Generated DB types do not yet declare these five names. Keep that transport
  // cast local and narrow; store codecs still validate every physical response.
  const rpc = db.rpc.bind(db) as unknown as ConversationIntakeRPCPort['rpc'],
    rawRecoveryRPC = db.rpc.bind(db) as unknown as ConversationIntakeRecoveryRPCPort['rpc'],
    recoveryRPC: ConversationIntakeRecoveryRPCPort['rpc'] = (name, args) => {
      forget()
      return rawRecoveryRPC(name, args)
    },
    intakePort = createVersionedConversationIntakePort(
      {
        // W10: the marked admission only for a text intake of a client that
        // asked for several activities; media keeps the versioned admission.
        rpc: (name, args) => {
          forget()
          return rpc(
            conversationIntakeAdmissionName(
              name,
              (args as { p_input?: { source?: { channel?: unknown } } }).p_input,
            ) as ConversationIntakeRPCName,
            args,
          )
        },
      },
      {
        enabled: trustedPrivateCatalogEnabled,
        beforeAdmission: () => {
          // Keep private media authority sticky across the existing RPC fences.
          mediaAuthorityRequired = true
          available()
        },
      },
    ),
    // The existing meal facade resumes prepared effects through several RPCs.
    // Its RPCs are awaited (not builder-chained). Guard the request-owned client
    // seam as well as the outer service, preserving the real writers/codecs.
    // observe uses the original client/clinical source, so it cannot recurse.
    physicalRpc = db.rpc.bind(db),
    mealRpc = createFencedRpc(physicalRpc, (phase) => observe(id, phase), {
      catalogRead: fast.catalogRead,
      refuse() {
        if (closed) throw closed
        available()
      },
      forget,
      snapshot: workoutSnapshot,
    }),
    mealDb = new Proxy(db, {
      get(target, key) {
        if (key === 'rpc') return mealRpc
        const value = Reflect.get(target, key, target)
        return typeof value === 'function' ? value.bind(target) : value
      },
    }),
    meal = createConversationMealCommandService(mealDb, {
      ...childScopeDependencies,
      feedbackV3: (who, epoch) =>
        createConversationFeedbackPublicComposition(mealDb, who, epoch, {
          ...childScopeDependencies,
          ...(fast.educationAfterReply ? { educationAfterReply: true } : {}),
          // The canonical store and its clinical reader already fence each
          // dispatch through the same sticky request authority. Avoid nesting
          // mealRpc's identical fences inside those guarded operations.
          original: createConversationFeedbackV3OriginalBridge(db, who, epoch, {
            ...childScopeDependencies,
            sharePendingObservation: true,
          }),
        }),
    }),
    workout = createConversationWorkoutCommandService(db, {
      ...dependencies,
      ...(fast.educationAfterReply
        ? {
            // Same one-call observation as the meal receipt. Without it every
            // guarded read of the workout card checked Auth, admin and patient
            // separately before and after: 139 trips, ~9 s (build 117, 23/12).
            feedbackV3: (who: MobileAuthContext, epoch: string) =>
              createConversationFeedbackPublicComposition(db, who, epoch, {
                ...childScopeDependencies,
                educationAfterReply: true,
                original: createConversationFeedbackV3OriginalBridge(db, who, epoch, {
                  ...childScopeDependencies,
                  sharePendingObservation: true,
                }),
              }),
          }
        : {}),
    }),
    driver = createConversationIntakeDriver({
      bindPersistence: (scope) => ({
        store: createConversationIntakeStore(intakePort, scope),
        recovery: createConversationIntakeRecoveryStore({ rpc: recoveryRPC }, scope),
      }),
      scope: { observeCurrentScope: observe },
      createRouter: makeRouter,
      earlierMealReceiptsSupported: ports.earlierMealReceiptsSupported === true,
      ...(ports.turnRepliesEnabled
        ? {
            turnReplies: createSupabaseConversationTurnReplies(db, auth, {
              capture: (request) =>
                dependencies.clinical.capture({ ...request, expectedEpoch: id.epoch }),
            }),
          }
        : {}),
      mediaEnabled: () => {
        available()
        try {
          if (trustedMediaEnabled() !== true) return false
          // Once used, the same sticky boundary fences every existing typed
          // child Auth/clinical/RPC observation, including waits inside writers.
          mediaAuthorityRequired = true
          available()
          return true
        } catch (error) {
          closed ??= error instanceof MobileApiError ? error : unavailable()
          throw closed
        }
      },
      domains: {
        meal: {
          submit: (child, negotiation, earlierMeal) =>
            typed(() =>
              meal.submit(
                auth,
                `cmsg1:${child.command_id}`,
                child.input,
                child.epoch,
                negotiation,
                earlierMeal,
              ),
            ),
          read: (child, negotiation) =>
            typed(() =>
              meal.read(auth, child.command_id, child.input_hash, child.epoch, negotiation),
            ),
        },
        workout: {
          submit: (child, negotiation) =>
            typed(() =>
              workout.submit(
                auth,
                `cmsg1:${child.command_id}`,
                child.input,
                child.epoch,
                negotiation,
              ),
            ),
          read: (child, negotiation) =>
            typed(() =>
              workout.read(auth, child.command_id, child.input_hash, child.epoch, negotiation),
            ),
        },
      },
    })
  function negotiation(value: ConversationFeedbackPresentationNegotiation) {
    if (value !== 'legacy' && value !== '2') throw changed()
    return value
  }
  function mediaNegotiation(value: ConversationIntakeMediaNegotiation) {
    if (value !== 'legacy' && value !== '1') throw changed()
    return value
  }
  return Object.freeze({
    async submit(
      original: BoundConversationIntake,
      selected: ConversationFeedbackPresentationNegotiation = 'legacy',
      selectedMedia: ConversationIntakeMediaNegotiation = 'legacy',
      selectedTurns = false,
    ) {
      available()
      let command: BoundConversationIntake
      try {
        command = pinConversationIntake(original)
        if (
          command.ownerId !== id.ownerId ||
          command.intakeId !== id.intakeId ||
          command.inputHash !== id.inputHash
        )
          throw changed()
      } catch {
        closed = changed()
        throw closed
      }
      return driver.submit(
        command,
        id.epoch,
        negotiation(selected),
        mediaNegotiation(selectedMedia),
        selectedTurns && ports.turnRepliesEnabled === true,
      )
    },
    async read(
      selected: ConversationFeedbackPresentationNegotiation = 'legacy',
      selectedMedia: ConversationIntakeMediaNegotiation = 'legacy',
      selectedTurns = false,
    ) {
      available()
      return driver.read(
        id,
        negotiation(selected),
        mediaNegotiation(selectedMedia),
        selectedTurns && ports.turnRepliesEnabled === true,
      )
    },
  })
}
