/** Private command edit contracts. Full SQL rows are CAS evidence, never a
 * public DTO. Parsing supplies no authentication or nutritional authority. */
import { createHash } from 'node:crypto'
import { isDeepStrictEqual } from 'node:util'
import { getLocalDateString } from '@mpp/agent'
import type { Json } from '@mpp/db'
import { z } from 'zod'
import type { PrivateConfirmedMealState } from './confirmed-meal-read'
import { conversationJournalBindingSchema } from './conversation-command-candidate-contracts'
import type { BoundConversationMealCommand } from './conversation-command-contracts'
import {
  type ConversationMealEffectReceipt,
  conversationMealCommittedAt,
  conversationMealMatchesAdmissionDay,
  parseConversationMealEffectReceipt,
} from './conversation-meal-feedback-store'
import {
  bindConversationWriterCommand,
  conversationWriterClock,
  freezeConversationWriter,
} from './conversation-meal-writer-contracts'
import { MobileApiError } from './http'

const uuid = z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/u)
const hash = z.string().regex(/^[0-9a-f]{64}$/u)
const finite = z.number().finite()
const revision = finite.int().min(0).max(2147483647)
const mealType = z.enum(['cafe', 'almoco', 'lanche', 'jantar', 'ceia', 'outro'])
const date = z.string().date()
const clock = conversationWriterClock.refine((s) => !/\.\d{10}/u.test(s))
const names = z
  .string()
  .min(1)
  .max(160)
  .refine(
    (s) =>
      s.trim().length > 0 &&
      s === s.replace(/^ +| +$/gu, '') &&
      !Array.from(s).some((character) => {
        const code = character.charCodeAt(0)
        return (code < 32 && ![9, 10, 13].includes(code)) || code === 127
      }),
  )
const item = z
  .object({
    food_name: names,
    quantity_g: finite.positive().max(9999),
    user_kcal: finite.min(0).max(20000).optional(),
    quantity_basis: z.enum(['stated', 'visual_estimate', 'portion_reference']).optional(),
    candidate_id: z
      .string()
      .regex(/^c[0-9]{1,2}-[0-9a-f]{8}$/u)
      .optional(),
  })
  .strict()
const base = {
  schema: z.literal('conversation.meal-edit.v1'),
  expected_revision: revision,
  expected_version: z.string().regex(/^v1:[0-9a-f]{64}$/u),
}
const inputSchema = z
  .discriminatedUnion('kind', [
    z
      .object({
        ...base,
        kind: z.literal('save'),
        record_id: uuid,
        items: z.array(item).min(1).max(30),
        photo_review_index: finite.int().min(0).max(29).optional(),
      })
      .strict(),
    z
      .object({ ...base, kind: z.literal('placement'), local_date: date, meal_type: mealType })
      .strict(),
    z.object({ ...base, kind: z.literal('undo_placement'), target_operation_id: uuid }).strict(),
    // C3: one food leaves the linked meal; its undo returns the exact row.
    z.object({ ...base, kind: z.literal('remove'), record_id: uuid }).strict(),
    z.object({ ...base, kind: z.literal('undo_remove'), target_operation_id: uuid }).strict(),
    z.object({ ...base, kind: z.literal('undo_save'), target_operation_id: uuid }).strict(),
    // C4 (10/12): "Era correção" of "Adiciono ou corrijo?" removes the earlier
    // registration after the five minutes; the database keeps every other guard.
    z
      .object({
        ...base,
        kind: z.literal('undo_registration'),
        reason: z.literal('add_or_correct').optional(),
      })
      .strict(),
  ])
  .refine((input) => {
    if (input.kind !== 'save' || input.photo_review_index === undefined) return true
    const answer = input.items[0]
    return (
      input.items.length === 1 &&
      answer !== undefined &&
      (answer.quantity_basis === 'stated' || answer.quantity_basis === 'visual_estimate') &&
      answer.user_kcal === undefined &&
      answer.candidate_id === undefined
    )
  })
