import { privateMediaAssetV2Schema } from '@mpp/core/conversation-media'
import { inngest } from '@mpp/inngest-functions/client'
import { z } from 'zod'
import { flowFastKeyEnabled } from './flow-fast-keys'
import type { MobileRouteContext } from './route'
import { createSupabasePrivateConversationMedia } from './supabase-private-conversation-media'
import { versionedOwnedMediaResponse } from './versioned-media-owned-response'

const jobSchema = z
  .object({
    schema: z.literal('conversation.media-processing-job.v2'),
    job_id: z.string().uuid(),
    user_id: z.string().uuid(),
    asset_id: z.string().uuid(),
    state: z.enum(['waiting', 'queued', 'running', 'completed']),
  })
  .strict()

/** MOBILE_FLOW_FAST_MEDIA_PROCESS_WAIT: how long the accepted processing
 * request waits for the reading, and how often it looks. */
export const MEDIA_PROCESS_WAIT = Object.freeze({ timeoutMs: 10_000, intervalMs: 400 })
export interface MediaProcessWaitClock {
  now(): number
  sleep(ms: number): Promise<void>
}
const realClock: MediaProcessWaitClock = Object.freeze({
  now: () => performance.now(),
  sleep: (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)),
})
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

/** A queue capability is composed only by the processing POST. Neither caller
 * JSON nor headers choose catalog version, event name, owner or worker route. */
export function versionedMediaProcessingResponse(
  context: MobileRouteContext,
  assetId: string,
  legacy: () => Promise<Response>,
  env: Readonly<Record<string, string | undefined>> = process.env,
  clock: MediaProcessWaitClock = realClock,
): Promise<Response> {
  const wait = flowFastKeyEnabled('mediaProcessWait', env)
  return versionedOwnedMediaResponse(context, assetId, 'process', legacy, env, {
    requestKey: context.request.headers.get('idempotency-key') ?? '',
    async enqueue(input) {
      await enqueueAccepted(input)
      if (!wait) return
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
  })
  async function enqueueAccepted(input: { userId: string; assetId: string; requestId: string }) {
    if (env.MOBILE_CONVERSATION_PROCESSING_BRIDGE_ENABLED === 'true') {
      const api = context.supabase as unknown as {
        rpc(
          name: string,
          args: Record<string, unknown>,
        ): {
          abortSignal(signal: AbortSignal): PromiseLike<{ data: unknown; error: unknown }>
        }
      }
      const reply = await api
        .rpc('enqueue_conversation_media_processing_job_v2', {
          p_user_id: input.userId,
          p_asset_id: input.assetId,
          p_request_id: input.requestId,
        })
        .abortSignal(AbortSignal.timeout(15_000))
      if (!reply || reply.error !== null) throw Error('Private queue unavailable')
      const job = jobSchema.parse(reply.data)
      if (job.user_id !== input.userId || job.asset_id !== input.assetId)
        throw Error('Private queue unavailable')
      // Acceptance above committed independently. A failed/lost immediate
      // wakeup is recovered by the owned due-only cron, never by another
      // transport/event or a second processing request.
      if (job.state === 'waiting') {
        try {
          await api
            .rpc('dispatch_due_conversation_media_processing_v2', {})
            .abortSignal(AbortSignal.timeout(15_000))
        } catch {
          /* the accepted durable job remains pending */
        }
      }
      return
    }
    await inngest.send({
      id: `conversation-media-v2:${input.assetId}:${input.requestId}`,
      name: 'conversation.media.private.process.requested',
      data: { schema: 'conversation.media-process.v2', catalogVersion: 2, ...input },
    })
  }
}
