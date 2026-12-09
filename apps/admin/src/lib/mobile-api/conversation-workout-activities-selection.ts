/** W10: request-scoped choice, set once at the route boundary, of admitting a
 * text message so that the seal may split it into several workout commands
 * (docs/mobile/conversation-workout-multiple-activities.md). Needs both the
 * client header and the server key; otherwise every admission is the old one.
 * No imports beyond node, so the route runner loads nothing else. */
import { AsyncLocalStorage } from 'node:async_hooks'

export const CONVERSATION_WORKOUT_ACTIVITIES_HEADER = 'X-Conversation-Workout-Activities'
export const CONVERSATION_WORKOUT_ACTIVITIES_ENV = 'MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED'

type Selection = { readonly admit: boolean }
const selection = new AsyncLocalStorage<Selection>()
/** The header says the client reads several results; the server key says new
 * messages may be split. Turning the key off stops new splits only: messages
 * already split stay readable by every client that sends the header. */
export function runWithConversationWorkoutActivities<T>(
  headers: Pick<Headers, 'get'>,
  run: () => T,
  env: Record<string, string | undefined> = process.env,
): T {
  return headers.get(CONVERSATION_WORKOUT_ACTIVITIES_HEADER) === '1'
    ? selection.run({ admit: env[CONVERSATION_WORKOUT_ACTIVITIES_ENV] === 'true' }, run)
    : run()
}
/** The client reads conversation.intake-result.v3. */
export function conversationWorkoutActivitiesSelected(): boolean {
  return selection.getStore() !== undefined
}
/** New text messages of this request may be admitted for splitting. */
export function conversationWorkoutActivitiesAdmitted(): boolean {
  return selection.getStore()?.admit === true
}
/** The admission RPC for this request: only a text intake of a client that
 * asked (and a server that allows it) is marked for several activities. */
export function conversationIntakeAdmissionName(
  name: string,
  input: { readonly source?: { readonly channel?: unknown } } | undefined,
): string {
  return name === 'admit_conversation_intake' &&
    input?.source?.channel === 'text' &&
    conversationWorkoutActivitiesAdmitted()
    ? 'admit_conversation_intake_activities'
    : name
}
