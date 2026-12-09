/**
 * Correção de um registro anterior, digitada ou falada no chat do app.
 *
 * No WhatsApp a correção ("Subistitua o pepperoni por calabresa no jantar")
 * ia para a ferramenta com `replace=true`, protegida por
 * `detectCorrectionIntent`. No app não existe correção pelo chat: corrigir é
 * pelo lápis do alimento. O roteador do app (Haiku) não conhece correção; se
 * ele classificar a frase como relato de refeição, o servidor grava "calabresa"
 * como alimento NOVO e o dia conta em dobro — o mesmo efeito do bug de
 * 16/07/2026 (P10-001/002: "removeu o salame, mas registrou novamente os
 * outros quatro itens").
 *
 * Este detector é deliberadamente MAIS ESTREITO que `detectCorrectionIntent`
 * (que aceita "sem o bacon", "apenas 2", "troca"…): aqui um falso positivo faz
 * uma refeição real não ser registrada (revisão adversarial de 09/12/2026).
 * Por isso:
 *   - só contam PEDIDOS explícitos de mudar o registro (substitua/troca…por,
 *     corrige, apaga/exclui/remove/retira/cancela/desfaz, desconsidera,
 *     "digo," no começo, "registrei/escrevi errado", "quis dizer", "ou
 *     melhor", "não era…", "não é X, é Y");
 *   - verbo de consumo ou de treino na mesma mensagem ("comi", "corri",
 *     "fiz"…) ou acréscimo ("mais um", "também") anula: é relato;
 *   - passado narrado com acento ("excluí o açúcar", "substituí") é relato;
 *   - respostas curtas como "não, um pão francês" ou "era o de frango" NÃO
 *     contam: no app elas respondem às perguntas de foto do próprio roteador.
 *
 * Só é usado pelo roteador do app, e só sobre texto e transcrição de áudio:
 * foto é sempre refeição nova (Roberto, 07/07/2026: "Sempre q vier uma foto
 * deve ser uma refeição nova e não uma correção").
 */

function fold(text: string): string {
  return text
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase()
    .replace(/\s+/gu, ' ')
    .trim()
}

// Passado narrado com acento ("excluí o açúcar", "substituí o arroz") é relato,
// não pedido. Sem acento, "exclui"/"substitui" cai no imperativo e conta.
const NARRATED_PAST =
  /(?<!\p{L})(?:substitu[í]|subistitu[í]|exclu[í]|inclu[í]|removi|troquei|tirei|apaguei|corrigi|errei)(?!\p{L})/giu

// Pedidos explícitos de mudar o que já foi registrado.
const REQUEST: readonly RegExp[] = [
  /^digo\b/u, // "Digo, salame por calabresa" (16/07/2026)
  /\bsub(?:i)?stitu(?:a|am|ir|i|e)\b[^.?!]*\bp(?:or|el[oa]s?|ra|ara)\b/u, // "Subistitua o pepperoni por calabresa"
  /(?<!\bpedi (?:pra|para) )\b(?:troc(?:a|ar|que|quem)|troqu(?:e|em))\b[^.?!]*\bp(?:or|el[oa]s?|ra|ara)\b/u, // "troca o salame pela calabresa"
  /\bcorrig(?:e|ir)\b|\bcorrij(?:a|am)\b|\bcorrecao\b/u,
  /\b(?:apag(?:a|ar|ue)|exclu(?:i|ir|a)|delet(?:a|ar|e)|remov(?:e|er|a)|retir(?:a|ar|e)|cancel(?:a|ar|e)|desfa(?:z|zer|ca))\b/u,
  /\bdesconsider(?:a|ar|e)\b/u,
  /\b(?:registr|escrev|digit|mand|anot)\w* errad[oa]\b/u,
  /\b(?:quis|quer) dizer\b|\bou melhor\b/u,
  /\bnao era (?!(?:pra|para|muito|nem|tanto|bem|so)\b)/u, // "não era frito, era grelhado"
  /\bnao (?:e|eh) (?!(?:muito|nada|dia|so|bem|tanto|pouco|grande coisa)\b)[^.!?]{1,40}? (?:e|eh) [^.!?]/u, // "Não é achocolatado quente, é leite com whey" (07/05/2026)
]

