/** Private source-bound materialization. No model call, old intent/parser gate,
 * calculation, clinical authority, receipt, proof, analytics or domain write. */

import { isDeepStrictEqual } from 'node:util'
import {
  CONSUMED_FOOD_CATALOGUE_SEARCH,
  consumedCatalogueWording,
  consumedCompositionParts,
  consumedFoodDefault,
  consumedFoodLookupReferences,
  countedEggDish,
  defaultFoodPortionGrams,
  draftFromVisionItems,
  estimatedFoodPortionGrams,
  estimateUnrecognizedConsumedFood,
  isProductCodeFoodName,
  labelCandidateId,
  type MealCalcResult,
  type MealDraftCandidate,
  type MealDraftRawItem,
  type MealItemInput,
  mobileEverydayFoodDefault,
  mobileMilkWheyPortions,
  mobileMilkWheyTotalPortions,
  resolveDraftItem,
  stripEditorialFoodCommas,
  visionFoodIdentity,
} from '@mpp/agent'
import type { ServiceClient } from '@mpp/db'
import {
  isSharedOrUnverifiedPhotoServing,
  UNVERIFIED_SERVING_CONTEXT,
} from '@mpp/providers/vision/conversation-photo-serving'
import { z } from 'zod'
import type { BoundConversationMealCommand } from './conversation-command-contracts'
import {
  type ConversationMealQuantityAnswerFacts,
  convertConversationMealQuantity,
  resolveConversationMealQuantityAnswer,
} from './conversation-meal-continuation-quantity'
import { detachConversationMealEditJson } from './conversation-meal-edit-contracts'
import {
  buildConversationMealInterpretationSource,
  type ConversationMealInterpretation,
  freezeInterpretation,
  type MealInterpretationModelResult,
  type MealInterpretationUnit,
  parseConversationMealInterpretation,
} from './conversation-meal-interpretation-contracts'
import {
  countedPortionMultiplier,
  isReviewableVisionAlternative,
  validateConversationMealInterpretationModel,
} from './conversation-meal-interpretation-validation'
import { createBoundConversationMealCorrectionReader } from './conversation-meal-personal-correction'
import { sharedDishCaptionPortion } from './conversation-meal-photo-caption'
import type { CapturedConversationMealSource } from './conversation-meal-source'
import {
  conversationMealMediaAnalysis,
  unconfirmedPhotoFoodName,
} from './conversation-photo-observations'
import { MobileApiError } from './http'
import type { MealDraft } from './meal-draft-service'
import {
  type MobileQuantityDisplay,
  mobileDraftQuantity,
  mobileHouseholdTextItem,
} from './mobile-quantity-display'
import { isRecognizedPreparedDish } from './prepared-dish-estimate'

type Ref = NonNullable<MealInterpretationModelResult['foods'][number]['name']>
type Candidate = MealDraftCandidate & { quantity_display?: MobileQuantityDisplay }
type Rule =
  | 'literal'
  | 'mobile_household'
  | 'milk_whey_cup'
  | 'milk_whey_total'
  | 'prepared_dish'
  | 'visual'
export interface ConversationMealSourceGroup {
  readonly group_index: number
  readonly interpretation_food_indexes: readonly number[]
  readonly input_indexes: readonly number[]
  readonly rule: Rule
  readonly source_positions: readonly {
    food_index: number
    unit: MealInterpretationUnit
    name: Ref | null
    quantity: Ref | null
    unit_ref: Ref | null
    visual_index: number | null
  }[]
}
export interface MaterializedConversationMeal {
  readonly status: 'materialized'
  readonly schema: 'conversation.meal-materialization.v1'
  readonly input_hash: string
  readonly source_hash: string
  readonly attempt_id: string
  readonly inputs: readonly {
    input_index: number
    calculation_input: { food_name: string; quantity_g: number }
    candidate: Candidate
    source_group_index: number
    /** W3: the catalogue did not recognize this name. Registration records
     * the engine's category estimate (`llm_estimate`) for it, never a
     * catalogue row chosen by similarity. Only the original registration sets
     * this, and only with `MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED`. */
    estimate?: 'unrecognized_name'
    /** W3: the reason the name would have been asked before. When the
     * calculator still cannot price the line (ambiguous preparation), this
     * outcome is returned so the name question opens as before. */
    estimate_reason?: 'unqualified_whole_name' | 'ambiguous_source_group'
  }[]
  readonly source_groups: readonly ConversationMealSourceGroup[]
  /** Review hint only. No approved_nutrition or implicit label consent. */
  readonly nutrition_label: MealDraft['nutrition_label']
  /** Indexes into the immutable photo observations, outside the saved subtotal. */
  readonly photo_review?: readonly number[]
}
export type ConversationMealMaterialization =
  | MaterializedConversationMeal
  | {
      readonly status: 'clarification_required'
      readonly reason:
        | 'interpretation_not_positive'
        | 'unqualified_whole_name'
        | 'personal_correction_unproven'
        | 'missing_quantity'
        | 'unsupported_quantity'
        | 'low_confidence'
        | 'ambiguous_source_group'
        | 'conflicting_user_sources'
        | 'unsupported_compound_association'
        | 'item_limit'
      readonly food_indexes: readonly number[]
    }
export interface ConversationMealCalculationSource {
  readonly input_indexes: readonly number[]
  readonly source_group_indexes: readonly number[]
  readonly quantity_basis: Exclude<MealDraftCandidate['quantity_basis'], 'missing'>
  readonly confidence: number | null
  readonly candidate_id?: string
  readonly quantity_display?: MobileQuantityDisplay
}
const normalized = (s: string) =>
  s.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').replace(/\s+/gu, ' ').trim()
// TACO uses editorial separators such as "Iogurte, natural". Remove only a
// comma between words from catalogue wording and retain every qualifier.
// The original evidence remains immutable. Visual candidates use the same
// lexical identity for qualification and calculation.
const catalogueWording = (s: string) => normalized(stripEditorialFoodCommas(s))
function unavailable(): never {
  throw new MobileApiError(
    503,
    'conversation_meal_materialization_unavailable',
    'Meal materialization is unavailable',
  )
}
function record(v: unknown): Record<string, unknown> | null {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
    ? (v as Record<string, unknown>)
    : null
}
function clarify(
  reason: Extract<ConversationMealMaterialization, { status: 'clarification_required' }>['reason'],
  indexes: number[],
): ConversationMealMaterialization {
  return freezeInterpretation({ status: 'clarification_required', reason, food_indexes: indexes })
}
const finite = z.number().finite()
const catalogRow = z
  .object({
    id: z.number().int().positive().max(2147483647),
    name_pt: z.string().min(1).max(250),
    category: z.string().nullable(),
    similarity: finite.min(0).max(1),
    kcal_per_100g: finite.nonnegative(),
    protein_g: finite.nonnegative(),
    carbs_g: finite.nonnegative(),
    fat_g: finite.nonnegative(),
    fiber_g: finite.nonnegative().nullable(),
    country_code: z.string().nullable(),
  })
  .strict()
