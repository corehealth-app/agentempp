/** Água e peso contados na conversa do Flow (desenho em
 * `docs/mobile/flow-conversa-treino-agua-peso.md`). Gramática fixa, sem IA:
 * só a frase inteira de medida vira proposta. Qualquer outra coisa (pergunta,
 * negação, futuro, "ontem", outra pessoa, comida junto) segue o caminho de
 * sempre. Nada aqui grava: a pessoa salva pelo cartão, nas rotas do formulário. */

export const CONVERSATION_MEASUREMENTS_HEADER = 'X-Conversation-Measurements'

export const HYDRATION_PROPOSAL_REASON = 'hydration_proposal'
export const WEIGHT_PROPOSAL_REASON = 'weight_proposal'

export type ConversationMeasurement =
  | { readonly kind: 'hydration'; readonly amount_ml: number }
  | { readonly kind: 'weight'; readonly weight_kg: number }

export interface ConversationMeasurementProposal {
  readonly schema: 'conversation.measurement-proposal.v1'
  readonly kind: 'hydration' | 'weight'
  readonly amount_ml?: number
  readonly weight_kg?: number
  readonly idempotency_key: string
}

/** Mesmas faixas do formulário (`POST /routine/hydration` e `POST /weight`). */
const HYDRATION_MIN_ML = 1
const HYDRATION_MAX_ML = 5000
const WEIGHT_MIN_KG = 30
const WEIGHT_MAX_KG = 300

export function conversationMeasurementProposalsEnabled(
  env: Readonly<Record<string, string | undefined>> = process.env,
) {
  return env.MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED === 'true'
}

function normalize(text: string) {
  return text
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase()
    .replace(/[\s\u00a0]+/gu, ' ')
    .trim()
    .replace(/[ .!]+$/u, '')
}

function number(value: string) {
  return Number(value.replace(',', '.'))
}

const NUM = String.raw`(\d{1,4}(?:[.,]\d{1,2})?)`
/** Água aceita também milhar com ponto ("1.500 ml"), comum no Brasil. */
const WATER_NUM = String.raw`(\d{1,2}\.\d{3}|\d{1,4}(?:[.,]\d{1,2})?)`
const WATER_UNIT = String.raw`(ml|mililitros?|l|lt|litros?)`
const KG = String.raw`(?: ?(?:kg|kgs|quilos?|kilos?))`
const TODAY = String.raw`(?: hoje)?`
const LEAD = String.raw`^(?:hoje )?(?:eu )?(?:ja )?`

/** Quantidade dita por extenso ("dois copos", "meio litro"), comum no áudio. */
const WORD_NUMBERS: Readonly<Record<string, number>> = {
  meio: 0.5,
  meia: 0.5,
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
}
const WORD_NUM = `(${Object.keys(WORD_NUMBERS).join('|')})`
/** Um copo de bebida = 200 ml, a mesma porção que o Flow já usa para bebida
 * (`ESTIMATED_DRINK_PORTION_G` em packages/agent). É só a sugestão do cartão:
 * a pessoa confere e pode corrigir o valor antes de salvar. Garrafa continua
 * de fora: o tamanho varia demais para sugerir. */
const GLASS_ML = 200
const GLASS_NUM = String.raw`(\d{1,2}|${WORD_NUM.slice(1, -1)})`

const GLASS_PATTERNS = [
  new RegExp(`${LEAD}(?:bebi|tomei)(?: mais)? ${GLASS_NUM} copos? de agua${TODAY}$`, 'u'),
  new RegExp(`^${GLASS_NUM} copos? de agua${TODAY}$`, 'u'),
]

const WORD_WATER_PATTERNS = [
  new RegExp(`${LEAD}(?:bebi|tomei)(?: mais)? ${WORD_NUM} ${WATER_UNIT} de agua${TODAY}$`, 'u'),
  new RegExp(`^${WORD_NUM} ${WATER_UNIT} de agua${TODAY}$`, 'u'),
]

function hydration(amount: number): ConversationMeasurement | null {
  if (!Number.isInteger(amount) || amount < HYDRATION_MIN_ML || amount > HYDRATION_MAX_ML)
    return null
  return { kind: 'hydration', amount_ml: amount }
}

const WATER_PATTERNS = [
  new RegExp(`${LEAD}(?:bebi|tomei)(?: mais)? ${WATER_NUM} ?${WATER_UNIT} de agua${TODAY}$`, 'u'),
  new RegExp(`^${WATER_NUM} ?${WATER_UNIT} de agua${TODAY}$`, 'u'),
  new RegExp(
    `^(?:registra|registre|registrar|anota|anote|anotar)(?: ai)? ${WATER_NUM} ?${WATER_UNIT} de agua${TODAY}$`,
    'u',
  ),
]

