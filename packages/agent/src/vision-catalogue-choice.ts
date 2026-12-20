/**
 * Correção 2 do Luan (08/12/2026): escolha entre candidatos do catálogo, só
 * no caminho da FOTO do Flow. Não altera `matchFood` nem `calcMealMacros`
 * (o motor compartilhado com o legado continua igual).
 *
 * 1. Depois da percepção, o rótulo passa por um dicionário de sinônimos:
 *    variações do mesmo alimento viram um nome canônico ("coco ralado seco" =
 *    "coco ralado"; "creme de açaí" = "açaí na tigela").
 * 2. O código calcula pelo catálogo como sempre. Sem dúvida (o catálogo deu
 *    uma referência), o código resolve sozinho.
 * 3. Dúvida = o catálogo NÃO deu referência: estimativa genérica sem alimento
 *    do catálogo, sem correspondência, composto rejeitado ou parcial. Só aí o
 *    código busca os candidatos (mesma busca de `matchFood`) e a IA escolhe
 *    um deles ou nenhum. A escolha da IA só vale se for um dos candidatos.
 *
 * Nada disso é ligado no app: hoje só a bateria chama este módulo.
 */
import type { ServiceClient } from '@mpp/db'
import type { MealCalculationOptions } from './meal-calculation-source.js'
import { isAmbiguousFoodName } from './meal-draft.js'
import {
  CONSUMED_FOOD_CATALOGUE_SEARCH,
  calcMealMacros,
  estimateMacros,
  lookupFoodCorrection,
  type MealCalcResult,
  type MealItemInput,
} from './meal-pipeline.js'

export const VISION_CATALOGUE_CHOICE_VERSION = 'vision-catalogue-choice.v2'

/** Normalização para comparar rótulos: minúsculas, sem acento, espaços simples. */
export function normalizeVisionLabel(label: string): string {
  return label
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim()
}

interface SynonymEntry {
  /** Nome canônico (o que segue para o catálogo). */
  canonical: string
  /** Variações exatas (comparadas já normalizadas). */
  variants?: string[]
  /** Famílias de variação (aplicadas ao rótulo normalizado). */
  patterns?: RegExp[]
}

// Descrição da feijoada tradicional ("(feijão preto com carnes e linguiça)").
// Só carnes e o feijão: acompanhamento (arroz, farofa), "vegana" ou "frutos do
// mar" não entram, porque já não são o prato da TACO.
const FEIJOADA_WORD =
  '(?:feijao|preto|carnes?|porco|suinas?|secas?|bovinas?|defumad[oa]s?|linguicas?|calabresa|paio|bacon|toucinho|costelas?|costelinhas?|lombo|pertences|com|de|e)'
const FEIJOADA_LIST = `${FEIJOADA_WORD}(?:,? ${FEIJOADA_WORD})*`
const DESCRIBED_FEIJOADA = new RegExp(
  `^(?:(?:porcao|prato|tigela|cumbuca|concha) de )?feijoada(?: (?:completa|caseira|tradicional|brasileira))?(?: de feijao(?: preto)?)?(?: \\(${FEIJOADA_LIST}\\)| com ${FEIJOADA_LIST})?$`,
)

/**
 * Dicionário de sinônimos. Os dois pedidos do Luan e as variações que
 * apareceram na bateria de 08/12 para o MESMO alimento. Não junta alimentos
 * diferentes (frito × grelhado, calabresa × paio, queijo branco × paneer).
 */
