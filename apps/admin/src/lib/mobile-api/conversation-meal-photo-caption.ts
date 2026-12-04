import { isSharedPreparationMissingQuantity } from '@mpp/providers/vision/conversation-photo-serving'
import type { MealInterpretationModelResult } from './conversation-meal-interpretation-contracts'

const weighedPortion =
  /^(?<report>(?:no (?:café da manhã|cafe da manha|almoço|almoco|jantar)(?: de hoje)?,? +)?(?:(?:hoje|agora) +)?(?:eu +)?(?:comi|consumi|ingeri)) +(?<quantity>(?:[1-9]\d{0,2}(?:\.\d{3})+(?:,\d{1,3})?|\d{1,4}(?:[.,]\d{1,3})?)) *(?<unit>g|gr|grs|gramas?|kg|quilos?)(?: +(?:de|da|do) +(?<name>[^.!?]{1,160}))?[.!]?$/diu
const groupedThousands = /^[1-9]\d{0,2}(?:\.\d{3})+(?:,\d{1,3})?$/u

function foodIdentity(name: string) {
  return name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/ +/gu, ' ')
}

/** The worker has identified one shared preparation and withheld its mass.
 * A complete first-person caption can supply grams for that same observation.
 * Every byte of the caption is accounted for, including a stated food name. */
export function sharedDishCaptionPortion(
  caption: string,
  observation: unknown,
  requireName = false,
) {
  if (
    !isSharedPreparationMissingQuantity(observation) ||
    typeof observation !== 'object' ||
    observation === null ||
    !('name' in observation) ||
    typeof observation.name !== 'string'
  )
    return null

  const match = weighedPortion.exec(caption)
  const indices = match?.indices?.groups
  const report = indices?.report
  const quantity = indices?.quantity
  const unit = indices?.unit
  const name = indices?.name
  if (!report || !quantity || !unit || (requireName && !name)) return null
  if (name && foodIdentity(caption.slice(...name)) !== foodIdentity(observation.name)) return null

  const rawAmount = caption.slice(...quantity)
  const amount = groupedThousands.test(rawAmount) ? rawAmount.replaceAll('.', '') : rawAmount
  const unitText = caption.slice(...unit).toLowerCase()
  const grams = Number(amount.replace(',', '.')) * (/^(?:kg|quilos?)$/u.test(unitText) ? 1000 : 1)
  if (!Number.isFinite(grams) || grams <= 0 || grams > 9999) return null

  type Span = MealInterpretationModelResult['sources'][number]['spans'][number]
  const spans: Span[] = []
  let cursor = 0
  const add = ([start, end]: [number, number], kind: Span['kind'], foodIndex: number | null) => {
    if (cursor < start)
      spans.push({ start: cursor, end: start, kind: 'separator', food_index: null })
    spans.push({ start, end, kind, food_index: foodIndex })
    cursor = end
  }
  add(report, 'report', null)
  add(quantity, 'quantity', 0)
  add(unit, 'unit', 0)
  if (name) add(name, 'food', 0)
  if (cursor < caption.length) add([cursor, caption.length], 'separator', null)

  const ref = ([start, end]: [number, number]) => ({ unit: 'media_caption' as const, start, end })
  return {
    grams,
    name: name ? caption.slice(...name) : observation.name,
    source: { unit: 'media_caption', classification: 'reported', spans, visual_indexes: [] },
    food: {
      index: 0,
      name: name ? ref(name) : null,
      quantity: ref(quantity),
      unit: ref(unit),
      visual_index: 0,
    },
  } satisfies {
    grams: number
    name: string
    source: MealInterpretationModelResult['sources'][number]
    food: MealInterpretationModelResult['foods'][number]
  }
}