export type ConversationMealEditInput = z.infer<typeof inputSchema>
export interface ConversationMealEditBinding {
  readonly ownerId: string
  readonly commandId: string
  readonly inputHash: string
  readonly epoch: string
  readonly originalCommand?: BoundConversationMealCommand
}
export interface BoundConversationMealEdit {
  readonly binding: ConversationMealEditBinding
  readonly operationId: string
  readonly input: ConversationMealEditInput
  readonly inputHash: string
}
// Keep the actual registry protocol. A clarification is never a v1 report.
// Defined here to avoid a cycle through the continuation's canonical-input reader.
const editChildBindingSchema = conversationJournalBindingSchema.extend({
  command_protocol: z.literal('conversation.clarification.v1'),
  kind: z.literal('meal.clarify'),
})
const editServerBindingSchema = z.union([conversationJournalBindingSchema, editChildBindingSchema])
export type ConversationMealEditServerBinding = Readonly<z.infer<typeof editServerBindingSchema>>

export function conversationMealEditUnavailable(): never {
  throw new MobileApiError(
    503,
    'conversation_meal_edit_unavailable',
    'Meal edit state is unavailable',
  )
}
/** Preserve all private JSON, including reserved object keys. Never silently
 * strip undefined/functions or normalize SQL timestamp precision. */
export function detachConversationMealEditJson(raw: unknown): Json {
  const seen = new Set<object>()
  const check = (v: unknown, depth: number): void => {
    if (depth > 64) conversationMealEditUnavailable()
    if (v === null || typeof v === 'boolean') return
    if (typeof v === 'string') {
      for (let i = 0; i < v.length; i++) {
        const c = v.charCodeAt(i)
        if (c === 0) conversationMealEditUnavailable()
        if (c >= 0xd800 && c <= 0xdbff) {
          const next = v.charCodeAt(++i)
          if (!(next >= 0xdc00 && next <= 0xdfff)) conversationMealEditUnavailable()
        } else if (c >= 0xdc00 && c <= 0xdfff) conversationMealEditUnavailable()
      }
      return
    }
    if (typeof v === 'number' && Number.isFinite(v)) return
    if (typeof v !== 'object' || !v || seen.has(v)) conversationMealEditUnavailable()
    if (
      !Array.isArray(v) &&
      Object.getPrototypeOf(v) !== Object.prototype &&
      Object.getPrototypeOf(v) !== null
    )
      conversationMealEditUnavailable()
    seen.add(v)
    const keys = Reflect.ownKeys(v)
    for (const k of keys) {
      if (Array.isArray(v) && k === 'length') continue
      if (typeof k !== 'string') conversationMealEditUnavailable()
      if (Array.isArray(v) && (!/^(0|[1-9][0-9]*)$/u.test(k) || Number(k) >= v.length))
        conversationMealEditUnavailable()
      const descriptor = Object.getOwnPropertyDescriptor(v, k)
      if (!descriptor?.enumerable || !('value' in descriptor)) conversationMealEditUnavailable()
      check(k, depth + 1)
      check(descriptor.value, depth + 1)
    }
    if (Array.isArray(v) && keys.length !== v.length + 1) conversationMealEditUnavailable()
    seen.delete(v)
  }
  check(raw, 0)
  if (Buffer.byteLength(JSON.stringify(raw), 'utf8') > 1048576)
    return conversationMealEditUnavailable()
  return freezeConversationWriter(structuredClone(raw)) as Json
}
function exact<T>(schema: z.ZodType<T>, raw: unknown): T {
  const copy = detachConversationMealEditJson(raw),
    value = schema.parse(copy)
  if (!isDeepStrictEqual(value, copy)) return conversationMealEditUnavailable()
  return freezeConversationWriter(value)
}
export function bindConversationMealEditIdentity(
  raw: ConversationMealEditBinding,
): ConversationMealEditBinding {
  const s = z
    .object({
      ownerId: uuid,
      commandId: uuid,
      inputHash: hash,
      epoch: uuid,
      originalCommand: z.unknown().optional(),
    })
    .strict()
  const b = exact(s, raw)
  if (b.originalCommand !== undefined) {
    const c = bindConversationWriterCommand(b.originalCommand as BoundConversationMealCommand)
    if (c.ownerId !== b.ownerId || c.commandId !== b.commandId || c.inputHash !== b.inputHash)
      return conversationMealEditUnavailable()
    return freezeConversationWriter({ ...b, originalCommand: c })
  }
  return b as ConversationMealEditBinding
}
export function parseConversationMealEditInput(raw: unknown): ConversationMealEditInput {
  return exact(inputSchema, raw)
}
/** SQL canonical(jsonb) uses decimal scalar text. Expand the exact digits
 * JSON sends, without rounding the number or changing the submitted intent.
 * For already qualified closed JSON only; this is not an input parser.
 * Operation DTO keys are ASCII, matching the SQL C-collation ordering. */
