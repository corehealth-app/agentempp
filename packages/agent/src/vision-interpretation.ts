/**
 * Leitura de foto do Flow: interpretação da IA. Só mexe na saída da IA (nome
 * e gramas dos itens); nunca no cálculo nem na escolha de catálogo. Cada
 * melhoria fica atrás de uma chave de ambiente desligada por padrão.
 */
import {
  type ConversationImageResult,
  conversationImageFailureCategory,
  type GeminiVision,
  type MealReadingTrace,
  type PersonalPortionScope,
  type VisionMealAnalysis,
} from '@mpp/providers'
import {
  isSharedPreparationMissingQuantity,
  MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT,
  SHARED_DISH_SERVING_CONTEXT,
  UNVERIFIED_SERVING_CONTEXT,
} from '@mpp/providers/vision/conversation-photo-serving'
import {
  canonicalVisionFoodName,
  normalizeVisionLabel,
  VISION_FOOD_SYNONYMS,
} from './vision-catalogue-choice.js'
import { applyVisionGramsRange } from './vision-grams-range.js'

export type BatteryLevel = '0' | '1' | '2' | '3' | '4a' | '4b' | '5'

export interface MealInterpretationFlags {
  strictContract: boolean
  canonicalNames: boolean
  gramsRange: boolean
  dualRead: {
    secondModel: string
    portionRule: 'cautious' | 'confident'
    judge: boolean
  } | null
}

const on = (value: string | undefined): boolean => value === 'true'

export function mealInterpretationFlagsFromEnv(
  env: Record<string, string | undefined>,
): MealInterpretationFlags {
  const secondModel = env.VISION_SECOND_READER_MODEL
  return {
    strictContract: on(env.VISION_STRICT_MEAL_CONTRACT),
    canonicalNames: on(env.VISION_CANONICAL_NAMES),
    gramsRange: on(env.VISION_GRAMS_RANGE),
    dualRead:
      on(env.VISION_DUAL_READ) && secondModel
        ? {
            secondModel,
            portionRule:
              env.VISION_DUAL_READ_PORTION_RULE === 'confident' ? 'confident' : 'cautious',
            judge: on(env.VISION_DUAL_READ_JUDGE),
          }
        : null,
  }
}

export function mealInterpretationFlagsForLevel(
  level: BatteryLevel,
  secondModel: string | null,
): MealInterpretationFlags {
  const rank = { '0': 0, '1': 1, '2': 2, '3': 3, '4a': 4, '4b': 4, '5': 4 }[level]
  return {
    strictContract: rank >= 1,
    canonicalNames: rank >= 2,
    gramsRange: rank >= 3,
    dualRead:
      rank >= 4 && secondModel
        ? {
            secondModel,
            portionRule: level === '4b' ? 'confident' : 'cautious',
            judge: level === '5',
          }
        : null,
  }
}

export function canonicalNamesPromptAppendix(): string {
  const names = VISION_FOOD_SYNONYMS.map((entry) => `- ${entry.canonical}`).join('\n')
  // O exemplo é uma peça contável (o caso em que a estimativa direta vale)
  // e usa só valores do schema estrito. Um exemplo de tigela ou cesta
  // ensinaria o modelo a não perguntar a porção onde a regra manda perguntar.
  const example = JSON.stringify(
    {
      items: [{ name: 'maçã', quantity_g_estimate: 300, confidence: 0.9 }],
      meal_context: 'duas maçãs inteiras na mão',
      nutrition_label_visible: false,
      shared_preparation: null,
      personal_portion_scope: 'single',
    },
    null,
    2,
  )
  return [
    'Quando o alimento for claramente um destes, escreva o nome exatamente como está na lista:',
    names,
    '',
    'Esta lista só padroniza nomes. Se o alimento não for um destes, ou se houver dúvida entre alternativas visuais, não force um nome da lista: siga as regras acima (nome genérico ou alternativas, com confiança baixa). A lista não muda as regras de porção: tigela, travessa, cesta ou monte sem a porção individual visível continuam "shared" ou "unclear".',
    '',
    'Exemplo de formato (duas maçãs inteiras; os valores dependem de cada foto):',
    example,
  ].join('\n')
}

