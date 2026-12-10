/** W10 in the public journal: which message each split workout came from.
 * A text message that named several activities ("fiz 40 min de musculação e
 * 18 min de bike") became one workout command per activity. The journal shows
 * the message with activity 0 and every other activity as its own 'workout'
 * entry, possibly on another page. A client that asks for it receives, on both
 * kinds of entry, `activity_group: {intake_id, index, count}` so it can draw
 * one patient bubble. Only technical ids and positions; no new patient data.
 * Without the request header the page is byte-identical to before.
 * Design: docs/mobile/conversation-workout-multiple-activities.md. */
import { z } from 'zod'
import { conversationIntakeActivityChildId } from './conversation-intake-contracts'
import { CONVERSATION_WORKOUT_ACTIVITIES_HEADER } from './conversation-workout-activities-selection'
import { workoutSnapshot, workoutUUID } from './conversation-workout-contracts'

/** The same capability header the app sends to create a split message. */
export const CONVERSATION_JOURNAL_ACTIVITIES_HEADER = CONVERSATION_WORKOUT_ACTIVITIES_HEADER
export const CONVERSATION_JOURNAL_ACTIVITY_ORIGINS_RPC =
  'read_conversation_journal_activity_origins_v1'

/** Header only, no server key: grouping already split messages is read-only
 * and must keep working after the split key is turned off. */
export function conversationJournalActivitiesRequested(headers: Pick<Headers, 'get'>): boolean {
  return headers.get(CONVERSATION_JOURNAL_ACTIVITIES_HEADER) === '1'
}

export interface ConversationJournalActivityGroup {
  /** The message (intake) the workout came from. */
  readonly intake_id: string
  /** 0 is the message's own entry; 1..count-1 are the extra workout entries. */
  readonly index: number
  readonly count: number
}

const part = z
  .object({
    command_id: workoutUUID,
    intake_id: workoutUUID,
    primary_command_id: workoutUUID,
    index: z.number().int().min(0).max(3),
    count: z.number().int().min(2).max(4),
  })
  .strict()
  .refine((p) => p.index < p.count)
const available = z
  .object({
    action: z.literal('available'),
    schema: z.literal('conversation.journal-activity-origins.v1'),
    owner_id: workoutUUID,
    epoch: workoutUUID,
    origins: z.array(part).min(1).max(25),
  })
  .strict()
const refused = z.object({ action: z.enum(['absent', 'stale_epoch', 'event_conflict']) }).strict()

export interface ConversationJournalActivityOrigin {
  readonly group: ConversationJournalActivityGroup
  /** The message's reserved child (activity 0); never published. */
  readonly primaryCommandId: string
}
export type ConversationJournalActivityOrigins =
  | Readonly<{
      action: 'available'
      origins: ReadonlyMap<string, ConversationJournalActivityOrigin>
    }>
  | Readonly<{ action: 'absent' | 'stale_epoch' | 'event_conflict' }>

/** Strict reader of the RPC answer: exactly one origin per asked command, in
 * the asked order, for this owner and epoch. Each command id must also be the
 * one the seal derives from (owner, message, primary, index), so the answer
 * cannot point an extra at another message even when that message is on
 * another page. Anything else throws. */
export function parseConversationJournalActivityOrigins(
  raw: unknown,
  expected: Readonly<{ ownerId: string; epoch: string; commandIds: readonly string[] }>,
): ConversationJournalActivityOrigins {
  const copy = workoutSnapshot(raw),
    refusal = refused.safeParse(copy)
  if (refusal.success) return workoutSnapshot(refusal.data)
  const value = available.parse(copy)
  if (
    value.owner_id !== expected.ownerId ||
    value.epoch !== expected.epoch ||
    value.origins.length !== expected.commandIds.length ||
    value.origins.some(
      (o, i) =>
        o.command_id !== expected.commandIds[i] ||
        o.command_id !==
          (o.index === 0
            ? o.primary_command_id
            : conversationIntakeActivityChildId(
                expected.ownerId,
                o.intake_id,
                o.primary_command_id,
                o.index,
              )),
    )
  )
    throw new Error('conversation_journal_activity_origins_mismatch')
  return {
    action: 'available',
    origins: new Map(
      value.origins.map((o) => [
        o.command_id,
        workoutSnapshot({
          group: { intake_id: o.intake_id, index: o.index, count: o.count },
          primaryCommandId: o.primary_command_id,
        }),
      ]),
    ),
  }
}