export function conversationOperationCanonicalJson(value: unknown): string {
  if (typeof value === 'number') {
    const serialized = JSON.stringify(value)
    const exponent = /^(-?)([0-9]+)(?:\.([0-9]+))?e([+-]?[0-9]+)$/u.exec(serialized)
    if (!exponent) return serialized
    const [, sign, whole, fraction = '', power] = exponent
    const digits = whole + fraction
    const position = whole.length + Number(power)
    if (position <= 0) return `${sign}0.${'0'.repeat(-position)}${digits}`
    if (position >= digits.length) return sign + digits + '0'.repeat(position - digits.length)
    return `${sign}${digits.slice(0, position)}.${digits.slice(position)}`
  }
  if (value === null || typeof value !== 'object') return JSON.stringify(value)
  if (Array.isArray(value)) return `[${value.map(conversationOperationCanonicalJson).join(',')}]`
  return `{${Object.keys(value)
    .sort()
    .map(
      (key) =>
        `${JSON.stringify(key)}:${conversationOperationCanonicalJson((value as Record<string, unknown>)[key])}`,
    )
    .join(',')}}`
}
export function bindConversationMealEdit(raw: {
  binding: ConversationMealEditBinding
  operationId: string
  input: unknown
}): BoundConversationMealEdit {
  const binding = bindConversationMealEditIdentity(raw.binding),
    operationId = uuid.parse(raw.operationId),
    input = parseConversationMealEditInput(raw.input)
  return freezeConversationWriter({
    binding,
    operationId,
    input,
    inputHash: createHash('sha256').update(conversationOperationCanonicalJson(input)).digest('hex'),
  })
}
export function parseConversationMealEditServerBinding(
  raw: unknown,
  expected: ConversationMealEditBinding,
): ConversationMealEditServerBinding {
  const actual = exact(editServerBindingSchema, raw)
  clock.parse(actual.admitted_at)
  if (
    actual.owner_id !== expected.ownerId ||
    actual.command_id !== expected.commandId ||
    actual.input_hash !== expected.inputHash ||
    actual.epoch !== expected.epoch
  )
    return conversationMealEditUnavailable()
  return actual
}

const originalSchema = z
  .object({
    schema: z.literal('conversation.meal-effect.v1'),
    owner_id: uuid,
    command_id: uuid,
    input_hash: hash,
    registration_id: uuid,
    provider_key: z.string(),
    meal_type: mealType,
    local_date: date,
    timezone: z.string().min(1),
    consumed_at: clock,
    log_ids: z.array(uuid).min(1).max(30),
    effect_version: z.string().regex(/^cmeal1:[0-9a-f]{64}$/u),
  })
  .strict()
const linkedOriginalSchema = originalSchema.extend({
  schema: z.literal('conversation.meal-continuation-effect.v1'),
  parent_command_id: uuid,
  parent_input_hash: hash,
  parent_decision_hash: hash,
  epoch: uuid,
})
const earlierOriginalSchema = originalSchema.extend({
  schema: z.literal('conversation.meal-effect.v2'),
  committed_at: clock,
})
const earlierLinkedOriginalSchema = linkedOriginalSchema.extend({
  schema: z.literal('conversation.meal-continuation-effect.v2'),
  committed_at: clock,
})
export type ConversationMealEditOriginalEffect =
  | ConversationMealEffectReceipt
  | Readonly<z.infer<typeof linkedOriginalSchema | typeof earlierLinkedOriginalSchema>>
function originalReceipt(
  raw: unknown,
  b: ConversationMealEditBinding,
): ConversationMealEditOriginalEffect {
  if (b.originalCommand) return parseConversationMealEffectReceipt(raw, b.originalCommand)
  const v = exact(
    z.discriminatedUnion('schema', [
      originalSchema,
      earlierOriginalSchema,
      linkedOriginalSchema,
      earlierLinkedOriginalSchema,
    ]),
    raw,
  )
  const linked = 'parent_command_id' in v
  if (
    v.owner_id !== b.ownerId ||
    v.command_id !== b.commandId ||
    v.input_hash !== b.inputHash ||
    (linked && (v.epoch !== b.epoch || v.parent_command_id === b.commandId)) ||
    v.provider_key !==
      (linked
        ? `conversation.clarification/${b.ownerId}/${v.parent_command_id}`
        : `conversation.meal/${b.ownerId}/${b.commandId}`) ||
    new Set(v.log_ids).size !== v.log_ids.length ||
    getLocalDateString(v.timezone, new Date(v.consumed_at)) !== v.local_date ||
    ('committed_at' in v &&
      getLocalDateString(v.timezone, new Date(v.committed_at)) <= v.local_date)
  )
    return conversationMealEditUnavailable()
  return v
}
const contextSchema = z
  .object({
    id: uuid,
    auth_user_id: uuid.nullable(),
    country: z.string().nullable(),
    country_confirmed: z.boolean(),
    timezone: z.string().nullable(),
    status: z.string(),
    wpp: z.string().nullable(),
    updated_at: clock,
  })
  .strict()
