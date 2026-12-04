// Reuse the existing meal_context field. Older readers still receive
// zero-confidence observations and cannot save a combined portion.
export const MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT = 'Foto com mais de uma porção individual'
export const SHARED_DISH_SERVING_CONTEXT = 'Porção individual não visível no recipiente'
export const UNVERIFIED_SERVING_CONTEXT = 'Porção individual a confirmar'

export const SHARED_PREPARATION_MISSING_QUANTITY = 'Porção consumida ainda não informada'

export function isSharedOrUnverifiedPhotoServing(context: unknown): boolean {
  return context === SHARED_DISH_SERVING_CONTEXT || context === UNVERIFIED_SERVING_CONTEXT
}

/** Opens a linked quantity question. The container's weight is never a portion. */
export function isSharedPreparationMissingQuantity(value: unknown): boolean {
  return (
    typeof value === 'object' &&
    value !== null &&
    'notes' in value &&
    value.notes === SHARED_PREPARATION_MISSING_QUANTITY &&
    'quantity_g_estimate' in value &&
    value.quantity_g_estimate === 0 &&
    'confidence' in value &&
    typeof value.confidence === 'number' &&
    value.confidence >= 0.8 &&
    value.confidence <= 1
  )
}