export interface ItemAdjustment {
  index: number
  name_original: string | null
  quantity_g_original: number | null
  grams_bound: 'max' | 'min' | null
}

const COUNT_PREFIX = /^(\d+)\s*[x×]\s*/

export function postProcessMealItems(
  items: VisionMealAnalysis['items'],
  flags: Pick<MealInterpretationFlags, 'canonicalNames' | 'gramsRange'>,
): { items: VisionMealAnalysis['items']; adjustments: ItemAdjustment[] } {
  if (!flags.canonicalNames && !flags.gramsRange) return { items, adjustments: [] }
  const adjustments: ItemAdjustment[] = []
  const out = items.map((item, index) => {
    const countMatch = COUNT_PREFIX.exec(item.name)
    const prefix = countMatch?.[0] ?? ''
    const count = countMatch ? Number(countMatch[1]) : null
    const bare = item.name.slice(prefix.length)
    let name = item.name
    let nameOriginal: string | null = null
    if (flags.canonicalNames) {
      const canonical = canonicalVisionFoodName(bare).name
      if (canonical !== bare) {
        name = `${prefix}${canonical}`
        nameOriginal = item.name
      }
    }
    let grams = item.quantity_g_estimate
    let gramsOriginal: number | null = null
    let bound: 'max' | 'min' | null = null
    if (flags.gramsRange) {
      const range = applyVisionGramsRange({
        name: canonicalVisionFoodName(bare).name,
        quantity_g: item.quantity_g_estimate,
        count,
      })
      if (range.adjusted) {
        grams = range.quantity_g ?? grams
        gramsOriginal = item.quantity_g_estimate
        bound = range.bound
      }
    }
    if (nameOriginal === null && bound === null) return item
    adjustments.push({
      index,
      name_original: nameOriginal,
      quantity_g_original: gramsOriginal,
      grams_bound: bound,
    })
    return { ...item, name, quantity_g_estimate: grams }
  })
  return { items: out, adjustments }
}

// ---------------------------------------------------------------------------
// Leitura dupla, fusão e juiz
// ---------------------------------------------------------------------------

/** Depois que o primário termina, o secundário tem no máximo este tempo a mais. */
export const SECONDARY_READ_GRACE_MS = 3000

export interface ConversationImageReader {
  analyzeConversationImage: GeminiVision['analyzeConversationImage']
  judgeMealReadings?: GeminiVision['judgeMealReadings']
}

export type ReadingAgreementStatus =
  | 'agreed'
  | 'only_primary'
  | 'only_secondary'
  | 'grams_disagree'
  | 'count_disagree'

export interface InterpretationTrace {
  level_flags: MealInterpretationFlags
  /** 1 ou 2 (3 com juiz). */
  readings: MealReadingTrace[]
  adjustments: ItemAdjustment[]
  agreement: Array<{ name: string; status: ReadingAgreementStatus }>
  portion_scope_final: PersonalPortionScope | null
  /** Por que não houve fusão (ou `null` quando houve, ou sem leitura dupla). */
  secondary_error: string | null
  judge_used: boolean
}

type ConversationReadResult = Awaited<ReturnType<GeminiVision['analyzeConversationImage']>>
type MealItem = VisionMealAnalysis['items'][number]
type MealAnalysis = Extract<ConversationImageResult, { status: 'ready' }>['analysis'] & {
  type: 'meal'
}

/** Fração de "em dúvida" do app (abaixo do limiar 0,6). */
const DOUBT_CONFIDENCE = 0.5
const MAX_MEAL_ITEMS = 30
const ALTERNATIVE = /\bou\b/iu
const SCOPE_RANK: Record<PersonalPortionScope, number> = {
  single: 0,
  multiple: 1,
  shared: 2,
  unclear: 3,
}
const scopeRank = (scope: PersonalPortionScope | null) => SCOPE_RANK[scope ?? 'unclear']
const SCOPE_CONTEXT: Record<Exclude<PersonalPortionScope, 'single'>, string> = {
  multiple: MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT,
  shared: SHARED_DISH_SERVING_CONTEXT,
  unclear: UNVERIFIED_SERVING_CONTEXT,
}
const SERVING_CONTEXTS = new Set<unknown>(Object.values(SCOPE_CONTEXT))