export const VISION_FOOD_SYNONYMS: readonly SynonymEntry[] = [
  {
    canonical: 'coco ralado',
    variants: ['coco ralado seco', 'coco seco ralado', 'coco ralado desidratado'],
  },
  {
    canonical: 'açaí na tigela',
    variants: ['creme de açaí', 'açaí', 'açaí batido', 'tigela de açaí', 'polpa de açaí batida'],
  },
  {
    canonical: 'banana',
    variants: ['banana fatiada', 'banana em rodelas', 'banana picada', 'banana em pedaços'],
  },
  {
    // Outro alimento, não a fruta "banana" (moqueca, bateria de 19/12): sem
    // este nome na lista, o modelo encurtava para "banana".
    canonical: 'banana-da-terra cozida',
    variants: ['banana da terra cozida'],
  },
  {
    canonical: 'amêndoas laminadas',
    variants: ['amêndoa laminada', 'amêndoas fatiadas', 'amêndoa fatiada', 'lascas de amêndoa'],
  },
  { canonical: 'farofa', variants: ['farofa pronta', 'farofa de mandioca', 'farofa temperada'] },
  {
    canonical: 'bife bovino grelhado',
    variants: ['bife de carne bovina grelhado', 'bife grelhado', 'bife de carne grelhado'],
  },
  { canonical: 'presunto cozido', variants: ['presunto cozido fatiado', 'presunto fatiado'] },
  { canonical: 'queijo derretido', variants: ['queijo fatiado derretido'] },
  {
    canonical: 'arroz biryani',
    variants: ['biryani'],
    patterns: [
      /^arroz biryani( temperado)?( com especiarias)?$/,
      /^arroz temperado com especiarias( tipo biryani)?$/,
    ],
  },
  {
    canonical: 'cebola roxa crua',
    variants: ['cebola roxa', 'cebola roxa fatiada', 'cebola roxa crua fatiada'],
  },
  {
    canonical: 'raita de iogurte',
    patterns: [
      /^(molho|raita) (de iogurte|raita)( tipo raita| com (pepino|ervas|vegetais))*( \(raita\))?$/,
      /^raita( de iogurte)?$/,
    ],
  },
  {
    canonical: 'pimenta verde',
    variants: ['pimenta verde crua', 'pimenta verde fresca', 'pimenta verde picada'],
  },
  { canonical: 'cuscuz de milho', variants: ['cuscuz de milho cozido'] },
  {
    canonical: 'arroz amarelo cozido',
    variants: ['arroz amarelo', 'arroz com açafrão', 'arroz com cúrcuma'],
  },
  {
    // Prato pronto: o nome puro cai na linha da TACO (TACO4:540). "Caseira"
    // também, porque a TACO vale antes da "Feijoada caseira" do IBGE.
    canonical: 'feijoada',
    variants: [
      'feijoada completa',
      'feijoada caseira',
      'feijoada tradicional',
      'feijoada brasileira',
    ],
    patterns: [DESCRIBED_FEIJOADA],
  },
  { canonical: 'carne de porco cozida', variants: ['carne de porco de feijoada'] },
  { canonical: 'feijão preto cozido', variants: ['feijão preto com caldo', 'feijão preto'] },
  { canonical: 'arroz branco cozido', variants: ['arroz branco', 'arroz cozido'] },
  {
    canonical: 'maçã',
    variants: [
      'maçã fatiada',
      'maçã vermelha',
      'maçã em fatias',
      'maçã inteira',
      'maçã fuji',
      'maçã gala',
    ],
  },
  {
    canonical: 'manga',
    variants: ['manga fresca em cubos', 'manga em cubos', 'manga fatiada', 'manga picada'],
  },
  {
    canonical: 'cheiro-verde',
    variants: [
      'cheiro-verde picado',
      'cheiro verde',
      'cheiro verde picado',
      'coentro',
      'coentro fresco',
      'coentro picado',
    ],
    patterns: [/^coentro e cebolinha\b/],
  },
  {
    canonical: 'molho de moqueca',
    patterns: [
      /^molho de moqueca( \((leite de coco e )?(azeite de )?dende( e leite de coco)?\)| com azeite de dende( e leite de coco)?)?$/,
    ],
  },
  {
    canonical: 'tomate cozido',
    patterns: [/^tomate (cozido|refogado)( em rodelas)?$/, /^tomate em rodelas (cozido|refogado)$/],
  },
  { canonical: 'goma de tapioca', variants: ['goma de tapioca hidratada'] },
  { canonical: 'sorvete de creme', variants: ['sorvete de baunilha'] },
  { canonical: 'pastel de queijo frito', variants: ['pastel de queijo'] },
  {
    canonical: 'quibe frito recheado com requeijão',
    variants: [
      'quibe frito com requeijão',
      'quibe frito recheado com queijo cremoso',
      'quibe recheado com requeijão',
      'quibe frito recheado com catupiry',
    ],
  },
  {
    canonical: 'ovo cozido',
    variants: ['ovo cozido cortado', 'ovo cozido ao meio', 'ovo cozido partido'],
  },
]

const exactSynonyms = new Map<string, string>()
for (const entry of VISION_FOOD_SYNONYMS)
  for (const variant of entry.variants ?? [])
    exactSynonyms.set(normalizeVisionLabel(variant), entry.canonical)