// Um relato de consumo ou de treino na mesma mensagem fala mais alto: "Comi 2
// pães, digo, 3", "corri 5 km, troquei a esteira pela rua", "errei a dieta,
// comi uma coxinha". Melhor deixar uma correção passar do que barrar um relato.
const REPORT =
  /\bacabei de (?:comer|tomar|beber|almocar|jantar|lanchar|treinar|correr)\b|\b(?:comi|comemos|tomei|tomamos|bebi|bebemos|almocei|almocamos|jantei|jantamos|lanchei|merendei|belisquei|corri|treinei|caminhei|pedalei|nadei|malhei|fiz|joguei|dancei)\b/u
const ADDITION = /\bmais (?:um|uma|dois|duas|\d+)\b|\b(?:tambem|tb|tbm)\b/u

export function detectChatRecordCorrection(text: string): boolean {
  const t = fold(text.replace(NARRATED_PAST, ' '))
  if (!t) return false
  if (REPORT.test(t) || ADDITION.test(t)) return false
  return REQUEST.some((re) => re.test(t))
}

/** Resposta fixa do Flow quando a mensagem é correção e nada foi somado. */
export const CHAT_RECORD_CORRECTION_REPLY =
  'Isso parece uma correção de algo que já registrei, então não somei nada ao seu dia. Para corrigir uma refeição, toque no lápis ao lado do alimento: eu recalculo a refeição e o seu dia na hora. Se for algo novo, me conte o que você comeu ou fez, que eu registro.'

/**
 * C4 (paridade com o WhatsApp, W5; 2026-12-09): a troca de UM alimento que a
 * correção pede, para o app propor a edição com um toque ("Aplicar"), pela
 * mesma edição do lápis (`conversation.meal-edit.v1`, `save` de um registro).
 * Só lê frases que `detectChatRecordCorrection` já aceitou, e só a troca de
 * um alimento por outro: "Digo, salame por calabresa", "Subistitua o
 * pepperoni por calabresa no jantar", "troca o arroz por batata no almoço",
 * "nao eh pepperoni eh calabresa", "Não é achocolatado quente, é leite com
 * whey". O resto fica com o lápis (null):
 *   - retirar um item ou a refeição ("apaga o lanche da tarde"): a edição do
 *     lápis não apaga um item só; a refeição inteira sai pelo desfazer;
 *   - "quis dizer X" ou "registrei errado, foi X", sem o alimento de antes;
 *   - quantidade ("corrige o almoço, foi só 1 ovo");
 *   - preparo ("não era frito, era grelhado"), que trocaria o nome inteiro.
 */
export type ChatRecordMealType = 'cafe' | 'almoco' | 'lanche' | 'jantar' | 'ceia'
export interface ChatRecordCorrection {
  readonly kind: 'replace'
  readonly from: string
  readonly to: string
  readonly meal_type: ChatRecordMealType | null
}

const MEAL_WORDS: ReadonlyArray<readonly [RegExp, ChatRecordMealType]> = [
  [/^caf[eé](?: da manh[aã])?$/u, 'cafe'],
  [/^desjejum$/u, 'cafe'],
  [/^almo[cç]o$/u, 'almoco'],
  [/^lanche(?: da (?:manh[aã]|tarde|noite))?$/u, 'lanche'],
  [/^jantar$|^janta$/u, 'jantar'],
  [/^ceia$/u, 'ceia'],
]
function mealType(words: string): ChatRecordMealType | null {
  const w = words.trim()
  for (const [re, type] of MEAL_WORDS) if (re.test(w)) return type
  return null
}
const MEAL_PHRASE =
  /\s*,?\s*\b(?:n[oa]|d[oa]|para o|pro|pra)\s+(caf[eé](?: da manh[aã])?|desjejum|almo[cç]o|lanche(?: da (?:manh[aã]|tarde|noite))?|jantar|janta|ceia)(?!\p{L})(?: de hoje)?/u
