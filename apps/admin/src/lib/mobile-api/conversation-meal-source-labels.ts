/** Private provider transport. Only the server supplies source text and offsets. */
import { isDeepStrictEqual } from 'node:util'
import { countedEggDish } from '@mpp/agent'
import { z } from 'zod'
import {
  type ConversationMealInterpretationSource,
  freezeInterpretation,
  interpretationModelSchema,
  interpretationUnavailable,
  MEAL_INTERPRETATION_MAX_BYTES,
  type MealInterpretationModelResult,
  type MealInterpretationUnit,
  validateConversationMealInterpretationSource,
} from './conversation-meal-interpretation-contracts'
import {
  countedPortion,
  type MealInterpretationValidationReason,
  sharesDishWeight,
} from './conversation-meal-interpretation-validation'

export interface MealSourceToken {
  readonly key: string | null
  readonly text: string
  readonly start: number
  readonly end: number
}
/** Lexical boundaries only: no food identity, measurement or intent inference.
 * Every codepoint, including whitespace, remains in its original UTF16 range. */
export function tokenizeConversationMealSource(text: string): readonly MealSourceToken[] {
  const tokens: MealSourceToken[] = []
  const lexer = /\s+|\d+(?:[.,]\d+)?|[\p{L}\p{M}]+(?:['’-][\p{L}\p{M}]+)*|[\s\S]/gu
  let index = 0
  for (const match of text.matchAll(lexer)) {
    const value = match[0]
    tokens.push({
      key: /^\s+$/u.test(value) ? null : `t${index++}`,
      text: value,
      start: match.index,
      end: match.index + value.length,
    })
  }
  return freezeInterpretation(tokens)
}
const canonicalSource = interpretationModelSchema.shape.sources.element
const canonicalFood = interpretationModelSchema.shape.foods.element
const labelSchema = canonicalSource.shape.spans.element.omit({ start: true, end: true })
type Span = MealInterpretationModelResult['sources'][number]['spans'][number]
type Ref = NonNullable<MealInterpretationModelResult['foods'][number]['name']>
type Role = 'food' | 'quantity' | 'unit'
type Label = z.infer<typeof labelSchema>

/** Restore only literal connectors between spans assigned to the same food.
 * Retaining the connector preserves preparation; the semantic validator and
 * verified nutrition resolver still qualify the complete name. */
function joinNamedPreparationSpans(spans: Span[], text: string): Span[] {
  const joined: Span[] = []
  for (const right of spans) {
    const left = joined.at(-2)
    const separator = joined.at(-1)
    if (
      left?.kind === 'food' &&
      separator?.kind === 'separator' &&
      separator.food_index === null &&
      right.kind === 'food' &&
      right.food_index === left.food_index &&
      right.food_index !== null
    ) {
      const bridge = text.slice(separator.start, separator.end)
      const next = text.slice(right.start, right.end).normalize('NFC').toLowerCase()
      if (
        /^[ \t]*(?:de|do|da|dos|das)[ \t]*$/iu.test(bridge) ||
        (/^[ \t]*com[ \t]*$/iu.test(bridge) && next === 'sal') ||
        (/^[ \t]*em[ \t]*$/iu.test(bridge) && (next === 'água' || next === 'agua'))
      ) {
        joined.splice(joined.length - 2, 2, { ...left, end: right.end })
        continue
      }
    }
    joined.push(right)
  }
  return joined
}

/** A name or a unit never ends in a connector: "scoop de" is the unit scoop and
 * "bife grelhado de" is the food bife grelhado. The connector becomes the
 * separator it is, so a correct reading is not refused for its last word. */
function releaseTrailingConnectors(spans: Span[], text: string): Span[] {
  const out: Span[] = []
  for (const span of spans) {
    const tail =
      span.kind === 'food' || span.kind === 'unit'
        ? /\s+(?:de|do|da|dos|das|com)$/iu.exec(text.slice(span.start, span.end))
        : null
    if (tail && tail.index > 0) {
      const end = span.start + tail.index
      out.push({ ...span, end }, { start: end, end: span.end, kind: 'separator', food_index: null })
      continue
    }
    const last = out.at(-1)
    if (last?.kind === 'separator' && span.kind === 'separator') last.end = span.end
    else out.push({ ...span })
  }
  return out
}

/** "200 g de macarrão com molho de tomate", "1 xícara de café com leite": one
 * amount said before the name weighs the whole dish, so the name is the whole
 * dish too. The calculator already divides a composite's mass among its parts;
 * nothing the person said is dropped. A side that is not eaten in a similar
 * amount (butter, nuts, cheese) does not join and is asked about. Only g/kg/ml/l and containers measure a
 * whole dish; a fatia/unidade of the first food does not weigh its side. */
function joinMeasuredDish(spans: Span[], text: string): Span[] {
  const joined: Span[] = []
  for (const right of spans) {
    const left = joined.at(-2),
      bridge = joined.at(-1),
      own = spans.filter((span) => span.food_index === right.food_index),
      [amount, unit] = own
    if (
      right.food_index !== null &&
      right.kind === 'food' &&
      left?.kind === 'food' &&
      left.food_index === right.food_index &&
      bridge?.kind === 'separator' &&
      amount?.kind === 'quantity' &&
      unit?.kind === 'unit' &&
      own.slice(2).every((span) => span.kind === 'food') &&
      /^(?:g|gr|grs|gramas?|kg|quilos?|ml|mililitros?|l|litros?|copos?|x[ií]caras?|canecas?|tigelas?)$/iu.test(
        text.slice(unit.start, unit.end).normalize('NFC'),
      ) &&
      /^[ \t]*(?:com|de|do|da|dos|das)[ \t]*$/iu.test(text.slice(bridge.start, bridge.end)) &&
      sharesDishWeight(text.slice(left.start, own.at(-1)?.end))
    ) {
      joined.splice(joined.length - 2, 2, { ...left, end: right.end })
      continue
    }
    joined.push(right)
  }
  return joined
}

/** A food run, a bare "com" and another run of the SAME occurrence name two
 * foods ("café com leite", "pão francês com manteiga"). Joining them would
 * hand one composite to the estimator, which sizes it by the first food and
 * drops the addition. Each addition becomes its own occurrence instead, so it
 * is resolved or estimated on its own. Only a counted or unmeasured food
 * splits; one with a unit (g, ml, colheres…) does not. Only the run after "com" moves: any
 * later quantity or unit of the first food stays put and the validator still
 * rejects it ("pão com manteiga 10 g" is ambiguous). "com sal" keeps the join
 * rule above. Returns the relabeled spans and the new occurrence count. */
function splitComAdditions(
  spans: Span[],
  text: string,
  count: number,
): { spans: Span[]; count: number } {
  const out = spans.map((span) => ({ ...span }))
  const original = spans.map((span) => span.food_index)
  for (let i = 2; i < out.length; i++) {
    const left = out[i - 2],
      bridge = out[i - 1],
      right = out[i]
    if (
      !left ||
      !bridge ||
      !right ||
      left.kind !== 'food' ||
      right.kind !== 'food' ||
      bridge.kind !== 'separator' ||
      bridge.food_index !== null ||
      left.food_index === null ||
      original[i - 2] === null ||
      original[i - 2] !== original[i] ||
      // "200 g de arroz com feijão" weighs the whole dish (joinMeasuredDish):
      // a measured occurrence never invents a side portion.
      spans.some((span, j) => original[j] === original[i - 2] && span.kind === 'unit') ||
      !/^[ \t]*com[ \t]*$/iu.test(text.slice(bridge.start, bridge.end)) ||
      text.slice(right.start, right.end).normalize('NFC').toLowerCase() === 'sal'
    )
      continue
    const at = left.food_index + 1
    for (const [j, span] of out.entries())
      if (j !== i && span.food_index !== null && span.food_index >= at) span.food_index += 1
    right.food_index = at
    count += 1
  }
  return { spans: out, count }
}

const FOLLOWING_WORD = /^\s*(?:com|e|no|na|hoje|agora)(?!\p{L})/iu

/** "uma omelete de 3 ovos com tomate": however the eggs were labelled (a unit of
 * the omelette, a second food), "omelete de 3 ovos" is the literal name of one
 * dish and the word before it is its count. Only labels change, never words.
 * Anything after the eggs that could still describe them ("de codorna", "de 200
 * g", "cozidos") keeps the model's labels, and the validator asks as before. */
function nameCountedEggDish(
  labels: Readonly<Record<string, Label>>,
  tokens: readonly MealSourceToken[],
  text: string,
): { labels: Readonly<Record<string, Label>>; dropped: number | null } {
  const same = { labels, dropped: null }
  const found = [
    ...text.matchAll(
      /(?<![\p{L}\p{N}])(?:(uma|um|1)\s+)?((?:omelete|ovos?\s+mexidos?)\s+(?:de|com)\s+(?:\d+|\p{L}+)\s+ovos?)(?=\s*(?:$|[,;.!]|(?:com|e|no|na|hoje|agora)(?!\p{L})))/giu,
    ),
  ]
  const [match] = found
  const name = match?.[2]
  if (!match || !name || found.length !== 1 || !countedEggDish(name)) return same
  const end = match.index + match[0].length,
    start = end - name.length
  const keyed = tokens.flatMap((token) =>
    token.key === null ? [] : [{ ...token, key: token.key, label: labels[token.key] }],
  )
  const dish = keyed.filter((token) => token.start >= start && token.end <= end),
    count = match[1] ? keyed.find((token) => token.start === match.index) : undefined,
    before = keyed.filter((token) => token.start < (count ?? dish[0] ?? { start: 0 }).start).at(-1),
    index = dish[0]?.label?.food_index ?? null
  if (
    index === null ||
    dish[0]?.label?.kind !== 'food' ||
    // A connective read as a food ("hoje", "na manteiga") is not a second food.
    (keyed.find((token) => token.start >= end && /^\p{L}/u.test(token.text))?.label?.kind ===
      'food' &&
      FOLLOWING_WORD.test(text.slice(end))) ||
    dish.some(({ label }) => !label || label.kind === 'other' || label.kind === 'report') ||
    // The dish is the tail of a longer name ("pão com omelete de 3 ovos" read
    // as one food): the eggs do not weigh that whole dish.
    before?.label?.kind === 'food'
  )
    return same
  const next: Record<string, Label> = { ...labels }
  for (const { key } of dish) next[key] = { kind: 'food', food_index: index }
  if (count) next[count.key] = { kind: 'quantity', food_index: index }
  // The eggs may have been a second food with nothing left outside the name.
  const left = new Set(Object.values(next).map((label) => label.food_index))
  const gone = [...new Set(Object.values(labels).map((label) => label.food_index))].filter(
    (other): other is number => other !== null && !left.has(other),
  )
  if (gone.length > 1) return same
  const dropped = gone[0] ?? null
  if (dropped !== null)
    for (const [key, label] of Object.entries(next))
      if (label.food_index !== null && label.food_index > dropped)
        next[key] = { ...label, food_index: label.food_index - 1 }
  return { labels: next, dropped }
}

/** The strict schema requires exactly the keys this frozen source owns. Its
 * output contains labels, not regenerated words, offsets or food references.
 * The caller must still apply the canonical semantic validator before saving. */
export function prepareConversationMealSourceLabels(
  original: ConversationMealInterpretationSource,
) {
  const source = validateConversationMealInterpretationSource(original)
  const tokenSets = new Map(
    source.sources.map((s) => [s.unit, tokenizeConversationMealSource(s.text ?? '')]),
  )
  const sourceShape: Record<string, z.ZodTypeAny> = {}
  for (const s of source.sources) {
    const labels: Record<string, typeof labelSchema> = {}
    for (const token of tokenSets.get(s.unit) ?? [])
      if (token.key !== null) labels[token.key] = labelSchema
    sourceShape[s.unit] = z
      .object({
        classification:
          s.unit === 'vision_items' ? z.literal('visual') : canonicalSource.shape.classification,
        labels: z.object(labels).strict(),
      })
      .strict()
  }
  const schema = z
    .object({
      schema: z.literal('conversation.meal-source-labels.v1'),
      decision: interpretationModelSchema.shape.decision,
      reason: interpretationModelSchema.shape.reason,
      sources: z.object(sourceShape).strict(),
      foods: z.array(canonicalFood.pick({ index: true, visual_index: true })).max(30),
    })
    .strict()
  const input = freezeInterpretation({
    media_action: source.media_binding ? 'register_consumed_meal' : null,
    sources: source.sources.map((s) => ({
      ...s,
      tokens: (tokenSets.get(s.unit) ?? []).flatMap((t) =>
        t.key === null ? [] : [[t.key, t.text] as const],
      ),
    })),
  })
  function materialize(
    raw: unknown,
    onFailure?: (reason: MealInterpretationValidationReason) => void,
  ): MealInterpretationModelResult {
    let reason: MealInterpretationValidationReason = 'validation_internal'
    const reject = (value: MealInterpretationValidationReason): never => {
      reason = value
      return interpretationUnavailable()
    }
    try {
      let copy: unknown, wire: z.infer<typeof schema>
      try {
        copy = structuredClone(raw)
        wire = schema.parse(copy)
      } catch {
        return reject('model_schema')
      }
      if (
        !isDeepStrictEqual(copy, wire) ||
        Buffer.byteLength(JSON.stringify(wire), 'utf8') > MEAL_INTERPRETATION_MAX_BYTES
      )
        return reject('model_envelope')
      const refs = new Map<number, Partial<Record<Role, Ref>>>()
      let foods: Array<z.infer<typeof schema>['foods'][number]> = wire.foods
      const sources = source.sources.map((s) => {
        const labeled = wire.sources[s.unit] as {
          classification: z.infer<typeof canonicalSource.shape.classification>
          labels: Record<string, z.infer<typeof labelSchema>>
        }
        const tokens = tokenSets.get(s.unit) ?? []
        let labels: Readonly<Record<string, Label>> = labeled.labels
        if (
          wire.decision === 'reported_meal' &&
          source.sources.length === 1 &&
          s.text !== null &&
          wire.foods.every((food) => food.visual_index === null)
        ) {
          const named = nameCountedEggDish(labels, tokens, s.text)
          labels = named.labels
          if (named.dropped !== null)
            foods = foods
              .filter((food) => food.index !== named.dropped)
              .map((food, index) => ({ ...food, index }))
        }
        const labeledSpans: Span[] = []
        const append = (span: Span) => {
          const last = labeledSpans.at(-1)
          if (
            last &&
            last.end === span.start &&
            last.kind === span.kind &&
            last.food_index === span.food_index
          )
            last.end = span.end
          else labeledSpans.push(span)
        }
        const text = s.text ?? ''
        let cursor = 0
        for (const token of tokens) {
          if (token.key === null) continue
          const label = labels[token.key]
          if (!label) return reject('span_partition')
          const last = labeledSpans.at(-1)
          if (
            last &&
            last.kind === label.kind &&
            last.food_index === label.food_index &&
            /^\s*$/u.test(text.slice(cursor, token.start))
          ) {
            // Only original whitespace can bridge equal labels. Connectors and
            // punctuation must themselves be labeled; nothing is silently skipped.
            last.end = token.end
          } else {
            if (cursor < token.start)
              append({ start: cursor, end: token.start, kind: 'separator', food_index: null })
            append({ start: token.start, end: token.end, ...label })
          }
          cursor = token.end
        }
        if (cursor < text.length)
          append({ start: cursor, end: text.length, kind: 'separator', food_index: null })
        const spans = joinMeasuredDish(releaseTrailingConnectors(labeledSpans, text), text)
        // "Almocei arroz, feijão e um filé de frango grelhado": a name split
        // only by its own literal connector is rejoined in every text report,
        // whatever the number of foods, as long as each food keeps at most one
        // amount and one unit. Anything else still reaches reference_binding.
        const joinedSpans =
          wire.decision === 'reported_meal' &&
          source.sources.length === 1 &&
          s.text !== null &&
          foods.length > 0 &&
          foods.every((food) => food.visual_index === null) &&
          (labeled.classification === 'reported' || labeled.classification === 'nominal_list') &&
          foods.every(
            (_, index) =>
              spans.filter((span) => span.kind === 'quantity' && span.food_index === index)
                .length <= 1 &&
              spans.filter((span) => span.kind === 'unit' && span.food_index === index).length <= 1,
          )
            ? joinNamedPreparationSpans(spans, text)
            : spans
        let sourceSpans = joinedSpans
        if (
          wire.decision === 'reported_meal' &&
          source.sources.length === 1 &&
          s.text !== null &&
          foods.length > 0 &&
          foods.every((food) => food.visual_index === null) &&
          (labeled.classification === 'reported' || labeled.classification === 'nominal_list')
        ) {
          const split = splitComAdditions(joinedSpans, text, foods.length)
          if (split.count !== foods.length) {
            sourceSpans = split.spans
            foods = Array.from({ length: split.count }, (_, index) => ({
              index,
              visual_index: null,
            }))
          }
        }
        // "1 bife de 120 g": the food keeps the weight; the count stays in the
        // spans, where validation and materialization read it.
        const counted = new Set(
          foods.flatMap((_, index) => countedPortion(sourceSpans, index, text)?.countSpans ?? []),
        )
        for (const span of sourceSpans) {
          if (span.food_index === null || counted.has(span)) continue
          if (!['food', 'quantity', 'unit'].includes(span.kind) || span.food_index >= foods.length)
            return reject('occurrence_binding')
          const role = span.kind as Role,
            group = refs.get(span.food_index) ?? {}
          // Two independent runs cannot be collapsed by finding a convenient
          // occurrence, swallowing intervening discourse or choosing one amount.
          if (group[role]) return reject('reference_binding')
          group[role] = { unit: s.unit as Ref['unit'], start: span.start, end: span.end }
          refs.set(span.food_index, group)
        }
        return {
          unit: s.unit as MealInterpretationUnit,
          classification: labeled.classification,
          spans: sourceSpans,
          visual_indexes: s.visual_items.map((_, i) => i),
        }
      })
      const result = {
        schema: 'conversation.meal-interpretation.v1' as const,
        decision: wire.decision,
        reason: wire.reason,
        sources,
        foods: foods.map((f) => {
          const group = refs.get(f.index)
          return {
            ...f,
            name: group?.food ?? null,
            quantity: group?.quantity ?? null,
            unit: group?.unit ?? null,
          }
        }),
      }
      return freezeInterpretation(interpretationModelSchema.parse(result))
    } catch {
      try {
        onFailure?.(reason)
      } catch {
        // Observation cannot change rejection or authorize another attempt.
      }
      return interpretationUnavailable()
    }
  }
  return Object.freeze({ schema, input, materialize })
}
