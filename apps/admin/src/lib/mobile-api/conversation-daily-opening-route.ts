/** GET /api/mobile/v1/conversation/daily-opening (C5). Off by default: with
 * the flag off it answers `{ daily_opening: null }` and reads nothing. */
import { closedErrorCodes } from './closed-error-codes'
import {
  type ConversationDailyOpeningPorts,
  conversationDailyOpeningEnabled,
  createConversationDailyOpeningService,
  createSupabaseConversationDailyOpeningPorts,
} from './conversation-daily-opening-service'
import {
  applyClinicalDayEffects,
  type ClinicalHttpDependencies,
} from './current-clinical-read-http'
import { createCurrentClinicalRuntimeReadDependencies } from './current-clinical-read-runtime'
import {
  type CurrentClinicalRuntimeSelection,
  currentClinicalRuntimeSelection,
} from './current-clinical-runtime-switch'
import { closeOpenDaysOnRequest } from './day-close-on-request'
import { MobileApiError, mobileSuccess } from './http'
import {
  createMobileRoute,
  type MobileRouteContext,
  type MobileRouteRuntime,
  safeUnexpectedErrorName,
} from './route'

/** The same admission, daily target and clinical close as GET /today, in the
 * same order, so whichever of the two arrives first leaves the closing proof
 * (`private.mobile_clinical_closed_day_evidence`). The opening is optional:
 * a refusal (busy, changed, unavailable) is logged and the conversation goes
 * on. It never falls back to the original closer, which writes no proof. */
async function closeClinicalDays(context: MobileRouteContext, clinical: ClinicalHttpDependencies) {
  try {
    const { auth, supabase } = context
    // An internal representation, never published: the opening applies its own
    // visibility, so an account on hold still closes its recorded days.
    const url = new URL(context.request.url)
    url.search = '?clinical_policy=current_clinical_v1'
    const admission = await clinical.createReadModel(supabase).preflight(auth, url.href, 'today')
    const scope = Object.freeze({ auth, supabase, url: url.href, admission })
    await applyClinicalDayEffects(clinical, scope)
  } catch (error) {
    console.error('[mobile-api] daily_opening_close_failed', {
      request_id: context.requestId,
      scope: 'mobile_api_v1',
      error_name: safeUnexpectedErrorName(error),
      ...closedErrorCodes(error),
    })
  }
}

export function createConversationDailyOpeningRoute(
  options: {
    readonly runtime?: MobileRouteRuntime
    readonly ports?: (
      db: Parameters<typeof createSupabaseConversationDailyOpeningPorts>[0],
    ) => ConversationDailyOpeningPorts
    readonly env?: Readonly<Record<string, string | undefined>>
    readonly clock?: () => Date
    /** The original on-request close (§3a), outside the clinical mode; off
     * unless the test environment turns it on. */
    readonly closeDays?: (context: MobileRouteContext) => Promise<void>
    /** The decision GET /today takes: the clinical close, the original one, or none. */
    readonly selection?: () => CurrentClinicalRuntimeSelection
    readonly clinical?: () => ClinicalHttpDependencies
  } = {},
) {
  const closeDays = async (context: MobileRouteContext) => {
    const { mode } = (options.selection ?? currentClinicalRuntimeSelection)()
    if (mode === 'current')
      return closeClinicalDays(
        context,
        (options.clinical ?? createCurrentClinicalRuntimeReadDependencies)(),
      )
    // A bad clinical target closes nothing, as in GET /today (503 there).
    if (mode === 'legacy') return (options.closeDays ?? closeOpenDaysOnRequest)(context)
  }
  const handler = async (context: MobileRouteContext) => {
    const { auth, requestId, supabase } = context
    const headers = { 'Cache-Control': 'no-store' }
    if (!conversationDailyOpeningEnabled(options.env ?? process.env))
      return mobileSuccess({ daily_opening: null }, requestId, 200, headers)
    const ports = (options.ports ?? createSupabaseConversationDailyOpeningPorts)(supabase)
    // Close yesterday first, as GET /today does, so the opening reads the
    // closed day and the credited block (review HIGH 1). It logs and goes on.
    await closeDays(context)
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
