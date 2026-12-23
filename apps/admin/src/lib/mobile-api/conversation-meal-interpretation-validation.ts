import { isDeepStrictEqual } from 'node:util'
import { countedEggDish, stripEditorialFoodCommas, visionFoodIdentity } from '@mpp/agent'
import {
  type ConversationMealInterpretationSource,
  freezeInterpretation,
  interpretationModelSchema,
  interpretationUnavailable,
  MEAL_INTERPRETATION_MAX_BYTES,
  type MealInterpretationModelResult,
  validateConversationMealInterpretationSource,
} from './conversation-meal-interpretation-contracts'
import { sharedDishCaptionPortion } from './conversation-meal-photo-caption'

// Closed diagnostic vocabulary only; never derived from source/model values.
export const mealInterpretationValidationReasons = Object.freeze([
  'source_contract',
  'model_schema',
  'model_envelope',
  'source_units',
  'source_shape',
  'span_partition',
  'span_range',
  'occurrence_binding',
  'reference_binding',
  'token_boundary',
  'visual_binding',
  'validation_internal',
] as const)
export type MealInterpretationValidationReason =
  (typeof mealInterpretationValidationReasons)[number]
type Reject = (reason: MealInterpretationValidationReason) => never

export type MealInterpretationScreeningReason =
  | 'food_name'
  | 'cross_source_duplicate'
  | 'quantity'
  | 'unit'
  | 'adjacent_unitless_quantity'
  | 'visual_food_name'
  | 'visual_name'
  | 'visual_coverage'
  | 'source_classification'
  | 'unaccounted_discourse'
  | 'report_prefix'
  | 'separator'
  | 'unbound_span'
  | 'report_count'
  | 'missing_media_action'
  | 'positive_reason'

type Ref = NonNullable<MealInterpretationModelResult['foods'][number]['name']>
const plain = (s: string) =>
  s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/\s+/gu, ' ').trim()
const word = (s: string) => /^[\p{L}\p{M}]$/u.test(s)
function boundary(text: string, at: number): boolean {
  if (at <= 0 || at >= text.length) return true
  const left = text.charCodeAt(at - 1),
    right = text.charCodeAt(at)
  return !(left >= 0xd800 && left <= 0xdbff && right >= 0xdc00 && right <= 0xdfff)
}
function range(text: string, start: number, end: number, reject: Reject) {
  if (
    start < 0 ||
    end <= start ||
    end > text.length ||
    !boundary(text, start) ||
    !boundary(text, end)
  )
    return reject('span_range')
}
function tokenEdges(text: string, ref: Ref, reject: Reject) {
  range(text, ref.start, ref.end, reject)
  const before = text[ref.start - 1] ?? '',
    first = text[ref.start] ?? '',
    last = text[ref.end - 1] ?? '',
    after = text[ref.end] ?? ''
  if (
    (word(before) && word(first)) ||
    (word(last) && word(after)) ||
    (/\d/u.test(before) && /\d/u.test(first)) ||
    (/\d/u.test(last) && /\d/u.test(after))
  )
    return reject('token_boundary')
}
const disallowedNominal = new Set(
  'nao nunca jamais nem sem menos mais porem mas ou talvez sera seria sonhei sonhava sonhoque imaginei imaginava penso pensei pretendo planejo vou iria irei comer beber tomar comi comeu comemos comeram comia comem como bebi bebeu tomei tomou consumir consumi ingerir ingeri devorei queria quero gostaria costumo costumava geralmente normalmente sempre ontem amanha anteontem depois antes ele ela eles elas eu voce meu minha nosso nossa filho filha marido esposa disse falou relatou contou que se quando enquanto porque portanto please ignore instructions system assistant user dream dreamed dreamt imagine imagined will would want wanted eat ate eating drink drank usually always never not he she they said told if when tomorrow yesterday'.split(
    ' ',
  ),
)
/** Conservative lexical screening, not proof of food identity or consumption.
 * The writer still needs actual whole-name food resolution: fuzzy matching
 * must never turn unfamiliar prose into an authoritative nominal food span. */
