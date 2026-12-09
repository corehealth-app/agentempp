/** Audit 2026-12-09 (paridade com o WhatsApp, W5/C4): what a typed correction
 * asks for, so the app can propose the edit of ONE item. Exact phrases:
 * - 16/07/2026 11:05 (P10-001/002): "Subistitua o pepperoni por calabresa no
 *   jantar, por favor. Não percebi q estava escrito pepperoni" — the record said
 *   "salame fatiado", so the app finds no "pepperoni" and offers no button;
 *   then "Digo, salame por calabresa" — "salame" finds "salame fatiado".
 * - 07/05/2026: "Não é achocolatado quente, é leite com whey".
 * Anything not clearly one item stays with the pencil (null).
 */
import { describe, expect, it } from 'vitest'
import {
  type ChatRecordCorrectionMeal,
  chatRecordCorrectionEdit,
  parseChatRecordCorrection,
} from '../chat-record-correction.js'

describe('C4: corrections that name one item', () => {
  it('16/07, first message: pepperoni → calabresa, at dinner; the tail sentence is ignored', () => {
    expect(
      parseChatRecordCorrection(
        'Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi q estava escrito pepperoni',
      ),
    ).toEqual({ kind: 'replace', from: 'pepperoni', to: 'calabresa', meal_type: 'jantar' })
  })
  it('16/07, second message: "Digo, salame por calabresa"', () => {
    expect(parseChatRecordCorrection('Digo, salame por calabresa')).toEqual({
      kind: 'replace',
      from: 'salame',
      to: 'calabresa',
      meal_type: null,
    })
  })
  it('07/05: "Não é achocolatado quente, é leite com whey"', () => {
    expect(parseChatRecordCorrection('Não é achocolatado quente, é leite com whey')).toEqual({
      kind: 'replace',
      from: 'achocolatado quente',
      to: 'leite com whey',
      meal_type: null,
    })
  })
  it.each([
    ['troca o arroz por batata no almoço', 'arroz', 'batata', 'almoco'],
    ['Troca o salame pela calabresa', 'salame', 'calabresa', null],
    ['Subistitui pepperoni por calabresa', 'pepperoni', 'calabresa', null],
    ['nao eh pepperoni eh calabresa', 'pepperoni', 'calabresa', null],
    [
      'substitua o pão francês por pão integral no café da manhã',
      'pão francês',
      'pão integral',
      'cafe',
    ],
  ] as const)('%s', (text, from, to, meal_type) => {
    expect(parseChatRecordCorrection(text)).toEqual({ kind: 'replace', from, to, meal_type })
  })
})

describe('C4: everything else stays with the pencil', () => {
  it.each([
    // removing: the pencil edit replaces a record, it does not delete one
    'remove o queijo do jantar',
    'exclui o pão que eu registrei',
    // the whole meal, not an item
    'apaga o lanche da tarde',
    'Exclui o café de hoje',
    'cancela o lanche',
    'desfaz o último registro',
    // no item of before, or a quantity
    'quis dizer calabresa',
    'Escrevi errado, é calabresa',
    'registrei errado, foi frango grelhado',
    'corrige o almoço, foi só 1 ovo',
    // a preparation would rename the whole item
    'não era frito, era grelhado',
    'não é cozido, é frito',
    // reports, not corrections (detector golden of 09/12)
    'Comi 2 pães, digo, 3 pães',
    'Troquei o arroz por batata doce e comi 150 g',
    'Pedi pra trocar a batata por salada no restaurante: filé com salada',
    'Lanche: banana com aveia, excluí o açúcar',
    'Comi pizza de calabresa',
  ])('%s', (text) => {
    expect(parseChatRecordCorrection(text)).toBeNull()
  })
})

// The dinner of 16/07/2026 11:05 as the record had it (names and grams only).
const DINNER_16_07: ChatRecordCorrectionMeal = {
  meal_type: 'jantar',
  items: [
    { id: '00000000-0000-4000-8000-000000000001', food_name: 'rap10', quantity_g: 35 },
    { id: '00000000-0000-4000-8000-000000000002', food_name: 'ovo cozido', quantity_g: 100 },
    { id: '00000000-0000-4000-8000-000000000003', food_name: 'salame fatiado', quantity_g: 60 },
    { id: '00000000-0000-4000-8000-000000000004', food_name: 'tomate cereja', quantity_g: 40 },
    { id: '00000000-0000-4000-8000-000000000005', food_name: 'queijo derretido', quantity_g: 30 },
  ],
}
const LUNCH: ChatRecordCorrectionMeal = {
  meal_type: 'almoco',
  items: [
    { id: '00000000-0000-4000-8000-000000000011', food_name: 'arroz branco', quantity_g: 150 },
    { id: '00000000-0000-4000-8000-000000000012', food_name: 'salame', quantity_g: 20 },
  ],
}