function mealOf(result: ConversationReadResult): MealAnalysis | null {
  return result.status === 'ready' && result.analysis.type === 'meal'
    ? (result.analysis as MealAnalysis)
    : null
}

/** Aplica nome padrão e faixa de gramas (Task 3) aos itens de um resultado. */
function postProcessResult(
  result: ConversationReadResult,
  flags: Pick<MealInterpretationFlags, 'canonicalNames' | 'gramsRange'>,
): { result: ConversationReadResult; adjustments: ItemAdjustment[] } {
  const meal = mealOf(result)
  if (!meal) return { result, adjustments: [] }
  const processed = postProcessMealItems(meal.items, flags)
  if (processed.adjustments.length === 0) return { result, adjustments: [] }
  return {
    result: { ...result, analysis: { ...meal, items: processed.items } } as ConversationReadResult,
    adjustments: processed.adjustments,
  }
}

/**
 * Confiança original do modelo para cada item do resultado, casada pelo nome
 * normalizado depois do mesmo pós-processamento (nunca pela posição). Item
 * sem par no traço fica com a própria confiança do resultado.
 *
 * Zero no resultado tem duas origens. Fora de `single` o leitor zera tudo pelo
 * escopo: aí vale a confiança do traço (o escopo é decidido depois, na fusão).
 * Num contexto que não é de porção, o zero só pode vir da releitura de
 * composição (que não roda nos contextos de porção) e marca dúvida: fica 0.
 */
function modelConfidences(
  meal: MealAnalysis,
  trace: MealReadingTrace | null,
  flags: Pick<MealInterpretationFlags, 'canonicalNames' | 'gramsRange'>,
): number[] {
  const byName = new Map<string, number>()
  if (trace) {
    const names = postProcessMealItems(
      trace.items.map((i) => ({
        name: i.name,
        quantity_g_estimate: i.quantity_g_estimate,
        confidence: i.model_confidence,
      })),
      flags,
    ).items
    names.forEach((item, index) => {
      const key = normalizeVisionLabel(item.name)
      const confidence = trace.items[index]?.model_confidence ?? item.confidence
      const previous = byName.get(key)
      byName.set(key, previous === undefined ? confidence : Math.min(previous, confidence))
    })
  }
  const keepZeros = !SERVING_CONTEXTS.has(meal.meal_context)
  return meal.items.map((item) =>
    keepZeros && item.confidence === 0
      ? 0
      : (byName.get(normalizeVisionLabel(item.name)) ?? item.confidence),
  )
}

interface FusionInput {
  items: MealItem[]
  confidences: number[]
}

/** Nome sem a contagem ("2x ovo" → "ovo") e a contagem (`null` sem prefixo). */
function countAndFood(name: string): { count: number | null; food: string } {
  const match = COUNT_PREFIX.exec(name)
  return match
    ? { count: Number(match[1]), food: normalizeVisionLabel(name.slice(match[0].length)) }
    : { count: null, food: normalizeVisionLabel(name) }
}

/**
 * Funde item a item sobre os itens do primário. O par é procurado primeiro
 * pelo nome inteiro (contagem incluída) e depois pelo alimento sem contagem.
 * Contagens diferentes → o item do primário fica em dúvida, sem média. Itens
 * só do secundário NUNCA entram no resultado (somariam a mesma região duas
 * vezes); aparecem só no traço como `only_secondary`.
 */
