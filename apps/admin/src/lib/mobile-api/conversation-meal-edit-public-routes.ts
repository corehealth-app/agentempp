import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import { conversationMealCommandsEnabled } from './conversation-meal-command-routes'
import { parseConversationMealEditInput } from './conversation-meal-edit-contracts'
import { createConversationMealEditPublicService } from './conversation-meal-edit-public-service'
import { createConversationMealReadonlyRuntime } from './conversation-meal-readonly-runtime'
import {
  CONVERSATION_TURNS_HEADER,
  conversationTurnRepliesRequested,
} from './conversation-turn-replies'
import { MobileApiError, mobileSuccess, readJsonBody } from './http'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'
import {
  createMobileRouteWithContext,
  type MobileRouteContext,
  type MobileRouteRuntime,
} from './route'

const uuid = z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/u)
const hash = z.string().regex(/^[a-f0-9]{64}$/u)
const PLACEMENT_HEADER = 'X-Conversation-Meal-Placement'
const PHOTO_ESTIMATE_HEADER = 'X-Conversation-Photo-Estimate'
function requestsPlacement(request: Request) {
  return (
    process.env.MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED === 'true' &&
    request.headers.get(PLACEMENT_HEADER) === '1'
  )
}
// C3: removing one food is offered only to a client that also has placement.
const ITEM_REMOVAL_HEADER = 'X-Conversation-Meal-Item-Removal'
function requestsItemRemoval(request: Request) {
  return (
    requestsPlacement(request) &&
    process.env.MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED === 'true' &&
    request.headers.get(ITEM_REMOVAL_HEADER) === '1'
  )
}
function requireItemRemovalWhenUsed(request: Request, kind: string) {
  if ((kind === 'remove' || kind === 'undo_remove') && !requestsItemRemoval(request))
    throw new MobileApiError(
      503,
      'conversation_meal_item_removal_unavailable',
      'Meal item removal is unavailable',
    )
}
function requirePlacementWhenUsed(request: Request, kind: string) {
  if ((kind === 'placement' || kind === 'undo_placement') && !requestsPlacement(request))
    throw new MobileApiError(
      503,
      'conversation_meal_placement_unavailable',
      'Meal placement is unavailable',
    )
}
interface MealRoute {
  params: Promise<{ commandId: string }>
}
interface EditRoute {
  params: Promise<{ commandId: string; operationId: string }>
}
export interface ConversationMealEditPublicRoutePorts {
  readonly enabled?: () => boolean
  readonly service?: (
    db: ServiceClient,
  ) => Pick<
    ReturnType<typeof createConversationMealEditPublicService>,
    'readGroup' | 'execute' | 'reconcile'
  >
}
function requireOriginalPatient(request: Request, patient: string): void {
  const owner = uuid.parse(request.headers.get('X-Conversation-Owner'))
  if (owner !== patient)
    throw new MobileApiError(
      409,
      'conversation_patient_changed',
      'The authenticated patient has changed',
    )
}
function original(request: Request, commandId: string) {
  return {
    commandId: uuid.parse(commandId),
    inputHash: hash.parse(request.headers.get('X-Conversation-Input-Hash')),
    epoch: uuid.parse(request.headers.get('X-Conversation-Epoch')),
  }
}
async function editBody(request: Request, operationId: string) {
  z.literal(`cmedit1:${operationId}`).parse(request.headers.get('Idempotency-Key'))
  const raw = await readJsonBody(request, 16384)
  try {
    return parseConversationMealEditInput(raw)
  } catch {
    throw new MobileApiError(
      422,
      'conversation_meal_edit_invalid',
      'A valid closed edit input is required',
    )
  }
}
function response(value: unknown, requestId: string, turns = false) {
  return mobileSuccess(value, requestId, 200, {
    'X-Conversation-Protocol': 'meal-command-v1',
    ...(turns
      ? {
          [CONVERSATION_TURNS_HEADER]: '1',
          Vary: `Authorization, ${CONVERSATION_TURNS_HEADER}`,
        }
      : {}),
  })
}
/** Same explicit current-staging opt-in as command admission. No flag, SQL,
 * provider or app activation is performed by defining these adapters. */
