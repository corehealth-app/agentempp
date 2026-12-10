/**
 * W3 (decisão do Eduardo em 09/12/2026): estimar em vez de bloquear.
 *
 * Só a conversa do app (`mobile_flow`) usa este módulo, e só com a chave
 * `MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED`. O WhatsApp antigo e o
 * `calcMealMacros` não mudam.
 *
 * Três funções, travadas em `__golden__/audit-12-09-estimate-instead-of-block`:
 *   - `defaultFoodPortionGrams`: porção padrão de um alimento RECONHECIDO que
 *     veio sem quantidade. Só responde quando a porção é segura; ingrediente,
 *     tempero, pó, alimento cru e prato sem categoria continuam perguntando.
 *   - `estimatedFoodPortionGrams`: porção de um alimento NÃO reconhecido que
 *     veio sem quantidade. Sempre responde, para não bloquear.
 *   - `estimateUnrecognizedConsumedFood`: nutrição do alimento não reconhecido,
 *     pela reserva por categoria do motor (`estimateMacros`), fonte
 *     `llm_estimate`, sem linha do catálogo.
 *
 * Nenhuma linha do catálogo é escolhida por semelhança. Os valores por 100 g
 * vêm de `estimateMacros` ou das referências já declaradas em
 * `consumed-food-defaults.ts` e `everyday-food-defaults.ts`. As porções padrão
 * são nossas (não do Roberto) e estão em `docs/CALCULO-MPP.md` §9k.
 */
import { consumedFoodDefault } from './consumed-food-defaults.js'
import { mobileEverydayFoodDefault } from './everyday-food-defaults.js'
import { portionReferenceGrams } from './meal-draft.js'
import { estimateMacros, type MealItemMatched, naturalUnit } from './meal-pipeline.js'

/** Porção padrão, em gramas, por categoria de `estimateMacros`. */
export const ESTIMATED_PORTION_GRAMS_BY_CATEGORY: Readonly<Record<string, number>> = Object.freeze({
  bebida_zero: 200,
  fruta: 100,
  vegetal_folhoso: 30,
  vegetal: 80,
  empanado_peixe: 120,
  empanado_carne: 120,
  empanado_frango: 120,
  embutido: 30,
  peixe: 120,
  carne: 120,
  frango: 120,
  doce: 60,
  laticineo: 170,
  queijo: 30,
  massa: 200,
  arroz: 150,
  tubérculo: 150,
  panificação: 50,
  molho_calórico: 15,
  molho: 30,
  ovo: 50,
  oleaginosa: 30,
  whey: 30,
  gordura_pura: 10,
  prato_genérico: 250,
})
/** Um copo (200 ml ≈ 200 g) para bebida. */
export const ESTIMATED_DRINK_PORTION_G = 200
/** Uma concha de feijão, lentilha ou grão-de-bico. */
export const ESTIMATED_LEGUME_PORTION_G = 100

/** Categorias cuja porção é segura para um alimento reconhecido sem
 * quantidade. As demais (doce, gordura, molho, oleaginosa, bebida zero,
 * prato genérico) continuam perguntando. */
const SAFE_DEFAULT_CATEGORIES = new Set([
  'fruta',
  'vegetal_folhoso',
  'vegetal',
  'empanado_peixe',
  'empanado_carne',
  'empanado_frango',
  'embutido',
  'peixe',
  'carne',
  'frango',
  'laticineo',
  'queijo',
  'massa',
  'arroz',
  'tubérculo',
  'panificação',
  'ovo',
  'whey',
])

/**
 * Nome com código de produto (SKU): token com letra e número ("rap10",
 * "whey 3w") ou "rap 10". O motor pede a foto do rótulo e não inventa
 * densidade por categoria (`meal-pipeline.ts`); o W3 mantém isso.
 */
export function isProductCodeFoodName(name: string): boolean {
  const words = plain(name)
  if (/\brap\s+10\b/u.test(words)) return true
  return words
    .replace(/[^a-z0-9\s]/gu, ' ')
    .split(/\s+/u)
    .some((token) => /[a-z]/u.test(token) && /\d/u.test(token))
}