const WEIGHT_PATTERNS = [
  new RegExp(`${LEAD}(?:me )?pesei${TODAY}:? ${NUM}${KG}?${TODAY}$`, 'u'),
  new RegExp(`^(?:meu )?peso(?: de)?${TODAY}(?: e| foi| esta|:)? ?${NUM}${KG}?${TODAY}$`, 'u'),
  new RegExp(`${LEAD}(?:to|estou) (?:com|pesando) ${NUM}${KG}${TODAY}$`, 'u'),
  new RegExp(`^(?:a )?balanca (?:marcou|deu|mostrou)${TODAY} ${NUM}${KG}?${TODAY}$`, 'u'),
]

/** A frase inteira é uma medida de água ou de peso, dentro da faixa? */
export function parseConversationMeasurement(text: string): ConversationMeasurement | null {
  if (typeof text !== 'string' || text.length > 120) return null
  const normalized = normalize(text)
  for (const pattern of WATER_PATTERNS) {
    const match = pattern.exec(normalized)
    if (!match?.[1] || !match[2]) continue
    const liters = match[2].startsWith('l')
    const thousands = /^\d{1,2}\.\d{3}$/u.test(match[1])
    // "1.500 l" é ambíguo; mililitro fracionado ("1,5 ml") não existe na rota.
    if (thousands && liters) return null
    const raw = thousands ? Number(match[1].replace('.', '')) : number(match[1])
    const amount = liters ? Math.round(raw * 1000) : raw
    if (!Number.isInteger(amount) || amount < HYDRATION_MIN_ML || amount > HYDRATION_MAX_ML)
      return null
    return { kind: 'hydration', amount_ml: amount }
  }
  for (const pattern of GLASS_PATTERNS) {
    const match = pattern.exec(normalized)
    if (!match?.[1]) continue
    const count = WORD_NUMBERS[match[1]] ?? Number(match[1])
    return hydration(Math.round(count * GLASS_ML))
  }
  for (const pattern of WORD_WATER_PATTERNS) {
    const match = pattern.exec(normalized)
    if (!match?.[1] || !match[2]) continue
    const count = WORD_NUMBERS[match[1]]
    if (count === undefined) continue
    // "dois ml" não é como se fala água; só litro por extenso faz sentido.
    if (!match[2].startsWith('l')) return null
    return hydration(Math.round(count * 1000))
  }
  for (const pattern of WEIGHT_PATTERNS) {
    const match = pattern.exec(normalized)
    if (!match?.[1]) continue
    const kg = Math.round(number(match[1]) * 100) / 100
    if (!Number.isFinite(kg) || kg < WEIGHT_MIN_KG || kg > WEIGHT_MAX_KG) return null
    return { kind: 'weight', weight_kg: kg }
  }
  return null
}

export function conversationMeasurementReason(measurement: ConversationMeasurement) {
  return measurement.kind === 'hydration' ? HYDRATION_PROPOSAL_REASON : WEIGHT_PROPOSAL_REASON
}

export function isConversationMeasurementReason(reason: string) {
  return reason === HYDRATION_PROPOSAL_REASON || reason === WEIGHT_PROPOSAL_REASON
}

function kgText(kg: number) {
  return kg
    .toFixed(2)
    .replace(/\.?0+$/u, '')
    .replace('.', ',')
}

/** Resposta fixa do Flow. Nunca diz que registrou: quem salva é a pessoa. */
export function conversationMeasurementReplyText(measurement: ConversationMeasurement) {
  return measurement.kind === 'hydration'
    ? `Entendi: ${measurement.amount_ml} ml de água. Confira e salve.`
    : `Entendi: peso de ${kgText(measurement.weight_kg)} kg. Confira e salve.`
}

const HYDRATION_REPLY = /^Entendi: (\d{1,4}) ml de água\. Confira e salve\.$/u
const WEIGHT_REPLY = /^Entendi: peso de (\d{2,3}(?:,\d{1,2})?) kg\. Confira e salve\.$/u

/** O valor da proposta sai da resposta fixa que o próprio servidor gravou,
 * para valer também na leitura posterior do relato (que não tem a frase). */
export function conversationMeasurementProposal(
  reason: string,
  replyText: string,
  intakeId: string,
): ConversationMeasurementProposal | null {
  const idempotency_key = `cmeasure1:${intakeId}`
  if (reason === HYDRATION_PROPOSAL_REASON) {
    const match = HYDRATION_REPLY.exec(replyText)
    if (!match?.[1]) return null
    const amount_ml = Number(match[1])
    if (amount_ml < HYDRATION_MIN_ML || amount_ml > HYDRATION_MAX_ML) return null
    return {
      schema: 'conversation.measurement-proposal.v1',
      kind: 'hydration',
      amount_ml,
      idempotency_key,
    }
  }
  if (reason === WEIGHT_PROPOSAL_REASON) {
    const match = WEIGHT_REPLY.exec(replyText)
    if (!match?.[1]) return null
    const weight_kg = number(match[1])
    if (weight_kg < WEIGHT_MIN_KG || weight_kg > WEIGHT_MAX_KG) return null
    return {
      schema: 'conversation.measurement-proposal.v1',
      kind: 'weight',
      weight_kg,
      idempotency_key,
    }
  }
  return null
}