/** O nome canônico do rótulo e qual sinônimo foi aplicado (null se nenhum). */
export function canonicalVisionFoodName(label: string): {
  name: string
  synonym_of: string | null
} {
  const trimmed = label.trim()
  const key = normalizeVisionLabel(trimmed)
  for (const entry of VISION_FOOD_SYNONYMS)
    if (normalizeVisionLabel(entry.canonical) === key)
      return { name: entry.canonical, synonym_of: null }
  const exact = exactSynonyms.get(key)
  if (exact) return { name: exact, synonym_of: trimmed }
  // Um rótulo com alternativa ("x ou y") é dúvida da visão: não normaliza.
  if (/\bou\b/.test(key)) return { name: trimmed, synonym_of: null }
  for (const entry of VISION_FOOD_SYNONYMS)
    if (entry.patterns?.some((pattern) => pattern.test(key)))
      return { name: entry.canonical, synonym_of: trimmed }
  return { name: trimmed, synonym_of: null }
}

/** Fontes em que o catálogo NÃO deu referência: aí há dúvida. */
const DOUBT_SOURCES = new Set([
  // 'no_match' NÃO é dúvida: o motor só o produz quando pede o preparo ao
  // paciente (preparo ambíguo) ou quando o código comercial não tem referência
  // (o rótulo é a única fonte segura). A IA não escolhe no lugar dele.
  'composite_rejected',
  'canonical_composite_partial',
  // category_mismatch / protein_mismatch NÃO são dúvida: o motor rejeitou o
  // candidato de propósito (densidade e proteína) e a IA não os desfaz.
])

export function isCatalogueDoubt(item: {
  source: string
  matched_taco_id: number | null
  preparation_options?: string[]
}): boolean {
  // Preparo ambíguo pendente: decisão de produto é perguntar, não escolher.
  if (item.preparation_options && item.preparation_options.length > 0) return false
  if (DOUBT_SOURCES.has(item.source)) return true
  // Estimativa genérica por categoria, sem alimento do catálogo.
  return item.source === 'llm_estimate' && item.matched_taco_id == null
}

export interface CatalogueCandidate {
  id: number
  name: string
  category: string | null
  country: string | null
  score: number
  kcal_per_100g: number
  protein_g: number
  carbs_g: number
  fat_g: number
}

export interface CatalogueChoiceRequest {
  /** Rótulo como a visão leu. */
  label: string
  /** Nome depois do dicionário. */
  canonical: string
  candidates: CatalogueCandidate[]
}

/** A IA escolhe o id de um candidato ou null (nenhum serve). */
export type CatalogueCandidateChooser = (
  request: CatalogueChoiceRequest,
) => Promise<{ id: number | null; invalid?: boolean }>

export type CatalogueDecision =
  | 'code' // sem dúvida: o catálogo resolveu
  | 'ai_choice' // dúvida: a IA escolheu um candidato
  | 'ai_none' // dúvida: a IA disse que nenhum serve (fica a estimativa)
  | 'ai_invalid' // dúvida: a IA respondeu algo fora dos candidatos (ignorado)
  | 'ai_error' // dúvida: a chamada falhou (fica a estimativa)
  | 'search_error' // dúvida: a busca de candidatos falhou (fica a estimativa)
  | 'no_candidates' // dúvida: a busca não trouxe candidatos
  | 'no_chooser' // dúvida: sem IA configurada
  | 'ambiguous_name' // "X ou Y": cálculo provisório pela 1ª opção; o app pergunta
  | 'equivalent' // sem linha própria: usa o equivalente declarado no catálogo
  | 'own_row' // o motor herdou um prato composto: usa a linha do próprio item
  | 'composite_name_rejected' // herdou um prato composto e não há linha própria
  | 'raw_row' // legume no genérico: usa a linha crua do mesmo legume
  | 'vegetable_estimate' // legume no genérico e sem linha: densidade de vegetal
  | 'not_priced' // sem gramas: não passa pelo catálogo

export interface VisionCatalogueChoice {
  version: typeof VISION_CATALOGUE_CHOICE_VERSION
  input_index: number
  label: string
  canonical: string
  synonym_of: string | null
  decision: CatalogueDecision
  first_source: string | null
  first_food_id: number | null
  candidates: Array<Pick<CatalogueCandidate, 'id' | 'name' | 'score' | 'kcal_per_100g'>>
  chosen_id: number | null
  chosen_name: string | null
}

const SEARCH_LIMIT = 8