const GENERIC_CATEGORY = 'prato_genérico'
const MAX_GRAMS = 9999
const MAX_PARTS = 8

function plain(value: string): string {
  return value.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').replace(/\s+/gu, ' ').trim()
}

/** O núcleo do nome: o que vem antes do primeiro "de/do/da/no/na/ao".
 * "doce de leite" → "doce"; "suco de laranja" → "suco"; "peito de frango" →
 * "peito" (sem categoria, então o nome inteiro decide). */
function headOf(words: string): string {
  return words.split(/ (?:de|do|da|dos|das|no|na|nos|nas|ao|a) /u)[0] ?? words
}

const DRINK_HEAD =
  /^(?:bebidas?|sucos?|leite|cafe|cafezinho|cha|achocolatado|chocolate quente|vitaminas?|smoothies?|shakes?|refri|refrigerantes?|coca|cervejas?|vinhos?|agua|isotonicos?|energeticos?|kefir|caldo de cana|cappuccino|capuccino|limonada|laranjada)\b/u
const NOT_A_DRINK = /condensad|\bcreme\b|\bem po\b|soluvel|instantane|em flocos|granulad/u
const LEGUME = /^(?:feij(?:ao|oes)|lentilhas?|grao de bico)\b/u
const UNIT_HEAD = /^(?:ovos?|pao|paes|paozinho|bananas?|macas?)\b/u
// Cru, pó, farinha, tempero e ingrediente: a porção de prato não serve.
// Seco, frito em palha ou chips, passa, massa crua e instantâneo também: a
// densidade do catálogo é alta e a porção de prato daria números absurdos.
const INGREDIENT =
  /\b(?:crus?|cruas?|em po|po|ralad[oa]s?|farinhas?|farelo|polvilho|amido|fermento|condensad[oa]|creme|xarope|tempero|sal|acucar|adocante|sementes?|granola|aveia|chia|linhaca|palha|chips|passas?|sec[oa]s?|desidratad[oa]s?|instantane[oa]s?|massa de)\b/u
/** Pó de bebida que o catálogo costuma guardar como pó: um alimento
 * reconhecido com esse nome pergunta a quantidade em vez de um copo. */
const DRINK_POWDER =
  /^(?:nescau|toddy|achocolatado|cappuccino|capuccino|cafe soluvel|leite em po)\b/u
const CHOCOLATE_DRINK = /achocolatad|chocolate quente|toddynho|nescau/u
/** Ingrediente, tempero ou pasta de colher: porção de uma colher (30 g). */
const SPOON_FOOD =
  /^(?:farinhas?|farofa|farelo|polvilho|amido|fermento|xarope|tempero|sal|acucar|adocante|sementes?|granola|aveia|chia|linhaca|ketchup|mostarda|maionese|nutella|creme de avela|pasta de amendoim|cacau|mel|geleia|requeijao|creme de leite|coco ralado|creatina|colageno|maltodextrina|albumina)\b|\b(?:em po|ralad[oa]s?)$/u
export const ESTIMATED_SPOON_PORTION_G = 30
/** Massa recheada e salada, que a reserva do motor não separa bem
 * ("lasanha" contém "asa" e cairia em frango). */
const PASTA = /^(?:lasanhas?|nhoques?|raviolis?|capeletti|canelones?|panquecas?)\b/u
/** Salada de folhas: "salada", "salada verde" ou salada de uma folha. Salada
 * de frutas, maionese, batata ou caesar segue a categoria do próprio nome. */
const SALAD = /^saladas?(?: verdes?| de (?:folhas?|alface|rucula|agriao|acelga|couve|espinafre))?$/u
/** Recipiente dito no nome ("2 copos de suco", "3 colheres de arroz"). */
const CONTAINER_GRAMS: Readonly<Record<string, number | 'portion'>> = Object.freeze({
  copo: 200,
  copos: 200,
  xicara: 150,
  xicaras: 150,
  caneca: 300,
  canecas: 300,
  colher: 15,
  colheres: 15,
  concha: 100,
  conchas: 100,
  pote: 170,
  potes: 170,
  prato: 'portion',
  pratos: 'portion',
  porcao: 'portion',
  porcoes: 'portion',
  unidade: 'portion',
  unidades: 'portion',
})

