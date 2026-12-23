/** Private neutral orchestration. Only the durable SQL selection chooses the
 * genuine typed service; routing output, a selection or a read is not an ACK.
 * HTTP negotiation and trusted capability are supplied by the outer runtime. */

import { isDeepStrictEqual } from 'node:util'
import type { ConversationFeedbackPresentationNegotiation } from './conversation-feedback-presentation-negotiation'
import {
  type BoundConversationIntake,
  bindConversationIntake,
  type CapturedConversationIntakeSource,
  type ConversationIntakeSelection,
  parseConversationIntakeRoutingDecision,
  parseConversationIntakeSelection,
  parseConversationIntakeSource,
  pinConversationIntake,
  verifiedEarlierMealReason,
} from './conversation-intake-contracts'
import type { ConversationIntakeMediaNegotiation } from './conversation-intake-media-negotiation'
import type { createConversationIntakeRecoveryStore } from './conversation-intake-recovery-store'
import {
  type ConversationIntakeScopePort,
  ConversationIntakeScopeRefusal,
  type ConversationScopeCheckPhase,
  type createConversationIntakeStore,
} from './conversation-intake-store'
import type { createConversationMealCommandService } from './conversation-meal-command-service'
import { conversationMealCommittedAt } from './conversation-meal-feedback-store'
import { conversationJournalInstant } from './conversation-meal-journal-store'
import {
  conversationMeasurementProposal,
  isConversationMeasurementReason,
} from './conversation-measurement-grammar'
import {
  type ConversationTurnReply,
  type createConversationTurnReplies,
  projectConversationTurnReply,
} from './conversation-turn-replies'
import { conversationWorkoutActivitiesSelected } from './conversation-workout-activities-selection'
import type { createConversationWorkoutCommandService } from './conversation-workout-command-service'
import { workoutHash, workoutSnapshot, workoutUUID } from './conversation-workout-contracts'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { type CurrentClinicalSnapshot, readCurrentClinicalState } from './current-clinical-state'
import { MobileApiError } from './http'

type Store = ReturnType<typeof createConversationIntakeStore>
type Binding = ConversationIntakeSelection['intake']
type Child = NonNullable<ConversationIntakeSelection['command']>
type MealService = ReturnType<typeof createConversationMealCommandService>
type WorkoutService = ReturnType<typeof createConversationWorkoutCommandService>
type TypedReply =
  | Awaited<ReturnType<MealService['submit']>>
  | Awaited<ReturnType<WorkoutService['submit']>>

/** Água e peso: a proposta sai da resposta fixa já gravada, então vale tanto
 * no envio quanto numa leitura posterior do relato. */
function measurementField(reason: string, replyText: string, intakeId: string) {
  const measurement = conversationMeasurementProposal(reason, replyText, intakeId)
  return measurement ? { measurement } : {}
}

export interface ConversationIntakeLookup {
  readonly ownerId: string
  readonly intakeId: string
  readonly inputHash: string
  readonly epoch: string
}
type IntakePersistence = Pick<ConversationIntakeDriverPorts, 'store' | 'recovery'>
type GuardedIntakeDriverPorts = Omit<ConversationIntakeDriverPorts, keyof IntakePersistence> & {
  /** The concrete stores invoke this observer on both sides of each physical RPC. */
  readonly bindPersistence: (scope: ConversationIntakeScopePort) => IntakePersistence
}