async function searchCandidates(
  supabase: ServiceClient,
  name: string,
  country: string,
): Promise<CatalogueCandidate[]> {
  const { data, error } = await (
    supabase as unknown as {
      rpc: (n: string, p: Record<string, unknown>) => Promise<{ data: unknown; error: unknown }>
    }
  ).rpc('search_food_trgm', {
    search_term: name.toLowerCase(),
    ...CONSUMED_FOOD_CATALOGUE_SEARCH,
    p_country: country,
  })
  if (error) throw new Error('catalogue candidate search failed')
  type Row = Record<string, unknown>
  const num = (v: unknown) => (v == null || v === '' ? Number.NaN : Number(v))
  return ((data ?? []) as Row[])
    .map((row) => ({
      id: num(row.id),
      name: typeof row.name_pt === 'string' ? row.name_pt : '',
      category: typeof row.category === 'string' ? row.category : null,
      country: typeof row.country_code === 'string' ? row.country_code : null,
      score: num(row.similarity) || 0,
      kcal_per_100g: num(row.kcal_per_100g),
      protein_g: num(row.protein_g) || 0,
      carbs_g: num(row.carbs_g) || 0,
      fat_g: num(row.fat_g) || 0,
    }))
    .filter(
      (c) =>
        Number.isInteger(c.id) &&
        c.name &&
        Number.isFinite(c.kcal_per_100g) &&
        c.kcal_per_100g >= 0,
    )
    .sort((a, b) => b.score - a.score || a.id - b.id)
    .slice(0, SEARCH_LIMIT)
}

const PREPARATIONS: ReadonlyArray<[string, RegExp]> = [
  ['frito', /\b(frit[oa]s?|fritura)\b/],
  ['empanado', /\b(empanad[oa]s?|milanesa)\b/],
  ['grelhado', /\bgrelhad[oa]s?\b/],
  ['assado', /\bassad[oa]s?\b/],
  ['cozido', /\bcozid[oa]s?\b/],
  ['cru', /\bcru[a]?s?\b/],
  ['refogado', /\brefogad[oa]s?\b/],
]
const DISH_MARKERS = [
  'pizza',
  'pastel',
  'torta',
  'lasanha',
  'sanduiche',
  'hamburguer',
  'risoto',
  'sopa',
  'omelete',
  'panqueca',
  'empada',
  'esfiha',
  'quiche',
]

const plain = (text: string) =>
  text
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase()

/**
 * Candidatos que a IA pode ver. Recusa o que o motor já recusaria de propósito:
 * densidade calórica impossível, prato composto quando o pedido é simples e
 * preparo diferente do pedido (frito × cru, empanado × grelhado).
 */
/** Espelha o piso do motor para empanados/fritos (meal-pipeline.ts, minKcalRules). */
const BREADED_FRIED_NAME =
  /(milanesa|empanad[oa]s?|parmegiana|parmigiana|(?:^|\s)[àa]\s+passarinho|schnitzel|nuggets?|escalope|cordon\s*bleu)/
const BREADED_FRIED_MIN_KCAL = 200

export function eligibleCandidates(
  requested: string,
  candidates: CatalogueCandidate[],
): CatalogueCandidate[] {
  const wanted = plain(requested)
  const wantedPrep = new Set(PREPARATIONS.filter(([, re]) => re.test(wanted)).map(([id]) => id))
  return candidates.filter((candidate) => {
    const name = plain(candidate.name)
    if (candidate.kcal_per_100g > 900) return false
    // A busca de "feijoada (feijão preto…)" traz feijão em primeiro (77 kcal).
    // "feijão preto da feijoada" pede o feijão e continua vendo feijão.
    if (/\bfeijoada\b/.test(wanted) && !/^feijao\b/.test(wanted) && /^feijao\b/.test(name))
      return false
    // Piso de densidade do motor (meal-pipeline, minKcalRules): empanado/frito
    // abaixo de 200 kcal/100 g é subregistro, então não chega à IA.
    if (BREADED_FRIED_NAME.test(wanted) && candidate.kcal_per_100g < BREADED_FRIED_MIN_KCAL)
      return false
    if (
      plain(candidate.category ?? '') === 'pratos' &&
      DISH_MARKERS.some((marker) => name.includes(marker) && !wanted.includes(marker))
    )
      return false
    const prep = PREPARATIONS.filter(([, re]) => re.test(name)).map(([id]) => id)
    if (wantedPrep.size > 0 && prep.length > 0 && !prep.some((id) => wantedPrep.has(id)))
      return false
    return true
  })
}

// ── Regras determinísticas (conferência TACO de 11/12/2026) ─────────────────

/**
 * Alimentos cuja busca casava com outra coisa, e a linha VERIFICADA do catálogo
 * (pelo nome exato) que vale por eles. Paneer casava com parmesão, raita com
 * "fruta" e granola com "Açaí com granola"; a linha "granola" do catálogo é um
 * apelido não verificado, que o banco recusa ao gravar a refeição. A busca de
 * "açaí na tigela" nem oferecia a polpa adoçada. Os padrões pegam o nome
 * inteiro: um prato que contém o alimento não entra.
 */