const countWords: Record<string, number> = {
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
  meio: 0.5,
  meia: 0.5,
  one: 1,
  two: 2,
  three: 3,
  four: 4,
  five: 5,
  half: 0.5,
  a: 1,
  an: 1,
}
function amount(raw: string): number | null {
  const s = normalized(raw),
    n = countWords[s] ?? (/^\d+(?:[.,]\d+)?$/u.test(s) ? Number(s.replace(',', '.')) : NaN)
  return Number.isFinite(n) && n > 0 ? n : null
}
function mass(unit: string): number | null {
  if (/^(?:g|gr|grs|gramas?|grams?)$/u.test(unit)) return 1
  if (/^(?:kg|quilos?|kilograms?)$/u.test(unit)) return 1000
  return null
}
function canonicalUnit(unit: string): string | null {
  if (/^(?:ml|mililitros?|milliliters?)$/u.test(unit)) return 'ml'
  if (/^(?:l|litros?|liters?)$/u.test(unit)) return 'l'
  if (/^(?:un|und|unidades?|units?)$/u.test(unit)) return 'unidade'
  if (/^(?:fatias?|slices?)$/u.test(unit)) return 'fatia'
  if (/^(?:medidas?|scoops?|doses?)$/u.test(unit)) return 'medida'
  if (/^canecas?$/u.test(unit)) return 'caneca'
  return null
}
/** W3: a household container said with a number ("1 copo de", "2 xícaras
 * de"). Grams per container, the same references the engine uses for a
 * container inside a name; 'portion' is the food's own default portion. Only
 * units the interpretation validator accepts are listed. */
const HOUSEHOLD_CONTAINER_GRAMS: Readonly<Record<string, number | 'portion'>> = Object.freeze({
  copo: 200,
  copos: 200,
  xicara: 150,
  xicaras: 150,
  colher: 15,
  colheres: 15,
  porcao: 'portion',
  porcoes: 'portion',
})
/** A container of these is a shake or a spoonful of powder, never a glass of
 * the food: protein and milk powders keep asking. */
const CONTAINER_POWDER = /\b(?:whey|proteina|protein|albumina|ninho|composto lacteo|em po|po)\b/u
/** The default portion below which a food is a scoop or a spoonful. */
const CONTAINER_MIN_PORTION_G = 50
function householdContainer(unit: string): number | 'portion' | null {
  const key = unit.normalize('NFD').replace(/\p{M}/gu, '')
  return Object.hasOwn(HOUSEHOLD_CONTAINER_GRAMS, key)
    ? (HOUSEHOLD_CONTAINER_GRAMS[key] ?? null)
    : null
}
function freshCandidate(
  raw: MealDraftRawItem,
  index: number,
  basis?: 'portion_reference',
  estimated = false,
): Candidate | null {
  const candidate = resolveDraftItem(raw, index)
  // Never accept cleanName truncation/removal as whole-name qualification.
  // An estimated name qualifies nothing: its cleaned spelling is only a label.
  if (!candidate || (!estimated && normalized(candidate.name) !== normalized(raw.name))) return null
  const converted = mobileDraftQuantity(candidate)
  return basis
    ? {
        ...converted,
        quantity_basis: basis,
        needs_review: true,
        review_reason: 'estimated_quantity',
      }
    : converted
}
function metadataLabel(raw: unknown, candidates: Candidate[]): MealDraft['nutrition_label'] {
  const label = record(raw)
  if (!label) return null
  const number = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null)
  const values = (v: unknown) => {
    const r = record(v)
    return r
      ? {
          kcal: number(r.kcal),
          protein_g: number(r.protein_g),
          carbs_g: number(r.carbs_g),
          fat_g: number(r.fat_g),
        }
      : null
  }
  const product =
    typeof label.product_name === 'string' &&
    label.product_name.trim() &&
    label.product_name.length <= 160
      ? label.product_name.trim()
      : null
  const confidence = number(label.confidence)
  return {
    product_name: product,
    serving_size_g: number(label.serving_size_g),
    per_serving: values(label.per_serving),
    per_100g: values(label.per_100g),
    confidence: confidence !== null && confidence <= 1 ? confidence : null,
    applies_to_candidate_id: labelCandidateId(candidates, product),
  }
}

/** W3 (09/12/2026): server key, off by default. When on, a typed food that the
 * catalogue does not recognize is recorded with a marked estimate, and a typed
 * food without a quantity uses its default portion, instead of a question. */
export const CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV =
  'MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED'
export function conversationEstimateUnrecognizedEnabled(
  env: Readonly<Record<string, string | undefined>> = process.env,
): boolean {
  return env[CONVERSATION_ESTIMATE_UNRECOGNIZED_ENV] === 'true'
}

export async function materializeConversationMealInterpretation(
  db: ServiceClient,
  command: BoundConversationMealCommand,
  captured: CapturedConversationMealSource,
  originalInterpretation: ConversationMealInterpretation,
  options: { confidenceThreshold: number },
): Promise<ConversationMealMaterialization> {
  return materializeConversationMealCore(
    db,
    command,
    captured,
    originalInterpretation,
    options,
    undefined,
    conversationEstimateUnrecognizedEnabled(),
  )
}

export interface ConversationMealContinuationQuantityWitness {
  readonly reply_id: string
  readonly food_index: number
  readonly amount: number
  readonly unit: ConversationMealQuantityAnswerFacts['unit']
  readonly quantity_g: number
  readonly quantity_basis: 'stated' | 'portion_reference'
  readonly quantity_display: Readonly<MobileQuantityDisplay> | null
  readonly input_indexes: readonly number[]
}
interface QuantityOverlay {
  readonly replyId: string
  readonly facts: ConversationMealQuantityAnswerFacts
}
interface ContinuationOverlay {
  readonly resolutionSource: CapturedConversationMealSource
  readonly answers: readonly QuantityOverlay[]
  readonly names: ReadonlyMap<number, string>
  readonly appliedNames: Set<number>
  readonly applied: Set<number>
}

/** Original semantic/source evidence stays immutable. Fresh resolution context
 * and explicit linked answers supply no admission, calculation or write proof. */
export async function materializeConversationMealContinuation(
  db: ServiceClient,
  command: BoundConversationMealCommand,
  captured: CapturedConversationMealSource,
  originalInterpretation: ConversationMealInterpretation,
  options: { confidenceThreshold: number },
  continuation: {
    resolutionSource: CapturedConversationMealSource
    quantityAnswers: readonly unknown[]
  },
): Promise<{
  readonly materialization: ConversationMealMaterialization
  readonly quantity_witnesses: readonly ConversationMealContinuationQuantityWitness[]
}> {
  try {
    const descriptors = Object.getOwnPropertyDescriptors(continuation)
    if (
      Reflect.ownKeys(descriptors).length !== 2 ||
      !isDeepStrictEqual(Object.keys(descriptors).sort(), [
        'quantityAnswers',
        'resolutionSource',
      ]) ||
      Object.values(descriptors).some((d) => !d.enumerable || !('value' in d))
    )
      unavailable()
    const raw = detachConversationMealEditJson(descriptors.quantityAnswers?.value)
    const parsed = z
      .array(
        z
          .object({
            replyId: z
              .string()
              .regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/u),
            input: z.unknown(),
            question: z.unknown(),
          })
          .strict(),
      )
      .max(30)
      .parse(raw)
    if (!isDeepStrictEqual(raw, parsed)) unavailable()
    const answers = freezeInterpretation(
      parsed.map((answer) => ({
        replyId: answer.replyId,
        facts: resolveConversationMealQuantityAnswer(answer.input, answer.question),
      })),
    )
    if (
      new Set(answers.map((a) => a.replyId)).size !== answers.length ||
      new Set(answers.map((a) => a.facts.food_index)).size !== answers.length
    )
      unavailable()
    const overlay: ContinuationOverlay = {
      resolutionSource: descriptors.resolutionSource?.value ?? unavailable(),
      answers,
      names: new Map(),
      appliedNames: new Set(),
      applied: new Set(),
    }
    return await materializeOverlay(db, command, captured, originalInterpretation, options, overlay)
  } catch {
    return unavailable()
  }
}

