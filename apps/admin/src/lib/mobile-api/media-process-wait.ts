import { privateMediaAssetV2Schema } from '@mpp/core/conversation-media'
import { flowFastKeyEnabled } from './flow-fast-keys'
import type { MobileRouteContext } from './route'
import { createSupabasePrivateConversationMedia } from './supabase-private-conversation-media'
import { versionedOwnedMediaResponse } from './versioned-media-owned-response'

/** MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT: how long the accepted processing
 * request waits for the reading, and how often it looks. */
export const MEDIA_PROCESS_WAIT = Object.freeze({ timeoutMs: 10_000, intervalMs: 400 })
export interface MediaProcessWaitClock {
  now(): number
  sleep(ms: number): Promise<void>
}
export const MEDIA_PROCESS_REAL_CLOCK: MediaProcessWaitClock = Object.freeze({
  now: () => performance.now(),
  sleep: (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)),
})
type EnqueueInput = { userId: string; assetId: string; requestId: string }

/** Reads only the owner's own asset status after the job was accepted. Any
 * read failure, a final status or the deadline just ends the wait: the owned
 * operation still makes its own final read and builds the response. */
async function waitForReading(read: () => Promise<string>, clock: MediaProcessWaitClock) {
  const deadline = clock.now() + MEDIA_PROCESS_WAIT.timeoutMs
  for (;;) {
    let status: string
    try {
      status = await read()
    } catch {
      return
    }
    if (status !== 'uploaded' && status !== 'processing') return
    if (clock.now() + MEDIA_PROCESS_WAIT.intervalMs > deadline) return
    await clock.sleep(MEDIA_PROCESS_WAIT.intervalMs)
  }
}

/** Key off: returns the same processing capability object, untouched. Key on:
 * after the job was accepted (enqueue resolved), waits for the reading. A
 * refused enqueue throws before any waiting. */
export function withMediaProcessWait<
  Processing extends { enqueue(input: EnqueueInput): Promise<void> },
>(
  context: MobileRouteContext,
  env: Readonly<Record<string, string | undefined>>,
  clock: MediaProcessWaitClock,
  processing: Processing,
): Processing {
  if (!flowFastKeyEnabled('mediaProcessWait', env)) return processing
  return {
    ...processing,
    async enqueue(input: EnqueueInput) {
      await processing.enqueue(input)
      const catalog = createSupabasePrivateConversationMedia(context.supabase, {
        storageOrigin: new URL(env.NEXT_PUBLIC_SUPABASE_URL ?? '').origin,
      }).catalog
      await waitForReading(async () => {
        const row = privateMediaAssetV2Schema.parse(
          await catalog.findOwned({ userId: input.userId, assetId: input.assetId }),
        )
        if (row.id !== input.assetId || row.user_id !== input.userId) throw Error('Changed asset')
        return row.status
      }, clock)
    },
  }
}

/** The owned media response with the processing capability passed through
 * withMediaProcessWait. Key off: the very same call and capability object. */
export function waitingOwnedMediaResponse(
  clock: MediaProcessWaitClock,
): typeof versionedOwnedMediaResponse {
  return (context, assetId, operation, legacy, env = process.env, processing, disposal) =>
    versionedOwnedMediaResponse(
      context,
      assetId,
      operation,
      legacy,
      env,
      processing && withMediaProcessWait(context, env, clock, processing),
      disposal,
    )
}
