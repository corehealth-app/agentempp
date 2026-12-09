/** Request-scoped choice of the conversation feedback presentation, set once
 * at the route boundary from the client's header. Services keep negotiating
 * "2" (same proofs, same sections path); only the renderer and the response
 * header look here. No imports, so the route runner loads nothing else. */
import { AsyncLocalStorage } from 'node:async_hooks'

const selection = new AsyncLocalStorage<'3'>()
export function runWithConversationFeedbackPresentation<T>(
  headers: Pick<Headers, 'get'>,
  run: () => T,
): T {
  return headers.get('X-Conversation-Feedback-Presentation') === '3'
    ? selection.run('3', run)
    : run()
}
export function conversationFeedbackPresentationV3Selected(): boolean {
  return selection.getStore() === '3'
}
