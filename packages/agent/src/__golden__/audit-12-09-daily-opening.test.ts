/** Audit 2026-12-09 (paridade com o WhatsApp, W7/C5): the Flow's first message
 * of the day. Exact cases from the group export:
 * - P07-095 (19/05 16:46), Roberto's template: "Bom dia, {nome}! Seu déficit de
 *   ontem foi {deficit_ontem} kcal. Hoje, sua meta é {meta_diaria_kcal} kcal e
 *   {meta_diaria_proteina_g} g de proteína. Quando quiser, me envie sua primeira
 *   refeição… Sua progressão na meta de 7.700 kcal para perder 1 kg é
 *   {progresso…} Disciplina não grita, repete, {nome}."
 * - Roberto 22/05 (realDailyDeficit): programado 500, saldo −397 → 897, não 397.
 * - W7 "Medir": bloco 5.100 de 7.700.
 * - P07-057: dia sem refeição nem treino não credita.
 * - P06-010: o bloco acumulado nunca é o "déficit de ontem".
 * - P06-024: não perguntar do sono.
 * - Erika 27/05: consumido 0 e dia aberto não vira "fechou com 500 de déficit".
 * - Paulo 17/06: excedente é o número da comida (1.579 − 1.037 = 542), não o NET.
 * - 19/05, o exemplo do Roberto no CALCULO-MPP §2b (500 − 233 + 565 = 832): no
 *   bom dia do WhatsApp o excedente de comida acima de 100 kcal é dito como
 *   comida (engagement-sender.ts, audit 06-18); o bloco credita os 832.
 */
import { describe, expect, it } from 'vitest'
import {
  buildDailyOpening,
  type DailyOpeningInput,
  type DailyOpeningYesterday,
} from '../daily-opening.js'

const OWNER = '0e5f8a5c-2f0a-4c55-9a7d-6f4f1d3b9a01'
const SHOW_ALL = {
  calories_target: true,
  protein_target: true,
  yesterday_balance: true,
  block: true,
  incentive: true,
}
function yesterday(over: Partial<DailyOpeningYesterday> = {}): DailyOpeningYesterday {
  return {
    local_date: '2026-05-21',
    day_closed: true,
    day_status: 'complete',
    current_protocol: 'recomposicao',
    calories_consumed: 1446,
    calories_target: 1843,
    // consumido − meta − exercício = 1446 − 1843 − 0
    daily_balance: -397,
    exercise_calories: 0,
    exercise_energy_complete: true,
    ...over,
  }
}
function input(over: Partial<DailyOpeningInput> = {}): DailyOpeningInput {
  return {
    ownerId: OWNER,
    localDate: '2026-05-22',
    localHour: 7,
    locale: 'pt-BR',
    firstName: 'Roberto',
    yesterday: yesterday(),
    designDeficit: 500,
    today: { calories_kcal: 1843, protein_g: 149 },
    progress: { deficit_block: 5100, blocks_completed: 0 },
    blockCompletedYesterday: false,
    show: SHOW_ALL,
    ...over,
  }
}
const lines = (text: string) => text.split('\n')

describe('P07-095: the template of 19/05 (placeholders), filled with the 22/05 example', () => {
  it('greets, gives the real deficit (897, not 397), today targets, invite and the 7.700 block', () => {
    const opening = buildDailyOpening(input())
    expect(lines(opening.text).slice(0, 5)).toEqual([
      'Bom dia, Roberto!',
      'Seu déficit de ontem foi de 897 kcal.',
      'Hoje, sua meta é de 1.843 kcal e 149 g de proteína.',
      'Quando quiser, me envie sua primeira refeição.',
      'Sua progressão no bloco de 7.700 kcal (cerca de 1 kg) está em 5.100 kcal (66%). Faltam 2.600 kcal.',
    ])
    expect(opening.text).not.toContain('397')
    expect(opening.facts.yesterday).toEqual({
      local_date: '2026-05-21',
      verdict: 'deficit',
      kcal: 897,
    })
    expect(opening.facts.block).toMatchObject({ current_kcal: 5100, percentage: 66 })
  })
  it('ends with one curated incentive that changes by day and repeats on the same day', () => {
    const a = buildDailyOpening(input())
    const again = buildDailyOpening(input())
    const other = buildDailyOpening(
      input({ localDate: '2026-05-23', yesterday: yesterday({ local_date: '2026-05-22' }) }),
    )
    expect(a.facts.incentive_id).not.toBeNull()
    expect(lines(a.text)).toHaveLength(6)
    expect(again.text).toBe(a.text)
    expect(other.facts.incentive_id).not.toBe(a.facts.incentive_id)
  })
  it('credits the workout in words but keeps the number as the block counts it', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ exercise_calories: 300, daily_balance: -697 }) }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Seu déficit de ontem foi de 1.197 kcal. O treino ajudou nesse total.',
    )
  })
})