/** A stored answer chain carries opaque SQL identities, not historical question
 * objects. Its caller must prove the complete actual read/admission separately. */
export async function materializeStoredConversationMealContinuation(
  db: ServiceClient,
  command: BoundConversationMealCommand,
  captured: CapturedConversationMealSource,
  originalInterpretation: ConversationMealInterpretation,
  options: { confidenceThreshold: number },
  continuation: {
    resolutionSource: CapturedConversationMealSource
    answerChain: readonly unknown[]
  },
): Promise<{
  readonly materialization: ConversationMealMaterialization
  readonly quantity_witnesses: readonly ConversationMealContinuationQuantityWitness[]
}> {
  try {
    const values = closedPrimitiveObject(continuation, ['answerChain', 'resolutionSource'])
    const raw = values.answerChain
    if (!Array.isArray(raw) || Object.getPrototypeOf(raw) !== Array.prototype || raw.length > 31)
      unavailable()
    const descriptors = Object.getOwnPropertyDescriptors(raw)
    if (Reflect.ownKeys(descriptors).length !== raw.length + 1) unavailable()
    const source = buildConversationMealInterpretationSource(command, captured)
    const interpretation = parseConversationMealInterpretation(originalInterpretation, {
      ownerId: source.owner_id,
      commandId: source.command_id,
      inputHash: source.input_hash,
      sourceHash: source.source_hash,
      attemptId: originalInterpretation.attempt_id,
    })
    const uuid = z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/u)
    const hash = z.string().regex(/^[0-9a-f]{64}$/u)
    const replies = new Set<string>(),
      questions = new Set<string>(),
      targets = new Set<number>()
    let mealType = false
    const answers: QuantityOverlay[] = []
    const names = new Map<number, string>()
    for (let n = 0; n < raw.length; n++) {
      const d = descriptors[String(n)]
      if (!d?.enumerable || !('value' in d)) unavailable()
      const link = closedPrimitiveObject(d.value, [
        'reply_id',
        'reply_input_hash',
        'question_key',
        'answer',
      ])
      const replyId = uuid.parse(link.reply_id),
        questionKey = hash.parse(link.question_key)
      hash.parse(link.reply_input_hash)
      if (replies.has(replyId) || questions.has(questionKey)) unavailable()
      replies.add(replyId)
      questions.add(questionKey)
      const kind = Object.getOwnPropertyDescriptor(link.answer ?? {}, 'kind')
      if (!kind || !('value' in kind)) unavailable()
      if (kind.value === 'meal_type') {
        const a = closedPrimitiveObject(link.answer, ['kind', 'meal_type'])
        z.enum(['cafe', 'almoco', 'lanche', 'jantar', 'ceia', 'outro']).parse(a.meal_type)
        if (mealType) unavailable()
        mealType = true
        continue
      }
      if (kind.value === 'food_name') {
        const a = closedPrimitiveObject(link.answer, ['kind', 'food_index', 'name'])
        const index = z.number().finite().int().min(0).max(29).parse(a.food_index)
        if (!interpretation.foods.some((food) => food.index === index) || targets.has(index))
          unavailable()
        const name = z
          .string()
          .min(1)
          .max(160)
          .refine(
            (value) =>
              value.trim().length > 0 &&
              !Array.from(value).some((char) => {
                const code = char.charCodeAt(0)
                return (code < 32 && ![9, 10, 13].includes(code)) || code === 127
              }),
          )
          .parse(a.name)
        names.set(index, name)
        continue
      }
      const a = closedPrimitiveObject(link.answer, ['kind', 'food_index', 'amount', 'unit'])
      if (a.kind !== 'quantity') unavailable()
      const index = z.number().finite().int().min(0).max(29).parse(a.food_index)
      if (targets.has(index)) unavailable()
      targets.add(index)
      const food = interpretation.foods.find((f) => f.index === index)
      if (!food || food.quantity !== null || food.unit !== null) unavailable()
      const unit = food.name ? source.sources.find((s) => s.unit === food.name?.unit) : null
      const visual =
        food.visual_index === null
          ? null
          : source.sources.find((s) => s.unit === 'vision_items')?.visual_items[food.visual_index]
      const name =
        names.get(index) ??
        (food.name ? unit?.text?.slice(food.name.start, food.name.end) : record(visual)?.name)
      if (typeof name !== 'string') unavailable()
      answers.push({
        replyId,
        facts: freezeInterpretation({
          food_index: index,
          food_name: name,
          ...convertConversationMealQuantity(name, a.amount, a.unit),
        }),
      })
    }
    return await materializeOverlay(db, command, captured, originalInterpretation, options, {
      resolutionSource: values.resolutionSource as CapturedConversationMealSource,
      answers: freezeInterpretation(answers),
      names,
      appliedNames: new Set(),
      applied: new Set(),
    })
  } catch {
    return unavailable()
  }
}
function closedPrimitiveObject(raw: unknown, keys: string[]): Record<string, unknown> {
  if (
    !raw ||
    typeof raw !== 'object' ||
    Array.isArray(raw) ||
    ![Object.prototype, null].includes(Object.getPrototypeOf(raw))
  )
    unavailable()
  const descriptors = Object.getOwnPropertyDescriptors(raw)
  if (!isDeepStrictEqual(Reflect.ownKeys(descriptors).sort(), [...keys].sort())) unavailable()
  const out: Record<string, unknown> = {}
  for (const key of keys) {
    const d = descriptors[key]
    if (!d?.enumerable || !('value' in d)) unavailable()
    out[key] = d.value
  }
  return out
}
async function materializeOverlay(
  db: ServiceClient,
  command: BoundConversationMealCommand,
  captured: CapturedConversationMealSource,
  originalInterpretation: ConversationMealInterpretation,
  options: { confidenceThreshold: number },
  overlay: ContinuationOverlay,
): Promise<{
  readonly materialization: ConversationMealMaterialization
  readonly quantity_witnesses: readonly ConversationMealContinuationQuantityWitness[]
}> {
  const materialization = await materializeConversationMealCore(
    db,
    command,
    captured,
    originalInterpretation,
    options,
    overlay,
  )
  if (
    overlay.applied.size !== overlay.answers.length ||
    overlay.appliedNames.size !== overlay.names.size
  )
    unavailable()
  const quantity_witnesses = overlay.answers.map(({ replyId, facts }) => {
    let input_indexes: readonly number[] = []
    if (materialization.status === 'materialized') {
      const groups = materialization.source_groups.filter((g) =>
        g.interpretation_food_indexes.includes(facts.food_index),
      )
      const group = groups[0]
      if (
        groups.length !== 1 ||
        !group ||
        group.interpretation_food_indexes.length !== 1 ||
        group.input_indexes.length !== 1
      )
        unavailable()
      const input = materialization.inputs[group.input_indexes[0] ?? unavailable()]
      if (
        !input ||
        input.calculation_input.quantity_g !== facts.quantity_g ||
        input.candidate.quantity_basis !== facts.quantity_basis ||
        !isDeepStrictEqual(input.candidate.quantity_display ?? null, facts.quantity_display)
      )
        unavailable()
      input_indexes = group.input_indexes
    }
    return {
      reply_id: replyId,
      food_index: facts.food_index,
      amount: facts.amount,
      unit: facts.unit,
      quantity_g: facts.quantity_g,
      quantity_basis: facts.quantity_basis,
      quantity_display: facts.quantity_display,
      input_indexes,
    }
  })
  return freezeInterpretation({ materialization, quantity_witnesses })
}

