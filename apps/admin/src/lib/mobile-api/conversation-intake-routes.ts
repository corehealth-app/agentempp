/** Authenticated neutral transport. Server configuration selects capability;
 * request JSON cannot choose a typed writer, owner, epoch or factual result. */

import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import { createServiceClient } from '../supabase/server'
import type { MobileAuthContext } from './auth'
import {
  type ConversationFeedbackPresentationNegotiation,
  conversationFeedbackPresentationMobileHeaders,
  negotiateConversationFeedbackPresentation,
} from './conversation-feedback-presentation-negotiation'
import { bindConversationIntake, conversationIntakeSchema } from './conversation-intake-contracts'
import type { ConversationIntakeLookup } from './conversation-intake-driver'
import {
  type ConversationIntakeMediaNegotiation,
  conversationIntakeMediaEnabled,
  negotiateConversationIntakeMedia,
} from './conversation-intake-media-negotiation'
import {
  photoIntakeProfileEnabled,
  profilePhotoIntake,
  profilePhotoIntakeFetch,
} from './conversation-intake-profile'
import { createOpenRouterConversationIntakeRouter } from './conversation-intake-router'
import { createConversationIntakeRuntime } from './conversation-intake-runtime'
import { createConversationIntakeSessionService } from './conversation-intake-session'
import { conversationMealCommandsEnabled } from './conversation-meal-command-routes'
import { createConversationMealReadonlyRuntime } from './conversation-meal-readonly-runtime'
import {
  CONVERSATION_MEASUREMENTS_HEADER,
  conversationMeasurementProposalsEnabled,
} from './conversation-measurement-grammar'
import {
  attachConversationTurnDraft,
  CONVERSATION_TURN_CORRECTIONS_HEADER,
  CONVERSATION_TURN_DRAFTS_HEADER,
  CONVERSATION_TURNS_HEADER,
  conversationTurnCorrectionsRequested,
  conversationTurnDraftsRequested,
  conversationTurnRepliesRequested,
  createSupabaseFlowInboundTextLookup,
  type FlowInboundTextLookup,
} from './conversation-turn-replies'
import {
  CONVERSATION_WORKOUT_ACTIVITIES_ENV,
  CONVERSATION_WORKOUT_ACTIVITIES_HEADER,
  conversationWorkoutActivitiesSelected,
} from './conversation-workout-activities-selection'
import { conversationWorkoutCommandsEnabled } from './conversation-workout-command-routes'
import { workoutHash, workoutUUID } from './conversation-workout-contracts'
import { createSupabaseCurrentFlowDraftLookup } from './current-flow-draft-shortcut'
import type { FlowDraftLookup } from './flow-chat-service'
import { MobileApiError, mobileSuccess, readJsonBody } from './http'
import { createMobileRoute, createMobileRouteWithContext, type MobileRouteRuntime } from './route'

export const CONVERSATION_MEAL_DATES_HEADER = 'X-Conversation-Meal-Dates'

export function conversationIntakesEnabled(
  env: Record<string, string | undefined> = process.env,
): boolean {
  return (
    env.MOBILE_CONVERSATION_INTAKES_ENABLED === 'true' &&
    conversationMealCommandsEnabled(env) &&
    conversationWorkoutCommandsEnabled(env)
  )
}
export interface ConversationIntakeRoutePorts {
  readonly enabled?: () => boolean
  readonly mediaEnabled?: () => boolean
  readonly service?: (
    db: ServiceClient,
    auth: MobileAuthContext,
    original: ConversationIntakeLookup,
    turns?: boolean,
    earlierMealReceiptsSupported?: boolean,
    measurementProposals?: boolean,
  ) => Pick<ReturnType<typeof createConversationIntakeRuntime>, 'submit' | 'read'>
  readonly session?: (
    db: ServiceClient,
  ) => Pick<ReturnType<typeof createConversationIntakeSessionService>, 'read'>
  /** The plan draft a conversation turn created, for clients that ask for it. */
  readonly turnDrafts?: (db: ServiceClient, owner: string) => FlowDraftLookup
  /** The words of a turn, for the correction proposal (C4). */
  readonly turnInbound?: (db: ServiceClient) => FlowInboundTextLookup
  readonly env?: Record<string, string | undefined>
}
interface IntakeRouteContext {
  params: Promise<{ intakeId: string }>
}
type Reply = Awaited<
  ReturnType<ReturnType<typeof createConversationIntakeRuntime>['submit' | 'read']>