describe('C4: the edit the app sends for 16/07 (only the salame record changes)', () => {
  it('"Subistitua o pepperoni…": no item has "pepperoni", so no button (the pencil)', () => {
    const asked = parseChatRecordCorrection(
      'Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi q estava escrito pepperoni',
    )
    expect(asked).not.toBeNull()
    if (asked) expect(chatRecordCorrectionEdit([DINNER_16_07], asked)).toBeNull()
  })
  it('"Digo, salame por calabresa": one save of the salame record, same 60 g', () => {
    const asked = parseChatRecordCorrection('Digo, salame por calabresa')
    expect(asked).not.toBeNull()
    if (asked)
      expect(chatRecordCorrectionEdit([DINNER_16_07], asked)).toEqual({
        record_id: '00000000-0000-4000-8000-000000000003',
        before: 'salame fatiado',
        items: [{ food_name: 'calabresa', quantity_g: 60 }],
      })
  })
  it('two "salame" items in the day and no meal named: ambiguous, no button', () => {
    const asked = parseChatRecordCorrection('Digo, salame por calabresa')
    if (asked) expect(chatRecordCorrectionEdit([LUNCH, DINNER_16_07], asked)).toBeNull()
  })
  it('the meal named in the phrase settles it', () => {
    const asked = parseChatRecordCorrection('troca o salame por calabresa no jantar')
    expect(asked && chatRecordCorrectionEdit([LUNCH, DINNER_16_07], asked)?.record_id).toBe(
      '00000000-0000-4000-8000-000000000003',
    )
  })
  it('an item without grams (shown in units only) gets no button', () => {
    const asked = parseChatRecordCorrection('Digo, salame por calabresa')
    const units: ChatRecordCorrectionMeal = {
      meal_type: 'jantar',
      items: [
        { id: '00000000-0000-4000-8000-000000000021', food_name: 'salame', quantity_g: null },
      ],
    }
    if (asked) expect(chatRecordCorrectionEdit([units], asked)).toBeNull()
  })
})

// Adversarial review of 09/12/2026: each phrase the first parser got wrong.
describe('C4 review: the swapped name never carries the rest of the phrase', () => {
  it.each([
    // another day: the edit only touches today's records (HIGH 1)
    'troca o frango por peixe no jantar de ontem',
    'troca o arroz por batata ontem no jantar',
    'Digo, salame por calabresa no almoço de segunda',
    // two requests or a trailing clause inside the name (HIGH 2)
    'Troca o arroz por batata e o feijão por salada',
    'Troca o arroz por batata no almoço, e o feijão por salada no jantar',
    'troca o arroz por feijão no almoço e no jantar',
    'troca o arroz por batata porque o arroz acabou',
    'troca o arroz por batata pq errei',
    'substitui o leite por leite sem lactose por causa da alergia',
    // "e" is a connective, not "é" (HIGH 3)
    'Não é arroz e feijão, é macarrão',
    'Não é pão com manteiga e café, é tapioca',
    // quantities go to the pencil (MEDIUM 4)
    'troca o arroz por 150g de batata doce',
    'troca o pão por 2 fatias de pão integral',
    'Digo, 2 ovos por 3 claras',
    'troca 1 ovo por 2 ovos',
    'não é 100g, é 200g',
    // "por" in another sense (MEDIUM 6)
    'Digo, um pão por dia',
    'ou melhor, arroz por cima do feijão',
    'troca o arroz pelo menos por batata',
    'troca o horário do lanche para 16h',
    'não é pra hoje, é pra amanhã',
  ])('%s', (text) => {
    expect(parseChatRecordCorrection(text)).toBeNull()
  })
  it.each([
    // a comment after the comma is not part of the name
    [
      'Subistitua o pepperoni por calabresa no jantar, estava escrito errado',
      'pepperoni',
      'calabresa',
      'jantar',
    ],
    ['Troca o suco por água, o suco tinha açúcar', 'suco', 'água', null],
    ['Troca o arroz por batata, pode ser?', 'arroz', 'batata', null],
    ['troca o pão por pão integral, mas mantém a manteiga', 'pão', 'pão integral', null],
    ['Substitui por favor o arroz por batata', 'arroz', 'batata', null],
    // LOW: "troque", and "café" alone is the drink
    ['Troque o arroz por batata', 'arroz', 'batata', null],
    ['troca o café por chá', 'café', 'chá', null],
  ] as const)('%s', (text, from, to, meal_type) => {
    expect(parseChatRecordCorrection(text)).toEqual({ kind: 'replace', from, to, meal_type })
  })
})

describe('C4 review: the item must be the food asked for, not one that contains it', () => {
  const day = (items: ChatRecordCorrectionMeal['items']): ChatRecordCorrectionMeal[] => [
    { meal_type: 'lanche', items },
  ]
  it('"queijo" does not pick "pão de queijo"', () => {
    const asked = parseChatRecordCorrection('troca o queijo por requeijão')
    expect(asked).not.toBeNull()
    if (asked)
      expect(
        chatRecordCorrectionEdit(
          day([
            {
              id: '00000000-0000-4000-8000-000000000031',
              food_name: 'pão de queijo',
              quantity_g: 80,
            },
          ]),
          asked,
        ),
      ).toBeNull()
  })
  it('"leite" does not pick "café com leite"', () => {
    const asked = parseChatRecordCorrection('troca o leite por leite de amêndoas')
    expect(asked).not.toBeNull()
    if (asked)
      expect(
        chatRecordCorrectionEdit(
          day([
            {
              id: '00000000-0000-4000-8000-000000000032',
              food_name: 'café com leite',
              quantity_g: 200,
            },
          ]),
          asked,
        ),
      ).toBeNull()
  })
  it('"ovo" picks "ovos mexidos" (plural)', () => {
    const asked = parseChatRecordCorrection('troca o ovo por omelete')
    expect(
      asked &&
        chatRecordCorrectionEdit(
          day([
            {
              id: '00000000-0000-4000-8000-000000000033',
              food_name: 'ovos mexidos',
              quantity_g: 100,
            },
          ]),
          asked,
        )?.record_id,
    ).toBe('00000000-0000-4000-8000-000000000033')
  })
})