function fuseItems(
  primary: FusionInput,
  secondary: FusionInput,
): { items: MealItem[]; agreement: InterpretationTrace['agreement'] } {
  const secondaryKeys = secondary.items.map((item) => ({
    full: normalizeVisionLabel(item.name),
    ...countAndFood(item.name),
  }))
  const usedSecondary = new Set<number>()
  const findMatch = (predicate: (key: (typeof secondaryKeys)[number]) => boolean) =>
    secondaryKeys.findIndex((key, index) => !usedSecondary.has(index) && predicate(key))
  // 1ª passada: nome inteiro igual (contagem incluída), para que "ovo cozido"
  // case com "ovo cozido" e não com "2x ovo cozido".
  const matches = primary.items.map((item) => {
    const index = findMatch((key) => key.full === normalizeVisionLabel(item.name))
    if (index >= 0) usedSecondary.add(index)
    return index
  })
  // 2ª passada: mesmo alimento com contagem diferente ou ausente.
  primary.items.forEach((item, position) => {
    if (matches[position] !== -1) return
    const { food } = countAndFood(item.name)
    const index = findMatch((key) => key.food === food)
    if (index >= 0) usedSecondary.add(index)
    matches[position] = index
  })

  const items: MealItem[] = []
  const agreement: InterpretationTrace['agreement'] = []
  primary.items.forEach((item, position) => {
    const match = matches[position] ?? -1
    const other = match >= 0 ? secondary.items[match] : undefined
    const confidence = primary.confidences[position] ?? item.confidence
    if (other === undefined) {
      items.push({ ...item, confidence: DOUBT_CONFIDENCE })
      agreement.push({ name: item.name, status: 'only_primary' })
      return
    }
    if (countAndFood(item.name).count !== secondaryKeys[match]?.count) {
      items.push({ ...item, confidence: DOUBT_CONFIDENCE })
      agreement.push({ name: item.name, status: 'count_disagree' })
      return
    }
    const otherConfidence = secondary.confidences[match] ?? other.confidence
    const a = item.quantity_g_estimate
    const b = other.quantity_g_estimate
    if (a === 0 || b === 0) {
      // Gramas 0 = "pergunte a porção": nunca vira média.
      items.push({
        ...item,
        quantity_g_estimate: 0,
        confidence: Math.min(confidence, otherConfidence),
      })
      agreement.push({ name: item.name, status: 'agreed' })
    } else if (Math.max(a, b) > 2 * Math.min(a, b)) {
      items.push({ ...item, confidence: DOUBT_CONFIDENCE })
      agreement.push({ name: item.name, status: 'grams_disagree' })
    } else {
      items.push({
        ...item,
        quantity_g_estimate: Math.round((a + b) / 2),
        confidence: Math.min(confidence, otherConfidence),
      })
      agreement.push({ name: item.name, status: 'agreed' })
    }
  })
  secondary.items.forEach((item, index) => {
    if (!usedSecondary.has(index)) agreement.push({ name: item.name, status: 'only_secondary' })
  })
  return { items, agreement }
}

/**
 * Monta o resultado final a partir do primário: escopo igual ao do primário
 * mantém o `meal_context`, o zero de confiança e o preparo compartilhado dele;
 * escopo mais severo zera tudo e usa a constante do escopo. Alternativas
 * ("x ou y") ficam sempre com confiança 0.
 */
function finalizeMeal(
  primaryResult: ConversationReadResult,
  primaryMeal: MealAnalysis,
  primaryScope: PersonalPortionScope | null,
  finalScope: PersonalPortionScope | null,
  items: MealItem[],
): ConversationReadResult {
  const sameScope = scopeRank(finalScope) === scopeRank(primaryScope)
  let finalItems: MealItem[]
  let mealContext = primaryMeal.meal_context
  if (sameScope) {
    const sharedPreparation =
      primaryMeal.items.length === 1 && isSharedPreparationMissingQuantity(primaryMeal.items[0])
    if (sharedPreparation) finalItems = primaryMeal.items
    else if (SERVING_CONTEXTS.has(primaryMeal.meal_context))
      finalItems = items.map((item) => ({ ...item, confidence: 0 }))
    else finalItems = items
  } else {
    finalItems = items.map((item) => ({ ...item, confidence: 0 }))
    mealContext =
      SCOPE_CONTEXT[finalScope === null || finalScope === 'single' ? 'unclear' : finalScope]
  }
  finalItems = finalItems
    .map((item) => (ALTERNATIVE.test(item.name) ? { ...item, confidence: 0 } : item))
    .slice(0, MAX_MEAL_ITEMS)
  const analysis: MealAnalysis = { ...primaryMeal, items: finalItems }
  if (mealContext === undefined) delete analysis.meal_context
  else analysis.meal_context = mealContext
  return { ...primaryResult, analysis } as ConversationReadResult
}