describe('days the closer did not credit are never told as a deficit', () => {
  it('P07-057: no meal and no workout', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ calories_consumed: 0, daily_balance: 0 }) }),
    )
    expect(lines(opening.text)[1]).toBe('Ontem não teve registro, então o dia não entrou no bloco.')
    expect(opening.text).not.toMatch(/déficit de ontem/u)
  })
  it('Erika 27/05: nothing eaten and the day still open', () => {
    const opening = buildDailyOpening(
      input({
        yesterday: yesterday({
          calories_consumed: 0,
          daily_balance: 0,
          day_closed: false,
          day_status: 'pending_close',
        }),
      }),
    )
    expect(opening.facts.yesterday.verdict).toBe('not_closed')
    expect(opening.text).not.toMatch(/déficit|500/u)
  })
  it('a meal left open closes incomplete and credits 0', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ day_status: 'incomplete_no_response' }) }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Ontem ficou refeição sem registro, então o dia não entrou no bloco.',
    )
  })
  it('less than half of the target: a complete day credits only the planned deficit (§3)', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ calories_consumed: 800, daily_balance: -1043 }) }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Ontem o registro ficou abaixo da metade da meta, então o bloco contou só o déficit planejado de 500 kcal.',
    )
    expect(opening.facts.yesterday).toMatchObject({ verdict: 'under_registered', kcal: 500 })
    expect(opening.text).not.toContain('1.543')
  })
  it('less than half of the target on a day not complete credits 0', () => {
    const opening = buildDailyOpening(
      input({
        yesterday: yesterday({
          calories_consumed: 800,
          daily_balance: -1043,
          day_status: 'pending_close',
        }),
      }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Ontem o registro ficou abaixo da metade da meta, então o dia não entrou no bloco.',
    )
    expect(opening.facts.yesterday).toMatchObject({ verdict: 'under_registered', kcal: 0 })
  })
  it('a workout of unknown expenditure alone is a record, not an empty day', () => {
    const opening = buildDailyOpening(
      input({
        yesterday: yesterday({
          calories_consumed: 0,
          exercise_calories: 0,
          exercise_energy_complete: false,
          daily_balance: -1843,
        }),
      }),
    )
    expect(opening.facts.yesterday.verdict).toBe('energy_unknown')
  })
  it('recomposição without a target says nothing about yesterday', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ calories_target: null, daily_balance: 1446 }) }),
    )
    expect(opening.facts.yesterday.verdict).toBe('not_closed')
    expect(opening.text).not.toMatch(/manutenção|1\.446/u)
  })
  it('a workout without known expenditure credits 0', () => {
    const opening = buildDailyOpening(
      input({ yesterday: yesterday({ exercise_energy_complete: false }) }),
    )
    expect(opening.facts.yesterday.verdict).toBe('energy_unknown')
    expect(opening.text).not.toContain('897')
  })
  it('a missing or other-date row says nothing about yesterday', () => {
    for (const y of [null, yesterday({ local_date: '2026-05-19' })]) {
      const opening = buildDailyOpening(input({ yesterday: y }))
      expect(opening.facts.yesterday.verdict).toBe('not_closed')
      expect(lines(opening.text)[1]).toBe('Hoje, sua meta é de 1.843 kcal e 149 g de proteína.')
    }
  })
})