const LEADING =
  /^(?:(?:o|a|os|as|um|uma|uns|umas|meu|minha|meus|minhas|esse|essa|esses|essas|aquele|aquela|este|esta)\s+)+/u
const TRAILING =
  /\s*(?:,?\s*(?:por favor|pf|pfv|por gentileza|obrigad[oa]|que (?:eu )?(?:registrei|mandei|escrevi|coloquei)|que (?:voc[eê] )?(?:registrou|anotou|colocou)|do registro|no registro|de hoje))+$/u
// Preparo não é alimento: "não era frito, era grelhado" trocaria o nome
// inteiro do item por "grelhado". Fica com o lápis.
const PREPARATION =
  /^(?:(?:bem|mal|meio)\s+)?(?:frit[oa]s?|grelhad[oa]s?|assad[oa]s?|cozid[oa]s?|crus?|crua|cru[oa]s|refogad[oa]s?|empanad[oa]s?|cozid[oa] no vapor|no vapor|na air ?fryer|na airfryer|ensopad[oa]s?|integral|light|zero|diet|quente|fri[oa]|gelad[oa])$/u

// Revisão adversarial de 09/12/2026: o nome trocado não pode carregar o resto
// da frase. Conectivo, motivo, tempo, quantidade ou "por" em outro sentido
// ("um pão por dia", "por cima", "pelo menos") derrubam a proposta.
const NOT_A_FOOD =
  /(?<!\p{L})(?:n[aã]o|nada|tudo|isso|ele|ela|registro|refei[cç][aã]o|e|é|eh|ou|por|pel[oa]s?|para|pra|porque|pq|que|mas|pode|ontem|hoje|amanh[aã]|dia|dias|semana|m[eê]s|cima|baixo|menos|mais|favor|vez|vezes|conta|enquanto|causa|errad[oa]|escrit[oa]|hor[aá]rio|hora|horas)(?!\p{L})|\d/u
// A troca vale para o dia de hoje: outro dia fica com o lápis daquele dia.
const OTHER_DAY =
  /(?<!\p{L})(?:ontem|anteontem|amanh[aã]|segunda|ter[cç]a|quarta|quinta|sexta|s[aá]bado|domingo|semana passada)(?!\p{L})|\d{1,2}\/\d{1,2}/u

function clean(raw: string): string | null {
  const value = raw
    .replace(/[.!?;:]+$/u, '')
    .replace(TRAILING, '')
    .replace(LEADING, '')
    .replace(/[\s,]+$/u, '')
    .trim()
  if (!value || value.length > 60 || value.split(' ').length > 5) return null
  // "café" sozinho é a bebida; "café da manhã" é a refeição.
  if (mealType(value) !== null && !/^caf[eé]$/u.test(value)) return null
  if (PREPARATION.test(value) || NOT_A_FOOD.test(value)) return null
  return value
}

/** A primeira oração da mensagem: "…no jantar, por favor. Não percebi q…" */
function firstSentence(text: string): string {
  return (text.split(/(?<=[.!?])\s+|\n/u)[0] ?? '').trim()
}

const REPLACE_FORMS: readonly RegExp[] = [
  /^(?:digo|ou melhor)\s*[,:]?\s+(?<from>.+?)\s+(?:por|pel[oa]s?)\s+(?<to>.+)$/u,
  /(?<!\p{L})(?:sub(?:i)?stitu(?:a|am|ir|i|e)|troc(?:a|ar|que|quem)|troqu(?:e|em))\s+(?<from>.+?)\s+(?:por|pel[oa]s?|pra|para)\s+(?<to>.+)$/u,
  /(?<!\p{L})n[aã]o era\s+(?<from>.+?)\s*[,;]\s*(?:e\s+sim|era|foi)\s+(?<to>.+)$/u,
  // O segundo "é" precisa de acento, ou de vírgula antes: em "não é arroz e
  // feijão, é macarrão" o "e" é conectivo.
  /(?<!\p{L})n[aã]o (?:[eé]|eh)\s+(?<from>.+?)(?:\s*[,;]\s*(?:[eé]|eh)|\s+(?:é|eh))\s+(?<to>.+)$/u,
]