async function materializeConversationMealCore(
  db: ServiceClient,
  command: BoundConversationMealCommand,
  captured: CapturedConversationMealSource,
  originalInterpretation: ConversationMealInterpretation,
  options: { confidenceThreshold: number },
  continuation?: ContinuationOverlay,
  estimateUnrecognized = false,
): Promise<ConversationMealMaterialization> {
  try {
    // Pin every input and callback before the first catalog await. The capture
    // may contain functions, so only its data context is detached by builder.
    const rpc = db.rpc.bind(db)
    const source = buildConversationMealInterpretationSource(command, captured)
    const context = structuredClone(captured.context),
      owner = record(context.owner)
    if (
      !owner ||
      owner.country_confirmed !== true ||
      typeof owner.country !== 'string' ||
      !/^[A-Z]{2}$/u.test(owner.country)
    )
      unavailable()
    const country = owner.country
    // W3 applies to typed text and voice notes. A linked answer keeps the
    // original question chain and its stored contract; a photo (with or
    // without caption) keeps its own review.
    const photo =
      record(context.media)?.kind === 'conversation_photo' ||
      (Array.isArray(context.source_units) && context.source_units.includes('vision_items'))
    const estimate = estimateUnrecognized && !continuation && !photo,
      // The eggs the person counted weigh the dish in every turn: a question
      // about another food of the same meal never loses that count.
      countsEggs = (estimateUnrecognized || continuation !== undefined) && !photo
    const threshold = z
      .object({ confidenceThreshold: z.number().finite().min(0).max(1) })
      .strict()
      .parse(structuredClone(options)).confidenceThreshold
    let resolutionAsOf = source.captured_at
    if (continuation) {
      const freshCapture = continuation.resolutionSource
      const fresh = buildConversationMealInterpretationSource(command, freshCapture)
      const freshContext = structuredClone(freshCapture.context)
      const freshOwner = record(freshContext.owner)
      const day = z.object({ date: z.string().date(), day_closed: z.literal(false) }).passthrough()
      const originalDay = day.parse(context.day),
        freshDay = day.parse(freshContext.day)
      const ownerFields = z
        .object({
          timezone: z.string().min(1),
          locale: z.string().nullable(),
          country: z.string().regex(/^[A-Z]{2}$/u),
          country_confirmed: z.literal(true),
        })
        .passthrough()
      const originalOwner = ownerFields.parse(owner),
        resolvedOwner = ownerFields.parse(freshOwner)
      if (
        fresh.epoch !== source.epoch ||
        originalDay.date !== freshDay.date ||
        ['timezone', 'locale', 'country', 'country_confirmed'].some(
          (key) => originalOwner[key] !== resolvedOwner[key],
        ) ||
        (['source_input', 'source_units', 'source_evidence', 'media'] as const).some(
          (key) => !isDeepStrictEqual(context[key], freshContext[key]),
        ) ||
        !isDeepStrictEqual(source.sources, fresh.sources) ||
        !isDeepStrictEqual(source.media_binding, fresh.media_binding) ||
        captured.sourceReader.ownerId !== source.owner_id ||
        captured.sourceReader.asOf !== source.captured_at ||
        freshCapture.sourceReader.ownerId !== fresh.owner_id ||
        freshCapture.sourceReader.asOf !== fresh.captured_at
      )
        unavailable()
      resolutionAsOf = fresh.captured_at
    }
    const interpretation = parseConversationMealInterpretation(originalInterpretation, {
      ownerId: source.owner_id,
      commandId: source.command_id,
      attemptId: originalInterpretation.attempt_id,
      inputHash: source.input_hash,
      sourceHash: source.source_hash,
    })
    const model = {
      schema: interpretation.schema,
      decision: interpretation.decision,
      reason: interpretation.reason,
      sources: interpretation.sources,
      foods: interpretation.foods,
    }
    const visualIndexes = interpretation.foods.flatMap((food) =>
      food.visual_index === null ? [] : [food.visual_index],
    )
    const visualCount =
      source.sources.find((unit) => unit.unit === 'vision_items')?.visual_items.length ?? 0
    if (
      interpretation.decision === 'reported_meal' &&
      (visualIndexes.length !== visualCount || new Set(visualIndexes).size !== visualCount)
    )
      unavailable()
    const validated = validateConversationMealInterpretationModel(model, source)
    if (validated.decision !== 'reported_meal' || interpretation.decision !== 'reported_meal')
      return clarify(
        'interpretation_not_positive',
        interpretation.foods.map((f) => f.index),
      )
    if (!isDeepStrictEqual(model, validated)) unavailable()
    const byUnit = new Map(source.sources.map((s) => [s.unit, s]))
    const read = (ref: Ref | null): string | null =>
      ref ? (byUnit.get(ref.unit)?.text?.slice(ref.start, ref.end) ?? unavailable()) : null
    if (continuation) {
      for (const answer of continuation.answers) {
        const food = interpretation.foods.find((f) => f.index === answer.facts.food_index)
        if (!food || food.quantity !== null || food.unit !== null) unavailable()
        const visual =
          food.visual_index === null
            ? null
            : record(byUnit.get('vision_items')?.visual_items[food.visual_index])
        const name =
          continuation.names.get(food.index) ?? (food.name ? read(food.name) : visual?.name)
        if (name !== answer.facts.food_name) unavailable()
        if (
          visual &&
          typeof visual.quantity_g_estimate === 'number' &&
          Number.isFinite(visual.quantity_g_estimate) &&
          visual.quantity_g_estimate > 0 &&
          visual.quantity_g_estimate <= 9999
        )
          unavailable()
      }
    }
    if (
      captured.sourceReader.ownerId !== source.owner_id ||
      captured.sourceReader.asOf !== source.captured_at
    )
      unavailable()
    const corrections = createBoundConversationMealCorrectionReader(db, {
      ownerId: source.owner_id,
      asOf: resolutionAsOf,
    })
    const correctionCache = new Map<string, Awaited<ReturnType<typeof corrections>>>()
    const correctionFor = async (name: string) => {
      const previous = correctionCache.get(name)
      if (previous !== undefined) return previous
      const value = await corrections(name)
      correctionCache.set(name, value)
      return value
    }
    const wholeQualified = new Map<string, boolean>()
    const qualifyWhole = async (name: string, alone = false): Promise<boolean> => {
      const whole = normalized(name)
      if (!whole || name.length > 250) return false
      const cacheKey = `${alone ? 'alone' : 'part'}:${whole}`,
        previous = wholeQualified.get(cacheKey)
      if (previous !== undefined) return previous
      if (
        consumedFoodDefault(name, country) ||
        mobileEverydayFoodDefault(name) ||
        isRecognizedPreparedDish(name)
      ) {
        return true
      }
      // The Brazilian catalogue calls ordinary French bread "Pão, trigo,
      // francês". Qualify this reviewed whole-name alias against that exact
      // catalogue wording, rather than weakening matching for unknown prose.
      // The original food name/quantity and its visual provenance stay intact.
      const catalogueTerm =
        country === 'BR' && ['pao frances', 'paes franceses', 'paozinho'].includes(whole)
          ? 'pao trigo frances'
          : whole
      const hasCompatibleCatalogueTerm = async (term: string) => {
        const result = await rpc('search_food_trgm', {
          search_term: term,
          ...CONSUMED_FOOD_CATALOGUE_SEARCH,
          p_country: country,
        })
        if (!result || result.error) unavailable()
        const raw = structuredClone(result.data)
        const rows = z.array(catalogRow).max(CONSUMED_FOOD_CATALOGUE_SEARCH.max_results).parse(raw)
        if (!isDeepStrictEqual(raw, rows)) unavailable()
        const identity = consumedCatalogueWording(term)
        return rows.some((row) => consumedCatalogueWording(row.name_pt) === identity)
      }
      let found = await hasCompatibleCatalogueTerm(catalogueTerm)
      if (!found) {
        for (const reference of consumedFoodLookupReferences(name, alone)) {
          const term = catalogueWording(reference.name)
          if (term !== catalogueTerm && (await hasCompatibleCatalogueTerm(term))) {
            found = true
            break
          }
        }
      }
      if (!found) {
        const parts = consumedCompositionParts(name, country)
        if (parts) {
          found = true
          for (const part of parts) {
            if (!(await qualifyWhole(catalogueWording(part)))) {
              found = false
              break
            }
          }
        }
      }
      wholeQualified.set(cacheKey, found)
      return found
    }
    type Qualification =
      | 'qualified'
      | 'unqualified_whole_name'
      | 'personal_correction_unproven'
      | 'ambiguous_source_group'
    const qualified = new Map<string, Promise<Qualification>>()
    // `said`: the person wrote the name. A name read from a photo does not get
    // the defaults for an unstated preparation (docs/CALCULO-MPP.md 9l).
    const qualify = async (name: string, said = true): Promise<Qualification> => {
      // Use the actual unchanged input spelling the calculator will receive.
      const candidate = freshCandidate({ name }, 0)
      if (!candidate) return 'ambiguous_source_group'
      const key = candidate.name,
        cacheKey = `${said ? 'said' : 'photo'}:${key}`
      let resolution = qualified.get(cacheKey)
      if (resolution === undefined) {
        resolution = (async () => {
          const correction = await correctionFor(key)
          if (correction.status === 'active') {
            return correction.customNutrition || (await qualifyWhole(correction.row.corrected_to))
              ? 'qualified'
              : 'personal_correction_unproven'
          }
          if (correction.status === 'unproven') return 'personal_correction_unproven'
          if (await qualifyWhole(name, said)) return 'qualified'
          return correction.status === 'learning'
            ? 'personal_correction_unproven'
            : 'unqualified_whole_name'
        })()
        qualified.set(cacheKey, resolution)
      }
      return resolution
    }
    const media = record(context.media)
    const imageResult = record(media?.processing_result)
    const imageAnalysis = record(imageResult?.analysis)
    const caption = byUnit.get('media_caption')?.text
    const captionPortion =
      !continuation &&
      'intake_origin' in command.command &&
      command.command.source.channel === 'media' &&
      source.media_binding?.kind === 'conversation_photo' &&
      source.media_binding.catalog_version === 2 &&
      source.reported_day === undefined &&
      imageResult?.classification === 'meal' &&
      isSharedOrUnverifiedPhotoServing(imageAnalysis?.meal_context) &&
      imageAnalysis?.nutrition_label_visible !== true &&
      isDeepStrictEqual(source.source_units, ['media_caption', 'vision_items']) &&
      visualCount === 1 &&
      typeof caption === 'string'
        ? sharedDishCaptionPortion(
            caption,
            byUnit.get('vision_items')?.visual_items[0],
            imageAnalysis?.meal_context === UNVERIFIED_SERVING_CONTEXT,
          )
        : null
    const allowPhotoReview =
      !continuation &&
      'intake_origin' in command.command &&
      command.command.source.channel === 'media' &&
      command.command.source.caption === undefined &&
      isDeepStrictEqual(source.source_units, ['vision_items']) &&
      source.media_binding?.kind === 'conversation_photo' &&
      source.media_binding.catalog_version === 2 &&
      imageResult?.classification === 'meal'
    if (allowPhotoReview) {
      // Independent photo items can resolve together. Keep publication and
      // errors in source order and bound the concurrent catalogue reads.
      const observations = byUnit.get('vision_items')?.visual_items ?? []
      for (let offset = 0; offset < observations.length; offset += 4) {
        await Promise.allSettled(
          observations.slice(offset, offset + 4).map(async (raw) => {
            const item = draftFromVisionItems([raw], threshold)[0]
            if (!item) return
            const name = stripEditorialFoodCommas(item.name)
            if (
              !isReviewableVisionAlternative(name, item.confidence) &&
              unconfirmedPhotoFoodName(name) === null
            )
              await qualify(name, false)
          }),
        )
      }
    }
    const photoReview: number[] = []
    let firstExcluded: ConversationMealMaterialization | undefined
    const deferPhotoItem = (
      visualIndex: number,
      foodIndex: number,
      reason: Extract<
        ConversationMealMaterialization,
        { status: 'clarification_required' }
      >['reason'],
    ) => {
      if (!allowPhotoReview) return false
      photoReview.push(visualIndex)
      firstExcluded ??= clarify(reason, [foodIndex])
      return true
    }
    const inputs: MaterializedConversationMeal['inputs'][number][] = [],
      groups: ConversationMealSourceGroup[] = []
    for (const food of interpretation.foods) {
      const originalName = read(food.name),
        replacementName = continuation?.names.get(food.index),
        name = replacementName ?? originalName,
        quantityText = read(food.quantity),
        unitText = read(food.unit)
      const positions: ConversationMealSourceGroup['source_positions'] = [
        {
          food_index: food.index,
          unit:
            food.name?.unit ??
            (food.visual_index !== null ? 'vision_items' : (food.quantity?.unit ?? unavailable())),
          name: food.name,
          quantity: food.quantity,
          unit_ref: food.unit,
          visual_index: food.visual_index,
        },
      ]
      if (replacementName !== undefined) continuation?.appliedNames.add(food.index)
      const candidates: Candidate[] = []
      let rule: Rule = 'literal'
      let estimatedName = false
      let estimatedReason: 'unqualified_whole_name' | 'ambiguous_source_group' | null = null
      if (captionPortion && isDeepStrictEqual(food, captionPortion.food)) {
        const visualConfidence = record(byUnit.get('vision_items')?.visual_items[0])?.confidence
        const confidence =
          food.name === null && typeof visualConfidence === 'number' ? visualConfidence : null
        if (food.name === null && (confidence === null || confidence < threshold))
          return clarify('low_confidence', [food.index])
        const qualification = await qualify(captionPortion.name, food.name !== null)
        if (qualification !== 'qualified') return clarify(qualification, [food.index])
        const candidate = freshCandidate(
          { name: captionPortion.name, grams_stated: captionPortion.grams },
          inputs.length,
        )
        if (!candidate) return clarify('ambiguous_source_group', [food.index])
        candidates.push({ ...candidate, confidence })
        rule = 'visual'
      } else if (food.visual_index !== null) {
        const raw = byUnit.get('vision_items')?.visual_items[food.visual_index],
          v = record(raw)
        if (!v || typeof v.name !== 'string' || v.name.length > 160)
          return clarify('ambiguous_source_group', [food.index])
        if (
          typeof v.confidence !== 'number' ||
          !Number.isFinite(v.confidence) ||
          v.confidence < 0 ||
          v.confidence > 1
        )
          return clarify('low_confidence', [food.index])
        const mapped = draftFromVisionItems([raw], threshold),
          visual = mapped[0]
        const literal = visionFoodIdentity(v.name).name.trim()
        if (mapped.length !== 1 || !visual || normalized(literal) !== normalized(visual.name))
          return clarify('ambiguous_source_group', [food.index])
        if (originalName !== null && normalized(originalName) !== normalized(literal))
          return clarify('conflicting_user_sources', [food.index])
        // Text mass overriding a visual mass needs explicit user association;
        // never silently choose a caption quantity or multiply a 2x estimate.
        if (quantityText !== null || unitText !== null)
          return clarify('ambiguous_source_group', [food.index])
        const alternatives = isReviewableVisionAlternative(literal, v.confidence)
        if (alternatives && replacementName === undefined) {
          if (deferPhotoItem(food.visual_index, food.index, 'unqualified_whole_name')) continue
          return clarify('unqualified_whole_name', [food.index])
        }
        const correctedName = replacementName ?? stripEditorialFoodCommas(visual.name)
        if (
          unconfirmedPhotoFoodName(correctedName) !== null &&
          deferPhotoItem(food.visual_index, food.index, 'unqualified_whole_name')
        )
          continue
        const qualification = await qualify(correctedName, food.name !== null)
        if (qualification !== 'qualified') {
          if (
            qualification === 'unqualified_whole_name' &&
            deferPhotoItem(food.visual_index, food.index, qualification)
          )
            continue
          return clarify(qualification, [food.index])
        }
        if (
          visual.review_reason === 'low_confidence' &&
          deferPhotoItem(food.visual_index, food.index, 'low_confidence')
        )
          continue
        if (
          visual.quantity_g === null &&
          deferPhotoItem(food.visual_index, food.index, 'missing_quantity')
        )
          continue
        const indexed = freshCandidate({ name: correctedName }, inputs.length)
        if (!indexed) return clarify('ambiguous_source_group', [food.index])
        candidates.push({
          ...visual,
          ...(alternatives && visual.quantity_g !== null
            ? { review_reason: 'estimated_quantity' as const }
            : {}),
          name: correctedName,
          candidate_id: indexed.candidate_id,
          ...(indexed.quantity_display ? { quantity_display: indexed.quantity_display } : {}),
        })
        rule = 'visual'
      } else {
        if (name === null) unavailable()
        // "2 bifes de 120 g": the stated weight is of each unit.
        const stated = quantityText === null ? null : amount(quantityText),
          each = food.quantity
            ? countedPortionMultiplier(
                interpretation.sources.find((s) => s.unit === food.quantity?.unit),
                food,
                byUnit.get(food.quantity.unit)?.text,
              )
            : 1,
          n = stated === null ? null : stated * each,
          u = unitText === null ? null : normalized(unitText)
        if (quantityText !== null && n === null)
          return clarify('unsupported_quantity', [food.index])
        // Exact whole recipes are the ONLY added descriptors/expansion. The
        // source was already positively interpreted with complete framing.
        const cup = /^(?:1|uma) caneca de leite com (?:1|uma) (?:medida|dose) de whey$/u.test(
          normalized(name),
        )
          ? mobileMilkWheyPortions(name)
          : null
        const factor = u === null ? null : mass(u)
        const total =
          n !== null && factor !== null
            ? mobileMilkWheyTotalPortions(name, { quantity_g: n * factor })
            : null
        const compactName = /^leite(?: integral)? com ((?:1|uma) (?:medida|dose) de whey)$/u.exec(
          normalized(name),
        )
        if (cup || compactName) {
          const original = freshCandidate({ name }, inputs.length)
          if (!original) return clarify('ambiguous_source_group', [food.index])
          const correction = await correctionFor(original.name)
          if (correction.status === 'unproven')
            return clarify('personal_correction_unproven', [food.index])
          if (correction.status === 'active') {
            const qualification = await qualify(name)
            if (qualification !== 'qualified') return clarify(qualification, [food.index])
            // An approved whole-food correction precedes recipe expansion.
            // Preserve a stated whole mass; never invent one from ingredients
            // after the correction has changed the food's identity.
            if (n === null || factor === null)
              return clarify('unsupported_compound_association', [food.index])
            const corrected = freshCandidate({ name, grams_stated: n * factor }, inputs.length)
            if (!corrected) return clarify('ambiguous_source_group', [food.index])
            candidates.push(corrected)
          }
        }
        // Only explicit volume of the milk, before the exact recipe name.
        // A trailing volume could describe the mixture and has no milk density.
        // Whole-food corrections above retain precedence over this expansion.
        const volumeUnit = u === null ? null : canonicalUnit(u)
        const text = food.name ? byUnit.get(food.name.unit)?.text : null
        if (
          !candidates.length &&
          compactName &&
          n !== null &&
          (volumeUnit === 'ml' || volumeUnit === 'l') &&
          typeof text === 'string' &&
          food.name &&
          food.quantity &&
          food.unit &&
          food.quantity.unit === food.name.unit &&
          food.unit.unit === food.name.unit &&
          food.quantity.end <= food.unit.start &&
          food.unit.end <= food.name.start &&
          /^\s*$/u.test(text.slice(food.quantity.end, food.unit.start)) &&
          /^\s+de\s+$/iu.test(text.slice(food.unit.end, food.name.start))
        ) {
          const whey = mobileHouseholdTextItem(compactName[1] ?? unavailable())
          if (!whey) unavailable()
          const milkQualification = await qualify('leite integral')
          if (milkQualification !== 'qualified') return clarify(milkQualification, [food.index])
          const wheyQualification = await qualify(whey.name)
          if (wheyQualification !== 'qualified') return clarify(wheyQualification, [food.index])
          const milkCandidate = freshCandidate(
              { name: 'leite integral', count: n, unit: volumeUnit },
              inputs.length,
            ),
            wheyCandidate = freshCandidate(whey, inputs.length + 1, 'portion_reference')
          if (!milkCandidate || !wheyCandidate)
            return clarify('ambiguous_source_group', [food.index])
          candidates.push(milkCandidate, wheyCandidate)
          rule = 'mobile_household'
        }
        if (!candidates.length) {
          if (compactName && !total)
            return clarify('unsupported_compound_association', [food.index])
          else if (cup || total) {
            if (cup && (quantityText !== null || unitText !== null))
              return clarify('unsupported_compound_association', [food.index])
            const parts = cup ?? total ?? unavailable()
            if (inputs.length + parts.length > 30) return clarify('item_limit', [food.index])
            for (const [offset, part] of parts.entries()) {
              const qualification = await qualify(part.food_name)
              if (qualification !== 'qualified') return clarify(qualification, [food.index])
              const candidate = freshCandidate(
                { name: part.food_name, grams_stated: part.quantity_g },
                inputs.length + offset,
                'portion_reference',
              )
              if (!candidate) unavailable()
              candidates.push(candidate)
            }
            rule = cup ? 'milk_whey_cup' : 'milk_whey_total'
          } else {
            const qualification = await qualify(name)
            // W3: estimate instead of blocking. A learning personal correction
            // still asks, because it is the person's own unfinished choice.
            // A product code (SKU) still asks for the label photo.
            estimatedName =
              estimate &&
              (qualification === 'unqualified_whole_name' ||
                qualification === 'ambiguous_source_group') &&
              !isProductCodeFoodName(name)
            if (
              estimatedName &&
              (qualification === 'unqualified_whole_name' ||
                qualification === 'ambiguous_source_group')
            )
              estimatedReason = qualification
            if (qualification !== 'qualified' && !estimatedName)
              return clarify(qualification, [food.index])
            let raw: MealDraftRawItem = { name },
              reference = false,
              container: number | 'portion' | null = null
            // "uma omelete de 3 ovos": the counted eggs weigh the dish. Only one
            // dish reads that way; "2 omelete de 3 ovos" or "1 fatia" asks.
            const eggs = countedEggDish(name),
              eggDish = factor === null ? eggs : null
            // "omelete de 3 ovos de 60 g": so little for that many eggs is the
            // weight of each egg (or a slip), never of the dish.
            if (
              eggs &&
              factor !== null &&
              n !== null &&
              food.name !== null &&
              replacementName === undefined &&
              n * factor < 0.8 * eggs.grams
            )
              return clarify('unsupported_quantity', [food.index])
            if (
              eggDish &&
              !(
                countsEggs &&
                ((n === null && u === null) ||
                  (n === 1 && (u === null || canonicalUnit(u) === 'unidade')))
              )
            )
              return clarify('unsupported_quantity', [food.index])
            if (n !== null && !eggDish) {
              if (factor !== null) raw = { name, grams_stated: n * factor }
              else {
                const unit = u === null ? null : canonicalUnit(u)
                // W3: "1 copo de", "2 xícaras de" are estimated below, only for
                // a food whose default portion is safe (never a powder or an
                // ingredient, where a glass of catalogue powder is absurd).
                container = estimate && u !== null && unit === null ? householdContainer(u) : null
                if (u !== null && unit === null && container === null)
                  return clarify('unsupported_quantity', [food.index])
                if (container !== null) {
                  // The container decides the grams; the food stays bare.
                } else if (unit === 'caneca' || unit === 'medida') {
                  // Reuse only the already qualified exact food plus its fully
                  // associated original quantity/unit; this is conversion, not
                  // a parser reinterpreting or discarding meal discourse.
                  const household = mobileHouseholdTextItem(`${n} ${unit} de ${name}`)
                  if (!household) return clarify('unsupported_quantity', [food.index])
                  raw = household
                  reference = true
                  rule = 'mobile_household'
                } else raw = { name, count: n, unit }
              }
            }
            let candidate = freshCandidate(
              raw,
              inputs.length,
              reference ? 'portion_reference' : undefined,
              estimatedName,
            )
            if (!candidate) return clarify('ambiguous_source_group', [food.index])
            // W3: no quantity and no unit were said (or only "1", or a
            // household container). Use the food's default portion, marked as
            // a reference portion the person edits. A recognized food gets one
            // only when the portion is safe (not an ingredient, seasoning,
            // powder, raw food or uncategorized dish); otherwise it still asks.
            const candidateName = candidate.name
            const safePortion = () =>
              estimatedName
                ? estimatedFoodPortionGrams(candidateName, country)
                : defaultFoodPortionGrams(candidateName, country)
            let portion: number | null = null
            if (eggDish) portion = eggDish.grams
            else if (estimate && candidate.quantity_g === null) {
              if (n === null && u === null) portion = safePortion()
              else if (n !== null && container !== null) {
                // A container counts only for a food whose default portion is
                // safe, recognized or not: never a powder, flour or other
                // ingredient, where a glass of it would give absurd numbers.
                const own = defaultFoodPortionGrams(candidateName, country)
                portion =
                  own === null ||
                  own < CONTAINER_MIN_PORTION_G ||
                  CONTAINER_POWDER.test(normalized(candidateName))
                    ? null
                    : n * (container === 'portion' ? own : container)
                if (portion !== null && portion > 9999) portion = null
              } else if (n === 1 && (u === null || canonicalUnit(u) === 'unidade')) {
                // "1 iogurte natural": one item the catalogue has no unit weight
                // for is one portion. A larger count may be pieces ("8 guiozas")
                // and still asks.
                portion = safePortion()
              }
            }
            if (container !== null && portion === null)
              return clarify('unsupported_quantity', [food.index])
            if (portion !== null)
              candidate = {
                ...candidate,
                quantity_g: portion,
                quantity_basis: 'portion_reference',
                needs_review: true,
                review_reason: 'estimated_quantity',
              }
            candidates.push(candidate)
            if (isRecognizedPreparedDish(name)) rule = 'prepared_dish'
          }
        }
      }
      const answer = continuation?.answers.find((a) => a.facts.food_index === food.index)
      if (answer) {
        const candidate = candidates[0]
        if (
          candidates.length !== 1 ||
          !candidate ||
          candidate.quantity_g !== null ||
          quantityText !== null ||
          unitText !== null ||
          (rule === 'visual' && (candidate.confidence === null || candidate.confidence < threshold))
        )
          unavailable()
        const { quantity_display: _previousDisplay, ...originalCandidate } = candidate
        candidates[0] = {
          ...originalCandidate,
          quantity_g: answer.facts.quantity_g,
          quantity_basis: answer.facts.quantity_basis,
          needs_review: answer.facts.quantity_basis === 'portion_reference',
          review_reason:
            answer.facts.quantity_basis === 'portion_reference' ? 'estimated_quantity' : null,
          ...(answer.facts.quantity_display
            ? { quantity_display: answer.facts.quantity_display }
            : {}),
        }
        continuation?.applied.add(food.index)
      }
      if (inputs.length + candidates.length > 30) return clarify('item_limit', [food.index])
      const indexes: number[] = []
      for (const candidate of candidates) {
        if (candidate.quantity_g === null)
          return clarify(
            quantityText === null || rule === 'visual'
              ? 'missing_quantity'
              : 'unsupported_quantity',
            [food.index],
          )
        if (
          !Number.isFinite(candidate.quantity_g) ||
          candidate.quantity_g <= 0 ||
          candidate.quantity_g > 9999
        )
          return clarify('unsupported_quantity', [food.index])
        if (candidate.review_reason === 'low_confidence')
          return clarify('low_confidence', [food.index])
        const index = inputs.length
        indexes.push(index)
        inputs.push({
          input_index: index,
          calculation_input: { food_name: candidate.name, quantity_g: candidate.quantity_g },
          candidate,
          source_group_index: groups.length,
          ...(estimatedName && estimatedReason
            ? { estimate: 'unrecognized_name' as const, estimate_reason: estimatedReason }
            : {}),
        })
      }
      groups.push({
        group_index: groups.length,
        interpretation_food_indexes: [food.index],
        input_indexes: indexes,
        rule,
        source_positions: positions,
      })
    }
    if (!inputs.length) return firstExcluded ?? clarify('missing_quantity', [])
    const processing = media
      ? conversationMealMediaAnalysis({
          kind: String(media.kind),
          processing_result: media.processing_result,
        })
      : null
    return freezeInterpretation({
      status: 'materialized',
      schema: 'conversation.meal-materialization.v1',
      input_hash: source.input_hash,
      source_hash: source.source_hash,
      attempt_id: interpretation.attempt_id,
      inputs,
      source_groups: groups,
      ...(photoReview.length ? { photo_review: photoReview.sort((a, b) => a - b) } : {}),
      nutrition_label: metadataLabel(
        processing?.nutrition_label,
        inputs.map((i) => i.candidate),
      ),
    })
  } catch {
    return unavailable()
  }
}

