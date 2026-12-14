/** "Flow mais rápido" (09/12/2026): server keys, all OFF by default. Each key
 * only changes timing; with every key off the server behaves byte for byte as
 * before. Only trusted server configuration reads them; no request header or
 * body can turn one on. See docs/mobile/flow-fluidez-servidor.md. */
export const FLOW_FAST_KEYS = Object.freeze({
  /** Food catalog search (`search_food_trgm`) without the scope fences. */
  catalogRead: 'MOBILE_FLOW_FAST_CATALOG_READ',
  /** The second mapping check of an observation overlaps the clinical read. */
  parallelRecheck: 'MOBILE_FLOW_FAST_PARALLEL_RECHECK',
  /** Photo/audio: the processing response waits up to ~10 s for the reading,
   * so the app usually skips its status polling. */
  mediaProcessWait: 'MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT',
  /** A fresh "after" observation may serve as the next "before" for 200 ms. */
  scopeReuse: 'MOBILE_FLOW_FAST_SCOPE_REUSE',
  /** Admin, patient and clinical state in one SQL call
   * (`observe_conversation_scope_v1`); the token stays with Auth. */
  scopeSingleTrip: 'MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP',
  /** One token check per observation instead of two: the first is dropped and
   * the one after the SQL call stays. Only works with scopeSingleTrip. */
  scopeSingleToken: 'MOBILE_FLOW_FAST_SCOPE_SINGLE_TOKEN',
  /** An obvious text meal ("comi 2 ovos e pão") skips the routing model. */
  textMealRoute: 'MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE',
  /** scopeReuse also inside the meal receipt and its card: a fresh check that
   * just ended serves the next "before" there too. Only with scopeReuse and
   * scopeSingleTrip. */
  scopeReuseFeedback: 'MOBILE_FLOW_FAST_SCOPE_REUSE_FEEDBACK',
  /** The reply does not wait for the model comment: the comment is written
   * right after the reply and the app reads it when it is ready. */
  educationAfterReply: 'MOBILE_FLOW_FAST_EDUCATION_AFTER_REPLY',
})
export type FlowFastKey = keyof typeof FLOW_FAST_KEYS

export function flowFastKeyEnabled(
  key: FlowFastKey,
  env: Readonly<Record<string, string | undefined>> = process.env,
): boolean {
  return env[FLOW_FAST_KEYS[key]] === 'true'
}

/** Names of the keys that are on, for the timing profile only. */
export function enabledFlowFastKeys(
  env: Readonly<Record<string, string | undefined>> = process.env,
): FlowFastKey[] {
  return (Object.keys(FLOW_FAST_KEYS) as FlowFastKey[]).filter((key) =>
    flowFastKeyEnabled(key, env),
  )
}

/** How long a fresh "after" observation may serve as the next "before". */
export const FLOW_FAST_SCOPE_REUSE_WINDOW_MS = 200
