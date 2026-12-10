import type { FlowStatusPhraseContext } from '@mpp/agent'
import type { ServiceClient } from '@mpp/db'
import {
  assertCapturedFlowInboundAuthority,
  type CapturedFlowInboundAuthority,
  type FlowInboundAuthoritySource,
  verifyCapturedFlowInboundReplay,
} from './flow-inbound-authority'
import type {
  FlowPhraseEventIdentity,
  FlowPhraseReplyCommit,
  FlowPhraseReplyStore,
} from './flow-phrase-reply-store'
import { MobileApiError } from './http'

export type FlowMessageRole = 'user' | 'assistant'
export type FlowMessageState = 'processing' | 'completed' | 'failed'

/** Executions (first attempts and retries) a patient may start per rolling minute. */
export const FLOW_EXECUTIONS_PER_MINUTE = 10

/**
 * How long an execution attempt owns its turn. It mirrors the in-progress
 * window of `claim_mobile_api_request` (10 minutes) and outlives the route's
 * `maxDuration` (300 s), so a `processing` turn older than this belongs to an
 * invocation that has provably ended — it is never "possibly still running".
 */
export const FLOW_EXECUTION_LEASE_MS = 10 * 60_000

/**
 * The longest a turn waits for the agent, counted from the start of the turn
 * in this service. It sits under the app's request timeout (180 s,
 * MobileFlowChatRepository.swift) and the route's `maxDuration` (300 s), and
 * above the agent's own deadline for model work (150 s), which normally ends
 * the turn first. Without it a turn that outlived the function stayed
 * `processing` and every retry got 409 until the lease above ran out.
 * `null` removes the limit.
 */
export const FLOW_TURN_HARD_LIMIT_MS: number | null = 165_000

/** Internal code logged when the limit above ends a turn. */
const TURN_LIMIT_EXCEEDED = 'flow turn time limit exceeded'

/**
 * Ends the local wait at the turn's deadline. This does not cancel work
 * already started; a server commit can finish after the local wait ends.
 * An agent result received after the deadline is not published by this turn.
 */
function withinTurnLimit<T>(work: Promise<T>, elapsedMs: number): Promise<T> {
  if (FLOW_TURN_HARD_LIMIT_MS === null) return work
  const left = Math.max(0, FLOW_TURN_HARD_LIMIT_MS - elapsedMs)
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(TURN_LIMIT_EXCEEDED)), left)
    work.then(
      (value) => {
        clearTimeout(timer)
        resolve(value)
      },
      (error: unknown) => {
        clearTimeout(timer)
        reject(error)
      },
    )
  })
}

/**
 * The current execution attempt of an inbound turn, kept in its raw_payload.
 * `providerStartedAt` is written right before Flow (and so the paid provider)
 * is called: when an attempt died without it, nothing effective happened.
 */
export interface FlowInboundAttempt {
  startedAt: string
  providerStartedAt: string | null
  /** Start time of every retry execution of this turn (newest last, bounded). */
  retryStartedAt: string[]
}

export interface StoredFlowMessage {
  id: string
  role: FlowMessageRole
  content: string
  state: FlowMessageState
  requestId: string
  createdAt: string
  /** Inbound turns only; null for rows written before attempts were recorded. */
  attempt?: FlowInboundAttempt | null
}

interface NewFlowMessage {
  userId: string
  content: string
  providerMessageId: string
  requestId: string
  state: FlowMessageState
  createdAt: string
  metadata?: Record<string, unknown>
  attempt?: FlowInboundAttempt
}

export interface FlowInboundTransition {
  /** The change only applies while the turn is still in this state… */
  from: FlowMessageState
  to: FlowMessageState
  requestId: string
  attempt: FlowInboundAttempt
  /** …and still in the attempt this request observed (null: a row written
   * before attempts were recorded), so a stale view never wins. */
  expectedAttemptStartedAt: string | null
  /** When set, the attempt must also still belong to this request. */
  expectedRequestId?: string
  /** C5 and captured IN authority pin the row generation across reset/recreation. */
  expectedInboundId?: string
  errorCode?: string
}

export interface FlowChatStore {
  loadHistory(userId: string, limit: number): Promise<StoredFlowMessage[]>
  /** First attempts created since `since`, plus every retry started since then. */
  countRecentExecutions(userId: string, since: string): Promise<number>
  findInbound(userId: string, providerMessageId: string): Promise<StoredFlowMessage | null>
  findAssistant(userId: string, providerMessageId: string): Promise<StoredFlowMessage | null>
  insertInbound(input: NewFlowMessage): Promise<StoredFlowMessage>
  /** Compare-and-set on the turn's state; false when another request changed it first. */
  transitionInbound(
    userId: string,
    providerMessageId: string,
    change: FlowInboundTransition,
  ): Promise<boolean>
  insertAssistant(input: NewFlowMessage): Promise<StoredFlowMessage>
  completeInbound(
    userId: string,
    providerMessageId: string,
    expectedInboundId?: string,
  ): Promise<void>
  failInbound(userId: string, providerMessageId: string, code?: string): Promise<void>
}

export interface FlowAgent {
  reply(input: {
    userId: string
    providerMessageId: string
    text: string
    timestamp: Date
  }): Promise<{
    text: string
    metadata: Record<string, unknown>
    flowStatusPhrase?: FlowStatusPhraseContext
  }>
}

/** The plan proposal a turn produced, for the app to open its review. */
export interface FlowTurnDraft {
  id: string
  domain: 'training' | 'nutrition'
}

export interface FlowDraftLookup {
  /** The draft created by this turn of this patient, if any. */
  findForTurn(userId: string, turnProviderMessageId: string): Promise<FlowTurnDraft | null>
}

export interface FlowChatDependencies {
  store: FlowChatStore
  agent: FlowAgent
  /** Absent where plan drafts do not exist; the reply then carries none. */
  drafts?: FlowDraftLookup
  phraseReplies?: FlowPhraseReplyStore
  /** Injection only; production composition remains without this source. */
  inboundAuthority?: FlowInboundAuthoritySource
}

type Settled<T> = { ok: true; value: T } | { ok: false; error: unknown }

/**
 * Starts an operation now and never rejects. Operations that do not depend on
 * each other are sent in one wave (one database round trip of wall time
 * instead of one each); every outcome is then read — or ignored — exactly
 * where the sequential code read it, so no decision changes.
 */
