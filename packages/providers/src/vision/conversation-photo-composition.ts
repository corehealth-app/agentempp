import { z } from 'zod'
import type { VisionMealAnalysis } from './gemini.js'

type Observations = VisionMealAnalysis['items']

type CompositionReview =
  | { kind: 'kibbeh'; portion: number; filling: number; count: string }
  | { kind: 'acaraje'; portion: number; count: string }

const countPrefix = /^(\d+\s*[x×]\s*)/u
const wording = (name: string) =>
  name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/\s+/gu, ' ').trim()

export function findConversationPhotoCompositionReview(
  items: Observations,
): CompositionReview | null {
  const names = items.map((item) => wording(item.name))
  const kibbeh = names.flatMap((name, index) =>
    /^(?:\d+\s*[x×]\s*)?(?:quibes?|kibes?) fritos?$/u.test(name) ? [index] : [],
  )
  const creamCheese = names.flatMap((name, index) =>
    /^(?:requeijao(?: cremoso)?|catupiry)$/u.test(name) ? [index] : [],
  )
  const portion = kibbeh[0]
  const filling = creamCheese[0]
  if (kibbeh.length === 1 && creamCheese.length === 1 && portion != null && filling != null)
    return {
      kind: 'kibbeh',
      portion,
      filling,
      count: countPrefix.exec(names[portion] ?? '')?.[0] ?? '',
    }

  const acaraje = names.findIndex((name) =>
    /^(?:\d+\s*[x×]\s*)?(?:mini )?acarajes?(?: fritos?)?$/u.test(name),
  )
  const accompanied = names.some((name) =>
    /^(?:vatapa|caruru|camarao seco|vinagrete)\b/u.test(name),
  )
  if (acaraje >= 0 && accompanied)
    return {
      kind: 'acaraje',
      portion: acaraje,
      count: countPrefix.exec(names[acaraje] ?? '')?.[0] ?? '',
    }
  return null
}

const prompts: Record<CompositionReview['kind'], string> = {
  kibbeh: `Faça uma segunda inspeção da MESMA foto. Observe se o creme branco está dentro dos quibes fritos ou se é outra porção ao lado. Recheio que escorre do corte continua sendo parte do quibe. Não presuma o recheio pela receita nem trate a cor branca como prova de requeijão.
Responda apenas JSON. Se o creme for requeijão e os quibes forem visivelmente um grupo da mesma preparação recheada, retorne {"relation":"inside","filling":"requeijao","total_g":ESTIMATIVA_EM_GRAMAS_DO_GRUPO_COM_RECHEIO}. Estime o peso inteiro sem somar o mesmo creme de novo.
Se o creme estiver em uma porção externa distinta, retorne {"relation":"separate"}. Em caso de dúvida sobre o recheio, a relação ou a porção inteira, retorne {"relation":"unclear"}.`,
  acaraje: `Faça uma segunda inspeção da MESMA foto. Observe se os bolinhos de acarajé estão inteiros e fechados, com vatapá, caruru, camarão seco ou vinagrete em montes separados, ou se são unidades montadas com recheio dentro. Examine os contornos dos bolinhos e os pontos de contato.
Responda apenas JSON. Use {"relation":"separate"} somente se os bolinhos estiverem claramente separados dos acompanhamentos, {"relation":"combined"} se estiverem recheados ou montados, ou {"relation":"unclear"} se não puder distinguir. Não estime um novo peso e não acrescente alimentos.`,
}

export function conversationPhotoCompositionPrompt(review: CompositionReview): string {
  return prompts[review.kind]
}

const separate = z.object({ relation: z.literal('separate') }).strict()
const stuffed = z
  .object({
    relation: z.literal('inside'),
    filling: z.literal('requeijao'),
    total_g: z.number().finite().positive().max(9999),
  })
  .strict()

export function applyConversationPhotoCompositionReview(
  items: Observations,
  review: CompositionReview,
  answer: unknown,
): Observations {
  const portion = items[review.portion]
  if (!portion) return items
  const isSeparate = separate.safeParse(answer).success
  if (review.kind === 'acaraje') {
    const clarified = isSeparate
      ? { ...portion, name: `${review.count}bolinho de acarajé` }
      : { ...portion, name: `${review.count}acarajé inteiro ou bolinho de acarajé`, confidence: 0 }
    return items.map((item, index) => (index === review.portion ? clarified : item))
  }

  const filling = items[review.filling]
  if (!filling || isSeparate) return items
  const confirmed = stuffed.safeParse(answer)
  if (confirmed.success) {
    // The total from the second look already includes the filling. Do not add
    // the first estimates, because the initial "quibe" could already include it.
    const combined = {
      ...portion,
      name: `${review.count}quibe frito com requeijão`,
      quantity_g_estimate: confirmed.data.total_g,
      confidence: Math.min(portion.confidence, filling.confidence),
    }
    return items.flatMap((item, index) =>
      index === review.filling ? [] : [index === review.portion ? combined : item],
    )
  }
  return items.map((item, index) => {
    if (index === review.portion)
      return { ...item, name: `${review.count}quibe frito com recheio a confirmar`, confidence: 0 }
    if (index === review.filling) return { ...item, confidence: 0 }
    return item
  })
}