function mostSevere(scopes: Array<PersonalPortionScope | null>): PersonalPortionScope | null {
  // Empate fica com o primeiro (o primário).
  return scopes.reduce((worst, scope) => (scopeRank(scope) > scopeRank(worst) ? scope : worst))
}

/**
 * Lê a foto do Flow com o leitor primário e, com `flags.dualRead`, também com
 * o secundário em paralelo, fundindo as duas leituras. A leitura dupla nunca
 * transforma sucesso em erro: qualquer problema do secundário, do juiz ou da
 * fusão deixa o resultado (pós-processado) do primário.
 */
export async function readConversationImage(input: {
  imageUrl: string
  userMessage?: string
  purposeEnabled: () => boolean
  primary: ConversationImageReader
  secondary: ConversationImageReader | null
  flags: MealInterpretationFlags
  /** Cancela a leitura secundária e o juiz. */
  signal?: AbortSignal
}): Promise<{ result: ConversationReadResult; trace: InterpretationTrace }> {
  const { flags, imageUrl } = input
  // A secundária e o juiz são cancelados assim que o resultado deixa de
  // depender deles (ou quando quem chama cancela).
  const cancel = new AbortController()
  const stopExtras = () => cancel.abort()
  if (input.signal?.aborted) stopExtras()
  else input.signal?.addEventListener('abort', stopExtras, { once: true })
  const nameFlags = { canonicalNames: flags.canonicalNames, gramsRange: flags.gramsRange }
  const readerOptions = (sink: { trace: MealReadingTrace | null }) => ({
    ...(input.userMessage === undefined ? {} : { userMessage: input.userMessage }),
    purposeEnabled: input.purposeEnabled,
    onMealReading: (trace: MealReadingTrace) => {
      sink.trace = trace
    },
  })
  const primarySink: { trace: MealReadingTrace | null } = { trace: null }
  const secondarySink: { trace: MealReadingTrace | null } = { trace: null }
  const secondaryReader = flags.dualRead ? input.secondary : null

  const primaryPromise = input.primary.analyzeConversationImage(
    imageUrl,
    readerOptions(primarySink),
  )
  type Settled =
    | { status: 'fulfilled'; value: ConversationReadResult }
    | { status: 'rejected'; reason: unknown }
  const secondarySettled: Promise<Settled> | null = secondaryReader
    ? Promise.allSettled([
        secondaryReader.analyzeConversationImage(imageUrl, {
          ...readerOptions(secondarySink),
          signal: cancel.signal,
        }),
      ]).then(([settled]) => settled as Settled)
    : null

  let primaryRaw: ConversationReadResult
  try {
    primaryRaw = await primaryPromise
  } catch (error) {
    stopExtras()
    throw error
  }
  const primary = postProcessResult(primaryRaw, nameFlags)
  const primaryScope = primarySink.trace?.personal_portion_scope ?? null
  const trace: InterpretationTrace = {
    level_flags: flags,
    readings: primarySink.trace ? [primarySink.trace] : [],
    adjustments: primary.adjustments,
    agreement: [],
    portion_scope_final: primaryScope,
    secondary_error: null,
    judge_used: false,
  }
  const primaryOnly = (reason: string | null) => {
    stopExtras()
    trace.secondary_error = reason
    return { result: primary.result, trace }
  }
  if (!secondarySettled || !flags.dualRead) {
    return primaryOnly(flags.dualRead && !input.secondary ? 'secondary_unavailable' : null)
  }

  const primaryMeal = mealOf(primary.result)
  if (!primaryMeal) return primaryOnly('primary_not_meal')
  if (primaryMeal.nutrition_label_visible === true) return primaryOnly('primary_nutrition_label')

  let timer: ReturnType<typeof setTimeout> | undefined
  const secondaryOutcome = await Promise.race([
    secondarySettled,
    new Promise<'timeout'>((resolve) => {
      timer = setTimeout(() => resolve('timeout'), SECONDARY_READ_GRACE_MS)
    }),
  ])
  clearTimeout(timer)
  if (secondaryOutcome === 'timeout') return primaryOnly('secondary_timeout')
  if (secondaryOutcome.status === 'rejected') {
    const failure = conversationImageFailureCategory(secondaryOutcome.reason)
    return primaryOnly(`secondary_failed:${failure.category}`)
  }
  if (secondarySink.trace) trace.readings.push(secondarySink.trace)
  const secondary = postProcessResult(secondaryOutcome.value, nameFlags)
  const secondaryMeal = mealOf(secondary.result)
  if (!secondaryMeal) return primaryOnly('secondary_not_meal')
  if (secondaryMeal.nutrition_label_visible === true)
    return primaryOnly('secondary_nutrition_label')
  if (secondaryMeal.items.length === 0) return primaryOnly('secondary_empty')

  try {
    const dualRead = flags.dualRead
    const secondaryScope = secondarySink.trace?.personal_portion_scope ?? null
    const fused = fuseItems(
      {
        items: primaryMeal.items,
        confidences: modelConfidences(primaryMeal, primarySink.trace, nameFlags),
      },
      {
        items: secondaryMeal.items,
        confidences: modelConfidences(secondaryMeal, secondarySink.trace, nameFlags),
      },
    )
    trace.agreement = fused.agreement
    let finalScope =
      dualRead.portionRule === 'cautious'
        ? mostSevere([primaryScope, secondaryScope])
        : primaryScope
    let items = fused.items

    const disagreement = fused.agreement.some((a) => a.status !== 'agreed')
    const judge = input.primary.judgeMealReadings
    if (
      dualRead.judge &&
      disagreement &&
      judge &&
      primarySink.trace &&
      secondarySink.trace &&
      input.purposeEnabled() === true
    ) {
      try {
        const verdict = await judge.call(
          input.primary,
          imageUrl,
          [primarySink.trace, secondarySink.trace],
          {
            ...(input.userMessage === undefined ? {} : { userMessage: input.userMessage }),
            signal: cancel.signal,
          },
        )
        if (verdict.items.length > 0) {
          const judged = postProcessMealItems(
            verdict.items.map((i) => ({
              name: i.name,
              quantity_g_estimate: i.quantity_g_estimate,
              confidence: i.model_confidence,
            })),
            nameFlags,
          )
          // Gramas 0 ("pergunte a porção") nunca são alteradas, nem pelo juiz.
          const askPortion = new Set(
            fused.items
              .filter((item) => item.quantity_g_estimate === 0)
              .map((item) => normalizeVisionLabel(item.name)),
          )
          items = judged.items.map((item) =>
            askPortion.has(normalizeVisionLabel(item.name))
              ? { ...item, quantity_g_estimate: 0 }
              : item,
          )
          trace.adjustments = judged.adjustments
          trace.readings.push(verdict)
          trace.judge_used = true
          // O juiz só pode deixar o escopo mais cauteloso, nunca afrouxar a regra.
          if (dualRead.portionRule === 'cautious')
            finalScope = mostSevere([finalScope, verdict.personal_portion_scope])
        }
      } catch {
        // Juiz falhou: fica a fusão.
      }
    }
    trace.portion_scope_final = finalScope
    return {
      result: finalizeMeal(primary.result, primaryMeal, primaryScope, finalScope, items),
      trace,
    }
  } catch {
    trace.agreement = []
    trace.adjustments = primary.adjustments
    trace.judge_used = false
    trace.portion_scope_final = primaryScope
    return primaryOnly('fusion_failed')
  }
}
