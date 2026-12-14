/** C1 (paridade com o WhatsApp, 2026-12-09): the same immutable receipt and
 * the same current clinical mask as v2, presented as the three Flow bubbles
 * Roberto asked for — what was recorded, the day card, and the comment.
 *
 * Each section carries the masked facts (for the native card) and ready text
 * (for VoiceOver and older renderers). The day is relative to the day the
 * person reads it; no ISO date, "consolidado" or "No momento deste registro"
 * appears in any text. Order and the absence of emoji are our provisional
 * answers to the open questions for Roberto, not his decision.
 */
import type {
  FeedbackV3Block,
  FeedbackV3Day,
  FeedbackV3MealItem,
  FeedbackV3Nutrients,
  RegistrationFeedbackV3,
} from '@mpp/agent/registration-feedback-v3'
import type { ConversationFeedbackPresentationV2 } from './conversation-feedback-presentation-v2'
import { maskHistoricalRegistrationFeedbackV3 } from './conversation-feedback-presentation-v2'
import { workoutSnapshot } from './conversation-workout-contracts'
import type { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'

type Policy = ReturnType<typeof projectCurrentClinicalPublicPolicy>

export type ConversationFeedbackV3RecordFacts =
  | {
      readonly kind: 'meal'
      readonly meal_kind: 'cafe' | 'almoco' | 'lanche' | 'jantar' | 'ceia' | 'outro'
      readonly items: readonly {
        readonly name: string
        readonly quantity: {
          readonly value: number
          readonly unit: 'g' | 'mL' | 'unit' | 'scoop'
          readonly estimated: boolean
        }
        readonly kcal: number
        readonly protein_g: number
        readonly carbs_g: number
        readonly fat_g: number
        readonly nutrition_source: string
      }[]
      readonly totals: FeedbackV3Nutrients
      readonly review: readonly string[]
    }
  | {
      readonly kind: 'workout'
      readonly workout_type: string
      readonly duration_min: number | null
      readonly intensity: string | null
      readonly estimated_kcal: number | null
    }
export interface ConversationFeedbackV3DayFacts {
  readonly day: FeedbackV3Day | null
  readonly block: FeedbackV3Block
}
export type ConversationFeedbackV3Section =
  | {
      readonly key: 'record'
      readonly text: string
      readonly facts: ConversationFeedbackV3RecordFacts
    }
  | { readonly key: 'day'; readonly text: string; readonly facts: ConversationFeedbackV3DayFacts }
  | {
      readonly key: 'education'
      readonly text: string
      /** "pending": the model comment is being written after the reply. The text
       * is then the reviewed fixed one, for when it never arrives. */
      readonly facts: { readonly status: 'available' | 'unavailable' | 'pending' }
    }
export interface ConversationFeedbackPresentationV3 {
  readonly schema: 'conversation.feedback-presentation.v3'
  readonly mode: 'historical'
  readonly assistant: 'Flow AI'
  readonly original: ConversationFeedbackPresentationV2['original']
  readonly status: 'available'
  readonly format: 'bubbles'
  /** The person's local date when this was read; the texts are relative to it. */
  readonly viewer_date: string
  readonly sections: readonly ConversationFeedbackV3Section[]
  readonly current_policy: ConversationFeedbackPresentationV2['current_policy']
  readonly provenance: ConversationFeedbackPresentationV2['provenance']
}

const MEAL_PT = {
  cafe: 'seu café da manhã',
  almoco: 'seu almoço',
  lanche: 'seu lanche',
  jantar: 'seu jantar',
  ceia: 'sua ceia',
  outro: 'sua refeição',
} as const
const MEAL_EN = {
  cafe: 'your breakfast',
  almoco: 'your lunch',
  lanche: 'your snack',
  jantar: 'your dinner',
  ceia: 'your supper',
  outro: 'your meal',
} as const

function dayNumber(date: string) {
  return Math.round(Date.parse(`${date}T00:00:00Z`) / 86_400_000)
}
/** "hoje", "ontem" or "sexta, 5 de dez." — never the ISO date. */
export function relativeConversationDay(localDate: string, viewerDate: string, en: boolean) {
  const diff = dayNumber(viewerDate) - dayNumber(localDate)
  if (diff === 0) return en ? 'today' : 'hoje'
  if (diff === 1) return en ? 'yesterday' : 'ontem'
  const date = new Date(`${localDate}T12:00:00Z`)
  const weekday = new Intl.DateTimeFormat(en ? 'en-US' : 'pt-BR', {
    weekday: 'long',
    timeZone: 'UTC',
  })
    .format(date)
    .replace(/-feira$/u, '')
  const rest = new Intl.DateTimeFormat(en ? 'en-US' : 'pt-BR', {
    day: 'numeric',
    month: 'short',
    ...(localDate.slice(0, 4) === viewerDate.slice(0, 4) ? {} : { year: 'numeric' as const }),
    timeZone: 'UTC',
  }).format(date)
  return `${en ? 'on ' : ''}${weekday}, ${rest}`
}

function formatters(en: boolean) {
  const whole = new Intl.NumberFormat(en ? 'en-US' : 'pt-BR', { maximumFractionDigits: 0 })
  const tenth = new Intl.NumberFormat(en ? 'en-US' : 'pt-BR', { maximumFractionDigits: 1 })
  const hundredth = new Intl.NumberFormat(en ? 'en-US' : 'pt-BR', { maximumFractionDigits: 2 })
  return {
    kcal: (v: number) => whole.format(v),
    g: (v: number) => tenth.format(v),
    amount: (v: number) => hundredth.format(v),
  }
}

function quantityText(item: FeedbackV3MealItem, en: boolean, amount: (v: number) => string) {
  const q = item.quantity
  const shown = amount(q.value)
  // Plural by what the person reads, so 1,004 shown as "1" stays singular.
  const one = shown === '1'
  const unit =
    q.unit === 'scoop'
      ? en
        ? one
          ? 'scoop'
          : 'scoops'
        : one
          ? 'medida'
          : 'medidas'
      : q.unit === 'unit'
        ? en
          ? one
            ? 'unit'
            : 'units'
          : one
            ? 'unidade'
            : 'unidades'
        : q.unit
  return `${shown} ${unit}${q.estimated ? (en ? ', estimated' : ', estimado') : ''}`
}

// The reviewed v1 text closes with an offer ("Quer me contar…?"). In the
// bubbles the Flow asks nothing after a registration (C2, Roberto), and the
// same comment is what the person sees whenever the model comment is absent.
const FIXED_EDUCATION_OFFERS = [
  ' Quer pensar em um ajuste que respeite as preferências que você já informou?',
  ' Quer me contar o que você prefere para conversarmos sobre um ajuste adequado?',
  ' Would you like to explore an adjustment that respects the preferences you already shared?',
  ' Would you like to tell me what you prefer so we can discuss a suitable adjustment?',
] as const

/** The reviewed v1 education as the bubbles show it: no closing question,
 * and one food named once when it leads both energy and protein ("pera tem a
 * maior contribuição de energia e pera a maior contribuição de proteína"). The
 * canonical v1 text, which the app checks, is not changed. */
export function fixedEducationInBubbles(
  text: string,
  registration: RegistrationFeedbackV3['registration'],
): string {
  let shown = text
  for (const offer of FIXED_EDUCATION_OFFERS) shown = shown.replace(offer, '')
  if (registration.kind !== 'meal' || registration.items.length === 0) return shown
  const items = registration.items
  // Same choice as the catalog (registration-feedback-v3 `educationFor`): ties keep the first.
  const energy = items.reduce((a, b) => (a.kcal >= b.kcal ? a : b))
  const protein = items.reduce((a, b) => (a.protein_g >= b.protein_g ? a : b))
  if (energy !== protein) return shown
  const name = energy.food_name
  const pt = `Entre os itens registrados, ${name} tem a maior contribuição de energia e ${name} a maior contribuição de proteína. Mudar uma porção afeta a energia e os nutrientes; compare os itens antes de decidir o que ajustar.`
  const en = `Among the recorded items, ${name} has the largest energy contribution and ${name} the largest protein contribution. Changing a portion affects both energy and nutrients; compare the items before deciding what to adjust.`
  const single = items.length === 1
  return shown
    .replace(
      pt,
      single
        ? `A porção de ${name} define a energia e a proteína deste registro; mudar a quantidade muda as duas.`
        : `Entre os itens registrados, ${name} tem a maior contribuição de energia e de proteína. Mudar uma porção afeta a energia e os nutrientes; compare os itens antes de decidir o que ajustar.`,
    )
    .replace(
      en,
      single
        ? `The portion of ${name} sets the energy and protein of this record; changing the amount changes both.`
        : `Among the recorded items, ${name} has the largest contribution of both energy and protein. Changing a portion affects both energy and nutrients; compare the items before deciding what to adjust.`,
    )
}

export function renderConversationFeedbackPresentationV3Sections(
  raw: RegistrationFeedbackV3,
  policy: Policy,
  photoReview: readonly string[],
  viewerDate: string,
  educationText: string | null = null,
  educationPending = false,
): readonly ConversationFeedbackV3Section[] {
  const { saved, display, limited } = maskHistoricalRegistrationFeedbackV3(raw, policy)
  const en = saved.locale === 'en'
  const { kcal, g, amount } = formatters(en)
  const when = relativeConversationDay(saved.local_date, viewerDate, en)
  const today = when === 'hoje' || when === 'today'
  const r = saved.registration
  const macros = (v: FeedbackV3Nutrients) =>
    `${kcal(v.kcal)} kcal · P ${g(v.protein_g)} g · C ${g(v.carbs_g)} g · ${en ? 'F' : 'G'} ${g(v.fat_g)} g`

  let record: ConversationFeedbackV3Section
  if (r.kind === 'meal') {
    const meal = (en ? MEAL_EN : MEAL_PT)[r.meal_kind]
    const partial = photoReview.length > 0
    const head = en
      ? `I recorded ${partial ? 'part of ' : ''}${meal}${today ? '' : ` ${when}`}:`
      : `Registrei ${partial ? `parte ${meal.startsWith('seu') ? 'do' : 'da'} ` : ''}${meal}${today ? '' : ` de ${when}`}:`
    const lines = r.items.map((item) => {
      const composite =
        item.nutrition_source === 'canonical_composite'
          ? en
            ? ' (estimated composition, editable)'
            : ' (composição estimada, editável)'
          : ''
      return `${item.food_name}, ${quantityText(item, en, amount)}: ${macros(item)}${composite}`
    })
    const total = `${en ? 'Meal total' : 'Total da refeição'}: ${macros(r.totals)}`
    const review = partial
      ? [
          en
            ? `Still to review: ${photoReview.join(', ')}. If you want, record only what was left out.`
            : `Ficou para revisar: ${photoReview.join(', ')}. Se quiser, registre só o que ficou de fora.`,
        ]
      : []
    record = {
      key: 'record',
      text: [head, ...lines, total, ...review].join('\n'),
      facts: {
        kind: 'meal',
        meal_kind: r.meal_kind,
        items: r.items.map((item) => ({
          name: item.food_name,
          quantity: {
            value: item.quantity.value,
            unit: item.quantity.unit,
            estimated: item.quantity.estimated,
          },
          kcal: item.kcal,
          protein_g: item.protein_g,
          carbs_g: item.carbs_g,
          fat_g: item.fat_g,
          nutrition_source: item.nutrition_source,
        })),
        totals: r.totals,
        review: [...photoReview],
      },
    }
  } else {
    const parts = [
      r.workout_type,
      r.duration_min === null ? null : `${kcal(r.duration_min)} min`,
      r.intensity,
    ].filter((part): part is string => part !== null)
    record = {
      key: 'record',
      text: [
        en
          ? `I recorded your activity${today ? '' : ` ${when}`}: ${parts.join(' · ')}.`
          : `Registrei sua atividade${today ? '' : ` de ${when}`}: ${parts.join(' · ')}.`,
        r.estimated_kcal === null
          ? en
            ? 'Estimated expenditure unavailable.'
            : 'Gasto estimado indisponível.'
          : `${en ? 'Estimated expenditure' : 'Gasto estimado'}: ${kcal(r.estimated_kcal)} kcal.`,
      ].join('\n'),
      facts: {
        kind: 'workout',
        workout_type: r.workout_type,
        duration_min: r.duration_min,
        intensity: r.intensity,
        estimated_kcal: r.estimated_kcal,
      },
    }
  }

  const d = display.day
  const b = display.block
  const dayLines: string[] = []
  if (!d)
    dayLines.push(
      en
        ? 'The summary of this day is unavailable; your record was saved.'
        : 'O resumo deste dia está indisponível; seu registro foi salvo.',
    )
  else {
    dayLines.push(en ? `Your day ${when}:` : `Seu dia ${when === 'hoje' ? 'hoje' : `de ${when}`}:`)
    dayLines.push(
      d.targets.calories_kcal === null || d.calorie_percentage === null
        ? `${en ? 'Consumed' : 'Consumido'} ${kcal(d.consumed.calories_kcal)} kcal`
        : `${en ? 'Consumed' : 'Consumido'} ${kcal(d.consumed.calories_kcal)} ${en ? 'of' : 'de'} ${kcal(d.targets.calories_kcal)} kcal (${kcal(d.calorie_percentage)}%)`,
    )
    if (d.food_excess_kcal !== null && d.food_excess_kcal > 0)
      dayLines.push(
        en
          ? `${kcal(d.food_excess_kcal)} kcal over the target, food only`
          : `Excedente de ${kcal(d.food_excess_kcal)} kcal, só alimentação`,
      )
    else if (d.remaining_food_kcal !== null)
      dayLines.push(
        en
          ? `${kcal(d.remaining_food_kcal)} kcal left to the target, food only`
          : `Restam ${kcal(d.remaining_food_kcal)} kcal para a meta, só alimentação`,
      )
    dayLines.push(
      d.targets.protein_g === null || d.protein_percentage === null
        ? `${en ? 'Protein' : 'Proteína'} ${g(d.consumed.protein_g)} g`
        : `${en ? 'Protein' : 'Proteína'} ${g(d.consumed.protein_g)} ${en ? 'of' : 'de'} ${g(d.targets.protein_g)} g (${kcal(d.protein_percentage)}%)`,
    )
    // The approved 20/05 wording is weight-loss guidance: only for an
    // unrestricted recomposição day with its block shown. Otherwise the
    // neutral v2 fact that exercise does not add food (CALCULO-MPP §2c).
    if (d.exercise_kcal !== null && d.exercise_kcal > 0)
      dayLines.push(
        !limited && d.current_protocol === 'recomposicao' && display.block.status === 'available'
          ? en
            ? `Exercise ${kcal(d.exercise_kcal)} kcal: speeds up the process, does not free more food`
            : `Exercício ${kcal(d.exercise_kcal)} kcal: acelera o processo, não libera comer mais`
          : en
            ? `Exercise ${kcal(d.exercise_kcal)} kcal. It does not increase the food budget`
            : `Exercício ${kcal(d.exercise_kcal)} kcal. Esse gasto não aumenta a comida disponível`,
      )
    else if (d.exercise_kcal === null && d.exercise_energy.status === 'unavailable')
      dayLines.push(en ? 'Exercise expenditure unavailable' : 'Gasto do exercício indisponível')
  }
  if (b.status === 'available')
    dayLines.push(
      `${en ? 'Block 7,700' : 'Bloco 7.700'}: ${kcal(b.current_kcal)} ${en ? 'of' : 'de'} ${kcal(b.target_kcal)} kcal (${kcal(b.percentage)}%)${b.completed_blocks > 0 ? (en ? ` · completed blocks: ${kcal(b.completed_blocks)}` : ` · blocos concluídos: ${kcal(b.completed_blocks)}`) : ''}`,
    )
  else if (b.status === 'protected')
    dayLines.push(
      en ? 'Long-term guidance is paused.' : 'As orientações de longo prazo estão pausadas.',
    )
  const day: ConversationFeedbackV3Section = {
    key: 'day',
    text: dayLines.join('\n'),
    facts: { day: d, block: b },
  }

  const education: ConversationFeedbackV3Section =
    // C2: never over the clinical pause text, which the mask keeps "available".
    display.education.status === 'available' && display.guidance === 'available' && educationText
      ? { key: 'education', text: educationText, facts: { status: 'available' } }
      : display.education.status === 'available'
        ? {
            key: 'education',
            text: fixedEducationInBubbles(
              display.education.text
                .replace(
                  ' Seu bloco de longo prazo usa dias consolidados, sem crédito imediato por este registro.',
                  ' Seu bloco de longo prazo conta os dias já fechados; este registro não gera crédito imediato.',
                )
                .replace(
                  ' Your long-term block uses consolidated days, not an immediate credit for this record.',
                  ' Your long-term block counts days already closed; this record gives no immediate credit.',
                ),
              r,
            ),
            facts: {
              status:
                educationPending && display.guidance === 'available' ? 'pending' : 'available',
            },
          }
        : {
            key: 'education',
            text: en ? 'Your record is saved.' : 'Seu registro está salvo.',
            facts: { status: 'unavailable' },
          }
  return workoutSnapshot([record, day, education])
}

/** The same receipt, policy and provenance as the v2 the server proved, in
 * the v3 bubbles. Never computed from client input. */
export function conversationFeedbackPresentationV3(
  v2: ConversationFeedbackPresentationV2,
  canonical: RegistrationFeedbackV3,
  photoReview: readonly string[],
  viewerDate: string,
  /** C2: the stored model comment, when there is one (see registration-education-v2). */
  educationText: string | null = null,
  educationPending = false,
): ConversationFeedbackPresentationV3 {
  return workoutSnapshot({
    schema: 'conversation.feedback-presentation.v3',
    mode: 'historical',
    assistant: 'Flow AI',
    original: v2.original,
    status: 'available',
    format: 'bubbles',
    viewer_date: viewerDate,
    sections: renderConversationFeedbackPresentationV3Sections(
      canonical,
      v2.current_policy,
      photoReview,
      viewerDate,
      educationText,
      educationPending,
    ),
    current_policy: v2.current_policy,
    provenance: v2.provenance,
  })
}