type Per100g = { kcal: number; protein: number; carbs: number; fat: number; fiber: number }
interface PartEstimate {
  readonly grams: number
  readonly per100g: Per100g
  /** Categoria que escolhe a porção. */
  readonly category: string
  /** O que aparece em `matched_taco_name`. */
  readonly label: string
  /** Parte sem categoria própria (cairia no prato genérico). */
  readonly generic: boolean
  /** A porção padrão serve para um alimento reconhecido. */
  readonly safeDefault: boolean
  /** Bebida sem quantidade escrita: divide o copo com outra bebida. */
  readonly sharedDrink: boolean
  /** É bebida (mostrada em ml). */
  readonly drink: boolean
}

function split(estimate: ReturnType<typeof estimateMacros>) {
  const { category, ...per100g } = estimate
  return { category, per100g }
}

/** Categoria e valores por 100 g de uma parte, sem consultar o catálogo. */
function categoryOf(part: string): { category: string; per100g: Per100g; drink: boolean } {
  const words = plain(part)
  const head = headOf(words)
  const drink = DRINK_HEAD.test(words) && !NOT_A_DRINK.test(words)
  if (/^leite condensad/u.test(words)) return { ...split(estimateMacros('doce')), drink: false }
  if (PASTA.test(words)) return { ...split(estimateMacros('macarrao')), drink: false }
  if (SALAD.test(words)) return { ...split(estimateMacros('alface')), drink: false }
  if (CHOCOLATE_DRINK.test(words) && !/\bleite\b/u.test(words) && !NOT_A_DRINK.test(words))
    return { ...split(estimateMacros('leite')), drink: true }
  // O núcleo primeiro ("bolo de banana" é bolo), depois o nome inteiro com e
  // sem acento ("chá de camomila" só casa a bebida zero sem o acento).
  const lowered = part.toLowerCase().replace(/\s+/gu, ' ').trim()
  const lowerHead = lowered.split(/ (?:de|do|da|dos|das|no|na|nos|nas|ao|a|à) /u)[0] ?? lowered
  for (const probe of [lowerHead, head, lowered, words]) {
    const estimate = estimateMacros(probe)
    if (estimate.category !== GENERIC_CATEGORY) return { ...split(estimate), drink }
  }
  if (drink) {
    // Café e chá sem leite: bebida zero do motor. Outra bebida sem categoria
    // (refrigerante, cerveja, vinho, suco): a referência de fruta do motor
    // (55 kcal por 100 g), e não o prato genérico (150 kcal).
    if (/^(?:cafe|cafezinho|cha)\b/u.test(words) && !/\bleite\b/u.test(words))
      return { ...split(estimateMacros('cafe preto')), drink }
    return { ...split(estimateMacros('fruta')), category: 'bebida', drink }
  }
  return { ...split(estimateMacros(part)), drink }
}

function per100gOf(part: string, country: string): Omit<PartEstimate, 'grams' | 'sharedDrink'> {
  const { category, per100g, drink } = categoryOf(part)
  const words = plain(part)
  const base = {
    category,
    drink,
    generic: category === GENERIC_CATEGORY,
    safeDefault:
      !INGREDIENT.test(words) &&
      !SPOON_FOOD.test(words) &&
      !DRINK_POWDER.test(words) &&
      (UNIT_HEAD.test(words) ||
        drink ||
        LEGUME.test(words) ||
        SAFE_DEFAULT_CATEGORIES.has(category)),
  }
  // Arroz, feijão, leite e whey já têm referência declarada no motor; usa-se o
  // mesmo número, sem ler o catálogo.
  const verified = consumedFoodDefault(part, country) ?? mobileEverydayFoodDefault(part)
  if (verified)
    return {
      ...base,
      per100g: {
        kcal: verified.per_100g.kcal,
        protein: verified.per_100g.protein_g,
        carbs: verified.per_100g.carbs_g,
        fat: verified.per_100g.fat_g,
        fiber: 0,
      },
      label: verified.shown_as,
      generic: false,
    }
  return { ...base, per100g, label: category }
}

