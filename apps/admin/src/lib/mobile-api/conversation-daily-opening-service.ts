/** C5 (paridade com o WhatsApp): the Flow's first message of the day.
 *
 * GET /api/mobile/v1/conversation/daily-opening returns
 * `conversation.daily-opening.v1` for the person's local today, built once from
 * yesterday's closed snapshot and user_progress (`@mpp/agent/daily-opening`)
 * and stored as one Flow message, so the second open of the day shows the same
 * text and the Flow chat history sees what was said. Off unless
 * MOBILE_CONVERSATION_DAILY_OPENING_ENABLED=true.
 *
 * Never frozen while yesterday is open: an unclosed yesterday is answered
 * without storing (null before 05:00), so the closed result can still come
 * later the same day. The stored row keeps the builder input; a later read
 * under a stricter clinical policy rebuilds the text with only what the
 * current policy allows (adversarial review of 09/12/2026, HIGH 1 and 2).
 */

import { loadOfficialDailyStateWithEnergy } from '@mpp/agent'
import {
  buildDailyOpening,
  type DailyOpening,
  type DailyOpeningInput,
  type DailyOpeningYesterday,
  dailyOpeningVerdict,
} from '@mpp/agent/daily-opening'
import type { ServiceClient } from '@mpp/db'
import { z } from 'zod'
import type { MobileAuthContext } from './auth'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { type CurrentClinicalSnapshot, readCurrentClinicalState } from './current-clinical-state'
import { createSupabaseCurrentClinicalStateSource } from './supabase-current-clinical-state'

export const CONVERSATION_DAILY_OPENING_ENV = 'MOBILE_CONVERSATION_DAILY_OPENING_ENABLED'
export function conversationDailyOpeningEnabled(
  env: Readonly<Record<string, string | undefined>> = process.env,
): boolean {
  return env[CONVERSATION_DAILY_OPENING_ENV] === 'true'
}
/** Before this local hour an unclosed yesterday is not frozen into the day's message. */
export const DAILY_OPENING_CLOSE_WAIT_HOUR = 5

export interface DailyOpeningFacts {
  readonly yesterday: DailyOpeningYesterday | null
  /** Profile deficit in recomposição, 0 otherwise; null when today's profile
   * no longer says what the closer used for yesterday (protocol changed). */
  readonly designDeficit: number | null
  readonly today: { readonly calories_kcal: number | null; readonly protein_g: number | null }
  readonly progress: { readonly deficit_block: number; readonly blocks_completed: number } | null
  readonly blockCompletedYesterday: boolean
}
export interface ConversationDailyOpeningPorts {
  captureClinical(owner: string): Promise<CurrentClinicalSnapshot>
  readFacts(
    owner: string,
    today: string,
    yesterday: string,
    timezone: string,
    now: Date,
  ): Promise<DailyOpeningFacts>
  readStored(owner: string, providerMessageId: string): Promise<StoredDailyOpening | null>
  /** Inserts once; returns false when the row already exists (another open won). */
  insert(
    owner: string,
    providerMessageId: string,
    stored: StoredDailyOpening,
    at: Date,
    requestId: string,
  ): Promise<boolean>
}
export interface StoredDailyOpening {
  readonly opening: unknown
  readonly input: unknown
}

const openingSchema = z
  .object({
    schema: z.literal('conversation.daily-opening.v1'),
    local_date: z.string().date(),
    text: z.string().min(1).max(4000),
    facts: z.object({}).passthrough(),
  })
  .strict()
const kcal = z.number().finite()
const showSchema = z
  .object({
    calories_target: z.boolean(),
    protein_target: z.boolean(),
    yesterday_balance: z.boolean(),
    block: z.boolean(),
    incentive: z.boolean(),
  })
  .strict()
const inputSchema = z
  .object({
    ownerId: z.string().min(1),
    localDate: z.string().date(),
    localHour: z.number().int().min(0).max(23),
    locale: z.enum(['pt-BR', 'en']),
    firstName: z.string().nullable(),
    yesterday: z
      .object({
        local_date: z.string().date(),
        day_closed: z.boolean(),
        day_status: z.string(),
        current_protocol: z.enum(['recomposicao', 'ganho_massa', 'manutencao']).nullable(),
        calories_consumed: kcal,
        calories_target: kcal.nullable(),
        daily_balance: kcal.nullable(),
        exercise_calories: kcal,
        exercise_energy_complete: z.boolean(),
      })
      .strict()
      .nullable(),
    designDeficit: kcal,
    today: z.object({ calories_kcal: kcal.nullable(), protein_g: kcal.nullable() }).strict(),
    progress: z.object({ deficit_block: kcal, blocks_completed: kcal }).strict().nullable(),
    blockCompletedYesterday: z.boolean(),
    show: showSchema,
  })
  .strict()
type Visibility = z.infer<typeof showSchema>
const asOpening = (value: unknown) => openingSchema.parse(value) as unknown as DailyOpening

