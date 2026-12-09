/** Dormant authenticated facade. Read reconciliation never invokes the writer;
 * factual ACK projection does not depend on refreshed group/Today/education. */
import { visionFoodIdentity } from '@mpp/agent'
import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import type { MobileAuthContext } from './auth'
import {
  bindConversationMealEdit,
  bindConversationMealEditIdentity,
  type ConversationMealEditBinding,
} from './conversation-meal-edit-contracts'
import {
  type PublicConversationMealEditReply,
  projectConversationMealEditAbsent,
  projectConversationMealEditResult,
  projectConversationMealGroup,
} from './conversation-meal-edit-public'
import {
  type ConversationMealEditOriginal,
  createConversationMealEditService,
} from './conversation-meal-edit-service'
import {
  type ConversationMealEditStore,
  createSupabaseConversationMealEditStore,
} from './conversation-meal-edit-store'
import { freezeConversationWriter } from './conversation-meal-writer-contracts'
import { unconfirmedPhotoFoodName } from './conversation-photo-observations'
import { workoutText } from './conversation-workout-contracts'
import { MobileApiError } from './http'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'

const uuid = z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/u)
const originalSchema = z
  .object({ commandId: uuid, inputHash: z.string().regex(/^[a-f0-9]{64}$/u), epoch: uuid })
  .strict()
const reviewItems = z
  .array(
    z
      .object({
        index: z.number().int().min(0).max(29),
        name: workoutText(240),
        estimated_quantity_g: z.number().finite().positive().max(9999).optional(),
      })
      .strict(),
  )
  .max(29)
  .refine((items) =>
    items.every((item, position) => item.index > (items[position - 1]?.index ?? -1)),
  )
export interface ConversationMealEditPublicPorts {
  readonly store?: ConversationMealEditStore
  readonly writer?: Pick<ReturnType<typeof createConversationMealEditService>, 'execute'>
}
function refuse(action: string): never {
  throw new MobileApiError(
    409,
    `conversation_meal_edit_${action}`,
    'The meal edit state has changed; reconcile before continuing',
  )
}
function identity(auth: MobileAuthContext, original: ConversationMealEditOriginal) {
  const who = freezeConversationWriter(structuredClone(auth)),
    ownerId = authenticatedReevaluationOwner(who)
  try {
    const raw = originalSchema.parse(structuredClone(original))
    return {
      auth: who,
      original: freezeConversationWriter(raw),
      binding: bindConversationMealEditIdentity({ ownerId, ...raw }),
    }
  } catch {
    throw new MobileApiError(
      422,
      'conversation_meal_edit_invalid',
      'A valid original command identity is required',
    )
  }
}
function operation(binding: ConversationMealEditBinding, operationId: string, input: unknown) {
  try {
    return bindConversationMealEdit({ binding, operationId, input: structuredClone(input) })
  } catch {
    throw new MobileApiError(
      422,
      'conversation_meal_edit_invalid',
      'A valid original edit identity and closed input are required',
    )
  }
}
export function createConversationMealEditPublicService(
  db: ServiceClient,
  ports: ConversationMealEditPublicPorts = {},
) {
  const source = ports.store ?? createSupabaseConversationMealEditStore(db)
  const store: ConversationMealEditStore = Object.freeze({
    readState: source.readState.bind(source),
    readOperation: source.readOperation.bind(source),
    save: source.save.bind(source),
    undoSave: source.undoSave.bind(source),
    undoRegistration: source.undoRegistration.bind(source),
    placement: source.placement.bind(source),
    itemRemoval: source.itemRemoval.bind(source),
  })
  const writer = ports.writer ?? createConversationMealEditService(db, { store }),
    execute = writer.execute.bind(writer)
  return Object.freeze({
    async readGroup(
      auth: MobileAuthContext,
      original: ConversationMealEditOriginal,
      photoReview = false,
      placement = false,
      photoEstimates = false,
      removal = false,
    ) {
      const b = identity(auth, original),
        read = await store.readState(b.binding)
      if (read.action !== 'available') return refuse(read.action)
      const group = projectConversationMealGroup(b.auth, b.binding, read, placement, removal)
      if (
        !photoReview ||
        !group.actions.save.allowed ||
        (group.schema !== 'conversation.meal-group.v1' &&
          group.schema !== 'conversation.meal-group.v3' &&
          group.schema !== 'conversation.meal-group.v5')
      )
        return group
      const rpc = db.rpc.bind(db) as unknown as (
        name: 'read_conversation_meal_photo_review' | 'read_conversation_meal_photo_review_v2',
        args: Record<string, string | number>,
      ) => PromiseLike<{ data: unknown; error: unknown }>
      const args = {
        p_user_id: b.binding.ownerId,
        p_command_id: b.binding.commandId,
        p_input_hash: b.binding.inputHash,
        p_expected_epoch: b.binding.epoch,
        p_revision: group.revision,
      }
      const versioned = photoEstimates
        ? await rpc('read_conversation_meal_photo_review_v2', args)
        : null
      const { data, error } =
        versioned && !versioned.error
          ? versioned
          : await rpc('read_conversation_meal_photo_review', args)
      if (error) return group
      const pending = reviewItems.safeParse(data)
      if (!pending.success) return group
      const questions = pending.data.flatMap((item) => {
        const observedName = visionFoodIdentity(item.name).name.trim()
        const name = workoutText(160).safeParse(
          unconfirmedPhotoFoodName(observedName) ?? observedName,
        )
        return name.success
          ? [
              {
                index: item.index,
                name: name.data,
                ...(photoEstimates && item.estimated_quantity_g !== undefined
                  ? { estimated_quantity_g: item.estimated_quantity_g }
                  : {}),
              },
            ]
          : []
      })
      return freezeConversationWriter({ ...group, photo_review: questions })
    },
    async execute(
      auth: MobileAuthContext,
      original: ConversationMealEditOriginal,
      operationId: string,
      rawInput: unknown,
      requestId: string,
    ) {
      const b = identity(auth, original),
        op = operation(b.binding, operationId, rawInput)
      const saved = await execute(b.auth, b.original, op.operationId, op.input, requestId)
      return projectConversationMealEditResult(b.auth, op, saved)
    },
    async reconcile(
      auth: MobileAuthContext,
      original: ConversationMealEditOriginal,
      operationId: string,
      rawInput: unknown,
    ): Promise<PublicConversationMealEditReply> {
      const b = identity(auth, original),
        op = operation(b.binding, operationId, rawInput)
      const read = await store.readOperation({
        binding: op.binding,
        operationId: op.operationId,
        input: op.input,
      })
      if (read.action === 'available')
        return projectConversationMealEditResult(b.auth, op, {
          status: 'saved',
          binding: read.binding,
          operationId: op.operationId,
          inputHash: op.inputHash,
          receipt: read.receipt,
        })
      if (read.action !== 'absent') return refuse(read.action)
      // The operation RPC's absent union contains no actual command binding.
      // One additional read proves current owner/epoch/original hash; a reset
      // between these reads cannot be retagged into a new absent intent.
      const current = await store.readState(op.binding)
      if (current.action !== 'available') return refuse(current.action)
      return projectConversationMealEditAbsent(b.auth, op, current.binding)
    },
  })
}
