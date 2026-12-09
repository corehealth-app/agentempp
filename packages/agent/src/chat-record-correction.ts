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
  /(?<!\bpedi (?:pra|para) )\btroc(?:a|ar|que|quem)\b[^.?!]*\bp(?:or|el[oa]s?|ra|ara)\b/u, // "troca o salame pela calabresa"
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