describe('food is consumed − target; exercise never frees food (CALCULO-MPP §2a)', () => {
  it('Paulo 17/06: the excess is the food number, 542, not the NET with exercise', () => {
    const opening = buildDailyOpening(
      input({
        yesterday: yesterday({
          calories_consumed: 1579,
          calories_target: 1037,
          exercise_calories: 82,
          daily_balance: 460,
        }),
      }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Ontem a alimentação passou 542 kcal da meta. O treino de 82 kcal acelera o bloco, mas não libera comer mais.',
    )
    expect(opening.text).not.toContain('460')
  })
  it('19/05, the §2b example: food 233 over the target, workout 565, block +832', () => {
    // consumido − meta = 233; daily_balance = 233 − 565 = −332; crédito 500 + 332 = 832.
    const opening = buildDailyOpening(
      input({
        localDate: '2026-05-20',
        yesterday: yesterday({
          local_date: '2026-05-19',
          calories_consumed: 1809,
          calories_target: 1576,
          exercise_calories: 565,
          daily_balance: -332,
        }),
      }),
    )
    expect(lines(opening.text)[1]).toBe(
      'Ontem a alimentação passou 233 kcal da meta. O treino de 565 kcal acelera o bloco, mas não libera comer mais.',
    )
    expect(opening.facts.yesterday).toMatchObject({ verdict: 'over_target', kcal: 233 })
  })
})

describe('P06-010 and P06-024', () => {
  it('the block total is never yesterday’s deficit, and sleep is never asked', () => {
    const opening = buildDailyOpening(
      input({ progress: { deficit_block: 2152, blocks_completed: 0 } }),
    )
    expect(lines(opening.text)[1]).toBe('Seu déficit de ontem foi de 897 kcal.')
    expect(opening.text).toContain('está em 2.152 kcal')
    expect(opening.text).not.toMatch(/sono|dormiu|sleep/iu)
  })
  it('announces a block completed yesterday', () => {
    const opening = buildDailyOpening(
      input({
        progress: { deficit_block: 340, blocks_completed: 2 },
        blockCompletedYesterday: true,
      }),
    )
    expect(opening.text).toContain(
      'Você completou o bloco 2 ontem: na teoria, cerca de 2 kg no total.',
    )
  })
})

describe('the current clinical policy and the objective decide what is said', () => {
  it('a pause keeps only the greeting and the invite', () => {
    const opening = buildDailyOpening(
      input({
        show: {
          calories_target: false,
          protein_target: false,
          yesterday_balance: false,
          block: false,
          incentive: false,
        },
      }),
    )
    expect(opening.text).toBe('Bom dia, Roberto!\nQuando quiser, me envie sua primeira refeição.')
    expect(opening.facts).toMatchObject({
      yesterday: { verdict: 'hidden', kcal: null },
      today: { calories_kcal: null, protein_g: null },
      block: null,
      incentive_id: null,
    })
  })
  it('ganho de massa: food of yesterday only, no deficit and no block', () => {
    const opening = buildDailyOpening(
      input({
        designDeficit: 0,
        yesterday: yesterday({
          current_protocol: 'ganho_massa',
          calories_consumed: 2900,
          calories_target: 2800,
          daily_balance: 100,
        }),
        today: { calories_kcal: 2800, protein_g: 160 },
      }),
    )
    expect(lines(opening.text)[1]).toBe('Ontem você consumiu 2.900 de 2.800 kcal.')
    expect(opening.text).not.toMatch(/déficit|bloco/u)
    expect(opening.facts.block).toBeNull()
  })
  it('greets by the local hour and without a name when there is none', () => {
    expect(lines(buildDailyOpening(input({ localHour: 14, firstName: null })).text)[0]).toBe(
      'Boa tarde!',
    )
    expect(lines(buildDailyOpening(input({ localHour: 21 })).text)[0]).toBe('Boa noite, Roberto!')
  })
})

/** iPhone, 10/12/2026: "Ontem você consumiu 666 kcal" looked like today's total.
 * It was yesterday's: on 09/12 eggs + bread (298.9) and chicken + rice (367.1)
 * closed at 666, and the same two meals sent again on 10/12 made that day 666
 * too until the apple. The stored opening carries the closed row of 09/12. */
describe('audit 12-10: yesterday is the closed row of yesterday, never the open day', () => {
  const closed = yesterday({
    local_date: '2026-12-09',
    current_protocol: 'ganho_massa',
    calories_consumed: 666,
    calories_target: 2988,
    daily_balance: -2322,
  })
  const day = { localDate: '2026-12-10', today: { calories_kcal: 2988, protein_g: 144.9 } }
  it('tells the 666 kcal of 09/12 on 10/12', () => {
    const opening = buildDailyOpening(input({ ...day, yesterday: closed }))
    expect(lines(opening.text)[1]).toBe('Ontem você consumiu 666 de 2.988 kcal.')
    expect(opening.facts.yesterday.local_date).toBe('2026-12-09')
  })
  it('says nothing about yesterday when the row handed over is the open day', () => {
    const opening = buildDailyOpening(
      input({ ...day, yesterday: { ...closed, local_date: '2026-12-10', day_closed: false } }),
    )
    expect(opening.text).not.toMatch(/Ontem|666/u)
    expect(opening.facts.yesterday).toMatchObject({ local_date: null, kcal: null })
  })
})