/** Replays a stored opening under the current policy: unchanged when the policy
 * hides nothing more than when it was stored, rebuilt with less otherwise. */
function replay(stored: StoredDailyOpening, current: Visibility, owner: string): DailyOpening {
  const opening = asOpening(stored.opening)
  const input = inputSchema.parse(stored.input) as DailyOpeningInput
  if (input.ownerId !== owner || input.localDate !== opening.local_date)
    throw new Error('Stored daily opening does not match its owner or date')
  const keys = Object.keys(current) as (keyof Visibility)[]
  if (keys.every((key) => current[key] || !input.show[key])) return opening
  const show = Object.fromEntries(keys.map((key) => [key, current[key] && input.show[key]]))
  return buildDailyOpening({ ...input, show: show as Visibility })
}
/** Same `mobile_flow/<owner>/<key>` shape as scopedFlowProviderMessageId in
 * flow-chat-service, written here so this route does not bundle the Flow chat. */
export function dailyOpeningProviderMessageId(owner: string, localDate: string) {
  return `mobile_flow/${owner}/daily-opening/${localDate}/assistant`
}
function previousDate(date: string) {
  return new Date(Date.parse(`${date}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10)
}
function localHour(timezone: string, at: Date) {
  try {
    const hour = new Intl.DateTimeFormat('en-US', {
      timeZone: timezone,
      hour: 'numeric',
      hourCycle: 'h23',
    }).format(at)
    return Number(hour) % 24
  } catch {
    return at.getUTCHours()
  }
}
function firstName(name: string | null) {
  const first = name?.trim().split(/\s+/u)[0]
  return first ? first : null
}

/** What the current clinical policy lets the opening say (same rules as the v2/v3 mask). */
export function dailyOpeningVisibility(
  policy: ReturnType<typeof projectCurrentClinicalPublicPolicy>,
) {
  const pause = policy.pause_weight_loss_guidance
  const incomplete = policy.assessment !== 'complete'
  const noTargets = policy.target_source === 'unavailable'
  const h = policy.hide
  return {
    calories_target: !(pause || incomplete || noTargets || h.calories),
    protein_target: !(pause || incomplete || noTargets || h.protein),
    yesterday_balance: !(pause || incomplete || h.balance || h.budget || h.calories),
    block: !(pause || incomplete || h.block || h.objective),
    // Same test as isHistoricalMealFeedbackRestricted (conversation-meal-feedback-presentation).
    incentive: !(
      incomplete ||
      !policy.recording_allowed ||
      pause ||
      Object.values(h).some(Boolean)
    ),
  }
}

export function createConversationDailyOpeningService(
  ports: ConversationDailyOpeningPorts,
  clock: () => Date = () => new Date(),
  policyOf: typeof projectCurrentClinicalPublicPolicy = projectCurrentClinicalPublicPolicy,
) {
  return Object.freeze({
    async read(auth: MobileAuthContext, requestId: string): Promise<DailyOpening | null> {
      const owner = auth.userId
      const state = await ports.captureClinical(owner)
      if (state.user_id !== owner) throw new Error('Clinical state owner mismatch')
      const today = state.date
      const visibility = dailyOpeningVisibility(policyOf(state))
      const id = dailyOpeningProviderMessageId(owner, today)
      const stored = await ports.readStored(owner, id)
      if (stored !== null) return replay(stored, visibility, owner)
      const now = clock()
      const timezone = state.timezone ?? auth.patient.timezone ?? 'UTC'
      const hour = localHour(timezone, now)
      const yesterday = previousDate(today)
      const facts = await ports.readFacts(owner, today, yesterday, timezone, now)
      const input: DailyOpeningInput = {
        ownerId: owner,
        localDate: today,
        localHour: hour,
        locale: auth.patient.locale?.toLowerCase().startsWith('en') ? 'en' : 'pt-BR',
        firstName: firstName(auth.patient.name),
        yesterday: facts.yesterday,
        designDeficit: facts.designDeficit ?? 0,
        today: facts.today,
        progress: facts.progress,
        blockCompletedYesterday: facts.blockCompletedYesterday,
        // An unknown design deficit (protocol changed since the close) would
        // make the real deficit wrong: say nothing about yesterday's number.
        show:
          facts.designDeficit === null ? { ...visibility, yesterday_balance: false } : visibility,
      }
      const opening = buildDailyOpening(input)
      // An open yesterday is never frozen into the day's message: before 05:00
      // nothing is said, later it is answered without storing until it closes.
      const raw = dailyOpeningVerdict(
        facts.yesterday?.local_date === yesterday ? facts.yesterday : null,
        input.designDeficit,
      )
      if (raw.verdict === 'not_closed') return hour < DAILY_OPENING_CLOSE_WAIT_HOUR ? null : opening
      if (await ports.insert(owner, id, { opening, input }, now, requestId)) return opening
      const winner = await ports.readStored(owner, id)
      return winner === null ? null : replay(winner, visibility, owner)
    },
  })
}

const SNAPSHOT_COLUMNS =
  'date, day_closed, day_status, current_protocol, calories_consumed, calories_target, daily_balance, exercise_calories, exercise_energy_complete'

export function createSupabaseConversationDailyOpeningPorts(
  db: ServiceClient,
): ConversationDailyOpeningPorts {
  const clinical = createSupabaseCurrentClinicalStateSource(db)
  const ports: ConversationDailyOpeningPorts = {
    async captureClinical(owner: string) {
      return readCurrentClinicalState(
        await clinical.capture({ userId: owner, mode: 'profile' }),
        owner,
      )
    },
    async readFacts(owner, today, yesterday, timezone, now) {
      const [snapshot, progress, profile, events, day] = await Promise.all([
        db
          .from('daily_snapshots')
          .select(SNAPSHOT_COLUMNS)
          .eq('user_id', owner)
          .eq('date', yesterday)
          .maybeSingle(),
        db
          .from('user_progress')
          .select('deficit_block, blocks_completed')
          .eq('user_id', owner)
          .maybeSingle(),
        db
          .from('user_profiles')
          .select('current_protocol, deficit_level')
          .eq('user_id', owner)
          .maybeSingle(),
        db
          .from('product_events')
          .select('id')
          .eq('user_id', owner)
          .eq('event', 'bloco7700.block_completed')
          .eq('properties->>snapshot_date', yesterday)
          .limit(1),
        loadOfficialDailyStateWithEnergy(db, owner, timezone, now),
      ])
      for (const r of [snapshot, progress, profile, events])
        if (r.error) throw new Error('Daily opening facts are unavailable')
      if (day.local_date !== today) throw new Error('Daily opening date changed')
      const s = snapshot.data as {
        date: string
        day_closed: boolean
        day_status: string
        current_protocol: DailyOpeningYesterday['current_protocol']
        calories_consumed: number
        calories_target: number | null
        daily_balance: number | null
        exercise_calories: number
        exercise_energy_complete: boolean
      } | null
      const p = profile.data as {
        current_protocol: string | null
        deficit_level: number | null
      } | null
      return {
        yesterday: s
          ? {
              local_date: s.date,
              day_closed: s.day_closed,
              day_status: s.day_status,
              current_protocol: s.current_protocol,
              calories_consumed: Number(s.calories_consumed),
              calories_target: s.calories_target === null ? null : Number(s.calories_target),
              daily_balance: s.daily_balance === null ? null : Number(s.daily_balance),
              exercise_calories: Number(s.exercise_calories),
              exercise_energy_complete: s.exercise_energy_complete,
            }
          : null,
        designDeficit:
          s?.current_protocol === 'recomposicao' && p?.current_protocol !== 'recomposicao'
            ? null
            : p?.current_protocol === 'recomposicao'
              ? (p.deficit_level ?? 500)
              : 0,
        today: { calories_kcal: day.targets.calories_kcal, protein_g: day.targets.protein_g },
        progress: progress.data
          ? {
              deficit_block: Number(progress.data.deficit_block),
              blocks_completed: Number(progress.data.blocks_completed),
            }
          : null,
        blockCompletedYesterday: (events.data ?? []).length > 0,
      }
    },
    async readStored(owner, providerMessageId) {
      const { data, error } = await db
        .from('messages')
        .select('raw_payload')
        .eq('user_id', owner)
        .eq('provider', 'mobile_flow')
        .eq('provider_message_id', providerMessageId)
        .eq('direction', 'out')
        .maybeSingle()
      if (error) throw new Error('Daily opening lookup failed')
      if (!data) return null
      const raw = data.raw_payload as {
        daily_opening?: unknown
        daily_opening_input?: unknown
      } | null
      if (!raw?.daily_opening || !raw.daily_opening_input)
        throw new Error('Stored daily opening is incomplete')
      return { opening: raw.daily_opening, input: raw.daily_opening_input }
    },
    async insert(owner, providerMessageId, stored, at, requestId) {
      const opening = asOpening(stored.opening)
      const { error } = await db.from('messages').insert({
        user_id: owner,
        direction: 'out',
        role: 'assistant',
        content_type: 'text',
        content: opening.text,
        provider: 'mobile_flow',
        provider_message_id: providerMessageId,
        raw_payload: {
          conversation_id: 'flow',
          kind: 'daily_opening',
          request_id: requestId,
          daily_opening: opening,
          daily_opening_input: stored.input,
        } as never,
        delivery_status: 'completed',
        agent_stage: 'daily_opening',
        created_at: at.toISOString(),
      })
      if (!error) return true
      if (error.code === '23505') return false
      throw new Error('Daily opening could not be stored')
    },
  }
  return Object.freeze(ports)
}