/** Gramas de uma porção da parte quando a pessoa não diz a quantidade. */
function onePortion(part: string, category: string, drink: boolean): number {
  const words = plain(part)
  // Peso de uma unidade só quando a unidade é o próprio alimento: "pão de
  // queijo" é 30 g, mas "bolo de banana" não é uma banana.
  const unit = UNIT_HEAD.test(words) ? portionReferenceGrams(words, 'unidade') : null
  if (unit !== null) return unit
  if (drink) return ESTIMATED_DRINK_PORTION_G
  if (SPOON_FOOD.test(words)) return ESTIMATED_SPOON_PORTION_G
  if (LEGUME.test(words)) return ESTIMATED_LEGUME_PORTION_G
  return (
    ESTIMATED_PORTION_GRAMS_BY_CATEGORY[category] ??
    ESTIMATED_PORTION_GRAMS_BY_CATEGORY[GENERIC_CATEGORY] ??
    250
  )
}

const COUNT_WORDS: Record<string, number> = {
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
}

/** Uma parte do nome, com a quantidade que estiver escrita nela. */
function partEstimate(raw: string, country: string): PartEstimate | null {
  let text = raw.trim()
  if (!text) return null
  let grams: number | null = null
  let count = 1
  let slice = false
  let container: number | 'portion' | null = null
  const stated = /^(\d+(?:[.,]\d+)?)\s*(?:g|gr|gramas?)\s+(?:de\s+)?(.+)$/iu.exec(text)
  if (stated) {
    grams = Number((stated[1] ?? '').replace(',', '.'))
    text = (stated[2] ?? '').trim()
  } else {
    const counted = /^(\d+(?:[.,]\d+)?|\p{L}+)\s+(.+)$/iu.exec(text)
    const amount = counted
      ? /^\d/u.test(counted[1] ?? '')
        ? Number((counted[1] ?? '').replace(',', '.'))
        : COUNT_WORDS[plain(counted[1] ?? '')]
      : undefined
    if (counted && amount !== undefined && Number.isFinite(amount) && amount > 0 && amount <= 20) {
      count = amount
      text = (counted[2] ?? '').trim()
    }
    const unit = /^(\p{L}+)\s+(?:de\s+)?(.+)$/iu.exec(text)
    const unitWord = plain(unit?.[1] ?? '')
    if (unit && (/^fatias?$/u.test(unitWord) || CONTAINER_GRAMS[unitWord] !== undefined)) {
      slice = /^fatias?$/u.test(unitWord)
      container = CONTAINER_GRAMS[unitWord] ?? null
      text = (unit[2] ?? '').trim()
    }
  }
  if (!text) return null
  const estimate = per100gOf(text, country)
  const drink = estimate.drink
  const each = slice
    ? (portionReferenceGrams(plain(text), 'fatia') ?? 15)
    : typeof container === 'number'
      ? container
      : onePortion(text, estimate.category, drink)
  const total = grams ?? count * each
  if (!Number.isFinite(total) || total <= 0 || total > MAX_GRAMS) return null
  return {
    ...estimate,
    grams: total,
    sharedDrink: drink && grams === null && count === 1 && container === null,
  }
}

/**
 * Partes de um nome composto ("pão francês com manteiga e queijo").
 * Só separa quando CADA parte tem categoria própria. Uma parte que cairia no
 * prato genérico ("romeu e julieta") deixa o nome inteiro.
 */
