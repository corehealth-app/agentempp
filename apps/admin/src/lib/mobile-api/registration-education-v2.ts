/**
 * C2 (W2, 2026-12-09): the education comment of a registration, written by a
 * model ONCE and stored (`registration_education_v2`). The bubbles (v3) show
 * the stored text; rereading never calls the model again.
 *
 * - Off unless `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED=true` and the model
 *   key exists; off, every reader keeps the reviewed fixed text.
 * - Only a registration committed in the last 2 minutes (the reply to the
 *   registration itself) is generated, at most once per request. Rereads,
 *   the diary and older registrations only read what is stored; without a
 *   stored text they keep the fixed one.
 * - A transient failure (timeout, provider error, empty reply) is not stored:
 *   only deterministic refusals are, so an outage does not freeze texts.
 * - Paused or hidden guidance never generates: the caller passes `allowed`
 *   from the same clinical mask the bubbles use.
 * - Any failure returns null, which also means the reviewed fixed text.
 */

import {
  type FlowEducationInput,
  type FlowEducationLLM,
  type FlowEducationResult,
  generateFlowRegistrationEducation,
} from '@mpp/agent/flow-registration-education'
import type { RegistrationFeedbackV3 } from '@mpp/agent/registration-feedback-v3'
import type { ServiceClient } from '@mpp/db'
// The llm subpath only: the package root also exports vision, which the
// readonly workout routes must not carry (source-surface test).
import { OpenRouterLLM } from '@mpp/providers/llm'
import { z } from 'zod'

export const REGISTRATION_EDUCATION_V2_ENV = 'MOBILE_REGISTRATION_EDUCATION_V2_ENABLED'

type Origin = 'pending_registration' | 'conversation_workout'

const entrySchema = z
  .object({
    origin: z.enum(['pending_registration', 'conversation_workout']),
    registration_id: z.string().uuid(),
    catalog_version: z.literal('registration.education.v2'),
    source: z.enum(['model', 'reviewed_template']),
    text: z.string().min(1).max(700).nullable(),
    model: z.string().nullable(),
    prompt_version: z.string(),
    refusal: z.string().nullable(),
  })
  .strict()
  .refine((entry) => (entry.source === 'model') === (entry.text !== null))
export type RegistrationEducationV2Entry = z.infer<typeof entrySchema>

export interface RegistrationEducationV2Port {
  read(
    owner: string,
    origin: Origin,
    registrationId: string,
  ): Promise<RegistrationEducationV2Entry | null>
  record(
    owner: string,
    origin: Origin,
    registrationId: string,
    result: FlowEducationResult,
  ): Promise<RegistrationEducationV2Entry | null>
  recent(owner: string): Promise<readonly string[]>
}

type Rpc = (
  this: ServiceClient,
  name: string,
  args: Record<string, unknown>,
) => Promise<{ data: unknown; error: unknown }>

export function createSupabaseRegistrationEducationV2Port(
  db: ServiceClient,
): RegistrationEducationV2Port {
  const rpc = db.rpc as unknown as Rpc
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await rpc.call(db, name, args)
    if (error) throw new Error('Registration education unavailable')
    return data
  }
  const matching = (raw: unknown, origin: Origin, registrationId: string) => {
    const entry = entrySchema.safeParse(raw)
    return entry.success &&
      entry.data.origin === origin &&
      entry.data.registration_id === registrationId
      ? entry.data
      : null
  }
  return Object.freeze({
    async read(owner: string, origin: Origin, registrationId: string) {
      const rows = z
        .array(z.unknown())
        .max(1)
        .parse(
          await call('read_registration_education_v2', {
            p_user_id: owner,
            p_keys: [{ origin, registration_id: registrationId }],
          }),
        )
      return rows.length ? matching(rows[0], origin, registrationId) : null
    },
    async record(
      owner: string,
      origin: Origin,
      registrationId: string,
      result: FlowEducationResult,
    ) {
      const entry =
        result.source === 'model'
          ? {
              source: 'model',
              text: result.text,
              model: result.model,
              prompt_version: result.prompt_version,
              refusal: null,
            }
          : {
              source: 'reviewed_template',
              text: null,
              model: result.model,
              prompt_version: result.prompt_version,
              refusal: result.reason,
            }
      const reply = z
        .object({
          action: z.enum(['recorded', 'existing', 'absent']),
          entry: z.unknown().optional(),
        })
        .parse(
          await call('record_registration_education_v2', {
            p_user_id: owner,
            p_origin: origin,
            p_registration_id: registrationId,
            p_entry: entry,
          }),
        )
      return reply.action === 'absent' ? null : matching(reply.entry, origin, registrationId)
    },
    async recent(owner: string) {
      return z
        .array(z.string())
        .max(3)
        .parse(await call('read_recent_registration_education_v2', { p_user_id: owner }))
    },
  })
}