export function createConversationMealEditPublicRoutes(
  ports: ConversationMealEditPublicRoutePorts = {},
  runtime: MobileRouteRuntime = createConversationMealReadonlyRuntime(),
) {
  const enabled = ports.enabled?.bind(ports) ?? conversationMealCommandsEnabled,
    service = ports.service?.bind(ports) ?? createConversationMealEditPublicService,
    reauthenticate = runtime.authenticate.bind(runtime)
  async function scopedResponse(
    context: MobileRouteContext,
    work: () => Promise<unknown>,
    turns = false,
  ) {
    const original = Object.freeze({
      subject: context.auth.authUserId,
      patient: authenticatedReevaluationOwner(context.auth),
      token: context.auth.accessToken,
      // Authentication needs headers only. The reconciliation POST body has
      // already been consumed; it is neither copied nor replayed here.
      request: new Request(context.request.url, { headers: new Headers(context.request.headers) }),
    })
    const value = await work()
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
    return response(value, context.requestId, turns)
  }
  const available = () => {
    if (!enabled())
      throw new MobileApiError(
        503,
        'conversation_commands_unavailable',
        'Conversation command capability is unavailable',
      )
  }
  return Object.freeze({
    GROUP: createMobileRouteWithContext<MealRoute>(async (context, route) => {
      available()
      requireOriginalPatient(context.request, context.auth.userId)
      const identity = original(context.request, (await route.params).commandId)
      const turns = conversationTurnRepliesRequested(context.request.headers)
      const estimates = turns && context.request.headers.get(PHOTO_ESTIMATE_HEADER) === '1'
      return scopedResponse(
        context,
        () =>
          requestsItemRemoval(context.request)
            ? service(context.supabase).readGroup(
                context.auth,
                identity,
                turns,
                true,
                estimates,
                true,
              )
            : estimates
              ? service(context.supabase).readGroup(
                  context.auth,
                  identity,
                  true,
                  requestsPlacement(context.request),
                  true,
                )
              : requestsPlacement(context.request)
                ? service(context.supabase).readGroup(context.auth, identity, turns, true)
                : turns
                  ? service(context.supabase).readGroup(context.auth, identity, true)
                  : service(context.supabase).readGroup(context.auth, identity),
        turns,
      )
    }, runtime),
    EDIT: createMobileRouteWithContext<EditRoute>(async (context, route) => {
      available()
      requireOriginalPatient(context.request, context.auth.userId)
      const params = await route.params,
        identity = original(context.request, params.commandId),
        operationId = uuid.parse(params.operationId),
        body = await editBody(context.request, operationId)
      requirePlacementWhenUsed(context.request, body.kind)
      requireItemRemovalWhenUsed(context.request, body.kind)
      if (
        body.kind === 'save' &&
        body.photo_review_index !== undefined &&
        process.env.MOBILE_CONVERSATION_TURN_REPLIES_ENABLED !== 'true'
      ) {
        throw new MobileApiError(
          503,
          'conversation_photo_review_unavailable',
          'Photo review is unavailable',
        )
      }
      return scopedResponse(context, () =>
        service(context.supabase).execute(
          context.auth,
          identity,
          operationId,
          body,
          context.requestId,
        ),
      )
    }, runtime),
    RECONCILE: createMobileRouteWithContext<EditRoute>(async (context, route) => {
      available()
      requireOriginalPatient(context.request, context.auth.userId)
      const params = await route.params,
        identity = original(context.request, params.commandId),
        operationId = uuid.parse(params.operationId),
        body = await editBody(context.request, operationId)
      requirePlacementWhenUsed(context.request, body.kind)
      requireItemRemovalWhenUsed(context.request, body.kind)
      return scopedResponse(context, () =>
        service(context.supabase).reconcile(context.auth, identity, operationId, body),
      )
    }, runtime),
  })
}
