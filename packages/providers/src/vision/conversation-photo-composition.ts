import { z } from 'zod'
import type { VisionMealAnalysis } from './gemini.js'

type Observations = VisionMealAnalysis['items']

type CompositionReview =
  | { kind: 'kibbeh'; portion: number; filling: number; count: string }
  | { kind: 'acaraje'; portion: number; accompaniments: number[]; count: string }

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
  const accompaniments = names.flatMap((name, index) =>
    /^(?:vatapa|caruru|camarao seco|vinagrete)\b/u.test(name) ? [index] : [],
  )
  if (acaraje >= 0 && accompaniments.length)
    return {
      kind: 'acaraje',
      portion: acaraje,
      accompaniments,
      count: countPrefix.exec(names[acaraje] ?? '')?.[0] ?? '',
    }
  return null
}

const prompts: Record<CompositionReview['kind'], string> = {
  kibbeh: `Faça uma segunda inspeção da MESMA foto. Observe se o creme branco está dentro dos quibes fritos ou se é outra porção ao lado. Recheio que escorre do corte continua sendo parte do quibe. Não presuma o recheio pela receita nem trate a cor branca como prova de requeijão.
Responda apenas JSON. Se o creme for requeijão e os quibes forem visivelmente um grupo da mesma preparação recheada, retorne {"relation":"inside","filling":"requeijao","total_g":ESTIMATIVA_EM_GRAMAS_DO_GRUPO_COM_RECHEIO}. Estime o peso inteiro sem somar o mesmo creme de novo.
Se o creme estiver em uma porção externa distinta, retorne {"relation":"separate"}. Em caso de dúvida sobre o recheio, a relação ou a porção inteira, retorne {"relation":"unclear"}.`,
  acaraje: `Faça uma segunda inspeção da MESMA foto. Separe recheios dentro do acarajé de acompanhamentos realmente servidos fora da unidade. Recheio visível no corte faz parte da unidade. A lista de observações abaixo é apenas referência para os índices, não é prova de que as porções estejam separadas.
Responda apenas JSON. Use {"relation":"separate"} quando os bolinhos e TODOS os acompanhamentos listados forem porções separadas. Se o acarajé tiver recheio, retorne {"relation":"combined","external_indices":[ÍNDICES]}. Em caso de dúvida, retorne {"relation":"unclear","external_indices":[ÍNDICES]}. Inclua apenas índices dos acompanhamentos visivelmente servidos fora do acarajé, ou [] se nenhum estiver confirmado. Não acrescente alimentos nem estime outro peso.`,
}

export function conversationPhotoCompositionPrompt(
  review: CompositionReview,
  items: Observations,
): string {
  const prompt = prompts[review.kind]
  if (review.kind === 'kibbeh') return prompt
  const observations = review.accompaniments.map((index) => ({ index, name: items[index]?.name }))
  return `${prompt}\nObservações com índices: ${JSON.stringify(observations)}`
}

const separate = z.object({ relation: z.literal('separate') }).strict()
const potentiallyOverlapping = z
  .object({
    relation: z.enum(['combined', 'unclear']),
    external_indices: z.array(z.number().int().nonnegative()).max(30).optional(),
  })
  .strict()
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
    const overlapping = potentiallyOverlapping.safeParse(answer)
    const confirmedExternal = overlapping.success ? (overlapping.data.external_indices ?? []) : []
    const external =
      confirmedExternal.every((index) => review.accompaniments.includes(index)) &&
      new Set(confirmedExternal).size === confirmedExternal.length
        ? new Set(confirmedExternal)
        : new Set<number>()
    return items.map((item, index) => {
      if (index === review.portion)
        return isSeparate
          ? { ...item, name: `${review.count}bolinho de acarajé` }
          : { ...item, name: `${review.count}acarajé inteiro ou bolinho de acarajé`, confidence: 0 }
      if (!isSeparate && review.accompaniments.includes(index) && !external.has(index))
        return { ...item, confidence: 0 }
      return item
    })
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