function estimateParts(name: string, country: string): readonly PartEstimate[] | null {
  const lower = name.toLowerCase().replace(/\s+/gu, ' ').trim()
  if (!lower || lower.length > 250) return null
  const pieces = lower.split(/\s*[,;]\s*|\s+(?:com|e|\+)\s+/u).filter((piece) => piece.trim())
  if (pieces.length >= 2 && pieces.length <= MAX_PARTS) {
    const parts = pieces.map((piece) => partEstimate(piece, country))
    if (parts.every((part): part is PartEstimate => !!part && !part.generic)) {
      // "café com leite" é um copo, não dois: as bebidas dividem os 200 ml.
      const drinks = parts.filter((part) => part.sharedDrink).length
      return drinks > 1
        ? parts.map((part) =>
            part.sharedDrink ? { ...part, grams: ESTIMATED_DRINK_PORTION_G / drinks } : part,
          )
        : parts
    }
  }
  const whole = partEstimate(lower, country)
  return whole ? [whole] : null
}

function sum(parts: readonly PartEstimate[]): number | null {
  const total = Math.round(parts.reduce((acc, part) => acc + part.grams, 0) * 10) / 10
  return total > 0 && total <= MAX_GRAMS ? total : null
}

/**
 * Porção padrão de um alimento RECONHECIDO que veio sem quantidade, ou null
 * quando ela não é segura e a pergunta continua. Num nome composto é a soma
 * das partes; o molho de um prato composto conta como parte segura.
 */
export function defaultFoodPortionGrams(name: string, country = 'BR'): number | null {
  const parts = estimateParts(name, country)
  if (!parts) return null
  const safe = parts.every(
    (part) =>
      !part.generic &&
      (part.safeDefault ||
        (parts.length > 1 && part.category === 'molho' && parts.some((p) => p.safeDefault))),
  )
  return safe ? sum(parts) : null
}

/**
 * Porção de um alimento que o catálogo NÃO reconhece e que veio sem
 * quantidade. Sempre responde para um nome válido: é estimativa marcada.
 */
export function estimatedFoodPortionGrams(name: string, country = 'BR'): number | null {
  const parts = estimateParts(name, country)
  return parts ? sum(parts) : null
}

/**
 * Linha de cálculo de um alimento que o catálogo não reconhece. A densidade é a
 * das partes do nome, na proporção das porções padrão, e vale para qualquer
 * quantidade. Fonte `llm_estimate` (nome histórico da reserva do motor), sem
 * `matched_taco_id`. Só a bebida zero pode dar 0 kcal.
 */
export function estimateUnrecognizedConsumedFood(
  name: string,
  quantityG: number,
  country = 'BR',
): MealItemMatched | null {
  if (!Number.isFinite(quantityG) || quantityG <= 0 || quantityG > MAX_GRAMS) return null
  const parts = estimateParts(name, country)
  if (!parts) return null
  const grams = parts.reduce((acc, part) => acc + part.grams, 0)
  if (!(grams > 0)) return null
  const scale = quantityG / grams
  const total = (field: keyof Per100g) =>
    parts.reduce((acc, part) => acc + (part.per100g[field] * part.grams) / 100, 0) * scale
  const kcal = +total('kcal').toFixed(1)
  if (!(kcal > 0) && !parts.every((part) => part.category === 'bebida_zero')) return null
  // A composed name is shown in grams: "6 fatias" would describe the cheese
  // slices of "2 fatias de queijo" as the whole sandwich.
  // A drink is shown in ml; "doce de leite" is not a drink, never in ml. A
  // composed name is shown in grams.
  const natural = naturalUnit(name, quantityG)
  const display = parts.every((part) => part.drink)
    ? { display_qty: quantityG, display_unit: 'ml' }
    : parts.length > 1 || natural.display_unit === 'ml'
      ? { display_qty: quantityG, display_unit: 'g' }
      : natural
  const categories = [...new Set(parts.map((part) => part.label))]
  return {
    food_name: name,
    matched_taco_name: `[estimativa ${categories.join(' + ')}]`,
    matched_taco_id: null,
    quantity_g: quantityG,
    kcal,
    protein_g: +total('protein').toFixed(2),
    carbs_g: +total('carbs').toFixed(2),
    fat_g: +total('fat').toFixed(2),
    fiber_g: +total('fiber').toFixed(2),
    similarity: 0,
    source: 'llm_estimate',
    display_qty: display.display_qty,
    display_unit: display.display_unit,
  }
}