export const VISION_CATALOGUE_EQUIVALENTS: ReadonlyArray<{ match: RegExp; use: string }> = [
  // Queijo fresco coagulado por ácido, sem maturação.
  {
    match: /^(queijo )?paneer( (ralado|fresco|cru|cozido|grelhado|em cubos))*$/,
    use: 'Queijo, minas, frescal',
  },
  // Iogurte temperado.
  {
    match: /^(molho |salada )?(tipo )?raita( de (iogurte|pepino))?( \([^)]*\))?$/,
    use: 'Iogurte, natural',
  },
  // Decisão do Eduardo (11/12/2026): açaí de tigela é o adoçado. Os sinônimos
  // ("açaí", "creme de açaí") já chegam aqui com este nome.
  {
    match: /^acai( na tigela)?$/,
    use: 'Açaí, polpa, com xarope de guaraná e glucose',
  },
  // A TACO não tem granola.
  {
    match: /^granola( (caseira|crocante|tradicional))?$/,
    use: 'Cereals ready-to-eat, granola, homemade',
  },
]

const stem = (word: string) => word.replace(/s$/, '')

/**
 * O item herdou a linha de um prato composto só porque o nome do prato o
 * contém: "granola" casando com "Açaí com granola".
 */
export function inheritsCompositeDish(requested: string, matchedName: string): boolean {
  const [head = '', ...rest] = plain(matchedName).split(/\s+(?:com|e)\s+/)
  if (rest.length === 0) return false
  const words = (text: string) =>
    text
      .split(/[^a-z0-9]+/)
      .filter(Boolean)
      .map(stem)
  const asked = words(plain(requested))
  const first = asked[0]
  if (!first) return false
  const headWords = words(head)
  // "feijão com arroz" × "Arroz com feijão" é o mesmo prato noutra ordem.
  if (headWords[0] && asked.includes(headWords[0])) return false
  return !headWords.includes(first) && words(rest.join(' ')).includes(first)
}

const PREPARATION_WORDS =
  /\s*\b(cozid[oa]s?|refogad[oa]s?|crua?s?|picad[oa]s?|fatiad[oa]s?|fresc[oa]s?|no vapor|em rodelas|em tiras|em cubos|em fatias)(?=\s|$)/giu

/** "pimentão amarelo cozido" → "pimentão amarelo cru". */
const rawName = (name: string) => `${name.replace(PREPARATION_WORDS, '').trim()} cru`

const GENERIC_DISH_ESTIMATE = '[estimativa prato_genérico]'
/**
 * O nome inteiro é um legume ou tempero: o vegetal, a cor e um preparo sem
 * gordura extra. Qualquer outra palavra (azeite, crispy, recheada, golf) tira o
 * item da regra, porque 30 kcal/100 g subestimaria.
 */
const PLAIN_VEGETABLE =
  /^(pimentao|pimentoes|pimenta|tomate|cebola|cebolinha|cenoura|couve-flor|couve|brocolis|pepino|abobrinha|chuchu|vagem|espinafre|beterraba|repolho|rucula|agriao|alface|palmito|coentro|salsa|salsinha|cheiro[- ]verde|hortela|manjericao|oregano|alho-poro|alho|legume|verdura)s?( (amarel[oa]s?|verdes?|vermelh[oa]s?|rox[oa]s?|branc[oa]s?|e|crua?s?|cozid[oa]s?|refogad[oa]s?|picad[oa]s?|fatiad[oa]s?|fresc[oa]s?|no vapor|em rodelas|em tiras|em cubos|em fatias))*$/
/** Densidade de legume quando o catálogo não tem a linha (kcal/100 g). */
const VEGETABLE_ESTIMATE = { kcal: 30, protein: 1.5, carbs: 6, fat: 0.3 }

type PricedItem = MealCalcResult['items'][number]
type Pricer = (name: string) => Promise<PricedItem | null>

interface RuleOutcome {
  decision: CatalogueDecision
  nutrition: NonNullable<MealItemInput['approved_nutrition']>
  chosen_name: string
}

function estimateOutcome(
  per100g: { kcal: number; protein: number; carbs: number; fat: number },
  category: string,
  grams: number,
) {
  const factor = grams / 100
  return {
    nutrition: {
      source: 'llm_estimate' as const,
      food_db_id: null,
      kcal: per100g.kcal * factor,
      protein_g: per100g.protein * factor,
      carbs_g: per100g.carbs * factor,
      fat_g: per100g.fat * factor,
    },
    chosen_name: `[estimativa ${category}]`,
  }
}