function settle<T>(run: () => Promise<T>): Promise<Settled<T>> {
  // The async wrapper also turns a synchronous throw into a settled error.
  return (async () => run())().then(
    (value): Settled<T> => ({ ok: true, value }),
    (error: unknown): Settled<T> => ({ ok: false, error }),
  )
}

function unwrap<T>(result: Settled<T>): T {
  if (!result.ok) throw result.error
  return result.value
}

/**
 * Marks the turn completed and, in the same wave, looks up the proposal it
 * created (two tables, neither reads the other). Throws only when the
 * completion failed. The draft comes from the database (bound to the patient
 * and to the turn), never from the model's text, and a failed lookup only
 * leaves the reply without the shortcut.
 */
async function completeTurn(
  dependencies: FlowChatDependencies,
  userId: string,
  turnProviderMessageId: string,
  inboundId?: string,
): Promise<FlowTurnDraft | null> {
  const drafts = dependencies.drafts
  const [completed, draft] = await Promise.all([
    settle(() =>
      inboundId === undefined
        ? dependencies.store.completeInbound(userId, turnProviderMessageId)
        : dependencies.store.completeInbound(userId, turnProviderMessageId, inboundId),
    ),
    settle(async () => (drafts ? drafts.findForTurn(userId, turnProviderMessageId) : null)),
  ])
  unwrap(completed)
  return draft.ok ? draft.value : null
}

/** C5 completion is already atomic; this lookup cannot demote its result. */
async function lookupConfirmedDraft(
  dependencies: FlowChatDependencies,
  userId: string,
  turnProviderMessageId: string,
  marks: FlowTurnMarks,
): Promise<FlowTurnDraft | null> {
  const drafts = dependencies.drafts
  if (!drafts) return null
  try {
    return await phrasePhase(() => drafts.findForTurn(userId, turnProviderMessageId), marks)
  } catch {
    return null
  }
}

function phrasePhase<T>(run: () => Promise<T>, marks: FlowTurnMarks): Promise<T> {
  const elapsed = performance.now() - marks.startedAt
  if (FLOW_TURN_HARD_LIMIT_MS !== null && elapsed >= FLOW_TURN_HARD_LIMIT_MS) {
    return Promise.reject(new Error(TURN_LIMIT_EXCEEDED))
  }
  return withinTurnLimit(run(), elapsed)
}

function phraseMetadata(metadata: Record<string, unknown>): FlowPhraseReplyCommit['metadata'] {
  const { stage, modelUsed, promptTokens, completionTokens, costUsd, latencyMs } = metadata
  if (
    typeof stage !== 'string' ||
    !stage.trim() ||
    modelUsed !== 'none' ||
    promptTokens !== 0 ||
    completionTokens !== 0 ||
    costUsd !== 0 ||
    typeof latencyMs !== 'number' ||
    !Number.isInteger(latencyMs) ||
    latencyMs < 0 ||
    latencyMs > 2147483647
  ) {
    throw new Error('Invalid deterministic Flow status metadata')
  }
  return { stage, modelUsed, promptTokens, completionTokens, costUsd, latencyMs }
}

/** The reply plus the proposal its turn created. */
function turnResponse(message: StoredFlowMessage, draft: FlowTurnDraft | null) {
  return { conversation_id: 'flow' as const, message: dto(message), draft }
}

export interface SendFlowMessageInput {
  userId: string
  text: string
  idempotencyKey: string
  requestId: string
  now: Date
  inboundAuthority?: CapturedFlowInboundAuthority
}

export interface FlowMessageDTO {
  id: string
  conversation_id: 'flow'
  role: FlowMessageRole
  content: string
  state: FlowMessageState
  request_id: string
  created_at: string
}

function dto(message: StoredFlowMessage): FlowMessageDTO {
  return {
    id: message.id,
    conversation_id: 'flow',
    role: message.role,
    content: message.content,
    state: message.state,
    request_id: message.requestId,
    created_at: message.createdAt,
  }
}

export async function loadFlowHistory(
  dependencies: FlowChatDependencies,
  userId: string,
  limit: number,
) {
  const rows = await dependencies.store.loadHistory(userId, limit)
  return {
    conversation_id: 'flow' as const,
    messages: rows
      // A reply stored empty before tags were flattened is not a message.
      .filter((row) => row.role !== 'assistant' || row.content.trim().length > 0)
      .sort((left, right) => left.createdAt.localeCompare(right.createdAt))
      .map(dto),
  }
}

/**
 * `messages(provider, provider_message_id)` is unique across ALL users, while
 * an Idempotency-Key is only unique per user. The stored id therefore carries
 * the authenticated user (never a payload value). "/" is not allowed in an
 * Idempotency-Key, so a scoped id can never equal a legacy row's bare key.
 */
export function scopedFlowProviderMessageId(userId: string, idempotencyKey: string): string {
  return `mobile_flow/${userId}/${idempotencyKey}`
}

/**
 * Every reply is written as "<scoped inbound>/assistant" ("/" is also outside
 * the key charset), so no key — e.g. "x:assistant", or another user's legacy
 * row — can ever name it. A legacy turn's earlier reply, if any, is still read
 * from its original "<key>:assistant".
 */
export function scopedReplyProviderMessageId(userId: string, idempotencyKey: string): string {
  return `${scopedFlowProviderMessageId(userId, idempotencyKey)}/assistant`
}

/** The row being inserted already exists (unique index on the provider id). */
export class FlowMessageAlreadyStoredError extends Error {
  constructor() {
    super('Flow message already stored')
    this.name = 'FlowMessageAlreadyStoredError'
  }
}

const MAX_RECORDED_RETRIES = 20

function inProgress(): MobileApiError {
  return new MobileApiError(
    409,
    'idempotency_request_in_progress',
    'The same request is already being processed',
  )
}

const SAFE_TURN_ERROR_NAMES = new Set([
  'Error',
  'TypeError',
  'RangeError',
  'SyntaxError',
  'ZodError',
  'APIError',
  'APIConnectionError',
  'APIConnectionTimeoutError',
  'APIUserAbortError',
  'BadRequestError',
  'AuthenticationError',
  'PermissionDeniedError',
  'NotFoundError',
  'UnprocessableEntityError',
  'RateLimitError',
  'InternalServerError',
])

// Our own failure messages are short lowercase codes ("diet proposal profile
// lookup failed"); only those are logged. Provider messages, and anything that
// could carry the patient's text, are not (audit 2026-09-28).
const INTERNAL_CODE = /^[a-z][a-z _-]{2,79}$/

