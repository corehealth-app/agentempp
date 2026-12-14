/** Only the comment of one registration, for the app that already shows its
 * card and is waiting (`education.facts.status: "pending"`). The history page
 * proves every row again (about 6 s for 5 rows on 14/12/2026); this reads one
 * stored text under the same account, session, epoch and clinical policy.
 * It never writes, never calls the model and never schedules anything. */
import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import type { MobileAuthContext } from './auth'
import type { ConversationCurrentScopeDependencies } from './conversation-current-scope'
import { createConversationJournalCurrentScope } from './conversation-journal-current-scope'
import { isHistoricalMealFeedbackRestricted } from './conversation-meal-feedback-presentation'
import { workoutSnapshot, workoutUUID } from './conversation-workout-contracts'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { flowFastKeyEnabled } from './flow-fast-keys'
import { authenticatedReevaluationOwner } from './reevaluation-cycle-service'
import {
  createSupabaseRegistrationEducationV2Port,
  registrationEducationV2Enabled,
} from './registration-education-v2'

const requestSchema = z
  .object({
    epoch: workoutUUID,
    registrationId: workoutUUID,
    kind: z.enum(['meal', 'workout']),
  })
  .strict()
export type ConversationRegistrationCommentRequest = z.infer<typeof requestSchema>
export interface PublicConversationRegistrationComment {
  readonly schema: 'conversation.registration-comment.v1'
  readonly auth_user_id: string
  readonly owner_id: string
  readonly epoch: string
  readonly observed_at: string
  readonly registration_id: string
  readonly kind: 'meal' | 'workout'
  /** available: `text` is the stored comment. fixed: the reviewed text that came
   * with the card is the final one. pending: nothing stored yet. restricted: the
   * current guidance hides comments; the history says what to show instead. */
  readonly status: 'available' | 'fixed' | 'pending' | 'restricted'
  readonly text: string | null
}

export function createConversationRegistrationCommentService(
  db: ServiceClient,
  dependencies: ConversationCurrentScopeDependencies = {},
) {
  return Object.freeze({
    async read(
      original: MobileAuthContext,
      raw: ConversationRegistrationCommentRequest,
    ): Promise<PublicConversationRegistrationComment> {
      const who = workoutSnapshot(original),
        owner = authenticatedReevaluationOwner(who),
        request = requestSchema.parse(workoutSnapshot(raw)),
        identity = workoutSnapshot({
          authUserId: workoutUUID.parse(who.authUserId),
          ownerId: owner,
          epoch: request.epoch,
        }),
        scope = createConversationJournalCurrentScope(db, who, identity, dependencies)
      let status: PublicConversationRegistrationComment['status'] = 'fixed',
        text: string | null = null
      // Same switches as the history: with either one off it shows the fixed text
      // and never says "pending".
      if (registrationEducationV2Enabled()) {
        const stored = await createSupabaseRegistrationEducationV2Port(db).read(
          owner,
          request.kind === 'workout' ? 'conversation_workout' : 'pending_registration',
          request.registrationId,
        )
        if (stored?.source === 'model') {
          status = 'available'
          text = stored.text
        } else if (!stored && flowFastKeyEnabled('educationAfterReply')) status = 'pending'
      }
      // Observed after the read: nothing leaves under an account, session, epoch
      // or policy that changed while it was read.
      const state = await scope.observe(identity),
        policy = projectCurrentClinicalPublicPolicy(state)
      if (!policy.recording_allowed || isHistoricalMealFeedbackRestricted(policy)) {
        status = 'restricted'
        text = null
      }
      return workoutSnapshot({
        schema: 'conversation.registration-comment.v1',
        auth_user_id: who.authUserId,
        owner_id: owner,
        epoch: request.epoch,
        observed_at: state.observed_at,
        registration_id: request.registrationId,
        kind: request.kind,
        status,
        text,
      })
    },
  })
}