function categoryEstimate(name: string, grams: number) {
  const estimate = estimateMacros(name)
  return estimateOutcome(estimate, estimate.category, grams)
}

function pricedOutcome(priced: PricedItem) {
  return {
    nutrition: {
      source: priced.source,
      food_db_id: priced.matched_taco_id,
      kcal: priced.kcal,
      protein_g: priced.protein_g,
      carbs_g: priced.carbs_g,
      fat_g: priced.fat_g,
    },
    chosen_name: priced.matched_taco_name,
  }
}

/**
 * A linha VERIFICADA cujo nome é exatamente este (sem verificação, o banco
 * recusa a refeição na hora de gravar). Sem `country`, vale a de qualquer país.
 */
async function verifiedCatalogueRow(supabase: ServiceClient, name: string, country?: string) {
  type Query = {
    eq: (column: string, value: unknown) => Query
    limit: (n: number) => PromiseLike<{ data: unknown; error: unknown }>
  }
  let query = (
    supabase as unknown as {
      from: (table: string) => {
        select: (columns: string) => { ilike: (column: string, value: string) => Query }
      }
    }
  )
    .from('food_db')
    .select('id, name_pt, kcal_per_100g, protein_g, carbs_g, fat_g')
    .ilike('name_pt', name.trim().replace(/[\\%_]/g, '\\$&'))
    .eq('is_verified', true)
  if (country) query = query.eq('country_code', country)
  const { data, error } = await query.limit(1)
  if (error) throw new Error('catalogue exact-row lookup failed')
  const row = (data as Array<Record<string, unknown>> | null)?.[0]
  if (!row || typeof row.name_pt !== 'string' || plain(row.name_pt) !== plain(name.trim()))
    return null
  const id = Number(row.id)
  const kcal = Number(row.kcal_per_100g)
  if (!Number.isInteger(id) || !Number.isFinite(kcal) || kcal < 0) return null
  return {
    id,
    name: row.name_pt,
    kcal,
    protein: Number(row.protein_g) || 0,
    carbs: Number(row.carbs_g) || 0,
    fat: Number(row.fat_g) || 0,
  }
}

function rowOutcome(
  row: NonNullable<Awaited<ReturnType<typeof verifiedCatalogueRow>>>,
  grams: number,
) {
  const factor = grams / 100
  return {
    nutrition: {
      source: 'canonical_fuzzy' as const,
      food_db_id: row.id,
      kcal: row.kcal * factor,
      protein_g: row.protein * factor,
      carbs_g: row.carbs * factor,
      fat_g: row.fat * factor,
    },
    chosen_name: row.name,
  }
}

const TRAILING_PREPARATION = /\b(cozid[oa]s?|grelhad[oa]s?|assad[oa]s?|refogad[oa]s?|crua?s?)\b/i

/**
 * A primeira alternativa de "X ou Y", com o preparo dito só no fim ("peixe ou
 * frango grelhado" → "peixe grelhado"). Fritura e empanado devolvem null: o
 * piso calórico do motor vale para o nome inteiro e o cálculo dele fica.
 */
function firstAlternative(name: string): string | null {
  const wanted = plain(name)
  if (BREADED_FRIED_NAME.test(wanted) || /\bfrit/.test(wanted)) return null
  const parts = name.split(/\s+ou\s+/i)
  const first = parts[0]?.trim()
  if (!first) return null
  const preparation = parts.at(-1)?.match(TRAILING_PREPARATION)?.[0]
  return preparation && !TRAILING_PREPARATION.test(first) ? `${first} ${preparation}` : first
}

/**
 * Uma das alternativas é a própria feijoada ("feijão preto ou feijoada", ou o
 * "ou" dentro da descrição dela): o valor provisório é o da feijoada.
 */
function offersFeijoada(name: string): boolean {
  return plain(name)
    .replace(/\([^)]*\)/g, '')
    .split(/\s+ou\s+/)
    .some((alternative) => /^feijoada\b/.test(alternative.trim()))
}