function logTurnFailure(error: unknown): void {
  if (error === 'empty_reply') {
    console.error('[mobile-flow] turn_failed', {
      error_name: 'EmptyReply',
      provider_status: null,
      internal_code: null,
    })
    return
  }
  const className = error instanceof Error ? error.constructor.name : ''
  const name =
    error instanceof Error && SAFE_TURN_ERROR_NAMES.has(className)
      ? className
      : error instanceof Error && SAFE_TURN_ERROR_NAMES.has(error.name)
        ? error.name
        : 'UnknownError'
  const rawStatus = (error as { status?: unknown } | null)?.status
  const status = typeof rawStatus === 'number' && Number.isInteger(rawStatus) ? rawStatus : null
  const message = error instanceof Error ? error.message : ''
  // Our own API errors carry a snake_case code (never patient text): log it,
  // and where it was thrown (function names only), so a 409 says which guard.
  const own = error instanceof MobileApiError && INTERNAL_CODE.test(error.code)
  console.error('[mobile-flow] turn_failed', {
    error_name: own ? 'MobileApiError' : name,
    provider_status: status,
    internal_code: own
      ? (error as MobileApiError).code
      : status === null && INTERNAL_CODE.test(message)
        ? message
        : null,
    ...(own
      ? {
          at: ((error as MobileApiError).stack ?? '')
            .split('\n')
            .slice(1, 9)
            .map((line) => (/^\s*at ([\w$.<>[\] ]{1,80}) \(/u.exec(line)?.[1] ?? '?').trim()),
        }
      : {}),
  })
}

// A ZodError message is a JSON list of issues; only the argument path (schema
// keys) and the issue code are kept, never received values or messages.
function validationIssues(error: string): string[] | null {
  if (!/^\s*\[\s*\{/.test(error)) return null
  try {
    const parsed = JSON.parse(error) as unknown
    if (!Array.isArray(parsed)) return null
    return parsed.slice(0, 5).map((issue) => {
      const record = (issue ?? {}) as { path?: unknown; code?: unknown }
      const path = Array.isArray(record.path)
        ? record.path
            .filter((part) => typeof part === 'number' || /^[a-z_]{1,40}$/.test(String(part)))
            .join('.')
        : ''
      const code =
        typeof record.code === 'string' && /^[a-z_]{1,40}$/.test(record.code)
          ? record.code
          : 'unknown'
      return `${path}:${code}`
    })
  } catch {
    return ['unparsed:unknown']
  }
}

/** Safe outline of the tools a Flow turn ran: names, outcome, own codes only. */
export function summarizeFlowToolCalls(
  toolCalls: ReadonlyArray<{ name: string; arguments?: unknown; result?: unknown; error?: string }>,
): Array<{
  name: string
  outcome: 'ok' | 'returned_failure' | 'threw'
  code: string | null
  issues?: string[]
}> {
  return toolCalls.slice(0, 10).map((call) => {
    const name = /^[a-z_]{1,64}$/.test(call.name) ? call.name : 'invalid_tool_name'
    if (call.error !== undefined) {
      const issues = validationIssues(call.error)
      if (issues) return { name, outcome: 'threw', code: 'validation', issues }
      return { name, outcome: 'threw', code: INTERNAL_CODE.test(call.error) ? call.error : null }
    }
    const failed =
      call.result !== null &&
      typeof call.result === 'object' &&
      (call.result as { success?: unknown }).success === false
    return { name, outcome: failed ? 'returned_failure' : 'ok', code: null }
  })
}

function providerFailed(): MobileApiError {
  return new MobileApiError(502, 'flow_provider_failed', 'Flow is temporarily unavailable')
}

/**
 * Every execution that can reach the provider or a tool — a first attempt, a
 * retry of a failed turn, or the continuation of a turn whose invocation died
 * before the provider — is counted here. A replay of a stored reply is not.
 */
function assertExecutionBudget(counted: Settled<number>) {
  // The count was read in the turn's first wave. One that failed is not zero:
  // its error refuses the turn here, before anything is recorded.
  const executions = unwrap(counted)
  if (executions >= FLOW_EXECUTIONS_PER_MINUTE) {
    throw new MobileApiError(429, 'flow_rate_limited', 'Please wait before sending again')
  }
}

/** Start of the rolling minute the execution limit is counted over. */
function executionWindowStart(input: SendFlowMessageInput): string {
  return new Date(input.now.getTime() - 60_000).toISOString()
}

function retryAttempt(
  previous: FlowInboundAttempt | null | undefined,
  now: string,
): FlowInboundAttempt {
  return {
    startedAt: now,
    providerStartedAt: null,
    retryStartedAt: [...(previous?.retryStartedAt ?? []), now].slice(-MAX_RECORDED_RETRIES),
  }
}

/**
 * Decides what an existing inbound turn (no stored reply) may do now, and
 * claims it for this request. Returns the attempt this request now owns.
 */
async function resumeTurn(
  dependencies: FlowChatDependencies,
  input: SendFlowMessageInput,
  providerMessageId: string,
  inbound: StoredFlowMessage,
  counted: Settled<number>,
  inboundId = inbound.id,
): Promise<FlowInboundAttempt> {
  const store = dependencies.store
  const nowIso = input.now.toISOString()

  if (inbound.state === 'processing') {
    const startedAt = inbound.attempt?.startedAt ?? inbound.createdAt
    // The attempt may still be running: never execute it a second time.
    if (input.now.getTime() - new Date(startedAt).getTime() < FLOW_EXECUTION_LEASE_MS) {
      throw inProgress()
    }
    // Its invocation has ended. Close it first, so only one request recovers
    // it — and only the attempt this request saw.
    const closed = await store.transitionInbound(input.userId, providerMessageId, {
      from: 'processing',
      to: 'failed',
      requestId: inbound.requestId,
      attempt: inbound.attempt ?? { startedAt, providerStartedAt: null, retryStartedAt: [] },
      expectedAttemptStartedAt: inbound.attempt?.startedAt ?? null,
      errorCode: 'flow_turn_interrupted',
      ...(dependencies.phraseReplies || input.inboundAuthority
        ? { expectedInboundId: inboundId }
        : {}),
    })
    if (!closed) throw inProgress()
    // The provider may have been called (and charged) and its effects are
    // unknown — or, for a row without markers, cannot be known. The turn is
    // failed; only a later explicit retry runs it again.
    if (!inbound.attempt || inbound.attempt.providerStartedAt !== null) {
      throw providerFailed()
    }
    // It died before the provider: nothing effective happened; continue below
    // as a new execution of a failed turn.
  }

  // A failed turn (or, defensively, a completed one whose reply is missing)
  // runs again only as a new, counted execution.
  assertExecutionBudget(counted)
  const attempt = retryAttempt(inbound.attempt, nowIso)
  let claimed: boolean
  try {
    claimed = await store.transitionInbound(input.userId, providerMessageId, {
      from: inbound.state === 'completed' ? 'completed' : 'failed',
      to: 'processing',
      requestId: input.requestId,
      attempt,
      expectedAttemptStartedAt: inbound.attempt?.startedAt ?? null,
      ...(dependencies.phraseReplies || input.inboundAuthority
        ? { expectedInboundId: inboundId }
        : {}),
    })
  } catch {
    // The claim may or may not have been written.
    await releaseTurn(
      dependencies,
      input,
      providerMessageId,
      attempt,
      'flow_provider_failed',
      inboundId,
    )
    throw providerFailed()
  }
  if (!claimed) throw inProgress()
  return attempt
}

/**
 * Best effort: a turn this request recorded as `processing` goes back to
 * `failed` (only if it is still this request's attempt), so a storage error
 * never leaves it "in progress" for the whole lease. Captured authority also
 * uses this fenced cleanup after provider failure; it never proves server cancellation.
 */
async function releaseTurn(
  dependencies: FlowChatDependencies,
  input: SendFlowMessageInput,
  providerMessageId: string,
  attempt: FlowInboundAttempt,
  errorCode: string,
  inboundId?: string,
) {
  if (dependencies.phraseReplies) {
    // A lost insert response proves no UUID. Never bind cleanup to a later
    // row inferred from the same key/request/time after reset.
    if (inboundId === undefined) return
    await dependencies.phraseReplies
      .failOwnedAttempt({
        userId: input.userId,
        inboundId,
        inboundProviderMessageId: providerMessageId,
        expectedRequestId: input.requestId,
        expectedAttemptStartedAt: attempt.startedAt,
        errorCode,
      })
      .catch(() => false)
    return
  }
  if (input.inboundAuthority && inboundId === undefined) return
  await dependencies.store
    .transitionInbound(input.userId, providerMessageId, {
      from: 'processing',
      to: 'failed',
      requestId: input.requestId,
      attempt,
      expectedAttemptStartedAt: attempt.startedAt,
      expectedRequestId: input.requestId,
      ...(input.inboundAuthority ? { expectedInboundId: inboundId } : {}),
      errorCode,
    })
    .catch(() => false)
}

/**
 * The count-then-record above is not atomic across different keys, so the
 * execution is checked again once recorded: counting itself, a request that
 * finds more than the limit gives its turn back (failed, never deleted) and
 * is refused. Concurrent bursts can refuse more than strictly needed; they
 * can never let more than the limit reach the provider.
 */
async function confirmExecutionBudget(
  dependencies: FlowChatDependencies,
  input: SendFlowMessageInput,
  providerMessageId: string,
  attempt: FlowInboundAttempt,
  inboundId?: string,
) {
  let executions: number
  try {
    executions = await dependencies.store.countRecentExecutions(
      input.userId,
      executionWindowStart(input),
    )
  } catch {
    await releaseTurn(
      dependencies,
      input,
      providerMessageId,
      attempt,
      'flow_provider_failed',
      inboundId,
    )
    throw providerFailed()
  }
  if (executions <= FLOW_EXECUTIONS_PER_MINUTE) return
  await releaseTurn(dependencies, input, providerMessageId, attempt, 'flow_rate_limited', inboundId)
  throw new MobileApiError(429, 'flow_rate_limited', 'Please wait before sending again')
}

/** Monotonic marks of one turn, in milliseconds. */
interface FlowTurnMarks {
  startedAt: number
  agentStartedAt: number | null
  agentEndedAt: number | null
  /** The latency the agent reported for its own work, when it reported one. */
  pipelineMs: number | null
}

const TIMED_REFUSAL_CODES = new Set([
  'flow_request_authority_conflict',
  'idempotency_key_conflict',
  'idempotency_request_in_progress',
  'flow_rate_limited',
  'flow_provider_failed',
])

// The charset the route accepts for X-Request-Id (and of the UUID it creates).
const LOGGABLE_REQUEST_ID = /^[A-Za-z0-9._:-]{8,128}$/

function timedOutcome(error: unknown): string {
  return error instanceof MobileApiError && TIMED_REFUSAL_CODES.has(error.code)
    ? error.code
    : 'unexpected_error'
}

/**
 * Wall time of the service's phases, one line per turn: whole milliseconds,
 * the request id and a fixed outcome code — never the patient's text, the
 * reply or a provider message. A phase that did not run is null, and when
 * the agent was not called `pre_agent_ms` is the whole turn. The three
 * phases always add up to `total_ms`. `pipeline_ms` is the agent's own
 * figure (what `messages.latency_ms` stores), so `agent_ms - pipeline_ms` is
 * what the route adds around it.
 */
function logTurnTiming(
  requestId: string,
  outcome: string,
  marks: FlowTurnMarks,
  endedAt: number,
): void {
  try {
    const since = (mark: number) => Math.max(0, Math.round(mark - marks.startedAt))
    const total = since(endedAt)
    const agentStart =
      marks.agentStartedAt === null ? null : Math.min(since(marks.agentStartedAt), total)
    const agentEnd =
      agentStart === null || marks.agentEndedAt === null
        ? null
        : Math.min(Math.max(since(marks.agentEndedAt), agentStart), total)
    console.info('[mobile-flow] turn_timing', {
      request_id: LOGGABLE_REQUEST_ID.test(requestId) ? requestId : null,
      outcome,
      pre_agent_ms: agentStart ?? total,
      agent_ms: agentStart === null || agentEnd === null ? null : agentEnd - agentStart,
      post_agent_ms: agentEnd === null ? null : total - agentEnd,
      total_ms: total,
      pipeline_ms: marks.pipelineMs,
    })
  } catch {
    // Telemetry never changes the outcome of a turn.
  }
}

function reportedLatencyMs(metadata: Record<string, unknown> | null | undefined): number | null {
  // Tolerant on purpose: telemetry must never fail a turn the agent already answered.
  const value = metadata?.latencyMs
  return typeof value === 'number' && Number.isFinite(value) && value >= 0
    ? Math.round(value)
    : null
}

export async function sendFlowMessage(
  dependencies: FlowChatDependencies,
  input: SendFlowMessageInput,
) {
  const marks: FlowTurnMarks = {
    startedAt: performance.now(),
    agentStartedAt: null,
    agentEndedAt: null,
    pipelineMs: null,
  }
  try {
    const turn = await runFlowTurn(dependencies, input, marks)
    logTurnTiming(
      input.requestId,
      turn.replayed ? 'replayed' : 'completed',
      marks,
      performance.now(),
    )
    return turn.response
  } catch (error) {
    logTurnTiming(input.requestId, timedOutcome(error), marks, performance.now())
    throw error
  }
}

async function runFlowTurn(
  dependencies: FlowChatDependencies,
  input: SendFlowMessageInput,
  marks: FlowTurnMarks,
) {
  const store = dependencies.store
  const authority = input.inboundAuthority
  if (dependencies.inboundAuthority || authority) {
    if (!dependencies.inboundAuthority) {
      throw new MobileApiError(
        500,
        'flow_request_authority_invalid_input',
        'Invalid Flow request authority input',
      )
    }
    assertCapturedFlowInboundAuthority(authority, {
      userId: input.userId,
      requestKey: input.idempotencyKey,
      text: input.text,
    })
  }
  const scopedInboundId = scopedFlowProviderMessageId(input.userId, input.idempotencyKey)
  const assistantProviderId = scopedReplyProviderMessageId(input.userId, input.idempotencyKey)

  // OFF first wave: the four reads every turn may need, none of which depends on
  // another. They used to run one after the other (five round trips). Each
  // outcome — value or error — is consumed below in the same order and under
  // the same conditions as before; one that the sequential code would not
  // have read (the legacy row when a scoped one exists, the count on a
  // replay) is ignored, error included. ON replaces both IN lookups with the
  // captured authority's probe, retaining the independent OUT/count reads.
  const [scopedInbound, legacyInbound, scopedReply, counted] = await Promise.all([
    settle(() =>
      authority
        ? phrasePhase(() => authority.probe(), marks).then((result) =>
            result.status === 'bound' ? mapRow(result.inbound) : null,
          )
        : store.findInbound(input.userId, scopedInboundId),
    ),
    settle(() =>
      authority ? Promise.resolve(null) : store.findInbound(input.userId, input.idempotencyKey),
    ),
    settle(() => store.findAssistant(input.userId, assistantProviderId)),
    settle(() => store.countRecentExecutions(input.userId, executionWindowStart(input))),
  ])

  // The inbound this key already created: a scoped row, or a legacy
  // (pre-scoping) row that used the bare key. Both lookups are pinned to the
  // authenticated user, so another user's rows are never read.
  let inboundProviderId = scopedInboundId
  let legacyTurn = false
  let existingInbound = unwrap(scopedInbound)
  if (!existingInbound) {
    const legacy = unwrap(legacyInbound)
    if (legacy) {
      existingInbound = legacy
      inboundProviderId = input.idempotencyKey
      legacyTurn = true
    }
  }
  // Capture this generation once; a later read/reset cannot reassociate it.
  let capturedInboundId = existingInbound?.id
  const verifyReplay = () => {
    if (!authority) return Promise.resolve()
    // A later bound row cannot repair an orphan OUT seen with an unbound initial probe.
    if (capturedInboundId === undefined) {
      throw new MobileApiError(
        409,
        'flow_request_authority_conflict',
        'Flow request authority could not be verified',
      )
    }
    return phrasePhase(() => verifyCapturedFlowInboundReplay(authority, capturedInboundId), marks)
  }
  const replayLegacy = async (stored: StoredFlowMessage) => {
    await verifyReplay()
    const draft = await completeTurn(
      dependencies,
      input.userId,
      inboundProviderId,
      capturedInboundId,
    )
    await verifyReplay()
    return { response: turnResponse(stored, draft), replayed: true }
  }
  // Same key, different text: a new request under a used key, never a replay.
  if (existingInbound && existingInbound.content !== input.text) {
    throw new MobileApiError(
      409,
      'idempotency_key_conflict',
      'Idempotency-Key was already used with a different message',
    )
  }

  // A legacy reply is only looked for on a legacy turn, so it stays a read of
  // its own (rare: rows written before ids were scoped).
  const initialScopedReply = unwrap(scopedReply)
  let existingReplyProviderId = assistantProviderId
  let existing = initialScopedReply
  if (!existing && legacyTurn) {
    existingReplyProviderId = `${input.idempotencyKey}:assistant`
    existing = await store.findAssistant(input.userId, existingReplyProviderId)
  }
  // The reply and the turn are read in the same wave, and the reply is stored
  // before the turn is completed. A turn seen as completed with no reply may
  // be another request's write landing between the two reads: look for the
  // reply once more before treating it as missing, or the agent would run —
  // and be charged — a second time. A bare legacy IN can also have a new
  // scoped C5 OUT, so its bare fallback is not proof of scoped absence.
  if (!existing && existingInbound?.state === 'completed') {
    existingReplyProviderId = assistantProviderId
    existing = await store.findAssistant(input.userId, existingReplyProviderId)
  }
  if (existing) {
    // A reply stored empty before tags were flattened is never replayed as a
    // successful turn (and is not re-executed: the patient sends it again).
    if (existing.content.trim().length === 0) throw providerFailed()
    if (authority) await verifyReplay()
    const phraseReplies = dependencies.phraseReplies
    if (phraseReplies) {
      const inboundId = capturedInboundId
      if (!inboundId) throw providerFailed()
      const classified = await phrasePhase(
        () =>
          phraseReplies.loadEventReply({
            userId: input.userId,
            eventKey: scopedInboundId,
            inboundId,
            inboundProviderMessageId: inboundProviderId,
            assistantProviderMessageId: existingReplyProviderId,
            expectedInboundContent: input.text,
          }),
        marks,
      ).catch((error: unknown) => {
        logTurnFailure(error)
        throw providerFailed()
      })
      if (!classified) throw providerFailed()
      if (classified.kind === 'c5') {
        const draft = await lookupConfirmedDraft(
          dependencies,
          input.userId,
          inboundProviderId,
          marks,
        )
        if (authority) await verifyReplay()
        return { response: turnResponse(classified.message, draft), replayed: true }
      }
    }
    if (authority) return replayLegacy(existing)
    const draft = await completeTurn(dependencies, input.userId, inboundProviderId)
    return { response: turnResponse(existing, draft), replayed: true }
  }

  let attempt: FlowInboundAttempt
  if (existingInbound) {
    attempt = await resumeTurn(
      dependencies,
      input,
      inboundProviderId,
      existingInbound,
      counted,
      capturedInboundId,
    )
  } else {
    assertExecutionBudget(counted)

    const createdAt = input.now.toISOString()
    attempt = { startedAt: createdAt, providerStartedAt: null, retryStartedAt: [] }
    if (authority) {
      // A lost response proves no UUID. Never enter the legacy INSERT cleanup path.
      const persisted = await phrasePhase(
        () => authority.persist({ requestId: input.requestId, startedAt: createdAt }),
        marks,
      )
      if (persisted.status !== 'inserted') throw inProgress()
      existingInbound = mapRow(persisted.inbound)
      capturedInboundId = existingInbound.id
      if (!existingInbound.attempt) throw providerFailed()
      attempt = existingInbound.attempt
    } else
      try {
        existingInbound = await store.insertInbound({
          userId: input.userId,
          content: input.text,
          providerMessageId: inboundProviderId,
          requestId: input.requestId,
          state: 'processing',
          createdAt,
          attempt,
        })
        capturedInboundId = existingInbound.id
      } catch (error) {
        // The same turn was stored by a concurrent request; Flow is not called.
        if (error instanceof FlowMessageAlreadyStoredError) throw inProgress()
        // Any other error may still have written the row.
        await releaseTurn(dependencies, input, inboundProviderId, attempt, 'flow_provider_failed')
        throw providerFailed()
      }
  }

  const failTurn = async () => {
    if (dependencies.phraseReplies || authority) {
      if (capturedInboundId) {
        if (dependencies.phraseReplies)
          await withinTurnLimit(
            dependencies.phraseReplies.failOwnedAttempt({
              userId: input.userId,
              inboundId: capturedInboundId,
              inboundProviderMessageId: inboundProviderId,
              expectedRequestId: input.requestId,
              expectedAttemptStartedAt: attempt.startedAt,
              errorCode: 'flow_provider_failed',
            }),
            performance.now() - marks.startedAt,
          ).catch(() => false)
        else
          await releaseTurn(
            dependencies,
            input,
            inboundProviderId,
            attempt,
            'flow_provider_failed',
            capturedInboundId,
          )
      }
      return providerFailed()
    }
    await store
      .failInbound(input.userId, inboundProviderId, 'flow_provider_failed')
      .catch(() => undefined)
    return providerFailed()
  }

  // From here to the provider the steps stay one after the other: the recount
  // must see this execution recorded, and the provider marker may only be
  // written once the recount allowed the turn (a marked turn is never run
  // again without an explicit retry).
  await confirmExecutionBudget(dependencies, input, inboundProviderId, attempt, capturedInboundId)

  // Recorded before the provider is called: if this invocation dies from here
  // on, the next one knows the provider may have run and does not repeat it.
  const providerAttempt: FlowInboundAttempt = {
    ...attempt,
    providerStartedAt: input.now.toISOString(),
  }
  let owned: boolean
  try {
    owned = await store.transitionInbound(input.userId, inboundProviderId, {
      from: 'processing',
      to: 'processing',
      requestId: input.requestId,
      attempt: providerAttempt,
      expectedAttemptStartedAt: attempt.startedAt,
      expectedRequestId: input.requestId,
      ...(dependencies.phraseReplies || authority ? { expectedInboundId: capturedInboundId } : {}),
    })
  } catch {
    // The provider was not called: give the turn back as failed so a retry
    // can run it, instead of leaving it "processing" for the whole lease.
    await releaseTurn(
      dependencies,
      input,
      inboundProviderId,
      attempt,
      'flow_provider_failed',
      capturedInboundId,
    )
    throw providerFailed()
  }
  if (!owned) throw inProgress()

  let reply: Awaited<ReturnType<FlowAgent['reply']>>
  const agentStartedAt = performance.now()
  marks.agentStartedAt = agentStartedAt
  try {
    reply = await withinTurnLimit(
      dependencies.agent.reply({
        userId: input.userId,
        // The stored id, so the agent excludes this turn from its own history.
        providerMessageId: inboundProviderId,
        text: input.text,
        timestamp: input.now,
      }),
      // What the turn already spent before the agent (one clock reading).
      agentStartedAt - marks.startedAt,
    )
  } catch (error) {
    marks.agentEndedAt = performance.now()
    logTurnFailure(error)
    throw await failTurn()
  }
  marks.agentEndedAt = performance.now()
  marks.pipelineMs = reportedLatencyMs(reply.metadata)
  // A reply with no visible text is not a completed turn (nothing is shown to
  // the patient); it fails with the typed 502 and no assistant row is stored.
  if (reply.text.trim().length === 0) {
    logTurnFailure('empty_reply')
    throw await failTurn()
  }
  if (authority) await verifyReplay()

  const phraseReplies = dependencies.phraseReplies
  if (phraseReplies && reply.flowStatusPhrase) {
    if (!capturedInboundId) throw await failTurn()
    const identity: FlowPhraseEventIdentity = {
      userId: input.userId,
      eventKey: scopedInboundId,
      inboundId: capturedInboundId,
      inboundProviderMessageId: inboundProviderId,
      assistantProviderMessageId: assistantProviderId,
      expectedInboundContent: input.text,
    }
    const confirmed = async (message: StoredFlowMessage, replayed: boolean) => {
      const draft = await lookupConfirmedDraft(dependencies, input.userId, inboundProviderId, marks)
      if (authority) await verifyReplay()
      return { response: turnResponse(message, draft), replayed }
    }
    try {
      const prior = await phrasePhase(() => phraseReplies.loadEventReply(identity), marks)
      if (prior?.kind === 'c5') return confirmed(prior.message, true)
      if (prior?.kind === 'legacy') {
        if (authority) return replayLegacy(prior.message)
        return {
          response: turnResponse(
            prior.message,
            await completeTurn(dependencies, input.userId, inboundProviderId),
          ),
          replayed: true,
        }
      }
      const tag = reply.flowStatusPhrase
      const request = {
        userId: input.userId,
        eventKey: scopedInboundId,
        statusText: reply.text,
        kind: tag.kind,
        slot: tag.slot,
        locale: tag.locale,
        accountName: tag.accountName,
        authority: {
          currentProtocol: tag.authority.currentProtocol,
          dailyTargets: { ...tag.authority.dailyTargets },
        },
      }
      const metadata = phraseMetadata(reply.metadata)
      const createdAt = new Date().toISOString()
      for (let count = 0; count < 3; count++) {
        const current = await phrasePhase(() => phraseReplies.loadCursor(input.userId), marks)
        const packet = phraseReplies.prepareReply(request, current.cursor)
        const result = await phrasePhase(
          () =>
            phraseReplies.commitReply({
              ...identity,
              expectedRequestId: input.requestId,
              expectedAttemptStartedAt: attempt.startedAt,
              expectedAnchorAssistantId: current.anchorAssistantId,
              expectedCursorRevision: current.cursorRevision,
              expectedCursor: current.cursor,
              nextCursor: packet.nextCursor,
              receipt: packet.receipt,
              content: packet.content,
              createdAt,
              metadata,
            }),
          marks,
        )
        if (result.action === 'committed' || result.action === 'replay') {
          return confirmed(result.message, result.action === 'replay')
        }
        if (result.action !== 'cursor_conflict')
          throw new Error('Flow phrase attempt or event conflict')
      }
      throw new Error('Flow phrase cursor conflicts exhausted')
    } catch (error) {
      // The server may already have committed when transport/the local wait
      // ended. Event lookup precedes fenced cleanup; no selection or replay
      // rewriting occurs here. Ending the wait never promises server cancel.
      const recovered = await phrasePhase(
        () => phraseReplies.loadEventReply(identity),
        marks,
      ).catch(() => null)
      if (recovered?.kind === 'c5') return confirmed(recovered.message, true)
      logTurnFailure(error)
      throw await failTurn()
    }
  }

  // The reply is stored before the turn is marked completed, never together:
  // a completed turn must always have its reply to replay.
  let assistant: StoredFlowMessage
  try {
    assistant = await store.insertAssistant({
      userId: input.userId,
      content: reply.text,
      providerMessageId: assistantProviderId,
      requestId: input.requestId,
      state: 'completed',
      createdAt: new Date().toISOString(),
      metadata: reply.metadata,
    })
  } catch (error) {
    // This turn's reply is already stored: replay it. Anything else fails the
    // turn, so the inbound never stays "processing".
    if (error instanceof FlowMessageAlreadyStoredError) {
      const stored = await store.findAssistant(input.userId, assistantProviderId).catch(() => null)
      if (stored) {
        if (authority) return replayLegacy(stored)
        const draft = await completeTurn(dependencies, input.userId, inboundProviderId)
        return { response: turnResponse(stored, draft), replayed: true }
      }
    }
    throw await failTurn()
  }

  let draft: FlowTurnDraft | null
  try {
    draft = authority
      ? await completeTurn(dependencies, input.userId, inboundProviderId, capturedInboundId)
      : await completeTurn(dependencies, input.userId, inboundProviderId)
  } catch (error) {
    if (
      authority &&
      error instanceof MobileApiError &&
      error.code === 'flow_request_authority_conflict'
    )
      throw error
    throw await failTurn()
  }
  if (authority) await verifyReplay()
  return { response: turnResponse(assistant, draft), replayed: false }
}

/** 23505 on the messages unique index: this exact provider id is stored. */
function persistError(error: { code?: string } | null, message: string): Error {
  if (error?.code === '23505') return new FlowMessageAlreadyStoredError()
  return new Error(message)
}

type MessageRow = {
  id: string
  direction: string
  content: string | null
  delivery_status: string | null
  raw_payload: unknown
  created_at: string
}

function rawRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {}
}

function isoList(value: unknown): string[] {
  return Array.isArray(value)
    ? value.filter((entry): entry is string => typeof entry === 'string')
    : []
}

function attemptFromRaw(raw: Record<string, unknown>): FlowInboundAttempt | null {
  if (typeof raw.attempt_started_at !== 'string') return null
  return {
    startedAt: raw.attempt_started_at,
    providerStartedAt: typeof raw.provider_started_at === 'string' ? raw.provider_started_at : null,
    retryStartedAt: isoList(raw.retry_started_at),
  }
}

function inboundPayload(
  requestId: string,
  attempt: FlowInboundAttempt,
): { [key: string]: string | string[] | null } {
  const lastRetry = attempt.retryStartedAt.at(-1)
  return {
    request_id: requestId,
    conversation_id: 'flow',
    attempt_started_at: attempt.startedAt,
    provider_started_at: attempt.providerStartedAt,
    retry_started_at: attempt.retryStartedAt,
    // Top-level so the per-minute count can filter on it.
    ...(lastRetry ? { last_retry_at: lastRetry } : {}),
  }
}

function mapRow(row: MessageRow): StoredFlowMessage {
  const raw = rawRecord(row.raw_payload)
  const state =
    row.delivery_status === 'processing' || row.delivery_status === 'failed'
      ? row.delivery_status
      : 'completed'
  return {
    id: row.id,
    role: row.direction === 'in' ? 'user' : 'assistant',
    content: row.content ?? '',
    state,
    requestId: typeof raw.request_id === 'string' ? raw.request_id : 'request-unavailable',
    createdAt: row.created_at,
    ...(row.direction === 'in' ? { attempt: attemptFromRaw(raw) } : {}),
  }
}

export function createSupabaseFlowDraftLookup(supabase: ServiceClient): FlowDraftLookup {
  return {
    async findForTurn(userId, turnProviderMessageId) {
      const { data, error } = await (
        supabase.from('plan_drafts' as never) as unknown as {
          select(columns: string): {
            eq(
              column: string,
              value: string,
            ): {
              in(
                column: string,
                values: string[],
              ): {
                in(
                  column: string,
                  values: string[],
                ): {
                  order(
                    column: string,
                    options: { ascending: boolean },
                  ): {
                    limit(count: number): PromiseLike<{
                      data: Array<{ id: string; domain: string }> | null
                      error: { message: string } | null
                    }>
                  }
                }
              }
            }
          }
        }
      )
        .select('id, domain')
        .eq('user_id', userId)
        .in('request_key', [
          `${turnProviderMessageId}:propoe_plano_treino`,
          `${turnProviderMessageId}:propoe_plano_dieta`,
        ])
        .in('status', ['needs_completion', 'ready_for_review'])
        .order('created_at', { ascending: false })
        .limit(1)
      if (error) throw new Error('Unable to load the turn draft')
      const row = data?.[0]
      return row && (row.domain === 'training' || row.domain === 'nutrition')
        ? { id: row.id, domain: row.domain }
        : null
    },
  }
}

export function createSupabaseFlowChatStore(supabase: ServiceClient): FlowChatStore {
  const columns = 'id, direction, content, delivery_status, raw_payload, created_at'
  return {
    async loadHistory(userId, limit) {
      const { data, error } = await supabase
        .from('messages')
        .select(columns)
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .order('created_at', { ascending: false })
        .limit(limit)
      if (error) throw new Error('Unable to load Flow history')
      return ((data ?? []) as MessageRow[]).map(mapRow)
    },
    async countRecentExecutions(userId, since) {
      // Two reads of the same window that do not depend on each other, sent
      // together: this runs twice per turn. Either failing refuses the turn.
      const [{ count, error }, { data: retried, error: retryError }] = await Promise.all([
        supabase
          .from('messages')
          .select('id', { count: 'exact', head: true })
          .eq('user_id', userId)
          .eq('provider', 'mobile_flow')
          .eq('direction', 'in')
          .gte('created_at', since),
        // Retries do not create rows: every retry start is recorded on its turn,
        // and turns retried inside the window carry a recent `last_retry_at`.
        supabase
          .from('messages')
          .select('raw_payload')
          .eq('user_id', userId)
          .eq('provider', 'mobile_flow')
          .eq('direction', 'in')
          .gte('raw_payload->>last_retry_at', since)
          .limit(50),
      ])
      if (error) throw new Error('Unable to enforce Flow rate limit')
      if (retryError) throw new Error('Unable to enforce Flow rate limit')
      const retries = ((retried ?? []) as Array<{ raw_payload: unknown }>).reduce(
        (total, row) =>
          total +
          isoList(rawRecord(row.raw_payload).retry_started_at).filter((time) => time >= since)
            .length,
        0,
      )
      // A count that did not come back is not zero: fail closed.
      if (count == null) throw new Error('Unable to enforce Flow rate limit')
      return count + retries
    },
    async findAssistant(userId, providerMessageId) {
      const { data, error } = await supabase
        .from('messages')
        .select(columns)
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'out')
        .maybeSingle()
      if (error) throw new Error('Unable to verify Flow replay')
      return data ? mapRow(data as MessageRow) : null
    },
    async findInbound(userId, providerMessageId) {
      const { data, error } = await supabase
        .from('messages')
        .select(columns)
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'in')
        .maybeSingle()
      if (error) throw new Error('Unable to verify Flow input replay')
      return data ? mapRow(data as MessageRow) : null
    },
    async insertInbound(input) {
      const { data, error } = await supabase
        .from('messages')
        .insert({
          user_id: input.userId,
          direction: 'in',
          role: 'user',
          content_type: 'text',
          content: input.content,
          provider: 'mobile_flow',
          provider_message_id: input.providerMessageId,
          raw_payload: input.attempt
            ? inboundPayload(input.requestId, input.attempt)
            : { request_id: input.requestId, conversation_id: 'flow' },
          delivery_status: input.state,
          created_at: input.createdAt,
        })
        .select(columns)
        .single()
      if (error || !data) throw persistError(error, 'Unable to persist Flow input')
      return mapRow(data as MessageRow)
    },
    async insertAssistant(input) {
      const metadata = input.metadata ?? {}
      const stringMetadata = (key: string) =>
        typeof metadata[key] === 'string' ? (metadata[key] as string) : null
      const numberMetadata = (key: string) =>
        typeof metadata[key] === 'number' ? (metadata[key] as number) : null
      const { data, error } = await supabase
        .from('messages')
        .insert({
          user_id: input.userId,
          direction: 'out',
          role: 'assistant',
          content_type: 'text',
          content: input.content,
          provider: 'mobile_flow',
          provider_message_id: input.providerMessageId,
          raw_payload: { request_id: input.requestId, conversation_id: 'flow' },
          delivery_status: input.state,
          agent_stage: stringMetadata('stage'),
          model_used: stringMetadata('modelUsed'),
          prompt_tokens: numberMetadata('promptTokens'),
          completion_tokens: numberMetadata('completionTokens'),
          cost_usd: numberMetadata('costUsd'),
          latency_ms: numberMetadata('latencyMs'),
          created_at: input.createdAt,
        })
        .select(columns)
        .single()
      if (error || !data) throw persistError(error, 'Unable to persist Flow output')
      return mapRow(data as MessageRow)
    },
    async transitionInbound(userId, providerMessageId, change) {
      const query = supabase
        .from('messages')
        .update({
          delivery_status: change.to,
          delivery_error: change.errorCode ? { code: change.errorCode } : null,
          raw_payload: inboundPayload(change.requestId, change.attempt),
        })
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'in')
        .eq('delivery_status', change.from)
      const sameAttempt =
        change.expectedAttemptStartedAt === null
          ? query.is('raw_payload->>attempt_started_at', null)
          : query.eq('raw_payload->>attempt_started_at', change.expectedAttemptStartedAt)
      const scoped =
        change.expectedRequestId === undefined
          ? sameAttempt
          : sameAttempt.eq('raw_payload->>request_id', change.expectedRequestId)
      const generation =
        change.expectedInboundId === undefined ? scoped : scoped.eq('id', change.expectedInboundId)
      const { data, error } = await generation.select('id')
      if (error) throw new Error('Unable to update Flow input')
      return (data ?? []).length > 0
    },
    async completeInbound(userId, providerMessageId, expectedInboundId) {
      const query = supabase
        .from('messages')
        .update({ delivery_status: 'completed', delivery_error: null })
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'in')
      if (expectedInboundId !== undefined) {
        const { data, error } = await query.eq('id', expectedInboundId).select('id')
        if (error) throw new Error('Unable to complete Flow input')
        if ((data ?? []).length !== 1) {
          throw new MobileApiError(
            409,
            'flow_request_authority_conflict',
            'Flow request authority could not be verified',
          )
        }
        return
      }
      const { error } = await query
      if (error) throw new Error('Unable to complete Flow input')
    },
    async failInbound(userId, providerMessageId, code = 'flow_provider_failed') {
      const { error } = await supabase
        .from('messages')
        .update({ delivery_status: 'failed', delivery_error: { code } })
        .eq('user_id', userId)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'in')
      if (error) throw new Error('Unable to mark Flow input failed')
    },
  }
}
