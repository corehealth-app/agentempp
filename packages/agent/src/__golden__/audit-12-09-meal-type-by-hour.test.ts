/**
 * Audit 2026-12-09 — W8: o tipo da refeição sai do horário, sem perguntar.
 *
 * Prints do grupo do projeto:
 *   - P09-072 (10/07/2026 11:13, Roberto): "Eu mandei uma refeição às 20:13,
 *     q seria o jantar, mas mesmo assim ele continua não identificando como
 *     jantar" / "Identificou como lanche".
 *   - P09-074 (10/07/2026 11:21, decisão): mensurar por horário — café, almoço,
 *     café da tarde, jantar e ceia de madrugada. Roberto: "O mínimo de ajuste
 *     q o usuário tiver q fazer, melhor".
 *   - P09-075 (10/07/2026 11:40): 23:19 "200 ml de leite com 1 colher de café
 *     solúvel" registrado como "Lanche".
 *
 * No app, quando duas janelas pessoais se sobrepunham, o texto não era
 * registrado e voltava `meal_type_required` (a pessoa tinha de dizer o tipo).
 * Agora vale a janela fixa do horário, e a troca é pelo lápis.
 *
 * > RC P09-072 — variante "uma única janela pessoal de lanche cobre 20h" NÃO
 * > coberta: a rotina própria da pessoa continua decidindo nesse caso. Mudar a
 * > autoridade da rotina pessoal é decisão de produto (pendência da audit
 * > 2026-12-09).
 * > RC P09-075 — "o dia tem que fechar no fuso da pessoa" é coberto pelo
 * > fechamento por fuso do servidor, não por este teste.
 */
import { describe, expect, it } from 'vitest'
import {
  type PersonalMealWindows,
  resolveConversationMealTypeByHour,
} from '../personal-meal-windows.js'
import { getLocalHour } from '../timezone-utils.js'

type Meal = 'cafe' | 'almoco' | 'lanche' | 'jantar' | 'ceia'

function windows(...entries: Array<[Meal, number, number]>): PersonalMealWindows {
  return {
    windows: new Map(
      entries.map(([meal_type, p10, p90]) => [
        meal_type,
        { meal_type, p10, p90, sample_count: 10, distinct_day_count: 10 },
      ]),
    ),
    totalLogs: entries.length * 10,
  }
}

const SAO_PAULO = 'America/Sao_Paulo'

describe('audit 2026-12-09 — tipo da refeição pelo horário (W8)', () => {
  it('P09-072: refeição às 20:13 com lanche e jantar sobrepostos vira jantar, sem pergunta', () => {
    // 10/07/2026 20:13 em São Paulo = 23:13Z.
    const hour = getLocalHour(SAO_PAULO, new Date('2026-07-10T23:13:00Z'))
    expect(hour).toBe(20)
    const routine = windows(['lanche', 16, 20], ['jantar', 19, 22])
    expect(resolveConversationMealTypeByHour(hour, routine)).toBe('jantar')
  })

  it('P09-075: "200 ml de leite com 1 colher de café solúvel" às 23:19 vira ceia', () => {
    const hour = getLocalHour(SAO_PAULO, new Date('2026-07-11T02:19:00Z'))
    expect(hour).toBe(23)
    expect(resolveConversationMealTypeByHour(hour, windows())).toBe('ceia')
    // Mesmo com rotinas sobrepostas na noite, o horário fixo decide.
    expect(
      resolveConversationMealTypeByHour(hour, windows(['lanche', 21, 23], ['jantar', 20, 23])),
    ).toBe('ceia')
  })

  it('P09-074: cada faixa fixa de horário tem um tipo, de madrugada é ceia', () => {
    const none = windows()
    expect(resolveConversationMealTypeByHour(7, none)).toBe('cafe')
    expect(resolveConversationMealTypeByHour(12, none)).toBe('almoco')
    expect(resolveConversationMealTypeByHour(16, none)).toBe('lanche')
    expect(resolveConversationMealTypeByHour(20, none)).toBe('jantar')
    expect(resolveConversationMealTypeByHour(2, none)).toBe('ceia')
  })

  it('nunca devolve vazio para nenhuma hora, com ou sem sobreposição', () => {
    const overlapping = windows(['almoco', 11, 15], ['lanche', 13, 17], ['jantar', 16, 22])
    for (let hour = 0; hour < 24; hour++) {
      expect(resolveConversationMealTypeByHour(hour, overlapping)).toBeTruthy()
    }
  })

  it('uma janela pessoal única continua decidindo (rotina própria)', () => {
    expect(resolveConversationMealTypeByHour(16, windows(['almoco', 13, 17]))).toBe('almoco')
  })
})