>
function response(
  result: Reply,
  requestId: string,
  selected: ConversationFeedbackPresentationNegotiation,
  selectedMedia: ConversationIntakeMediaNegotiation = 'legacy',
  turns = false,
  earlierMealReceiptsSupported = false,
  turnDrafts = false,
  turnCorrections = false,
  measurementProposals = false,
) {
  const waiting =
    result.status === 'pending' ||
    result.status === 'held' ||
    (result.status === 'selected' &&
      ('results' in result
        ? result.results.some((r) => r.result.status === 'pending')
        : result.result.status === 'pending'))
  const activities = conversationWorkoutActivitiesSelected()
  const headers = conversationFeedbackPresentationMobileHeaders(selected)
  const vary = [
    headers.Vary ?? 'Authorization',
    ...(selectedMedia === '1' ? ['X-Conversation-Media-Provenance'] : []),
    ...(turns ? [CONVERSATION_TURNS_HEADER] : []),
    ...(turns ? [CONVERSATION_TURN_DRAFTS_HEADER] : []),
    ...(turns ? [CONVERSATION_TURN_CORRECTIONS_HEADER] : []),
    ...(earlierMealReceiptsSupported ? [CONVERSATION_MEAL_DATES_HEADER] : []),
    // The answer varies on this header once the server split anything: with
    // the key on, or for a client that sent it (a key turned off keeps reads).
    ...(activities || process.env[CONVERSATION_WORKOUT_ACTIVITIES_ENV] === 'true'
      ? [CONVERSATION_WORKOUT_ACTIVITIES_HEADER]
      : []),
    ...(measurementProposals ? [CONVERSATION_MEASUREMENTS_HEADER] : []),
  ].join(', ')
  // A proposta de água e peso só vai para o app que pediu: uma repetição ou
  // leitura sem o cabeçalho recebe o corpo de antes, que um app antigo aceita.
  const body =
    !measurementProposals && 'measurement' in result
      ? (({ measurement: _proposal, ...rest }) => rest)(result)
      : result
  return mobileSuccess(body, requestId, waiting ? 202 : 200, {
    'X-Conversation-Protocol': 'intake-v1',
    ...headers,
    ...(selectedMedia === '1'
      ? {
          'X-Conversation-Media-Provenance': '1',
        }
      : {}),
    ...(turns ? { [CONVERSATION_TURNS_HEADER]: '1' } : {}),
    ...(turnDrafts ? { [CONVERSATION_TURN_DRAFTS_HEADER]: '1' } : {}),
    ...(turnCorrections ? { [CONVERSATION_TURN_CORRECTIONS_HEADER]: '1' } : {}),
    ...(earlierMealReceiptsSupported ? { [CONVERSATION_MEAL_DATES_HEADER]: '1' } : {}),
    ...(activities ? { [CONVERSATION_WORKOUT_ACTIVITIES_HEADER]: '1' } : {}),
    ...(measurementProposals ? { [CONVERSATION_MEASUREMENTS_HEADER]: '1' } : {}),
    Vary: vary,
  })
}
function requireOriginalPatient(request: Request, owner: string) {
  if (workoutUUID.parse(request.headers.get('X-Conversation-Owner')) !== owner)
    throw new MobileApiError(
      409,
      'conversation_patient_changed',
      'The authenticated patient has changed',
    )
}
export function createConversationIntakeRoutes(
  ports: ConversationIntakeRoutePorts = {},
  runtime?: MobileRouteRuntime,
) {
  const profile = runtime === undefined && photoIntakeProfileEnabled(),
    defaultRuntime = createConversationMealReadonlyRuntime(),
    readonlyRuntime =
      runtime ??
      (profile
        ? {
            ...defaultRuntime,
            createServiceClient: () => createServiceClient(profilePhotoIntakeFetch),
          }
        : defaultRuntime),
    enabled = ports.enabled?.bind(ports) ?? conversationIntakesEnabled,
    mediaEnabled = ports.mediaEnabled?.bind(ports) ?? conversationIntakeMediaEnabled,
    service =
      ports.service?.bind(ports) ??
      ((
        db,
        auth,
        original,
        turnRepliesEnabled = false,
        earlierMealReceiptsSupported = false,
        measurementProposals = false,
      ) =>
        createConversationIntakeRuntime(db, auth, original, {
          enabled,
          mediaEnabled,
          turnRepliesEnabled,
          earlierMealReceiptsSupported,
          privateMediaCatalogEnabled: () =>
            process.env.MOBILE_CONVERSATION_PRIVATE_CATALOG_ENABLED === 'true',
          // Construction is lazy and synchronous. Provider work occurs only after
          // the actual intake driver's durable routing claim, never on GET/session.
          createRouter: () =>
            createOpenRouterConversationIntakeRouter(
              process.env.OPENROUTER_API_KEY ?? '',
              undefined,
              undefined,
              async (ownerId, date) => {
                const [snapshot, progress] = await Promise.all([
                  db
                    .from('daily_snapshots')
                    .select('date')
                    .eq('user_id', ownerId)
                    .eq('day_closed', true)
                    .gte('date', date)
                    .limit(1)
                    .maybeSingle(),
                  db
                    .from('user_progress')
                    .select('last_active_date')
                    .eq('user_id', ownerId)
                    .gte('last_active_date', date)
                    .maybeSingle(),
                ])
                if (snapshot.error || progress.error)
                  throw new Error('Reported meal day status is unavailable')
                return snapshot.data !== null || progress.data !== null
              },
              earlierMealReceiptsSupported &&
                process.env.MOBILE_CONVERSATION_EARLIER_MEALS_ENABLED === 'true',
              undefined,
              measurementProposals,
            ),
        })),
    session =
      ports.session?.bind(ports) ??
      ((db) => createConversationIntakeSessionService(db, { enabled })),
    available = () => {
      if (enabled() !== true)
        throw new MobileApiError(
          503,
          'conversation_intake_unavailable',
          'Conversation intake capability is unavailable',
        )
    }
  const turnDrafts =
    ports.turnDrafts?.bind(ports) ??
    ((db: ServiceClient, owner: string) => createSupabaseCurrentFlowDraftLookup(db, owner))
  const turnInbound =
    ports.turnInbound?.bind(ports) ??
    ((db: ServiceClient) => createSupabaseFlowInboundTextLookup(db))
  async function respondWithDrafts(
    context: { request: Request; supabase: ServiceClient; auth: MobileAuthContext },
    turns: boolean,
    result: Reply,
    requestId: string,
    selected: ConversationFeedbackPresentationNegotiation,
    selectedMedia: ConversationIntakeMediaNegotiation,
    negotiatedTurns: boolean,
    earlier: boolean,
    measurementProposals = false,
  ) {
    const drafts = conversationTurnDraftsRequested(context.request.headers, turns)
    const env = ports.env ?? process.env
    const corrections = conversationTurnCorrectionsRequested(context.request.headers, drafts, env)
    const owner = context.auth.userId
    const projected = drafts
      ? await attachConversationTurnDraft(
          result,
          owner,
          turnDrafts(context.supabase, owner),
          env,
          corrections ? turnInbound(context.supabase) : undefined,
        )
      : result
    return response(
      projected,
      requestId,
      selected,
      selectedMedia,
      negotiatedTurns,
      earlier,
      drafts,
      corrections,
      measurementProposals,
    )
  }
  const routes = {
    SESSION: createMobileRoute(async (context) => {
      available()
      return mobileSuccess(
        await session(context.supabase).read(context.auth),
        context.requestId,
        200,
        {
          'X-Conversation-Protocol': 'intake-v1',
        },
      )
    }, readonlyRuntime),
    POST: createMobileRoute(async (context) => {
      available()
      requireOriginalPatient(context.request, context.auth.userId)
      const epoch = workoutUUID.parse(context.request.headers.get('X-Conversation-Epoch')),
        body = conversationIntakeSchema.parse(await readJsonBody(context.request, 16384)),
        key = z
          .literal(`cintake1:${body.intake_id}`)
          .parse(context.request.headers.get('Idempotency-Key')),
        bound = bindConversationIntake(context.auth.userId, key, body),
        original = {
          ownerId: bound.ownerId,
          intakeId: bound.intakeId,
          inputHash: bound.inputHash,
          epoch,
        },
        selected = negotiateConversationFeedbackPresentation(context.request.headers),
        selectedMedia = negotiateConversationIntakeMedia(context.request.headers),
        turns = conversationTurnRepliesRequested(context.request.headers),
        earlierMealReceiptsSupported =
          context.request.headers.get(CONVERSATION_MEAL_DATES_HEADER) === '1',
        // Água e peso pela conversa: só com respostas da conversa (o valor da
        // proposta sai da resposta fixa), o cabeçalho do app novo e a chave.
        measurementProposals =
          turns &&
          context.request.headers.get(CONVERSATION_MEASUREMENTS_HEADER) === '1' &&
          conversationMeasurementProposalsEnabled()
      available()
      return respondWithDrafts(
        context,
        turns,
        await (measurementProposals
          ? service(
              context.supabase,
              context.auth,
              original,
              true,
              earlierMealReceiptsSupported,
              true,
            ).submit(bound, selected, selectedMedia, true)
          : earlierMealReceiptsSupported
          ? service(context.supabase, context.auth, original, turns, true).submit(
              bound,
              selected,
              selectedMedia,
              turns,
            )
          : turns
            ? service(context.supabase, context.auth, original, true).submit(
                bound,
                selected,
                selectedMedia,
                true,
              )
            : selectedMedia === 'legacy'
              ? service(context.supabase, context.auth, original).submit(bound, selected)
              : service(context.supabase, context.auth, original).submit(
                  bound,
                  selected,
                  selectedMedia,
                )),
        context.requestId,
        selected,
        selectedMedia,
        turns,
        earlierMealReceiptsSupported,
        measurementProposals,
      )
    }, readonlyRuntime),
    GET: createMobileRouteWithContext<IntakeRouteContext>(async (context, route) => {
      available()
      requireOriginalPatient(context.request, context.auth.userId)
      const epoch = workoutUUID.parse(context.request.headers.get('X-Conversation-Epoch')),
        inputHash = workoutHash.parse(context.request.headers.get('X-Conversation-Input-Hash')),
        intakeId = workoutUUID.parse((await route.params).intakeId),
        original = { ownerId: context.auth.userId, intakeId, inputHash, epoch },
        selected = negotiateConversationFeedbackPresentation(context.request.headers),
        selectedMedia = negotiateConversationIntakeMedia(context.request.headers),
        turns = conversationTurnRepliesRequested(context.request.headers),
        earlierMealReceiptsSupported =
          context.request.headers.get(CONVERSATION_MEAL_DATES_HEADER) === '1',
        // Leitura: basta o pedido do app; a chave do servidor vale para criar propostas.
        measurementProposals =
          turns && context.request.headers.get(CONVERSATION_MEASUREMENTS_HEADER) === '1'
      available()
      return respondWithDrafts(
        context,
        turns,
        await (earlierMealReceiptsSupported
          ? service(context.supabase, context.auth, original, turns, true).read(
              selected,
              selectedMedia,
              turns,
            )
          : turns
            ? service(context.supabase, context.auth, original, true).read(
                selected,
                selectedMedia,
                true,
              )
            : selectedMedia === 'legacy'
              ? service(context.supabase, context.auth, original).read(selected)
              : service(context.supabase, context.auth, original).read(selected, selectedMedia)),
        context.requestId,
        selected,
        selectedMedia,
        turns,
        earlierMealReceiptsSupported,
        measurementProposals,
      )
    }, readonlyRuntime),
  }
  return Object.freeze({
    ...routes,
    POST: profilePhotoIntake(profile, routes.POST),
    GET: profilePhotoIntake(profile, routes.GET),
    SESSION: profilePhotoIntake(profile, routes.SESSION),
  })
}