export interface ConversationIntakeDriverPorts {
  /** Independent trusted capability. Negotiation alone never enables media. */
  readonly mediaEnabled?: () => boolean
  readonly earlierMealReceiptsSupported?: boolean
  readonly store: Store
  readonly recovery: ReturnType<typeof createConversationIntakeRecoveryStore>
  readonly turnReplies?: ReturnType<typeof createConversationTurnReplies>
  readonly scope: {
    /** Real current Auth/admin/mapping/epoch observation; never historical data. */
    observeCurrentScope(
      identity: ConversationIntakeLookup,
      phase?: ConversationScopeCheckPhase,
    ): Promise<CurrentClinicalSnapshot>
  }
  readonly createRouter: () => {
    /** Factory construction is synchronous and side-effect free. Provider work
     * starts only in route, after the durable claim has been acquired. */
    route(source: CapturedConversationIntakeSource): Promise<unknown>
  }
  /** These ports MUST be bound to the existing typed services. Neither models,
   * arbitrary RPC payloads nor request JSON can supply a factual result here. */
  readonly domains: Readonly<
    Record<
      'meal' | 'workout',
      {
        submit(
          child: Child,
          negotiation: ConversationFeedbackPresentationNegotiation,
          earlierMeal?: true,
        ): Promise<TypedReply>
        read(
          child: Child,
          negotiation: ConversationFeedbackPresentationNegotiation,
        ): Promise<TypedReply>
      }
    >
  >
}
function failure(code: string, status = 409): MobileApiError {
  return new MobileApiError(status, code, 'The original neutral intake is unavailable')
}
function lookup(raw: ConversationIntakeLookup): ConversationIntakeLookup {
  const v = workoutSnapshot(raw)
  if (Object.keys(v).sort().join(',') !== 'epoch,inputHash,intakeId,ownerId')
    throw failure('conversation_intake_changed')
  workoutUUID.parse(v.ownerId)
  workoutUUID.parse(v.intakeId)
  workoutHash.parse(v.inputHash)
  workoutUUID.parse(v.epoch)
  return v
}
function sameBinding(b: Binding, id: ConversationIntakeLookup) {
  if (
    b.owner_id !== id.ownerId ||
    b.intake_id !== id.intakeId ||
    b.input_hash !== id.inputHash ||
    b.epoch !== id.epoch
  )
    throw failure('conversation_intake_changed')
  conversationJournalInstant(b.admitted_at)
}
function currentFeedback(reply: TypedReply, now: CurrentClinicalSnapshot): TypedReply {
  if (reply.status !== 'saved' || !reply.feedback) return reply
  try {
    const shown = reply.feedback,
      { observed_at: _a, ...actual } = projectCurrentClinicalPublicPolicy(now),
      { observed_at: _b, ...policy } = shown.current_policy,
      at = conversationJournalInstant(shown.provenance.observed_at),
      effectAt =
        reply.schema === 'conversation.meal-command-result.v1'
          ? conversationMealCommittedAt(reply.receipt)
          : reply.registration.committed_at
    if (
      isDeepStrictEqual(actual, policy) &&
      shown.current_policy.observed_at === shown.provenance.observed_at &&
      at >= conversationJournalInstant(effectAt) &&
      at <= conversationJournalInstant(now.observed_at)
    )
      return reply
  } catch {
    /* Optional presentation cannot invalidate or repeat the factual effect. */
  }
  return workoutSnapshot({ ...reply, feedback: null })
}
function childReply(raw: TypedReply, child: Child, now: CurrentClinicalSnapshot): TypedReply {
  const value = workoutSnapshot(raw)
  const allowed =
    child.kind === 'meal.report'
      ? ['conversation.meal-command-result.v1', 'conversation.meal-command-state.v1']
      : ['conversation.workout-command-result.v1', 'conversation.workout-command-state.v1']
  if (
    !allowed.includes(value.schema) ||
    value.owner_id !== child.owner_id ||
    value.command_id !== child.command_id ||
    value.input_hash !== child.input_hash ||
    value.epoch !== child.epoch
  )
    throw failure('conversation_intake_child_changed')
  if (value.status === 'saved') {
    if (value.schema === 'conversation.meal-command-result.v1') {
      if (
        child.kind !== 'meal.report' ||
        value.receipt.owner_id !== child.owner_id ||
        value.receipt.command_id !== child.command_id ||
        value.receipt.input_hash !== child.input_hash ||
        conversationJournalInstant(value.admitted_at) !==
          conversationJournalInstant(child.admitted_at)
      )
        throw failure('conversation_intake_child_changed')
    } else if (
      child.kind !== 'workout.report' ||
      value.registration.registration_id !== child.command_id ||
      conversationJournalInstant(value.registration.performed_at) !==
        conversationJournalInstant(child.admitted_at)
    )
      throw failure('conversation_intake_child_changed')
  }
  return currentFeedback(value, now)
}
export function createConversationIntakeDriver(
  ports: ConversationIntakeDriverPorts | GuardedIntakeDriverPorts,
) {
  const injected =
      'bindPersistence' in ports
        ? null
        : {
            store: Object.freeze({
              read: ports.store.read.bind(ports.store),
              admit: ports.store.admit.bind(ports.store),
              capture: ports.store.capture.bind(ports.store),
              claim: ports.store.claim.bind(ports.store),
              seal: ports.store.seal.bind(ports.store),
            }),
            recovery: Object.freeze({
              read: ports.recovery.read.bind(ports.recovery),
              reconcile: ports.recovery.reconcile.bind(ports.recovery),
            }),
          },
    bindPersistence = 'bindPersistence' in ports ? ports.bindPersistence.bind(ports) : null,
    observe = ports.scope.observeCurrentScope.bind(ports.scope),
    makeRouter = ports.createRouter.bind(ports),
    mediaEnabled = ports.mediaEnabled?.bind(ports) ?? (() => false),
    domains = Object.freeze({
      meal: Object.freeze({
        submit: ports.domains.meal.submit.bind(ports.domains.meal),
        read: ports.domains.meal.read.bind(ports.domains.meal),
      }),
      workout: Object.freeze({
        submit: ports.domains.workout.submit.bind(ports.domains.workout),
        read: ports.domains.workout.read.bind(ports.domains.workout),
      }),
    })
  function operation(
    original: ConversationIntakeLookup,
    negotiation: ConversationFeedbackPresentationNegotiation,
    mediaNegotiation: ConversationIntakeMediaNegotiation,
    turnRepliesEnabled: boolean,
    submitted?: BoundConversationIntake,
  ) {
    const id = lookup(original)
    let closed: MobileApiError | null = null,
      previous: bigint | null = null,
      latest: CurrentClinicalSnapshot | null = null,
      mediaScope = false,
      originalUsesMedia = submitted?.input.source.channel === 'media'
    function activateMedia(): boolean {
      if (mediaNegotiation !== '1' || mediaEnabled() !== true) return false
      mediaScope = true
      return true
    }
    function requireMedia() {
      if (mediaScope && mediaEnabled() !== true)
        throw failure('conversation_intake_media_unavailable', 503)
    }
    async function current(phase?: ConversationScopeCheckPhase) {
      if (closed) throw closed
      try {
        requireMedia()
        const v = readCurrentClinicalState(
            workoutSnapshot(await (phase ? observe(id, phase) : observe(id))),
            id.ownerId,
          ),
          at = conversationJournalInstant(v.observed_at)
        if (v.epoch !== id.epoch || (previous !== null && at < previous))
          throw failure('conversation_intake_scope_changed')
        previous = at
        latest = v
        requireMedia()
        return v
      } catch (error) {
        closed =
          error instanceof MobileApiError ? error : failure('conversation_intake_scope_changed')
        throw closed
      }
    }
    async function call<T>(fn: () => PromiseLike<T>): Promise<T> {
      await current('before')
      try {
        // Detach the SDK/service result BEFORE another asynchronous observation.
        const value = workoutSnapshot(await fn())
        await current()
        return value
      } catch (error) {
        await current()
        throw error
      }
    }
    const persistence =
      bindPersistence?.({
        async checkCurrentScope(identity, phase) {
          if (!isDeepStrictEqual(identity, id)) {
            closed ??= failure('conversation_intake_scope_changed')
            throw closed
          }
          await current(phase === 'before' ? phase : undefined)
          return true
        },
      }) ?? injected
    if (!persistence) throw failure('conversation_intake_unavailable', 503)
    const operationPersistence = persistence

    async function persist<T>(fn: (persistence: IntakePersistence) => PromiseLike<T>): Promise<T> {
      // The concrete stores clone the transport result before the same scope
      // observer runs again. Injected ports still need the outer fence.
      if (!bindPersistence) return call(() => fn(operationPersistence))
      try {
        return await fn(operationPersistence)
      } catch (error) {
        // The stores normalize observer refusals. Preserve the original error
        // latched by this operation, including on a direct read.
        throw closed ?? error
      }
    }
    function pending(
      reason: string,
      intake: Binding | null = null,
      status: 'pending' | 'held' = 'pending',
    ) {
      return workoutSnapshot({
        schema: 'conversation.intake-result.v1' as const,
        status,
        lookup: id,
        intake,
        reason,
      })
    }
    function mediaHold(intake: Binding) {
      // An opted-in client's disabled capability is temporary, not proof that
      // its immutable original changed. Old clients retain the permanent hold.
      return pending(
        mediaNegotiation === '1' ? 'media_temporarily_unavailable' : 'media_projection_required',
        intake,
        'held',
      )
    }
    function ownedRead(value: Awaited<ReturnType<Store['read']>>) {
      if (value.action === 'stale_epoch' || value.action === 'input_conflict')
        throw failure('conversation_intake_changed')
      if (value.action !== 'available') return null
      sameBinding(value.intake, id)
      const c = bindConversationIntake(id.ownerId, `cintake1:${id.intakeId}`, value.source_input)
      if (c.intakeId !== id.intakeId || c.inputHash !== id.inputHash)
        throw failure('conversation_intake_changed')
      originalUsesMedia = c.input.source.channel === 'media'
      if (value.source_hash !== null) workoutHash.parse(value.source_hash)
      if ((value.claimed && value.source_hash === null) || (value.selection && !value.claimed))
        throw failure('conversation_intake_changed')
      const selected =
        value.selection === null
          ? null
          : parseConversationIntakeSelection(c, value.intake, value.selection)
      if (selected && selected.source_hash !== value.source_hash)
        throw failure('conversation_intake_changed')
      return { ...value, command: c, selection: selected }
    }
    async function selected(
      selection: ConversationIntakeSelection,
      method: 'submit' | 'read',
      captured?: CapturedConversationIntakeSource,
    ) {
      sameBinding(selection.intake, id)
      // Internal media lineage is not negotiation for the old public envelope.
      // Fence every persisted-selection path, including GET, cold replay and
      // uncertain/concurrent recovery, before either typed facade is invoked.
      if (selection.schema === 'conversation.intake-selection.v2' && !activateMedia())
        return mediaHold(selection.intake)
      const d = selection.decision,
        c = selection.command,
        earlierMeal = d.kind === 'meal.report' && verifiedEarlierMealReason(d.reason)
      if (earlierMeal && !ports.earlierMealReceiptsSupported)
        return pending('earlier_meal_client_update_required', selection.intake, 'held')
      if (d.kind === 'not_reported' || d.kind === 'clarification_required') {
        if (c !== null) throw failure('conversation_intake_changed')
        const turns = turnRepliesEnabled ? ports.turnReplies : undefined
        let turnReply: ConversationTurnReply | null = null
        if (turns && d.kind === 'not_reported') {
          if (originalUsesMedia && !activateMedia()) return mediaHold(selection.intake)
          turnReply = await call(() => turns.read(selection.intake))
          if (!turnReply && method === 'submit' && submitted) {
            let source = captured
            if (!source) {
              const replay = await persist(({ store }) => store.capture(submitted, id.epoch))
              if ('context' in replay)
                source = parseConversationIntakeSource(submitted, selection.intake, {
                  source_hash: replay.source_hash,
                  context: replay.context,
                })
              else return pending(replay.action, selection.intake, 'held')
            }
            if (source.sourceHash !== selection.source_hash)
              throw failure('conversation_intake_changed')
            try {
              const original = source
              turnReply = await call(() =>
                turns.answer(original, d.reason, async () => {
                  await current()
                }),
              )
            } catch (error) {
              // The existing chat lease may still own the original request.
              // Only an authoritative read can now report a completed answer.
              if (closed) throw closed
              if (!(error instanceof MobileApiError) || error.status !== 409) throw error
              turnReply = await call(() => turns.read(selection.intake))
            }
          }
          if (!turnReply) return pending('conversation_reply_pending', selection.intake)
          if (!latest) throw failure('conversation_intake_scope_changed')
          turnReply = projectConversationTurnReply(turnReply, latest)
        }
        return workoutSnapshot({
          schema: 'conversation.intake-result.v1' as const,
          status:
            d.kind === 'not_reported'
              ? ('not_recorded' as const)
              : ('clarification_required' as const),
          intake: selection.intake,
          source_hash: selection.source_hash,
          decision_hash: selection.decision_hash,
          reason: d.reason,
          ...(turnReply ? { turn_reply: turnReply } : {}),
          ...(turnReply && d.kind === 'not_reported' && isConversationMeasurementReason(d.reason)
            ? measurementField(d.reason, turnReply.text, selection.intake.intake_id)
            : {}),
          ...('question' in d ? { question: d.question } : {}),
        })
      }
      if (!c || c.kind !== d.kind) throw failure('conversation_intake_changed')
      if (selection.schema === 'conversation.intake-selection.v3') {
        // W10: one message, several activities. Only a client that reads
        // several results (the header) gets them; any other keeps it held.
        // The server key gates new splits, never reading the ones made.
        const commands = selection.commands ?? []
        if (!conversationWorkoutActivitiesSelected() || commands.length < 2)
          return pending('workout_activities_client_update_required', selection.intake, 'held')
        // Each command is idempotent by its own id: written in order, a later
        // one that fails leaves the earlier ones saved (partial, by design).
        const results = []
        for (const k of commands) {
          const raw = await call(() => domains.workout[method](k, negotiation))
          if (!latest) throw failure('conversation_intake_scope_changed')
          const { input: _private, ...child } = k
          results.push({ command: child, result: childReply(raw, k, latest) })
        }
        return workoutSnapshot({
          schema: 'conversation.intake-result.v3' as const,
          status: 'selected' as const,
          intake: selection.intake,
          selection: {
            kind: c.kind,
            source_hash: selection.source_hash,
            decision_hash: selection.decision_hash,
            selected_at: selection.selected_at,
          },
          results,
        })
      }
      const domain = c.kind === 'meal.report' ? domains.meal : domains.workout
      const raw = await call(() =>
        earlierMeal && method === 'submit'
          ? domains.meal.submit(c, negotiation, true)
          : domain[method](c, negotiation),
      )
      if (!latest) throw failure('conversation_intake_scope_changed')
      const result = childReply(raw, c, latest),
        { input: _private, ...child } = c
      return workoutSnapshot({
        schema:
          selection.schema === 'conversation.intake-selection.v2'
            ? ('conversation.intake-result.v2' as const)
            : ('conversation.intake-result.v1' as const),
        status: 'selected' as const,
        intake: selection.intake,
        selection: {
          kind: c.kind,
          source_hash: selection.source_hash,
          decision_hash: selection.decision_hash,
          selected_at: selection.selected_at,
          command: child,
          ...(selection.schema === 'conversation.intake-selection.v2'
            ? { media_projection: selection.media_projection }
            : {}),
        },
        result,
      })
    }
    async function readOnly(afterUnknown = false) {
      const row = ownedRead(await persist(({ store }) => store.read(id)))
      if (row?.selection) return selected(row.selection, 'read')
      if (row?.command.input.source.channel === 'media' && !activateMedia())
        return mediaHold(row.intake)
      if (row)
        return pending(
          row.claimed ? 'routing_reconciliation_required' : 'intake_pending',
          row.intake,
        )
      return afterUnknown
        ? pending('intake_reconciliation_required')
        : workoutSnapshot({
            schema: 'conversation.intake-result.v1' as const,
            status: 'absent' as const,
            lookup: id,
          })
    }
    async function recover(row: NonNullable<ReturnType<typeof ownedRead>>) {
      const sourceHash = row.source_hash
      if (!row.claimed || sourceHash === null)
        return pending('routing_reconciliation_required', row.intake)
      const proof = await persist(({ recovery }) =>
        recovery.read(row.command, row.intake, sourceHash),
      )
      function refusal(action: string) {
        if (['stale_epoch', 'input_conflict', 'source_conflict', 'claim_conflict'].includes(action))
          throw failure('conversation_intake_changed')
        return pending('routing_reconciliation_required', row.intake)
      }
      if (proof.action !== 'available') return refusal(proof.action)
      const claimId = proof.claim_id
      let routing: {
        origin: 'router' | 'interrupted' | 'sealed_selection_backfill'
        decision: unknown
      } | null = proof.result
      // A concurrent real selection always wins. The private routing proof is
      // never itself a selection, child identity, factual record or public ACK.
      let actual = ownedRead(await persist(({ store }) => store.read(id)))
      if (actual?.selection) return selected(actual.selection, 'submit')
      if (!actual?.claimed || actual.source_hash !== sourceHash)
        throw failure('conversation_intake_changed')
      if (routing === null) {
        // SQL alone owns the lease clock and60s policy. One POST reconciliation
        // may close an interrupted claim; GET and uncertain-outcome catch never
        // enter this branch or repeat a provider call.
        const result = await persist(({ recovery }) =>
          recovery.reconcile(row.command, row.intake, sourceHash, claimId),
        )
        actual = ownedRead(await persist(({ store }) => store.read(id)))
        if (actual?.selection) return selected(actual.selection, 'submit')
        if (!('result' in result)) return refusal(result.action)
        routing = result.result.result
      }
      if (routing === null || routing.origin !== 'router')
        return pending('routing_reconciliation_required', row.intake)
      // Resume the SAME immutable result/claim only. Quota/day/source guards
      // remain in the actual seal; no recapture or paid reclassification.
      const decision = parseConversationIntakeRoutingDecision(routing.decision),
        sealed = await persist(({ store }) =>
          store.seal(row.command, id.epoch, sourceHash, claimId, decision),
        )
      if (!('selection' in sealed)) {
        const current = ownedRead(await persist(({ store }) => store.read(id)))
        if (current?.selection) return selected(current.selection, 'submit')
        return pending(sealed.action, row.intake, 'held')
      }
      const value = parseConversationIntakeSelection(row.command, row.intake, sealed.selection)
      if (value.source_hash !== sourceHash || !isDeepStrictEqual(value.decision, decision))
        throw failure('conversation_intake_changed')
      return selected(value, 'submit')
    }
    return {
      id,
      call,
      persist,
      pending,
      mediaHold,
      ownedRead,
      selected,
      readOnly,
      recover,
      activateMedia,
      mandatory(error: unknown) {
        // Auth/identity refusals stay closed. A typed 5xx may follow an effect;
        // only a read can determine its outcome without submitting it again.
        return (
          closed ??
          (error instanceof ConversationIntakeScopeRefusal ||
          (error instanceof MobileApiError && error.status < 500)
            ? error
            : null)
        )
      },
    }
  }
  return Object.freeze({
    async read(
      raw: ConversationIntakeLookup,
      negotiation: ConversationFeedbackPresentationNegotiation = 'legacy',
      mediaNegotiation: ConversationIntakeMediaNegotiation = 'legacy',
      turnRepliesEnabled = false,
    ) {
      return operation(raw, negotiation, mediaNegotiation, turnRepliesEnabled).readOnly()
    },
    async submit(
      original: BoundConversationIntake,
      epoch: string,
      negotiation: ConversationFeedbackPresentationNegotiation = 'legacy',
      mediaNegotiation: ConversationIntakeMediaNegotiation = 'legacy',
      turnRepliesEnabled = false,
    ) {
      const command = pinConversationIntake(original),
        op = operation(
          {
            ownerId: command.ownerId,
            intakeId: command.intakeId,
            inputHash: command.inputHash,
            epoch,
          },
          negotiation,
          mediaNegotiation,
          turnRepliesEnabled,
          command,
        )
      try {
        const prior = op.ownedRead(await op.persist(({ store }) => store.read(op.id)))
        if (prior?.selection) return await op.selected(prior.selection, 'submit')
        if (prior?.command.input.source.channel === 'media' && !op.activateMedia())
          return op.mediaHold(prior.intake)
        if (prior?.claimed) return await op.recover(prior)
        let binding = prior?.intake
        if (!binding) {
          const admitted = await op.persist(({ store }) => store.admit(command, epoch))
          if (!('intake' in admitted)) return op.pending(admitted.action, null, 'held')
          binding = admitted.intake
          sameBinding(binding, op.id)
        }
        const captured = await op.persist(({ store }) => store.capture(command, epoch))
        if (!('context' in captured)) return op.pending(captured.action, binding, 'held')
        const source = parseConversationIntakeSource(command, binding, {
          source_hash: captured.source_hash,
          context: captured.context,
        })
        // A neutral media action is never fabricated into older typed user
        // actions. SQL must still seal genuine parent/media lineage below.
        if (command.input.source.channel === 'media' && !op.activateMedia())
          return op.mediaHold(binding)
        const router = makeRouter(),
          route = router.route.bind(router)
        const claim = await op.persist(({ store }) =>
          store.claim(command, epoch, source.sourceHash),
        )
        if (claim.action === 'already_claimed') {
          const actual = op.ownedRead(await op.persist(({ store }) => store.read(op.id)))
          if (actual?.selection) return await op.selected(actual.selection, 'submit')
          return actual?.claimed
            ? await op.recover(actual)
            : op.pending('routing_reconciliation_required', binding)
        }
        if (claim.action !== 'claimed') return op.pending(claim.action, binding, 'held')
        const decision = parseConversationIntakeRoutingDecision(await op.call(() => route(source)))
        const sealed = await op.persist(({ store }) =>
          store.seal(command, epoch, source.sourceHash, claim.claim_id, decision),
        )
        if (!('selection' in sealed)) return op.pending(sealed.action, binding, 'held')
        const selection = parseConversationIntakeSelection(command, binding, sealed.selection)
        if (
          selection.source_hash !== source.sourceHash ||
          !isDeepStrictEqual(selection.decision, decision)
        )
          throw failure('conversation_intake_changed')
        return await op.selected(selection, 'submit', source)
      } catch (error) {
        const mandatory = op.mandatory(error)
        if (mandatory) throw mandatory
        // An outcome may already be durable. Reconcile ONCE by reads only;
        // never repeat classification, seal or a typed submit in this attempt.
        return op.readOnly(true)
      }
    },
  })
}
