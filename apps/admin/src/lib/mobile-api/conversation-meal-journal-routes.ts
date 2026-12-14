import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import {
  conversationFeedbackPresentationMobileHeaders,
  negotiateConversationFeedbackPresentation,
} from './conversation-feedback-presentation-negotiation'
import {
  CONVERSATION_JOURNAL_ACTIVITIES_HEADER,
  conversationJournalActivitiesRequested,
} from './conversation-journal-activity-origins'
import { createConversationJournalV3Service } from './conversation-journal-v3-service'
import { conversationMealCommandsEnabled } from './conversation-meal-command-routes'
import { createConversationMealJournalService } from './conversation-meal-journal-service'
import { conversationJournalUUID } from './conversation-meal-journal-store'
import { createConversationMealReadonlyRuntime } from './conversation-meal-readonly-runtime'
import { createConversationMealThreadPageService } from './conversation-meal-thread-page-service'
import { createConversationRegistrationCommentService } from './conversation-registration-comment-service'
import {
  CONVERSATION_TURNS_HEADER,
  conversationTurnRepliesRequested,
} from './conversation-turn-replies'
import { MobileApiError, mobileSuccess } from './http'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'
import { createMobileRoute, type MobileRouteContext, type MobileRouteRuntime } from './route'

export interface ConversationMealJournalRoutePorts {
  readonly commentService?: (
    db: ServiceClient,
  ) => Pick<ReturnType<typeof createConversationRegistrationCommentService>, 'read'>
  readonly version3Service?: (
    db: ServiceClient,
  ) => Pick<ReturnType<typeof createConversationJournalV3Service>, 'read'>
  readonly version2Service?: (
    db: ServiceClient,
  ) => Pick<ReturnType<typeof createConversationMealThreadPageService>, 'read'>
  readonly enabled?: () => boolean
  readonly service?: (
    db: ServiceClient,
  ) => Pick<ReturnType<typeof createConversationMealJournalService>, 'read'>
}
function query(request: Request) {
  const search = new URL(request.url).searchParams
  for (const key of search.keys()) {
    if (!['version', 'limit', 'cursor'].includes(key) || search.getAll(key).length !== 1)
      throw new MobileApiError(
        422,
        'conversation_journal_invalid_query',
        'A closed history query is required',
      )
  }
  const version = search.has('version') ? z.enum(['1', '2', '3']).parse(search.get('version')) : '1'
  return {
    version,
    limit: search.has('limit')
      ? Number(
          z
            .string()
            .regex(/^(?:[1-9]|1[0-9]|2[0-5])$/u)
            .parse(search.get('limit')),
        )
      : 10,
    cursor: search.has('cursor') ? z.string().min(1).max(1024).parse(search.get('cursor')) : null,
  }
}
/** `?comment=<registration>&kind=meal|workout`, alone: the stored comment of one
 * registration, for the app waiting for it. Null: an ordinary history read. */
function commentQuery(request: Request) {
  const search = new URL(request.url).searchParams
  if (!search.has('comment')) return null
  if ([...search.keys()].sort().join() !== 'comment,kind')
    throw new MobileApiError(
      422,
      'conversation_journal_invalid_query',
      'A closed history query is required',
    )
  return {
    registrationId: conversationJournalUUID.parse(search.get('comment')),
    kind: z.enum(['meal', 'workout']).parse(search.get('kind')),
  }
}
export function createConversationMealJournalRoutes(
  ports: ConversationMealJournalRoutePorts = {},
  runtime?: MobileRouteRuntime,
) {
  const enabled = ports.enabled?.bind(ports) ?? conversationMealCommandsEnabled,
    service = ports.service?.bind(ports) ?? createConversationMealJournalService,
    version2Service = ports.version2Service?.bind(ports) ?? createConversationMealThreadPageService,
    version3Service = ports.version3Service?.bind(ports) ?? createConversationJournalV3Service,
    commentService =
      ports.commentService?.bind(ports) ?? createConversationRegistrationCommentService,
    readonlyRuntime = runtime ?? createConversationMealReadonlyRuntime(),
    reauthenticate = readonlyRuntime.authenticate.bind(readonlyRuntime)
  const handler = async (context: MobileRouteContext) => {
    if (!enabled())
      throw new MobileApiError(
        503,
        'conversation_commands_unavailable',
        'Conversation command capability is unavailable',
      )
    const owner = conversationJournalUUID.parse(context.request.headers.get('X-Conversation-Owner'))
    if (owner !== context.auth.userId)
      throw new MobileApiError(
        409,
        'conversation_patient_changed',
        'The authenticated patient has changed',
      )
    const epoch = conversationJournalUUID.parse(
        context.request.headers.get('X-Conversation-Epoch'),
      ),
      comment = commentQuery(context.request),
      { version, ...input } = comment
        ? { version: 'comment' as const, limit: 1, cursor: null }
        : query(context.request),
      turns = version === '3' && conversationTurnRepliesRequested(context.request.headers),
      activities =
        version === '3' && conversationJournalActivitiesRequested(context.request.headers),
      selected =
        version === '2'
          ? negotiateConversationFeedbackPresentation(context.request.headers)
          : 'legacy'
    // Freeze original identity and request headers before any service await.
    // A late callback cannot replace the original bearer for the final check.
    const original =
      version !== '1'
        ? Object.freeze({
            subject: context.auth.authUserId,
            patient: authenticatedReevaluationOwner(context.auth),
            token: context.auth.accessToken,
            request: new Request(context.request, {
              headers: new Headers(context.request.headers),
            }),
          })
        : null
    const value = comment
      ? await commentService(context.supabase).read(context.auth, { epoch, ...comment })
      : version === '3'
        ? await version3Service(context.supabase).read(context.auth, {
            epoch,
            ...input,
            ...(turns ? { turnReplies: true } : {}),
            ...(activities ? { workoutActivities: true } : {}),
          })
        : await (version === '2' ? version2Service : service)(context.supabase).read(
            context.auth,
            { epoch, ...input },
            ...(selected === '2' ? ['2' as const] : []),
          )
    if (original) {
      const current = await reauthenticate(original.request, context.supabase)
      if (
        current.accessToken !== original.token ||
        current.authUserId !== original.subject ||
        current.identity.id !== original.subject ||
        current.patient.authUserId !== original.subject ||
        authenticatedReevaluationOwner(current) !== original.patient
      )
        throw new MobileApiError(
          409,
          'conversation_patient_changed',
          'The original authenticated patient has changed',
        )
    }
    return mobileSuccess(value, context.requestId, 200, {
      ...conversationFeedbackPresentationMobileHeaders(selected),
      ...(version === '3'
        ? {
            Vary: `Authorization, ${CONVERSATION_TURNS_HEADER}, ${CONVERSATION_JOURNAL_ACTIVITIES_HEADER}`,
          }
        : {}),
      ...(turns ? { [CONVERSATION_TURNS_HEADER]: '1' } : {}),
      ...(activities ? { [CONVERSATION_JOURNAL_ACTIVITIES_HEADER]: '1' } : {}),
    })
  }
  const legacy = createMobileRoute(handler, runtime),
    readOnly = createMobileRoute(handler, readonlyRuntime)
  return Object.freeze({
    GET(request: Request) {
      const search = new URL(request.url).searchParams,
        versions = search.getAll('version')
      // Only the exact legacy selectors retain its established bootstrap path.
      // Invalid selectors use read-only Auth before the closed query rejects them.
      return (
        !search.has('comment') &&
          (versions.length === 0 || (versions.length === 1 && versions[0] === '1'))
          ? legacy
          : readOnly
      )(request)
    },
  })
}