/** The calculator's items, each telling whether the person said the name. A
 * name read from a photo keeps the calculation photos always had. */
export function conversationMealCalculationInputs(
  materialization: MaterializedConversationMeal,
): MealItemInput[] {
  return materialization.inputs.map((input) => ({
    ...input.calculation_input,
    ...(materialization.source_groups[input.source_group_index]?.source_positions.every(
      ({ name }) => name !== null,
    )
      ? { name_stated: true as const }
      : {}),
  }))
}

/** W3: replace each calculator line of an input whose name the catalogue did
 * not recognize with the engine's category estimate (`llm_estimate`, no
 * catalogue id, never 0 kcal). A fuzzy or partial catalogue line, or a
 * "not calculated" line, is never recorded for such a name. Other lines and
 * their order are kept; totals are summed again from the recorded lines. */
export function applyConversationMealNameEstimates(
  materialization: MaterializedConversationMeal,
  calculation: MealCalcResult,
  country = 'BR',
): MealCalcResult {
  const inputs = materialization.inputs
  if (!inputs.some((input) => input.estimate === 'unrecognized_name')) return calculation
  try {
    const calc = structuredClone(calculation)
    const indexes =
      calc.input_indexes ??
      (calc.items.length === inputs.length ? inputs.map((_, i) => [i]) : unavailable())
    if (indexes.length !== calc.items.length) unavailable()
    const replaced = new Set<number>()
    const items = calc.items.map((item, line) => {
      const group = indexes[line] ?? unavailable()
      if (!group.some((index) => inputs[index]?.estimate === 'unrecognized_name')) return item
      // An ambiguous preparation keeps its question (§9j precedence).
      if (item.preparation_options?.length) return item
      // An estimated input is never merged with another input's line.
      if (group.length !== 1) unavailable()
      const input = inputs[group[0] ?? unavailable()] ?? unavailable()
      const estimated =
        estimateUnrecognizedConsumedFood(
          input.calculation_input.food_name,
          input.calculation_input.quantity_g,
          country,
        ) ?? unavailable()
      replaced.add(input.input_index)
      return estimated
    })
    // Totals are the sum of the recorded lines, as the writer checks them.
    const totals = { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0, fiber_g: 0 }
    for (const key of ['kcal', 'protein_g', 'carbs_g', 'fat_g', 'fiber_g'] as const)
      totals[key] = +items.reduce((total, item) => total + item[key], 0).toFixed(1)
    return {
      ...calc,
      items,
      totals,
      ...(calc.preparation_annotations
        ? {
            preparation_annotations: calc.preparation_annotations.filter(
              (annotation) => !annotation.input_indexes.some((index) => replaced.has(index)),
            ),
          }
        : {}),
    }
  } catch {
    return unavailable()
  }
}