const snapshotSchema = z
  .object({
    id: uuid,
    user_id: uuid,
    date,
    calories_consumed: finite.int(),
    calories_target: finite.int().nullable(),
    protein_g: finite,
    carbs_g: finite,
    fat_g: finite,
    protein_target: finite.nullable(),
    daily_balance: finite.nullable(),
    day_closed: z.boolean(),
    day_status: z.string(),
    closed_at: clock.nullable(),
    created_at: clock,
    updated_at: clock,
    current_protocol: z.enum(['recomposicao', 'ganho_massa', 'manutencao']).nullable(),
    deficit_accumulated: finite,
    exercise_calories: finite,
    gap_reminder_sent_at: clock.nullable(),
    sleep_hours: finite.nullable(),
    steps: finite.nullable(),
    training_done: z.boolean(),
    water_consumed_ml: finite,
    xp_earned: finite,
  })
  .passthrough()
const logSchema = z
  .object({
    id: uuid,
    user_id: uuid,
    snapshot_id: uuid.nullable(),
    food_name: z.string(),
    quantity_g: finite.nullable(),
    kcal: finite.nullable(),
    protein_g: finite.nullable(),
    carbs_g: finite.nullable(),
    fat_g: finite.nullable(),
    confidence: finite.nullable(),
    food_db_id: finite.int().nullable(),
    consumed_at: clock,
    created_at: clock,
    meal_type: mealType.nullable(),
    image_url: z.string().nullable(),
    raw_message_id: uuid.nullable(),
    raw_provider_message_id: z.string().nullable(),
    source: z.string().nullable(),
  })
  .passthrough()
const stateSchema = z
  .object({
    context: contextSchema,
    snapshot: snapshotSchema,
    items: z.array(logSchema).min(1).max(30),
  })
  .strict()
export function parseConversationMealEditCurrentState(
  raw: unknown,
  binding: ConversationMealEditBinding,
  /** Actual frozen effect from the qualified private state read, never HTTP input. */
  origin?: unknown,
): PrivateConfirmedMealState {
  const b = bindConversationMealEditIdentity(binding),
    copy = detachConversationMealEditJson(raw)
  const provider =
    origin === undefined
      ? `conversation.meal/${b.ownerId}/${b.commandId}`
      : originalReceipt(origin, b).provider_key
  // Validate known columns, return the ORIGINAL detached JSON. Row additions
  // must participate in SQL CAS even when this app version does not know them.
  const v = stateSchema.parse(copy)
  if (
    v.context.id !== b.ownerId ||
    v.context.status !== 'active' ||
    v.snapshot.user_id !== b.ownerId ||
    new Set(v.items.map((x) => x.id)).size !== v.items.length ||
    v.items.some(
      (x, i) =>
        x.user_id !== b.ownerId ||
        x.snapshot_id !== v.snapshot.id ||
        x.raw_provider_message_id !== provider ||
        (i > 0 && x.id <= v.items[i - 1].id),
    )
  )
    return conversationMealEditUnavailable()
  return copy as unknown as PrivateConfirmedMealState
}

const ids = z
  .array(uuid)
  .max(30)
  .refine((v) => new Set(v).size === v.length)
const receiptSchema = z
  .object({
    schema: z.literal('conversation.meal-edit-effect.v1'),
    owner_id: uuid,
    command_id: uuid,
    operation_id: uuid,
    input_hash: hash,
    kind: z.enum([
      'saved',
      'save_undone',
      'registration_undone',
      'placement_saved',
      'placement_undone',
      'item_removed',
      'item_remove_undone',
    ]),
    revision: revision.refine((n) => n > 0),
    applied_at: clock,
    undo_expires_at: clock.nullable(),
    target_operation_id: uuid.nullable(),
    removed_item_ids: ids,
    new_item_ids: ids,
    next_record_id: uuid.nullable(),
    snapshot: z
      .object({
        id: uuid,
        date,
        calories_consumed: finite.int().nonnegative(),
        protein_g: finite.nonnegative(),
        carbs_g: finite.nonnegative(),
        fat_g: finite.nonnegative(),
        daily_balance: finite.nullable(),
      })
      .strict(),
  })
  .strict()
