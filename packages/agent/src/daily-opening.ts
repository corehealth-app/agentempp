/** C5 (paridade com o WhatsApp, 2026-12-09): the Flow's first message of the
 * day, after Roberto's template (P07-095):
 *   "Bom dia, {nome}! Seu déficit de ontem foi {deficit_ontem} kcal. Hoje, sua
 *    meta é {kcal} kcal e {proteína} g de proteína. Quando quiser, me envie sua
 *    primeira refeição… Sua progressão na meta de 7.700 kcal para perder 1 kg é
 *    {progresso} {frase motivacional variável}"
 *
 * Pure: every number comes from the closed snapshot of yesterday and from
 * user_progress as the closer wrote them (docs/CALCULO-MPP.md §2–§3). Nothing
 * is recalculated except the reading Roberto chose on 22/05 for "déficit de
 * ontem": realDailyDeficit(designDeficit, daily_balance), the same amount the
 * block credits on a good day. A day the closer did not credit is said so,
 * never turned into a deficit (P07-057, Erika 27/05). No IO, no model.
 */
import { realDailyDeficit } from '@mpp/core'
import { FLOW_CURATED_PHRASE_CATALOG } from './flow-curated-phrase-catalog.js'
import {
  createFlowPhraseRotationState,
  selectFlowCuratedPhrase,
} from './flow-curated-phrase-selector.js'

export const DAILY_OPENING_BLOCK_KCAL = 7700

/** The closed row of yesterday, as `daily_snapshots` stores it. */
export interface DailyOpeningYesterday {
  readonly local_date: string
  readonly day_closed: boolean
  readonly day_status: string
  readonly current_protocol: 'recomposicao' | 'ganho_massa' | 'manutencao' | null
  readonly calories_consumed: number
  readonly calories_target: number | null
  readonly daily_balance: number | null
  readonly exercise_calories: number
  readonly exercise_energy_complete: boolean
}
export interface DailyOpeningInput {
  readonly ownerId: string
  /** The person's local date today; the opening is for this day. */
  readonly localDate: string
  readonly localHour: number
  readonly locale: 'pt-BR' | 'en'
  readonly firstName: string | null
  readonly yesterday: DailyOpeningYesterday | null
  /** Current profile deficit level in recomposição (400/500/600); 0 otherwise. */
  readonly designDeficit: number
  readonly today: { readonly calories_kcal: number | null; readonly protein_g: number | null }
  readonly progress: { readonly deficit_block: number; readonly blocks_completed: number } | null
  /** The closer emitted `bloco7700.block_completed` for yesterday. */
  readonly blockCompletedYesterday: boolean
  /** What the current clinical policy lets this person see. */
  readonly show: {
    readonly calories_target: boolean
    readonly protein_target: boolean
    readonly yesterday_balance: boolean
    readonly block: boolean
    /** Weight-loss encouragement; false under a clinical pause. */
    readonly incentive: boolean
  }
}
export type DailyOpeningVerdict =
  | 'not_closed'
  | 'no_activity'
  | 'incomplete'
  | 'energy_unknown'
  | 'under_registered'
  | 'over_target'
  | 'deficit'
  | 'surplus'
  | 'maintenance'
  | 'food_only'
  | 'hidden'
export interface DailyOpening {
  readonly schema: 'conversation.daily-opening.v1'
  readonly local_date: string
  readonly text: string
  readonly facts: {
    readonly yesterday: {
      readonly local_date: string | null
      readonly verdict: DailyOpeningVerdict
      /** realDailyDeficit for "deficit"/"surplus"/"maintenance"; food excess for
       * "over_target"; the block credit for "under_registered". */
      readonly kcal: number | null
    }
    readonly today: { readonly calories_kcal: number | null; readonly protein_g: number | null }
    readonly block: {
      readonly current_kcal: number
      readonly target_kcal: 7700
      readonly percentage: number
      readonly completed_blocks: number
      readonly completed_yesterday: boolean
    } | null
    readonly incentive_id: string | null
  }
}