/** W3: when the calculator still cannot price a line of an estimated name
 * (an ambiguous preparation), registration returns the outcome the name had
 * before W3, so the name question opens instead of a dead end. */
export function conversationMealEstimateFallback(
  materialization: MaterializedConversationMeal,
  calculation: MealCalcResult,
): { reason: 'unqualified_whole_name' | 'ambiguous_source_group'; food_indexes: number[] } | null {
  const inputs = materialization.inputs
  if (!inputs.some((input) => input.estimate === 'unrecognized_name')) return null
  const indexes =
    calculation.input_indexes ??
    (calculation.items.length === inputs.length ? inputs.map((_, i) => [i]) : [])
  for (const [line, item] of calculation.items.entries()) {
    if (!item.preparation_options?.length) continue
    for (const index of indexes[line] ?? []) {
      const input = inputs[index]
      if (input?.estimate !== 'unrecognized_name' || !input.estimate_reason) continue
      const group = materialization.source_groups[input.source_group_index]
      return {
        reason: input.estimate_reason,
        food_indexes: [...(group?.interpretation_food_indexes ?? [])],
      }
    }
  }
  return null
}

/** Compose output→expanded input→source group; never zip calculator lines
 * with model foods. Called on the private materializer result, not HTTP JSON. */
export function mapConversationMealCalculationSources(
  materialization: MaterializedConversationMeal,
  calculation: MealCalcResult,
): readonly ConversationMealCalculationSource[] {
  try {
    const material = structuredClone(materialization),
      calc = structuredClone(calculation)
    const inputs = material.inputs
    if (
      !inputs.length ||
      inputs.length > 30 ||
      !Array.isArray(calc.items) ||
      !calc.items.length ||
      calc.items.length > 30 ||
      inputs.some((input, i) => input.input_index !== i)
    )
      unavailable()
    const indexes =
      calc.input_indexes ??
      (calc.items.length === inputs.length ? inputs.map((_, i) => [i]) : unavailable())
    const flattened = indexes.flat()
    if (
      indexes.length !== calc.items.length ||
      indexes.some((group) => !Array.isArray(group) || !group.length) ||
      flattened.length !== inputs.length ||
      new Set(flattened).size !== inputs.length ||
      flattened.some((i) => !Number.isInteger(i) || i < 0 || i >= inputs.length)
    )
      unavailable()
    return freezeInterpretation(
      indexes.map((group) => {
        const sources = group.map((index) => inputs[index] ?? unavailable())
        const bases = sources.map((input) => input.candidate.quantity_basis)
        if (bases.includes('missing')) unavailable()
        const basis = bases.includes('visual_estimate')
          ? ('visual_estimate' as const)
          : bases.includes('portion_reference')
            ? ('portion_reference' as const)
            : ('stated' as const)
        const confidences = sources.map((input) => input.candidate.confidence)
        const confidence = confidences.every(
          (c): c is number => typeof c === 'number' && Number.isFinite(c) && c >= 0 && c <= 1,
        )
          ? Math.min(...confidences)
          : null
        const groups = [...new Set(sources.map((input) => input.source_group_index))]
        if (
          groups.some(
            (index) =>
              !material.source_groups[index] ||
              sources.some(
                (input) =>
                  input.source_group_index === index &&
                  !material.source_groups[index]?.input_indexes.includes(input.input_index),
              ),
          )
        )
          unavailable()
        const sole = sources.length === 1 ? sources[0]?.candidate : undefined
        return {
          input_indexes: group,
          source_group_indexes: groups,
          quantity_basis: basis,
          confidence,
          ...(sole
            ? {
                candidate_id: sole.candidate_id,
                ...(sole.quantity_display ? { quantity_display: sole.quantity_display } : {}),
              }
            : {}),
        }
      }),
    )
  } catch {
    return unavailable()
  }
}