export type ConversationMealEditReceipt = Readonly<z.infer<typeof receiptSchema>>
function instant(raw: string): bigint {
  clock.parse(raw)
  const match = /\.(\d+)(?:Z|[+-]\d{2}:\d{2})$/u.exec(raw)
  return (
    BigInt(Math.floor(Date.parse(raw) / 1000)) * 1000000000n +
    BigInt((match?.[1] ?? '').padEnd(9, '0'))
  )
}
function receipt(raw: unknown, b: ConversationMealEditBinding): ConversationMealEditReceipt {
  const v = exact(receiptSchema, raw)
  if (
    v.owner_id !== b.ownerId ||
    v.command_id !== b.commandId ||
    v.new_item_ids.some((id) => v.removed_item_ids.includes(id))
  )
    return conversationMealEditUnavailable()
  const placement = v.kind === 'placement_saved' || v.kind === 'placement_undone'
  if (placement) {
    if (v.removed_item_ids.length || v.new_item_ids.length || v.next_record_id !== null)
      return conversationMealEditUnavailable()
    if (v.kind === 'placement_saved') {
      if (
        v.target_operation_id !== null ||
        v.undo_expires_at === null ||
        instant(v.undo_expires_at) - instant(v.applied_at) !== 300000000000n
      )
        return conversationMealEditUnavailable()
    } else if (
      v.revision < 2 ||
      v.undo_expires_at !== null ||
      v.target_operation_id === null ||
      v.target_operation_id === v.operation_id
    )
      return conversationMealEditUnavailable()
    return v
  }
  if (v.kind === 'item_removed') {
    if (
      v.removed_item_ids.length !== 1 ||
      v.new_item_ids.length !== 0 ||
      v.next_record_id !== null ||
      v.target_operation_id !== null ||
      v.undo_expires_at === null ||
      instant(v.undo_expires_at) - instant(v.applied_at) !== 300000000000n
    )
      return conversationMealEditUnavailable()
    return v
  }
  if (v.kind === 'item_remove_undone') {
    if (
      v.removed_item_ids.length !== 0 ||
      v.new_item_ids.length !== 1 ||
      v.next_record_id !== v.new_item_ids[0] ||
      v.revision < 2 ||
      v.undo_expires_at !== null ||
      v.target_operation_id === null ||
      v.target_operation_id === v.operation_id
    )
      return conversationMealEditUnavailable()
    return v
  }
  if (!v.removed_item_ids.length) return conversationMealEditUnavailable()
  if (v.kind === 'saved') {
    if (
      v.removed_item_ids.length !== 1 ||
      v.new_item_ids.length < 1 ||
      v.next_record_id !== v.new_item_ids[0] ||
      v.target_operation_id !== null ||
      v.undo_expires_at === null ||
      instant(v.undo_expires_at) - instant(v.applied_at) !== 300000000000n
    )
      return conversationMealEditUnavailable()
  } else {
    if (v.undo_expires_at !== null) return conversationMealEditUnavailable()
    if (
      v.kind === 'save_undone' &&
      (v.revision < 2 ||
        v.target_operation_id === null ||
        v.target_operation_id === v.operation_id ||
        v.new_item_ids.length !== 1 ||
        v.next_record_id !== v.new_item_ids[0])
    )
      return conversationMealEditUnavailable()
    if (
      v.kind === 'registration_undone' &&
      (v.revision !== 1 ||
        v.target_operation_id !== null ||
        v.new_item_ids.length !== 0 ||
        v.next_record_id !== null)
    )
      return conversationMealEditUnavailable()
  }
  return v
}
/** A qualified immutable journal row has no operation input body. Preserve
 * receipt invariants and actual original binding without inventing that body. */
