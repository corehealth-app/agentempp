/** Extract observations from the classified ordinary-purpose envelope without
 * rewriting its immutable stored bytes or granting consumption/performance. */
import { parseConversationImageResult } from '@mpp/providers/vision/conversation-image-result'
import { z } from 'zod'

/** A photo alone cannot distinguish oil or the cooking surface for a plain steak. */
function unconfirmedPhotoSteakName(name: string): string | null {
  const plainSteak =
    /^bifes?(?: bovinos?| de carne bovina)?(?: fritos?| grelhados?| na frigideira| na chapa)?$/u
  return plainSteak.test(name) ? 'bife bovino' : null
}

/** The type of an isolated, unlabeled cheese needs the person's confirmation. */
function unconfirmedPhotoCheeseName(name: string): string | null {
  const cheese = name.replace(/^(?:\d+ )?fatias? (?:finas? )?de /u, '')
  const standalone = /^(?:queijos?|mussarelas?|mucarelas?|mozarelas?|mozzarellas?)\b/u
  const englishCheese = /^(?:melted |sliced )?cheese$/u
  if (!standalone.test(cheese) && !englishCheese.test(cheese)) return null
  if (/^queijo quente\b|\b(?:com|e|rechead[oa]s?)\b/u.test(cheese)) return null
  return /\b(?:derretid[oa]s?|melted)\b/u.test(cheese) ? 'queijo derretido' : 'queijo'
}

/** Name shown for an observation that needs a user answer before calculation. */
export function unconfirmedPhotoFoodName(name: string): string | null {
  const normalized = name
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .trim()
    .replace(/\s+/gu, ' ')
  return unconfirmedPhotoSteakName(normalized) ?? unconfirmedPhotoCheeseName(normalized)
}

export function conversationPhotoDomainAllowed(
  kind: string,
  processed: unknown,
  domain: 'meal.report' | 'workout.report',
): boolean {
  if (kind !== 'conversation_photo')
    return (
      domain === 'meal.report' ? ['meal_photo', 'audio_note'] : ['gym_photo', 'audio_note']
    ).includes(kind)
  try {
    const value = parseConversationImageResult(processed)
    return (
      value.status === 'ready' &&
      (domain === 'meal.report'
        ? value.classification === 'meal' ||
          (value.classification === 'nutrition_label' &&
            value.analysis.type === 'nutrition_label' &&
            typeof value.analysis.product_name === 'string' &&
            value.analysis.product_name.trim().length > 0 &&
            value.analysis.product_name.length <= 240)
        : value.classification === 'equipment')
    )
  } catch {
    return false
  }
}

export function conversationMealMediaAnalysis(media: {
  kind: string
  processing_result: unknown
}): Record<string, unknown> {
  if (media.kind !== 'conversation_photo')
    return z.record(z.unknown()).parse(media.processing_result)
  const value = parseConversationImageResult(media.processing_result)
  if (value.status !== 'ready' || value.classification === 'equipment')
    throw new Error('Ordinary photo is not a meal observation')
  const analysis = value.analysis
  if (analysis.type === 'meal') return { ...analysis }
  if (analysis.type !== 'nutrition_label')
    throw new Error('Ordinary photo is not a meal observation')
  const name = z
    .string()
    .min(1)
    .max(240)
    .refine((v) => v.trim().length > 0)
    .parse(analysis.product_name)
  // A printed serving never supplies the consumed quantity. Zero is the existing
  // missing-portion observation sentinel, not a saved food or nutrition value.
  return {
    type: 'meal',
    items: [{ name, quantity_g_estimate: 0, confidence: analysis.confidence }],
    nutrition_label_visible: true,
    nutrition_label: { ...analysis },
  }
}
