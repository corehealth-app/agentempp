/** GET /api/mobile/v1/conversation/daily-opening (C5). Off by default: with
 * the flag off it answers `{ daily_opening: null }` and reads nothing. */
import {
  type ConversationDailyOpeningPorts,
  conversationDailyOpeningEnabled,
  createConversationDailyOpeningService,
  createSupabaseConversationDailyOpeningPorts,
} from './conversation-daily-opening-service'
import { closeOpenDaysOnRequest } from './day-close-on-request'
import { MobileApiError, mobileSuccess } from './http'
import { createMobileRoute, type MobileRouteContext, type MobileRouteRuntime } from './route'

export function createConversationDailyOpeningRoute(
  options: {
    readonly runtime?: MobileRouteRuntime
    readonly ports?: (
      db: Parameters<typeof createSupabaseConversationDailyOpeningPorts>[0],
    ) => ConversationDailyOpeningPorts
    readonly env?: Readonly<Record<string, string | undefined>>
    readonly clock?: () => Date
    /** The on-request close of GET /today (§3a); off unless the test environment turns it on. */
    readonly closeDays?: (context: MobileRouteContext) => Promise<void>
  } = {},
) {
  const handler = async (context: MobileRouteContext) => {
    const { auth, requestId, supabase } = context
    const headers = { 'Cache-Control': 'no-store' }
    if (!conversationDailyOpeningEnabled(options.env ?? process.env))
      return mobileSuccess({ daily_opening: null }, requestId, 200, headers)
    const ports = (options.ports ?? createSupabaseConversationDailyOpeningPorts)(supabase)
    // Close yesterday first, as GET /today does, so the opening reads the
    // closed day and the credited block (review HIGH 1). It logs and goes on.
    await (options.closeDays ?? closeOpenDaysOnRequest)(context)
    let opening: Awaited<
      ReturnType<ReturnType<typeof createConversationDailyOpeningService>['read']>
    >
    try {
      opening = await createConversationDailyOpeningService(ports, options.clock).read(
        auth,
        requestId,
      )
    } catch (error) {
      if (error instanceof MobileApiError) throw error
      // The opening is optional: a failed read never blocks the conversation.
      console.error('[mobile-api] daily_opening_unavailable', { request_id: requestId })
      opening = null
    }
    return mobileSuccess({ daily_opening: opening }, requestId, 200, headers)
  }
  return options.runtime ? createMobileRoute(handler, options.runtime) : createMobileRoute(handler)
}
