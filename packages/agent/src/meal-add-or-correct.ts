/**
 * C4 — "Adiciono ou corrijo?" (P07-092, 18/05, print elogiado pelo Roberto:
 * "resolve o problema de dobrar as refeições por correções").
 *
 * A regra que o app segue quando um relato novo chega, escrita aqui para ser
 * travada por teste (como `chatRecordCorrectionEdit`): quem tem as refeições
 * do dia é o app; o servidor não as lê para isso.
 *
 * Pergunta só quando a mesma refeição (café, almoço, lanche, jantar, ceia) foi
 * registrada HÁ POUCO (até 2 horas antes). Os botões:
 * - "Adicionar": confirma o relato novo como sempre; o anterior fica.
 * - "Corrigir": apaga os itens anteriores dessa refeição dentro da janela
 *   (o DELETE da tela do registro, 1 a 30 itens) e só depois confirma o
 *   relato novo. Se apagar falhar, nada é confirmado; se a confirmação falhar,
 *   o relato continua pendente e pode ser confirmado de novo.
 * Itens mais antigos que a janela, de outra refeição, sem tipo ou "outro"
 * nunca entram.
 */

export type MealAddOrCorrectMealType = 'cafe' | 'almoco' | 'lanche' | 'jantar' | 'ceia'

export interface MealAddOrCorrectItem {
  readonly id: string
  readonly food_name: string
  readonly meal_type: string | null
  /** ISO 8601 com fuso. */
  readonly logged_at: string
}
export interface MealAddOrCorrectDraft {
  readonly meal_type: string | null
}
export interface MealAddOrCorrectQuestion {
  readonly kind: 'add_or_correct'
  readonly meal_type: MealAddOrCorrectMealType
  readonly text: string
  readonly add_label: string
  readonly correct_label: string
  /** O que "Corrigir" apaga antes de confirmar o relato novo. */
  readonly correct_removes: readonly string[]
  readonly earlier_names: readonly string[]
}

export const MEAL_ADD_OR_CORRECT_WINDOW_MS = 2 * 60 * 60 * 1000
const MAX_REMOVED = 30

const LABELS: Record<MealAddOrCorrectMealType, { pt: string; en: string; article: 'o' | 'a' }> = {
  cafe: { pt: 'café da manhã', en: 'breakfast', article: 'o' },
  almoco: { pt: 'almoço', en: 'lunch', article: 'o' },
  lanche: { pt: 'lanche', en: 'snack', article: 'o' },
  jantar: { pt: 'jantar', en: 'dinner', article: 'o' },
  ceia: { pt: 'ceia', en: 'late snack', article: 'a' },
}
const isMealType = (value: string | null): value is MealAddOrCorrectMealType =>
  value !== null && Object.hasOwn(LABELS, value)

function list(names: readonly string[], conjunction: string): string {
  if (names.length <= 1) return names[0] ?? ''
  return `${names.slice(0, -1).join(', ')} ${conjunction} ${names.at(-1)}`
}

export function mealAddOrCorrectQuestion(
  todayItems: readonly MealAddOrCorrectItem[],
  draft: MealAddOrCorrectDraft,
  now: Date,
  locale: 'pt-BR' | 'en' = 'pt-BR',
): MealAddOrCorrectQuestion | null {
  const type = draft.meal_type
  if (!isMealType(type)) return null
  const at = now.getTime()
  if (!Number.isFinite(at)) return null
  const earlier = todayItems.filter((item) => {
    if (item.meal_type !== type) return false
    const logged = Date.parse(item.logged_at)
    return Number.isFinite(logged) && logged <= at && at - logged <= MEAL_ADD_OR_CORRECT_WINDOW_MS
  })
  if (earlier.length === 0 || earlier.length > MAX_REMOVED) return null
  const names = [...new Set(earlier.map((item) => item.food_name.trim()).filter(Boolean))]
  if (names.length === 0) return null
  const label = LABELS[type]
  if (locale === 'en') {
    const meal = label.en
    return {
      kind: 'add_or_correct',
      meal_type: type,
      text: `You logged a ${meal} a little while ago (${list(names, 'and')}). Is this one more ${meal}, or does it correct what I logged? Correct removes ${list(names, 'and')} and keeps only this one.`,
      add_label: 'Add',
      correct_label: 'Correct',
      correct_removes: earlier.map((item) => item.id),
      earlier_names: names,
    }
  }
  const meal = label.pt
  const one = label.article === 'a' ? 'uma' : 'um'
  const that = label.article === 'a' ? 'a' : 'o'
  return {
    kind: 'add_or_correct',
    meal_type: type,
    text: `Você já registrou ${one} ${meal} há pouco (${list(names, 'e')}). Este é mais ${one} ${meal} ou corrige ${that} que registrei antes? Corrigir apaga ${list(names, 'e')} e fica só este.`,
    add_label: 'Adicionar',
    correct_label: 'Corrigir',
    correct_removes: earlier.map((item) => item.id),
    earlier_names: names,
  }
}