function greeting(hour: number, en: boolean) {
  if (hour >= 5 && hour < 12) return en ? 'Good morning' : 'Bom dia'
  if (hour >= 12 && hour < 18) return en ? 'Good afternoon' : 'Boa tarde'
  return en ? 'Good evening' : 'Boa noite'
}
function dayOrdinal(date: string) {
  return Math.round(Date.parse(`${date}T00:00:00Z`) / 86_400_000)
}
function previousDate(date: string) {
  return new Date((dayOrdinal(date) - 1) * 86_400_000).toISOString().slice(0, 10)
}

/** What the closer did with yesterday, in the order of §3 "Quando um dia CREDITA". */
export function dailyOpeningVerdict(
  y: DailyOpeningYesterday | null,
  designDeficit: number,
): { verdict: Exclude<DailyOpeningVerdict, 'hidden'>; kcal: number | null } {
  if (!y?.day_closed || y.daily_balance === null) return { verdict: 'not_closed', kcal: null }
  // Without a target the generated daily_balance is consumed − exercise, not
  // a balance: in recomposição there is nothing true to say about the block.
  if (y.current_protocol === 'recomposicao' && y.calories_target === null)
    return { verdict: 'not_closed', kcal: null }
  // The closer counts records, not calories. A workout whose expenditure is
  // unknown is a record (energy_unknown below), not an empty day. Records of
  // 0 kcal cannot be told apart here: pending in the parity doc (C5).
  const hasActivity =
    y.calories_consumed > 0 || y.exercise_calories > 0 || !y.exercise_energy_complete
  if (!hasActivity) return { verdict: 'no_activity', kcal: null }
  const excess = y.calories_target === null ? null : y.calories_consumed - y.calories_target
  if (y.current_protocol !== 'recomposicao') return { verdict: 'food_only', kcal: excess }
  if (y.day_status === 'incomplete_no_response') return { verdict: 'incomplete', kcal: excess }
  if (!y.exercise_energy_complete) return { verdict: 'energy_unknown', kcal: null }
  if (
    y.day_status !== 'user_skipped' &&
    y.calories_target !== null &&
    y.calories_target > 0 &&
    y.calories_consumed < 0.5 * y.calories_target
  )
    // §3: a complete day credits only the design deficit; any other status, 0.
    return {
      verdict: 'under_registered',
      kcal: y.day_status === 'complete' ? Math.max(0, Math.round(designDeficit)) : 0,
    }
  // Food above the target by more than 100 kcal is told as the food number the
  // card showed, never netted with exercise: the WhatsApp morning message rule
  // (engagement-sender.ts, audit 06-18, Paulo's 542 vs 460), recorded in
  // CALCULO-MPP §2b. The block still credits the day's net (§2b).
  if (excess !== null && excess > 100) return { verdict: 'over_target', kcal: Math.round(excess) }
  const real = Math.round(realDailyDeficit(designDeficit, y.daily_balance))
  if (real > 50) return { verdict: 'deficit', kcal: real }
  if (real < -50) return { verdict: 'surplus', kcal: real }
  return { verdict: 'maintenance', kcal: real }
}