/** Regras sobre a IDENTIDADE do alimento, antes da IA. null = fluxo normal. */
async function identityRule(
  supabase: ServiceClient,
  input: MealItemInput,
  item: PricedItem,
  price: Pricer,
  country: string,
): Promise<RuleOutcome | null> {
  const grams = input.quantity_g
  const equivalent = VISION_CATALOGUE_EQUIVALENTS.find((e) => e.match.test(plain(input.food_name)))
  if (equivalent) {
    const row = await verifiedCatalogueRow(supabase, equivalent.use)
    if (row) return { decision: 'equivalent', ...rowOutcome(row, grams) }
  }

  if (isAmbiguousFoodName(input.food_name)) {
    // Valor provisório pela primeira alternativa; a pergunta é do rascunho
    // (`draftFromVisionItems` marca o item como `low_confidence`).
    const alternative = offersFeijoada(input.food_name)
      ? 'feijoada'
      : firstAlternative(input.food_name)
    if (!alternative) return null
    const first = canonicalVisionFoodName(alternative).name
    const priced = await price(first)
    const usable = priced && priced.kcal > 0 && priced.matched_taco_name !== GENERIC_DISH_ESTIMATE
    return {
      decision: 'ambiguous_name',
      ...(usable ? pricedOutcome(priced) : categoryEstimate(first, grams)),
    }
  }

  if (
    item.matched_taco_id != null &&
    inheritsCompositeDish(input.food_name, item.matched_taco_name)
  ) {
    const own = await verifiedCatalogueRow(supabase, input.food_name, country)
    return own
      ? { decision: 'own_row', ...rowOutcome(own, grams) }
      : { decision: 'composite_name_rejected', ...categoryEstimate(input.food_name, grams) }
  }
  return null
}

/**
 * Último recurso, depois da IA: um legume ou tempero simples nunca fica na
 * estimativa de prato (150 kcal/100 g). Usa a linha crua do MESMO legume; sem
 * ela, densidade de legume.
 */
async function vegetableRule(
  input: MealItemInput,
  item: PricedItem,
  price: Pricer,
): Promise<RuleOutcome | null> {
  if (item.matched_taco_id != null || item.matched_taco_name !== GENERIC_DISH_ESTIMATE) return null
  if (!PLAIN_VEGETABLE.test(plain(input.food_name))) return null
  const priced = await price(rawName(input.food_name))
  const head = (text: string) => stem(plain(text).split(/[\s,]+/)[0] ?? '')
  if (priced?.matched_taco_id != null && head(priced.matched_taco_name) === head(input.food_name))
    return { decision: 'raw_row', ...pricedOutcome(priced) }
  return {
    decision: 'vegetable_estimate',
    ...estimateOutcome(VEGETABLE_ESTIMATE, 'vegetal', input.quantity_g),
  }
}

/** Para cada entrada, o item do cálculo que responde por ela. */
function itemForInput(result: MealCalcResult, inputIndex: number) {
  if (!result.input_indexes) return result.items[inputIndex] ?? null
  const at = result.input_indexes.findIndex((indexes) => indexes.includes(inputIndex))
  return at >= 0 ? (result.items[at] ?? null) : null
}

/**
 * Calcula a refeição da foto com sinônimos e escolha entre candidatos.
 * `items` já vêm do mapeamento do app (nome sem "Nx", gramas da visão > 0).
 */