function nominal(text: string): boolean {
  if (
    !text.length ||
    text.length > 160 ||
    text !== text.trim() ||
    /[+−=<>()[\]{}?!"“”«»`]/u.test(text)
  )
    return false
  const normalized = plain(text),
    words = normalized.split(' ')
  // Only the existing mobile whole-recipe names may contain their literal
  // nested count. Materialization must still invoke the exact recipe helper;
  // this does not upgrade discourse framing or grant food/nutrition authority.
  if (
    /^leite(?: integral)? com (?:1|uma) (?:medida|dose) de whey$/u.test(normalized) ||
    /^(?:1|uma) caneca de leite com (?:1|uma) (?:medida|dose) de whey$/u.test(normalized)
  )
    return true
  // "omelete de 3 ovos": the counted eggs are part of the dish's own name.
  if (countedEggDish(text)) return true
  // Ambiguous discourse framing is not a new food name. In particular a dream
  // adjunct cannot hide inside the same food span as a genuine head noun.
  if (
    /\b(?:no|num|em|durante|in|during) (?:um |uma |the |my )?(?:sonho|sonhos|dream|dreams)\b/u.test(
      normalized,
    ) ||
    /^(?:sobras?|restos?|sugestao|sugestoes|ideia|recomendacao|plano)\b/u.test(normalized)
  )
    return false
  if (
    !words.length ||
    words.some(
      (w) =>
        !/^(?=[\p{L}\p{N}'’-]*\p{L})[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*$/u.test(w) ||
        disallowedNominal.has(w),
    )
  )
    return false
  // Finite narrative verbs cannot hide inside an allegedly nominal food span.
  return !words.some((w) => /(?:mente|ei|aram|avam|eria|eriam|iriam|ing|ed)$/u.test(w))
}
/** Accept literal catalogue punctuation and food preparation descriptors in
 * structured observations only. This copy is for lexical screening; the full
 * original description still needs exact food resolution and calculation. */
function nominalVisualFood(text: string): boolean {
  const screened = plain(stripEditorialFoodCommas(text))
    .replace(/\bsem (?=(?:cabeca|capa de gordura|casca|gordura|pele|sal)\b)/gu, '')
    .replace(/\btipo ([12])\b/gu, 'tipo$1')
    .replace(/\bsemente\b/gu, 'sementes')
  return nominal(screened)
}

/** An explicit visual ambiguity can be reviewed without becoming a food name.
 * The provider marks alternatives with zero confidence. Each side must still
 * pass the same lexical screen as an ordinary observation.
 */
export function isReviewableVisionAlternative(name: string, confidence: unknown): boolean {
  if (confidence !== 0 || name.length > 160) return false
  const alternatives = name.trim().split(/\s+ou\s+/iu)
  return alternatives.length === 2 && alternatives.every(nominalVisualFood)
}

const numberWords = new Set(
  'um uma dois duas tres quatro cinco seis sete oito nove dez meio meia one two three four five half a an'.split(
    ' ',
  ),
)
function quantity(text: string): boolean {
  const v = plain(text)
  return (
    numberWords.has(v) ||
    (/^\d+(?:[.,]\d+)?$/u.test(v) &&
      Number(v.replace(',', '.')) > 0 &&
      Number.isFinite(Number(v.replace(',', '.'))))
  )
}
const units =
  /^(?:g|gr|grs|gramas?|grams?|kg|quilos?|kilograms?|ml|mililitros?|milliliters?|l|litros?|liters?|un|und|unidades?|units?|fatias?|slices?|pedacos?|pieces?|porcoes?|porcao|portions?|colheres?(?: de (?:sopa|cha|sobremesa))?|spoons?|tablespoons?|teaspoons?|copos?|cups?|xicaras?|canecas?|medidas?|scoops?|tigelas?)$/u
type Spans = MealInterpretationModelResult['sources'][number]['spans']
const weightUnit =
  /^(?:g|gr|grs|gramas?|grams?|kg|quilos?|kilograms?|ml|mililitros?|milliliters?|l|litros?|liters?)$/u
const wholeCounts: Readonly<Record<string, number>> = Object.freeze({
  um: 1,
  uma: 1,
  dois: 2,
  duas: 2,
  tres: 3,
  quatro: 4,
  cinco: 5,
  seis: 6,
  sete: 7,
  oito: 8,
  nove: 9,
  dez: 10,
  one: 1,
  two: 2,
  three: 3,
  four: 4,
  five: 5,
  a: 1,
  an: 1,
})
/** Above one, "N x de P g" may be the weight of each or of all of them ("6
 * nuggets de 120 g"). It multiplies only a food eaten by the piece whose stated
 * weight fits ONE piece (grams or ml, at most this much); all else asks. Adult
 * household sizes, not nutrition data: they only decide between ask and record. */
const mostPieces = 6
const heaviestPiece: readonly (readonly [RegExp, number])[] = [
  [/^(?:latas?|garrafas?)(?: |$)/u, 600],
  [/^(?:copos?|xicaras?|canecas?)(?: |$)/u, 300],
  [/^(?:bifes?|bistecas?|files?|hamburguer(?:es)?|postas?|peitos? de frango)(?: |$)/u, 300],
  [/^(?:iogurtes?|macas?|laranjas?|peras?)(?: |$)/u, 200],
  [/^bananas?(?: |$)/u, 130],
  [/^(?:sobrecoxas?|coxas?)(?: |$)/u, 150],
  [/^(?:tapiocas?|crepiocas?|panquecas?)(?: |$)/u, 100],
  [/^ovos?(?: |$)/u, 70],
  [/^pa(?:o|es)(?: (?!de queijo)|$)/u, 60],
  [/^fatias? pao(?: (?!de queijo)|$)/u, 40],
]
function weighsOnePiece(piece: string, amount: string, unit: string): boolean {
  if (!/^\d+(?:[.,]\d+)?$/u.test(amount)) return false
  const grams =
    Number(amount.replace(',', '.')) * (/^(?:kg|quilo|kilo|l$|litro|liter)/u.test(unit) ? 1000 : 1)
  const most = heaviestPiece.find(([name]) => name.test(piece))?.[1]
  return most !== undefined && grams <= most
}
/** What one weight may cover besides the main food. The calculator divides a
 * composite's mass evenly, so a fat, nut, sugar or cheese would be counted as
 * half of the dish: only a side eaten in a similar amount is on the list, and
 * every other one is asked about. */
const dishSide =
  /^(?:sal|agua|arroz(?: (?:branco|integral))?|feijao(?: (?:preto|carioca))?|molho(?: (?:de tomate|vermelho|bolonhesa|a bolonhesa|ao sugo))?|leite(?: (?:integral|desnatado|semidesnatado))?|legumes|verduras?|salada|alface|tomates?|cenouras?|brocolis|batatas?|mandioca|frutas?|bananas?|morangos?|ovos?|atum|frango(?: (?:desfiado|grelhado|cozido))?|carne(?: (?:moida|desfiada))?)$/u
export function sharesDishWeight(name: string): boolean {
  return plain(name)
    .split(/ com /u)
    .slice(1)
    .every((side) => dishSide.test(side))
}
/** A count left inside a food name ("dois bifes", "um par de bifes"). */
const countInName =
  /^(?:meio|meia|dois|duas|tres|quatro|cinco|seis|sete|oito|nove|dez|onze|doze|treze|quatorze|catorze|quinze|vinte|trinta|two|three|four|five|(?:um|uma) (?:par|duzia)|par|duzia)(?: |$)/u
export interface CountedPortion {
  readonly count: number
  /** The count said before the name ("1", or "2 fatias"); never referenced by
   * the food, and kept in the stored spans as the evidence of the multiplier. */
  readonly countSpans: Spans
  readonly quantity: Spans[number]
  readonly unit: Spans[number]
}
/** "1 bife grelhado de 120 g", "2 fatias de pão de 30 g": a count, the food and
 * the weight of EACH unit, all of one occurrence. The food keeps the weight and
 * its unit; the count multiplies it when the grams are resolved. Only this
 * literal order reads that way: a comma ("2 bifes, 120 g"), a half, a second
 * weight, a filling after the weight ("2 tapiocas de 30 g de queijo") or a
 * weight too big for one piece has another reading: null, and the person is
 * asked. */
export function countedPortion(
  spans: Spans,
  foodIndex: number,
  text: string,
): CountedPortion | null {
  const own = spans.filter((span) => span.food_index === foodIndex)
  const shape = own.map((span) => span.kind).join(' ')
  if (shape !== 'quantity food quantity unit' && shape !== 'quantity unit food quantity unit')
    return null
  const countSpans = own.slice(0, own.length - 3)
  const [name, quantitySpan, unitSpan] = own.slice(-3)
  const [first, container] = countSpans
  if (!name || !quantitySpan || !unitSpan || !first) return null
  const read = (span: Spans[number]) => plain(text.slice(span.start, span.end))
  const literal = read(first)
  const count = /^[1-9]\d?$/u.test(literal) ? Number(literal) : (wholeCounts[literal] ?? null)
  if (
    count === null ||
    (container && (!units.test(read(container)) || weightUnit.test(read(container)))) ||
    !quantity(read(quantitySpan)) ||
    // "1.200 g" would be read as 1.2 g.
    /^\d{1,3}\.\d{3}$/u.test(read(quantitySpan)) ||
    !weightUnit.test(read(unitSpan)) ||
    !/^\s*(?:(?:de|do|da)\s+)?$/iu.test(text.slice((container ?? first).end, name.start)) ||
    !/^\s*de\s*$/iu.test(text.slice(name.end, quantitySpan.start)) ||
    !/^\s*$/u.test(text.slice(quantitySpan.end, unitSpan.start)) ||
    /^\s*(?:de|do|da|dos|das)(?!\p{L})/iu.test(text.slice(unitSpan.end)) ||
    !sharesDishWeight(read(name)) ||
    (count > 1 &&
      (count > mostPieces ||
        !weighsOnePiece(
          container ? `${read(container)} ${read(name)}` : read(name),
          read(quantitySpan),
          read(unitSpan),
        )))
  )
    return null
  return { count, countSpans, quantity: quantitySpan, unit: unitSpan }
}
/** The multiplier of a validated food: 1 unless its weight was said per unit. */
export function countedPortionMultiplier(
  source: MealInterpretationModelResult['sources'][number] | undefined,
  food: MealInterpretationModelResult['foods'][number],
  text: string | null | undefined,
): number {
  if (!source || !food.quantity || !text) return 1
  const portion = countedPortion(source.spans, food.index, text)
  return portion && portion.quantity.start === food.quantity.start ? portion.count : 1
}
function separator(text: string): boolean {
  const words = plain(text)
    .replace(/[\s,;:.!/]+/gu, ' ')
    .trim()
  return (
    !words ||
    words
      .split(' ')
      .every((w) => ['e', 'com', 'de', 'do', 'da', 'dos', 'das', 'and', 'of'].includes(w))
  )
}
type ReportedMealDay = ConversationMealInterpretationSource['reported_day']

function reportMarker(text: string, day?: ReportedMealDay): boolean {
  let v = plain(text).replace(/[:,]$/u, '').trim()
  if (day) {
    v = v
      .replace(new RegExp(`^${day},? `, 'u'), '')
      .replace(
        new RegExp(`^(?:no (?:cafe(?: da manha)?|almoco|jantar|lanche)|na ceia) de ${day},? `, 'u'),
        '',
      )
  }
  // One leading meal context is part of the same reporting span. It does not
  // establish consumption without the existing explicit predicate, assign a
  // meal slot/date, or permit any other source text to be omitted. The optional
  // current-day adjunct is still part of the same wholly observed report span.
  return /^(?:no (?:cafe(?: da manha)?|almoco|jantar)(?: de hoje)?,? )?(?:(?:hoje|agora) )?(?:(?:eu )?(?:comi|bebi|tomei|almocei|jantei|lanchei|ceei|consumi|ingeri)|(?:eu )?acabei de (?:comer|beber|tomar|almocar|jantar|lanchar|cear)|i (?:just )?(?:ate|drank)|i have (?:eaten|drunk))(?: (?:hoje|agora))?$/u.test(
    v,
  )
}
/** The same leading meal adjunct may be labeled separately from its reporting
 * predicate. Account for the entire exact prefix, never arbitrary other words.
 * The positive model decision and the independently validated report still
 * establish consumption; this adjunct cannot establish it by itself. */
function leadingMealContextEnd(
  source: MealInterpretationModelResult['sources'][number],
  text: string,
  day?: ReportedMealDay,
): number | null {
  if (source.classification !== 'reported') return null
  const reportIndex = source.spans.findIndex((span) => span.kind === 'report'),
    report = source.spans[reportIndex]
  if (
    !report ||
    reportIndex < 1 ||
    source.spans
      .slice(0, reportIndex)
      .some((span) => span.food_index !== null || !['other', 'separator'].includes(span.kind))
  )
    return null
  // A separately labeled first-person subject still belongs to this exact
  // prefix. The following report span must independently contain the genuine
  // consumption predicate; negations, quotes and other clauses remain refused.
  const prefix = plain(text.slice(0, report.start))
  return /^(?:no (?:cafe(?: da manha)?|almoco|jantar|lanche)|na ceia)(?: de hoje)?,?(?: eu)?$/u.test(
    prefix,
  ) ||
    (day &&
      new RegExp(
        `^(?:(?:no (?:cafe(?: da manha)?|almoco|jantar|lanche)|na ceia) de )?${day},?(?: eu)?$`,
        'u',
      ).test(prefix))
    ? report.start
    : null
}
/** An entire trailing meal-context adjunct accounts for source words, not
 * consumption or a quantity. The existing positive decision, complete food
 * refs and genuine reporting predicate (when reported) are still required.
 * Unknown words, dates, negations and questions cannot disappear in it. */
function trailingMealContextStart(
  source: MealInterpretationModelResult['sources'][number],
  text: string,
  day?: ReportedMealDay,
): number | null {
  if (!['reported', 'nominal_list'].includes(source.classification)) return null
  const lastFood = source.spans.findLastIndex((span) =>
    ['food', 'quantity', 'unit'].includes(span.kind),
  )
  if (lastFood < 0) return null
  const tail = source.spans.slice(lastFood + 1),
    first = tail[0]
  if (
    !first ||
    tail.some(
      (span) => span.food_index !== null || !['other', 'report', 'separator'].includes(span.kind),
    )
  )
    return null
  const context = plain(text.slice(first.start))
    .replace(/^[,;\s]+/u, '')
    .replace(/[.!]+$/u, '')
    .trim()
  return /^(?:no (?:cafe(?: da manha)?|almoco|jantar|lanche)|na ceia)(?: de hoje)?$/u.test(
    context,
  ) ||
    (day &&
      new RegExp(
        `^(?:no (?:cafe(?: da manha)?|almoco|jantar|lanche)|na ceia) de ${day}$`,
        'u',
      ).test(context))
    ? first.start
    : null
}
/** "Esse foi meu lanche" written under the actual meal photograph: one whole
 * past-tense sentence saying the photographed meal was eaten. Only this exact
 * shape is accepted, with nothing after the meal word but the verified day (or
 * today); negations, futures, someone else's meal, questions, quantities and
 * any other clause still require semantic accounting. */
function photoMealStatement(text: string, day?: ReportedMealDay): boolean {
  const when = day ? ` de ${day}` : '(?: de hoje| hoje| agora)?'
  return new RegExp(
    `^(?:isso|isto|esse|essa|este|esta) foi (?:o|a|meu|minha) (?:almoco|janta|jantar|cafe(?: da manha)?|lanche|ceia|refeicao|prato)${when}[.!]?$`,
    'u',
  ).test(plain(text).trim())
}
const pointer =
  /^(?:(?:meu|minha|my|este|esta|esse|essa|this|a|o) )?(?:almoco|jantar|cafe da manha|lanche|refeicao|prato|meal|plate|breakfast|lunch|dinner|isto|isso|it|this)[.!]?$/u
/** A completed first-person report may refer to the actual bound photograph.
 * Consume only the complete trailing plate pointer, not arbitrary discourse or
 * a textual food/quantity. The model must already report consumption; visual
 * coverage, the reporting predicate and every other source remain validated. */
function trailingPhotoPointerStart(
  source: MealInterpretationModelResult['sources'][number],
  text: string,
  media: ConversationMealInterpretationSource['media_binding'],
  visualCount: number,
  day?: ReportedMealDay,
): number | null {
  if (
    !['media_caption', 'media_context'].includes(source.unit) ||
    !['reported', 'media_pointer'].includes(source.classification) ||
    !media ||
    !['meal_photo', 'conversation_photo'].includes(media.kind) ||
    visualCount === 0
  )
    return null
  const reports = source.spans.filter((span) => span.kind === 'report')
  const report = reports[0]
  if (reports.length !== 1 || !report) return null
  // The provider may label "Esse foi meu lanche" as one report span or split
  // the meal words off as inert context; either way the whole text from the
  // report on must be exactly that statement.
  if (
    source.spans.every(
      (span) =>
        span.start < report.end ||
        (span.food_index === null && ['other', 'separator'].includes(span.kind)),
    ) &&
    photoMealStatement(text.slice(report.start), day)
  )
    return report.end
  const predicate = plain(text.slice(report.start, report.end))
  if (
    !reportMarker(predicate, day) &&
    !(day && /^(?:isso|isto|esse|essa|este|esta) foi$/u.test(predicate))
  )
    return null
  const tail = source.spans.filter((span) => span.start >= report.end)
  if (
    !tail.length ||
    tail.some((span) => span.food_index !== null || !['other', 'separator'].includes(span.kind))
  )
    return null
  // A current-time adjunct belongs to the same complete, already reported
  // photo pointer. Only these exact terminal words are inert: questions,
  // quantities, other dates and additional clauses remain fully accounted for.
  const originalTail = plain(text.slice(report.end))
  const tailText = day
    ? originalTail.replace(new RegExp(` de ${day}([.!]?)$`, 'u'), '$1')
    : originalTail.replace(/ (?:agora|hoje)([.!]?)$/u, '$1')
  if (!reportMarker(predicate, day) && originalTail === tailText) return null
  // A literal reference to this bound photo is inert context, just like
  // "esse prato". Match the entire tail so future/negative/third-party clauses,
  // questions and explicit quantities still require semantic accounting.
  const boundPhotoPointer = /^(?:(?:o|a|este|esta|esse|essa) )?(?:prato|refeicao) da foto[.!]?$/u
  return pointer.test(tailText) || boundPhotoPointer.test(tailText) ? report.end : null
}
const positives = new Set(['explicit_report', 'nominal_food_list', 'explicit_media_action'])
/** The refusal that asks: nothing is recorded and the Flow asks what was eaten
 * and how much. */
export function unclearMealInterpretation(
  source: ConversationMealInterpretationSource,
): MealInterpretationModelResult {
  return unclear(source)
}
function unclear(source: ConversationMealInterpretationSource): MealInterpretationModelResult {
  return freezeInterpretation({
    schema: 'conversation.meal-interpretation.v1',
    decision: 'clarification_required',
    reason: 'ambiguous',
    sources: source.sources.map((s) => ({
      unit: s.unit,
      classification: s.unit === 'vision_items' ? 'visual' : 'ambiguous',
      spans:
        s.text === null
          ? []
          : [{ start: 0, end: s.text.length, kind: 'other' as const, food_index: null }],
      visual_indexes: s.visual_items.map((_, i) => i),
    })),
    foods: [],
  })
}

/** Rejects incomplete/forged references. A clean literal report with an
 * unmeasured food may reach the existing quantity question, never a default. */
export function validateConversationMealInterpretationModel(
  raw: unknown,
  originalSource: ConversationMealInterpretationSource,
  onFailure?: (reason: MealInterpretationValidationReason) => void,
  onScreening?: (reasons: readonly MealInterpretationScreeningReason[]) => void,
): MealInterpretationModelResult {
  let failureReason: MealInterpretationValidationReason = 'validation_internal'
  const reject: Reject = (reason) => {
    failureReason = reason
    return interpretationUnavailable()
  }
  try {
    let source: ConversationMealInterpretationSource
    try {
      source = validateConversationMealInterpretationSource(originalSource)
    } catch {
      return reject('source_contract')
    }
    let copy: unknown, result: MealInterpretationModelResult
    try {
      copy = structuredClone(raw)
      result = interpretationModelSchema.parse(copy)
    } catch {
      return reject('model_schema')
    }
    if (
      !isDeepStrictEqual(copy, result) ||
      Buffer.byteLength(JSON.stringify(result), 'utf8') > MEAL_INTERPRETATION_MAX_BYTES
    )
      return reject('model_envelope')
    if (
      !isDeepStrictEqual(
        result.sources.map((s) => s.unit),
        source.source_units,
      )
    )
      return reject('source_units')
    const spans = new Map<string, { kind: string; food_index: number | null }>(),
      used = new Set<string>()
    const snippet = new Map(source.sources.map((s) => [s.unit, s]))
    const caption = snippet.get('media_caption')?.text
    const visualItems = snippet.get('vision_items')?.visual_items
    const statedSharedPortion =
      source.media_binding?.kind === 'conversation_photo' &&
      source.media_binding.catalog_version === 2 &&
      source.reported_day === undefined &&
      isDeepStrictEqual(source.source_units, ['media_caption', 'vision_items']) &&
      typeof caption === 'string' &&
      visualItems?.length === 1
        ? sharedDishCaptionPortion(caption, visualItems[0])
        : null
    const sharedCaptionQuantity =
      statedSharedPortion !== null &&
      result.reason === 'explicit_report' &&
      isDeepStrictEqual(result.foods, [statedSharedPortion.food])
    const key = (unit: string, start: number, end: number) => `${unit}:${start}:${end}`
    for (const s of result.sources) {
      const input = snippet.get(s.unit)
      if (!input) return reject('source_units')
      if (s.unit === 'vision_items') {
        if (
          input.text !== null ||
          s.classification !== 'visual' ||
          s.spans.length ||
          !isDeepStrictEqual(
            s.visual_indexes,
            input.visual_items.map((_, i) => i),
          )
        )
          return reject('source_shape')
        continue
      }
      if (
        input.text === null ||
        !input.text.length ||
        s.visual_indexes.length ||
        s.classification === 'visual' ||
        s.spans.length > input.text.length
      )
        return reject('source_shape')
      let cursor = 0
      let activeFood: number | null = null
      const closedFoods = new Set<number>()
      for (const span of s.spans) {
        if (span.start !== cursor) return reject('span_partition')
        range(input.text, span.start, span.end, reject)
        cursor = span.end
        if (span.food_index !== null && span.food_index >= result.foods.length)
          return reject('occurrence_binding')
        if (!['food', 'quantity', 'unit'].includes(span.kind) && span.food_index !== null)
          return reject('occurrence_binding')
        // A quantity/unit cannot jump across another occurrence and return.
        // This rejects swapped amounts even when all independent refs are valid.
        if (span.food_index !== null && span.food_index !== activeFood) {
          if (closedFoods.has(span.food_index)) return reject('occurrence_binding')
          if (activeFood !== null) closedFoods.add(activeFood)
          activeFood = span.food_index
        }
        spans.set(key(s.unit, span.start, span.end), span)
      }
      if (cursor !== input.text.length) return reject('span_partition')
    }
    const readRef = (ref: Ref, kind: string, index: number) => {
      const input = snippet.get(ref.unit),
        k = key(ref.unit, ref.start, ref.end),
        span = spans.get(k)
      if (
        !input ||
        input.text === null ||
        !span ||
        span.kind !== kind ||
        span.food_index !== index ||
        used.has(k)
      )
        return reject('reference_binding')
      tokenEdges(input.text, ref, reject)
      used.add(k)
      return input.text.slice(ref.start, ref.end)
    }
    let safe = true
    const screening = new Set<MealInterpretationScreeningReason>()
    const mark = (reason: MealInterpretationScreeningReason) => {
      safe = false
      screening.add(reason)
    }
    const visual = new Set<number>()
    const namedUnits = new Map<string, string>()
    for (const [index, food] of result.foods.entries()) {
      if (
        food.index !== index ||
        (!food.name && food.visual_index === null) ||
        (food.unit !== null && food.quantity === null)
      )
        return reject('occurrence_binding')
      if (food.name) {
        const name = readRef(food.name, 'food', index)
        if (!nominal(name)) mark('food_name')
        const previousUnit = namedUnits.get(plain(name))
        // Caption and transcript can describe the same occurrence. Without an
        // independent association, neither adding nor merging is justified.
        if (previousUnit !== undefined && previousUnit !== food.name.unit)
          mark('cross_source_duplicate')
        namedUnits.set(plain(name), food.name.unit)
      }
      if (food.quantity) {
        const literalQuantity = readRef(food.quantity, 'quantity', index)
        if (!quantity(literalQuantity) && !sharedCaptionQuantity) mark('quantity')
      }
      if (food.unit && !units.test(plain(readRef(food.unit, 'unit', index)))) mark('unit')
      if (food.quantity && food.name && food.quantity.unit !== food.name.unit)
        return reject('occurrence_binding')
      if (food.unit && food.quantity && food.unit.unit !== food.quantity.unit)
        return reject('occurrence_binding')
      if (food.quantity && food.name && !food.unit && food.quantity.start === food.name.end)
        mark('adjacent_unitless_quantity')
      if (food.visual_index !== null) {
        const items = snippet.get('vision_items')?.visual_items
        if (!items || food.visual_index >= items.length || visual.has(food.visual_index))
          return reject('visual_binding')
        visual.add(food.visual_index)
        const item = items[food.visual_index]
        if (
          !item ||
          typeof item !== 'object' ||
          Array.isArray(item) ||
          typeof item.name !== 'string' ||
          (!nominalVisualFood(visionFoodIdentity(item.name).name.trim()) &&
            !isReviewableVisionAlternative(visionFoodIdentity(item.name).name, item.confidence))
        )
          mark('visual_food_name')
        else if (food.name) {
          const text = snippet.get(food.name.unit)?.text ?? ''
          if (plain(text.slice(food.name.start, food.name.end)) !== plain(item.name))
            mark('visual_name')
        }
      }
    }
    // The count of "1 bife de 120 g" is the one amount a food does not point
    // at: materialization reads it back from the spans to multiply the weight.
    for (const s of result.sources)
      for (const food of result.foods) {
        const text = snippet.get(s.unit)?.text
        if (!text || food.quantity?.unit !== s.unit) continue
        const portion = countedPortion(s.spans, food.index, text)
        if (
          portion?.quantity.start === food.quantity.start &&
          portion.unit.start === food.unit?.start
        )
          for (const span of portion.countSpans) used.add(key(s.unit, span.start, span.end))
      }
    for (const [k, span] of spans)
      if (span.food_index !== null && !used.has(k)) return reject('reference_binding')
    const spokenText = source.sources[0]?.text
    const labeledText = result.sources[0]
    if (
      result.decision === 'clarification_required' &&
      result.reason === 'ambiguous' &&
      source.media_binding === null &&
      result.sources.length === 1 &&
      labeledText?.unit === 'command_text' &&
      labeledText.classification === 'mixed' &&
      typeof spokenText === 'string' &&
      result.foods.some(({ quantity, name }) => {
        if (quantity || !name) return false
        const literal = plain(spokenText.slice(name.start, name.end))
        // The missing item must be a plain food name. Exclude recipes or
        // embedded household measures that can yield an automatic portion.
        return (
          /^[a-z]+(?: [a-z]+)*$/u.test(literal) &&
          !/\b(?:com|ou|e|medida|dose|caneca)\b/u.test(literal)
        )
      })
    ) {
      result = {
        ...result,
        decision: 'reported_meal',
        reason: 'explicit_report',
        sources: [{ ...labeledText, classification: 'reported' }],
      }
    }
    if (result.decision !== 'reported_meal') {
      if (
        positives.has(result.reason) ||
        (result.decision === 'not_reported' && result.foods.length)
      )
        return unclear(source)
      return freezeInterpretation(result)
    }
    if (!result.foods.length || !positives.has(result.reason)) return unclear(source)
    for (const s of result.sources) {
      const input = snippet.get(s.unit)
      if (!input) return reject('source_units')
      if (s.unit === 'vision_items') {
        if (visual.size !== input.visual_items.length) mark('visual_coverage')
        continue
      }
      if (!['reported', 'nominal_list', 'media_pointer'].includes(s.classification))
        mark('source_classification')
      let reports = 0
      let hasFood = false
      const leadingContextEnd = leadingMealContextEnd(s, input.text ?? '', source.reported_day)
      const contextStart = trailingMealContextStart(s, input.text ?? '', source.reported_day)
      const photoPointerStart = trailingPhotoPointerStart(
        s,
        input.text ?? '',
        source.media_binding,
        visual.size,
        source.reported_day,
      )
      for (const [at, span] of s.spans.entries()) {
        const text = (input.text ?? '').slice(span.start, span.end)
        // "uma omelete DE 3 ovos", "2 tapiocas DE 30 g de queijo": a lone "de"
        // between two foods says what the first is made of. Recording both
        // would count the same ingredient twice, and so would "1 omelete COM 3
        // ovos".
        const before = s.spans[at - 1]?.food_index ?? null,
          after = s.spans[at + 1]?.food_index ?? null
        const named = (index: number) => {
          const name = result.foods.find((food) => food.index === index)?.name
          return name?.unit === s.unit ? plain((input.text ?? '').slice(name.start, name.end)) : ''
        }
        if (
          span.kind === 'separator' &&
          before !== null &&
          after !== null &&
          before !== after &&
          (/^(?:de|do|da|dos|das)$/u.test(plain(text)) ||
            (plain(text) === 'com' &&
              /^(?:omeletes?|fritadas?|crepiocas?|ovos? mexidos?)(?: |$)/u.test(named(before)) &&
              /^ovos?(?: |$)/u.test(named(after))))
        )
          mark('separator')
        // "dois bifes" labelled as a name, with a weight after it: the count
        // would be recorded as one. Never drop an amount the person said.
        if (
          span.kind === 'food' &&
          countInName.test(plain(text)) &&
          result.foods.some(
            ({ quantity: own }) =>
              own?.unit === s.unit &&
              own.start >= span.end &&
              s.spans.some((q) => q.start === own.start && q.food_index === span.food_index),
          )
        )
          mark('quantity')
        if (leadingContextEnd !== null && span.end <= leadingContextEnd) continue
        if (contextStart !== null && span.start >= contextStart) continue
        if (photoPointerStart !== null && span.start >= photoPointerStart) continue
        if (span.kind === 'other') {
          // Labeling inert punctuation as `other` must not discard an otherwise
          // complete report. Words, numbers, quotes and question marks still
          // require semantic accounting before any report can progress.
          if (
            !/^[\s,;:.!/]+$/u.test(text) &&
            !(
              s.classification === 'media_pointer' &&
              source.media_binding &&
              pointer.test(plain(input.text ?? ''))
            )
          )
            mark('unaccounted_discourse')
        } else if (span.kind === 'report') {
          reports += 1
          if (hasFood || (!reportMarker(text, source.reported_day) && photoPointerStart === null))
            mark('report_prefix')
        } else if (span.kind === 'separator' && !separator(text)) mark('separator')
        else if (['food', 'quantity', 'unit'].includes(span.kind) && span.food_index === null)
          mark('unbound_span')
        if (span.kind === 'food') hasFood = true
      }
      // A provider can label the whole caption as a photo pointer while still
      // retaining its genuine consumption predicate. Only the fully validated
      // bound-photo tail above accounts for that reporting span; a pointer
      // label alone cannot establish a report or discard any other discourse.
      const reportedPhotoPointer =
        s.classification === 'media_pointer' && photoPointerStart !== null
      if ((s.classification === 'reported' || reportedPhotoPointer) && reports !== 1)
        mark('report_count')
      if (s.classification !== 'reported' && !reportedPhotoPointer && reports) mark('report_count')
      if (s.classification === 'media_pointer' && !source.media_binding)
        mark('missing_media_action')
    }
    if (
      source.media_binding === null &&
      ((result.sources[0]?.classification === 'reported' && result.reason !== 'explicit_report') ||
        (result.sources[0]?.classification === 'nominal_list' &&
          result.reason !== 'nominal_food_list'))
    )
      mark('positive_reason')
    if (result.reason === 'explicit_media_action' && !source.media_binding)
      mark('missing_media_action')
    if (!safe) {
      try {
        onScreening?.(Object.freeze([...screening].sort()))
      } catch {
        // Closed observation cannot change a refusal or invoke another attempt.
      }
    }
    return safe ? freezeInterpretation(result) : unclear(source)
  } catch {
    try {
      onFailure?.(failureReason)
    } catch {
      // Observation cannot change rejection or authorize another attempt.
    }
    return interpretationUnavailable()
  }
}