export interface RegistrationEducationV2Request {
  readonly owner: string
  readonly saved: RegistrationFeedbackV3
  /** The person's local date now; only today's registration is generated. */
  readonly viewerDate: string
  /** The education section is visible under the current clinical policy. */
  readonly allowed: boolean
  /** Committed moments ago: the reply to the registration itself. */
  readonly fresh: boolean
}
export type RegistrationEducationV2Resolver = (
  request: RegistrationEducationV2Request,
) => Promise<string | null>

function generationInput(
  saved: RegistrationFeedbackV3,
  recent: readonly string[],
): FlowEducationInput {
  const r = saved.registration
  if (r.kind === 'workout')
    return {
      kind: 'workout',
      workout_type: r.workout_type,
      duration_min: r.duration_min,
      locale: saved.locale,
      guidance: saved.guidance === 'available' ? 'active' : 'paused',
      recent,
    }
  return {
    kind: 'meal',
    meal_type: r.meal_kind,
    items: r.items.map((item) => ({
      food_name: item.food_name,
      quantity_g: item.quantity_g,
      kcal: item.kcal,
      protein_g: item.protein_g,
      carbs_g: item.carbs_g,
      fat_g: item.fat_g,
    })),
    locale: saved.locale,
    guidance: saved.guidance === 'available' ? 'active' : 'paused',
    recent,
  }
}

/** Reads the stored comment, or writes it once for today's registration. */
export function createRegistrationEducationV2Resolver(
  port: RegistrationEducationV2Port,
  llm: FlowEducationLLM,
  options: { timeoutMs?: number; readOnly?: boolean } = {},
): RegistrationEducationV2Resolver {
  // One model call per request at most (one resolver per composition).
  let generations = 0
  return async ({ owner, saved, viewerDate, allowed, fresh }) => {
    try {
      if (!allowed || saved.guidance !== 'available' || saved.education.status !== 'available')
        return null
      const origin: Origin =
        saved.registration.kind === 'workout' ? 'conversation_workout' : 'pending_registration'
      const stored = await port.read(owner, origin, saved.registration_id)
      if (stored) return stored.source === 'model' ? stored.text : null
      // A reread (the history) only shows what is stored: no model call, no write.
      if (options.readOnly === true) return null
      if (!fresh || saved.local_date !== viewerDate || generations >= 1) return null
      generations += 1
      let recent: readonly string[] = []
      try {
        recent = await port.recent(owner)
      } catch {
        recent = []
      }
      const result = await generateFlowRegistrationEducation(llm, generationInput(saved, recent), {
        ...(options.timeoutMs ? { timeoutMs: options.timeoutMs } : {}),
        userId: owner,
      })
      if (
        result.source === 'reviewed_template' &&
        (result.reason === 'timeout' ||
          result.reason === 'provider_error' ||
          result.reason === 'empty_reply')
      )
        return null
      // First writer wins: show what is stored, never this call's own text.
      const kept = await port.record(owner, origin, saved.registration_id, result)
      return kept?.source === 'model' ? kept.text : null
    } catch {
      return null
    }
  }
}

/** The production resolver, or undefined while the key is off. */
export function registrationEducationV2FromEnv(
  db: ServiceClient,
  env: Record<string, string | undefined> = process.env,
  options: { readOnly?: boolean } = {},
): RegistrationEducationV2Resolver | undefined {
  const apiKey = env.OPENROUTER_API_KEY
  if (env[REGISTRATION_EDUCATION_V2_ENV] !== 'true' || !apiKey) return undefined
  return createRegistrationEducationV2Resolver(
    createSupabaseRegistrationEducationV2Port(db),
    new OpenRouterLLM({ apiKey, appName: 'Performe AI Flow' }),
    options.readOnly === true ? { readOnly: true } : {},
  )
}