export function buildDailyOpening(input: DailyOpeningInput): DailyOpening {
  const en = input.locale === 'en'
  const whole = new Intl.NumberFormat(en ? 'en-US' : 'pt-BR', { maximumFractionDigits: 0 })
  const k = (v: number) => whole.format(Math.round(v))
  const y = input.yesterday
  // A row for another date is not yesterday: say nothing about it.
  const ownYesterday = y && y.local_date === previousDate(input.localDate) ? y : null
  const raw = dailyOpeningVerdict(ownYesterday, input.designDeficit)
  const shown = input.show.yesterday_balance ? raw : { verdict: 'hidden' as const, kcal: null }
  const recomposition = ownYesterday?.current_protocol === 'recomposicao'
  const exercise = ownYesterday?.exercise_calories ?? 0

  const lines: string[] = []
  const name = input.firstName?.trim()
  lines.push(`${greeting(input.localHour, en)}${name ? `, ${name}` : ''}!`)

  const blockWord = en ? 'the block' : 'o bloco'
  switch (shown.verdict) {
    case 'deficit':
      lines.push(
        en
          ? `Your deficit yesterday was ${k(shown.kcal ?? 0)} kcal.${exercise > 0 ? ' Your workout helped reach it.' : ''}`
          : `Seu déficit de ontem foi de ${k(shown.kcal ?? 0)} kcal.${exercise > 0 ? ' O treino ajudou nesse total.' : ''}`,
      )
      break
    case 'surplus':
      lines.push(
        en
          ? `Yesterday you ate ${k(Math.abs(shown.kcal ?? 0))} kcal more than you spent, and that comes off ${blockWord}.`
          : `Ontem você comeu ${k(Math.abs(shown.kcal ?? 0))} kcal acima do que gastou, e isso desconta do bloco.`,
      )
      break
    case 'maintenance':
      lines.push(
        en
          ? 'Yesterday you stayed close to maintenance.'
          : 'Ontem você ficou praticamente na manutenção.',
      )
      break
    case 'over_target':
      lines.push(
        en
          ? `Yesterday your food went ${k(shown.kcal ?? 0)} kcal over the target.${exercise > 0 ? ` The ${k(exercise)} kcal workout speeds up the block, but does not free more food.` : ''}`
          : `Ontem a alimentação passou ${k(shown.kcal ?? 0)} kcal da meta.${exercise > 0 ? ` O treino de ${k(exercise)} kcal acelera o bloco, mas não libera comer mais.` : ''}`,
      )
      break
    case 'incomplete':
      lines.push(
        en
          ? `Yesterday a meal was left unrecorded, so the day did not count for the block.${shown.kcal !== null && shown.kcal > 0 ? ` Food went ${k(shown.kcal)} kcal over the target.` : ''}`
          : `Ontem ficou refeição sem registro, então o dia não entrou no bloco.${shown.kcal !== null && shown.kcal > 0 ? ` A alimentação passou ${k(shown.kcal)} kcal da meta.` : ''}`,
      )
      break
    case 'energy_unknown':
      lines.push(
        en
          ? 'Yesterday had a workout without a known expenditure, so the day did not count for the block.'
          : 'Ontem teve um treino sem gasto conhecido, então o dia não entrou no bloco.',
      )
      break
    case 'under_registered':
      lines.push(
        shown.kcal !== null && shown.kcal > 0
          ? en
            ? `Yesterday less than half of the target was recorded, so the block counted only the planned ${k(shown.kcal)} kcal deficit.`
            : `Ontem o registro ficou abaixo da metade da meta, então o bloco contou só o déficit planejado de ${k(shown.kcal)} kcal.`
          : en
            ? 'Yesterday less than half of the target was recorded, so the day did not count for the block.'
            : 'Ontem o registro ficou abaixo da metade da meta, então o dia não entrou no bloco.',
      )
      break
    case 'no_activity':
      lines.push(
        recomposition
          ? en
            ? 'Yesterday had no record, so the day did not count for the block.'
            : 'Ontem não teve registro, então o dia não entrou no bloco.'
          : en
            ? 'Yesterday had no record.'
            : 'Ontem não teve registro.',
      )
      break
    case 'food_only':
      if (ownYesterday && ownYesterday.calories_target !== null && input.show.calories_target)
        lines.push(
          en
            ? `Yesterday you ate ${k(ownYesterday.calories_consumed)} of ${k(ownYesterday.calories_target)} kcal.`
            : `Ontem você consumiu ${k(ownYesterday.calories_consumed)} de ${k(ownYesterday.calories_target)} kcal.`,
        )
      break
    case 'not_closed':
    case 'hidden':
      break
  }

  const kcalTarget = input.show.calories_target ? input.today.calories_kcal : null
  const proteinTarget = input.show.protein_target ? input.today.protein_g : null
  if (kcalTarget !== null && proteinTarget !== null)
    lines.push(
      en
        ? `Today your target is ${k(kcalTarget)} kcal and ${k(proteinTarget)} g of protein.`
        : `Hoje, sua meta é de ${k(kcalTarget)} kcal e ${k(proteinTarget)} g de proteína.`,
    )
  else if (kcalTarget !== null)
    lines.push(
      en
        ? `Today your target is ${k(kcalTarget)} kcal.`
        : `Hoje, sua meta é de ${k(kcalTarget)} kcal.`,
    )
  else if (proteinTarget !== null)
    lines.push(
      en
        ? `Today your protein target is ${k(proteinTarget)} g.`
        : `Hoje, sua meta de proteína é de ${k(proteinTarget)} g.`,
    )
  lines.push(
    en
      ? 'Whenever you like, send me your first meal.'
      : 'Quando quiser, me envie sua primeira refeição.',
  )

  // The block is the recomposição's (§3 C3). The kcal left is from
  // user_progress, never from yesterday's number (P06-010).
  let block: DailyOpening['facts']['block'] = null
  if (input.show.block && input.progress && recompositionToday(input, ownYesterday)) {
    const current = Math.max(0, Math.round(input.progress.deficit_block))
    const completed = Math.max(0, Math.floor(input.progress.blocks_completed))
    const percentage = Math.round((current / DAILY_OPENING_BLOCK_KCAL) * 100)
    block = {
      current_kcal: current,
      target_kcal: DAILY_OPENING_BLOCK_KCAL,
      percentage,
      completed_blocks: completed,
      completed_yesterday: input.blockCompletedYesterday && completed > 0,
    }
    if (block.completed_yesterday)
      lines.push(
        en
          ? `You completed block ${k(completed)} yesterday: about ${k(completed)} kg in total, in theory.`
          : `Você completou o bloco ${k(completed)} ontem: na teoria, cerca de ${k(completed)} kg no total.`,
      )
    lines.push(
      en
        ? `Your progress in the 7,700 kcal block (about 1 kg) is ${k(current)} kcal (${k(percentage)}%). ${k(DAILY_OPENING_BLOCK_KCAL - current)} kcal to go.`
        : `Sua progressão no bloco de 7.700 kcal (cerca de 1 kg) está em ${k(current)} kcal (${k(percentage)}%). Faltam ${k(DAILY_OPENING_BLOCK_KCAL - current)} kcal.`,
    )
  }

  let incentiveId: string | null = null
  if (input.show.incentive && !en) {
    // Rotates by day without stored state: the selector's seed is the ordinal.
    const state = {
      ...createFlowPhraseRotationState(input.ownerId, FLOW_CURATED_PHRASE_CATALOG.version),
      ordinal: dayOrdinal(input.localDate),
    }
    const picked = selectFlowCuratedPhrase(
      {
        kind: 'incentive',
        slot: 'morning',
        userId: input.ownerId,
        eventKey: `daily-opening/${input.localDate}`,
        locale: input.locale,
        accountName: input.firstName,
      },
      state,
    )
    if (picked.phrase) {
      lines.push(picked.phrase)
      incentiveId = picked.phraseId
    }
  }

  return {
    schema: 'conversation.daily-opening.v1',
    local_date: input.localDate,
    text: lines.join('\n'),
    facts: {
      yesterday: {
        local_date: ownYesterday?.local_date ?? null,
        verdict: shown.verdict,
        kcal: shown.verdict === 'hidden' ? null : shown.kcal,
      },
      today: { calories_kcal: kcalTarget, protein_g: proteinTarget },
      block,
      incentive_id: incentiveId,
    },
  }
}
function recompositionToday(input: DailyOpeningInput, y: DailyOpeningYesterday | null) {
  // A positive design deficit is set only for recomposição; yesterday's row
  // confirms it when present.
  return input.designDeficit > 0 && (y === null || y.current_protocol === 'recomposicao')
}