export function parseConversationMealEditHistoricalReceipt(
  raw: unknown,
  binding: unknown,
): ConversationMealEditReceipt {
  try {
    const actual = exact(editServerBindingSchema, binding)
    clock.parse(actual.admitted_at)
    const value = receipt(raw, {
      ownerId: actual.owner_id,
      commandId: actual.command_id,
      inputHash: actual.input_hash,
      epoch: actual.epoch,
    })
    if (instant(value.applied_at) < instant(actual.admitted_at))
      return conversationMealEditUnavailable()
    return value
  } catch {
    return conversationMealEditUnavailable()
  }
}
export function parseConversationMealEditReceipt(
  raw: unknown,
  operation: BoundConversationMealEdit,
): ConversationMealEditReceipt {
  const op = bindConversationMealEdit(operation)
  if (operation.inputHash !== op.inputHash) return conversationMealEditUnavailable()
  const v = receipt(raw, op.binding),
    kind = {
      save: 'saved',
      undo_save: 'save_undone',
      undo_registration: 'registration_undone',
      placement: 'placement_saved',
      undo_placement: 'placement_undone',
      remove: 'item_removed',
      undo_remove: 'item_remove_undone',
    }[op.input.kind]
  if (
    v.operation_id !== op.operationId ||
    v.input_hash !== op.inputHash ||
    v.kind !== kind ||
    v.revision !== op.input.expected_revision + 1 ||
    (op.input.kind === 'save' &&
      (v.removed_item_ids.length !== 1 || v.removed_item_ids[0] !== op.input.record_id)) ||
    (op.input.kind === 'remove' &&
      (v.removed_item_ids.length !== 1 || v.removed_item_ids[0] !== op.input.record_id)) ||
    ((op.input.kind === 'undo_save' ||
      op.input.kind === 'undo_placement' ||
      op.input.kind === 'undo_remove') &&
      v.target_operation_id !== op.input.target_operation_id) ||
    (op.input.kind === 'placement' && v.snapshot.date !== op.input.local_date)
  )
    return conversationMealEditUnavailable()
  return v
}

export interface ConversationMealEditState {
  readonly action: 'available'
  readonly binding: ConversationMealEditServerBinding
  readonly originalReceipt: ConversationMealEditOriginalEffect
  readonly revision: number
  readonly currentState: PrivateConfirmedMealState | null
  readonly lineageCompatible: boolean
  readonly lastOperation: ConversationMealEditReceipt | null
  readonly registrationUndoExpiresAt: string
  readonly observedAt: string
}
const readStateSchema = z
  .object({
    action: z.literal('available'),
    command: editServerBindingSchema,
    original_receipt: z.unknown(),
    revision,
    current_state: z.unknown().nullable(),
    lineage_compatible: z.boolean(),
    last_operation: z.unknown().nullable(),
    registration_undo_expires_at: clock,
    observed_at: clock,
  })
  .strict()
export function parseConversationMealEditState(
  raw: unknown,
  expected: ConversationMealEditBinding,
): ConversationMealEditState {
  const b = bindConversationMealEditIdentity(expected),
    v = exact(readStateSchema, raw),
    binding = parseConversationMealEditServerBinding(v.command, b)
  const original = originalReceipt(v.original_receipt, b),
    current =
      v.current_state === null
        ? null
        : parseConversationMealEditCurrentState(v.current_state, b, original)
  const last = v.last_operation === null ? null : receipt(v.last_operation, b)
  const committedAt = conversationMealCommittedAt(original)
  const linked = 'parent_command_id' in original
  if (
    (binding.command_protocol === 'conversation.clarification.v1') !== linked ||
    (linked &&
      (instant(original.consumed_at) < instant(binding.admitted_at) ||
        instant(v.registration_undo_expires_at) - instant(original.consumed_at) !==
          300000000000n)) ||
    (v.revision === 0) !== (last === null) ||
    (last !== null &&
      (last.revision !== v.revision || instant(last.applied_at) > instant(v.observed_at))) ||
    instant(binding.admitted_at) > instant(v.observed_at) ||
    instant(committedAt) > instant(v.observed_at) ||
    ('committed_at' in original &&
      (instant(committedAt) < instant(binding.admitted_at) ||
        !conversationMealMatchesAdmissionDay(original, binding.admitted_at))) ||
    (current !== null &&
      (current.snapshot.date !== (last?.snapshot.date ?? original.local_date) ||
        (last !== null && current.snapshot.id !== last.snapshot.id)))
  )
    return conversationMealEditUnavailable()
  return freezeConversationWriter({
    action: 'available',
    binding,
    originalReceipt: original,
    revision: v.revision,
    currentState: current,
    lineageCompatible: v.lineage_compatible,
    lastOperation: last,
    registrationUndoExpiresAt: v.registration_undo_expires_at,
    observedAt: v.observed_at,
  })
}