export async function calcVisionMealWithCatalogueChoice(
  supabase: ServiceClient,
  items: ReadonlyArray<{ food_name: string; quantity_g: number }>,
  country: string,
  userIdHint: string | undefined,
  calcOptions: MealCalculationOptions | undefined,
  chooser: CatalogueCandidateChooser | null,
): Promise<{ result: MealCalcResult; inputs: MealItemInput[]; choices: VisionCatalogueChoice[] }> {
  const canon = items.map((item) => canonicalVisionFoodName(item.food_name))
  const inputs: MealItemInput[] = items.map((item, i) => ({
    food_name: canon[i]?.name ?? item.food_name,
    quantity_g: item.quantity_g,
  }))
  const first = await calcMealMacros(supabase, inputs, country, userIdHint, calcOptions)
  const choices: VisionCatalogueChoice[] = []
  let changed = false
  const corrected = new Set<number>()
  const hasActiveCorrection = async (name: string) => {
    if (!userIdHint) return false
    try {
      const correction = await lookupFoodCorrection(supabase, userIdHint, name)
      return correction !== null && !correction.needs_confirmation
    } catch {
      // Sem saber, não mexe no cálculo do motor.
      return true
    }
  }
  /** Preço do motor para outro nome, nas mesmas gramas. */
  const pricer =
    (quantity_g: number): Pricer =>
    async (name) => {
      const priced = await calcMealMacros(
        supabase,
        [{ food_name: name, quantity_g }],
        country,
        userIdHint,
        calcOptions,
      )
      return priced.items[0] ?? null
    }
  const apply = (input: MealItemInput, choice: VisionCatalogueChoice, rule: RuleOutcome) => {
    choice.decision = rule.decision
    choice.chosen_id = rule.nutrition.food_db_id ?? null
    choice.chosen_name = rule.chosen_name
    input.approved_nutrition = rule.nutrition
    changed = true
  }
  for (const [i, input] of inputs.entries()) {
    const item = itemForInput(first, i)
    const choice: VisionCatalogueChoice = {
      version: VISION_CATALOGUE_CHOICE_VERSION,
      input_index: i,
      label: items[i]?.food_name ?? input.food_name,
      canonical: input.food_name,
      synonym_of: canon[i]?.synonym_of ?? null,
      decision: 'code',
      first_source: item?.source ?? null,
      first_food_id: item?.matched_taco_id ?? null,
      candidates: [],
      chosen_id: null,
      chosen_name: null,
    }
    choices.push(choice)
    if (!item) continue
    // Correção ativa do paciente vale mais que qualquer regra ou escolha da IA:
    // o motor já a aplicou no primeiro cálculo.
    if (await hasActiveCorrection(input.food_name)) {
      corrected.add(i)
      continue
    }
    const price = pricer(input.quantity_g)
    // Preparo pendente é pergunta do motor, e uma fonte deliberada (histórico,
    // correção, rótulo) vale mais que a regra: só entra o casamento aproximado
    // ou a dúvida.
    const open =
      !item.preparation_options?.length &&
      (item.source === 'canonical_fuzzy' || isCatalogueDoubt(item))
    if (open) {
      try {
        const rule = await identityRule(supabase, input, item, price, country)
        if (rule) {
          apply(input, choice, rule)
          continue
        }
      } catch {
        // Falha numa regra mantém o primeiro cálculo.
        choice.decision = 'search_error'
        continue
      }
    }
    if (!isCatalogueDoubt(item)) continue
    let candidates: CatalogueCandidate[]
    try {
      candidates = eligibleCandidates(
        input.food_name,
        await searchCandidates(supabase, input.food_name, country),
      )
    } catch {
      // Uma falha na busca de candidatos mantém o primeiro cálculo.
      choice.decision = 'search_error'
      continue
    }
    choice.candidates = candidates.map(({ id, name, score, kcal_per_100g }) => ({
      id,
      name,
      score,
      kcal_per_100g,
    }))
    if (candidates.length === 0) {
      choice.decision = 'no_candidates'
      continue
    }
    if (!chooser) {
      choice.decision = 'no_chooser'
      continue
    }
    let picked: number | null
    try {
      const answer = await chooser({
        label: choice.label,
        canonical: input.food_name,
        candidates,
      })
      picked = answer.id
      if (answer.invalid) {
        choice.decision = 'ai_invalid'
        continue
      }
    } catch {
      choice.decision = 'ai_error'
      continue
    }
    if (picked === null) {
      choice.decision = 'ai_none'
      continue
    }
    const candidate = candidates.find((c) => c.id === picked)
    if (!candidate) {
      choice.decision = 'ai_invalid'
      continue
    }
    choice.decision = 'ai_choice'
    choice.chosen_id = candidate.id
    choice.chosen_name = candidate.name
    const factor = input.quantity_g / 100
    // A linha escolhida do catálogo, escalada pelas gramas.
    input.approved_nutrition = {
      source: 'canonical_fuzzy',
      food_db_id: candidate.id,
      kcal: candidate.kcal_per_100g * factor,
      protein_g: candidate.protein_g * factor,
      carbs_g: candidate.carbs_g * factor,
      fat_g: candidate.fat_g * factor,
    }
    changed = true
  }
  for (const [i, input] of inputs.entries()) {
    const item = itemForInput(first, i)
    const choice = choices[i]
    if (!item || !choice || corrected.has(i)) continue
    if (input.approved_nutrition || !isCatalogueDoubt(item)) continue
    try {
      const rule = await vegetableRule(input, item, pricer(input.quantity_g))
      if (rule) apply(input, choice, rule)
    } catch {
      // Mantém a estimativa do primeiro cálculo.
    }
  }
  const result = changed
    ? await calcMealMacros(supabase, inputs, country, userIdHint, calcOptions)
    : first
  if (changed) {
    // A linha aprovada sai com o nome genérico "[pending aprovado…]": devolve o
    // nome real do candidato escolhido para o relatório.
    for (const choice of choices) {
      if (choice.chosen_name === null) continue
      const item = itemForInput(result, choice.input_index)
      if (item && item.matched_taco_id === choice.chosen_id)
        item.matched_taco_name = choice.chosen_name ?? item.matched_taco_name
    }
  }
  return { result, inputs, choices }
}