export function parseChatRecordCorrection(text: string): ChatRecordCorrection | null {
  if (!detectChatRecordCorrection(text)) return null
  const sentence = firstSentence(text.toLowerCase().replace(/\s+/gu, ' '))
    .replace(/(?<!\p{L})(?:por favor|por gentileza)(?!\p{L})/gu, ' ')
    .replace(/\s+/gu, ' ')
    .trim()
  if (!sentence || OTHER_DAY.test(sentence)) return null
  const meal = MEAL_PHRASE.exec(sentence)
  const meal_type = meal?.[1] ? mealType(meal[1]) : null
  const body = meal
    ? `${sentence.slice(0, meal.index)} ${sentence.slice(meal.index + meal[0].length)}`
    : sentence
  const flat = body.replace(/\s+/gu, ' ').trim()
  // Uma troca só: um segundo "por"/"pelo" ou outra refeição é outro pedido.
  if (MEAL_PHRASE.test(flat)) return null
  if ((flat.match(/(?<!\p{L})(?:por|pel[oa]s?)(?!\p{L})/gu) ?? []).length > 1) return null
  for (const form of REPLACE_FORMS) {
    const groups = form.exec(flat)?.groups
    if (!groups?.from || !groups.to) continue
    const from = clean(groups.from)
    // Depois da vírgula vem comentário: "por calabresa, estava escrito errado".
    const to = clean(groups.to.split(/\s*[,;]\s*/u)[0] ?? '')
    if (!from || !to || fold(from) === fold(to)) return null
    return { kind: 'replace', from, to, meal_type }
  }
  return null
}

/**
 * A regra que o app segue para aplicar a troca, escrita aqui para travar o
 * caso de 16/07 por teste: entre as refeições de HOJE (só a do `meal_type`,
 * se a frase disse), o item cujo nome começa por uma palavra de `from` e
 * contém todas elas, plural ou não ("salame" acha "salame fatiado"; "queijo"
 * não acha "pão de queijo"). Precisa ser UM só e ter quantidade em
 * gramas; senão, nada (sem botão: só o lápis). A edição troca apenas esse
 * registro, mantendo a quantidade: os outros itens da refeição não são
 * recalculados (o 16/07 apagou o salame e somou de novo os outros quatro).
 */
export interface ChatRecordCorrectionMealItem {
  readonly id: string
  readonly food_name: string
  readonly quantity_g: number | null
}
export interface ChatRecordCorrectionMeal {
  readonly meal_type: string | null
  readonly items: readonly ChatRecordCorrectionMealItem[]
}
export interface ChatRecordCorrectionEdit {
  readonly record_id: string
  readonly before: string
  readonly items: readonly [{ readonly food_name: string; readonly quantity_g: number }]
}
function words(text: string): string[] {
  return fold(text)
    .split(/[^\p{L}\p{N}]+/u)
    .filter((w) => w.length > 0 && !['de', 'do', 'da', 'dos', 'das', 'com', 'e'].includes(w))
    .map((w) => (w.length > 3 && w.endsWith('s') ? w.slice(0, -1) : w)) // "ovos" = "ovo"
}
export function chatRecordCorrectionEdit(
  meals: readonly ChatRecordCorrectionMeal[],
  correction: ChatRecordCorrection,
): ChatRecordCorrectionEdit | null {
  const wanted = words(correction.from)
  if (wanted.length === 0) return null
  const found = meals
    .filter((meal) => correction.meal_type === null || meal.meal_type === correction.meal_type)
    .flatMap((meal) => meal.items)
    .filter((item) => {
      const name = words(item.food_name)
      const have = new Set(name)
      // O núcleo do item tem de estar no pedido: "queijo" não acha "pão de
      // queijo", "leite" não acha "café com leite".
      return name[0] !== undefined && wanted.includes(name[0]) && wanted.every((w) => have.has(w))
    })
  const item = found.length === 1 ? found[0] : undefined
  if (!item || item.quantity_g === null || !(item.quantity_g > 0)) return null
  return {
    record_id: item.id,
    before: item.food_name,
    items: [{ food_name: correction.to, quantity_g: item.quantity_g }],
  }
}
