/**
 * Golden P07-092 (18/05, print 4171, elogiado: "resolve o problema de dobrar
 * as refeições por correções"). O agente perguntou às 12h37:
 * "Você já registrou um almoço leve (salada) há pouco. Esse prato é o almoço
 * de verdade (e quer adicionar) ou foi uma correção do que registrei antes?"
 * e o prato novo era arroz branco cozido 150 g, feijão carioca cozido 200 g,
 * bife grelhado 150 g e cebola refogada 30 g.
 *
 * > RC P07-092 — o print não diz a hora da salada ("há pouco"); o teste usa
 * > 12h15. Responder "adiciona"/"corrige" digitando, em vez do botão, NÃO
 * > coberta nesta mudança (pendência da audit 2026-12-09).
 */
import { describe, expect, it } from 'vitest'
import {
  MEAL_ADD_OR_CORRECT_WINDOW_MS,
  type MealAddOrCorrectItem,
  mealAddOrCorrectQuestion,
} from '../meal-add-or-correct'

const NOW = new Date('2026-05-18T12:37:00-03:00')
const SALADA: MealAddOrCorrectItem = {
  id: 'a1b2c3d4-0000-4000-8000-000000000001',
  food_name: 'salada',
  meal_type: 'almoco',
  logged_at: '2026-05-18T12:15:00-03:00',
}
const CAFE: MealAddOrCorrectItem = {
  id: 'a1b2c3d4-0000-4000-8000-000000000002',
  food_name: 'leite com whey',
  meal_type: 'cafe',
  logged_at: '2026-05-18T07:40:00-03:00',
}
const LUNCH = { meal_type: 'almoco' }

describe('P07-092 — "Adiciono ou corrijo?"', () => {
  it('o almoço de verdade depois da salada: pergunta, e "Corrigir" apaga só a salada', () => {
    const question = mealAddOrCorrectQuestion([CAFE, SALADA], LUNCH, NOW)
    expect(question).toEqual({
      kind: 'add_or_correct',
      meal_type: 'almoco',
      text: 'Você já registrou um almoço há pouco (salada). Este é mais um almoço ou corrige o que registrei antes? Corrigir apaga salada e fica só este.',
      add_label: 'Adicionar',
      correct_label: 'Corrigir',
      correct_removes: [SALADA.id],
      earlier_names: ['salada'],
    })
    // Sem o estrangeirismo do print ("Heads up", P07-080/P07-088).
    expect(question?.text).not.toMatch(/heads up/iu)
  })

  it('vários itens da mesma refeição: todos vão para "Corrigir"', () => {
    const tomate = { ...SALADA, id: 'a1b2c3d4-0000-4000-8000-000000000003', food_name: 'tomate' }
    const question = mealAddOrCorrectQuestion([SALADA, tomate], LUNCH, NOW)
    expect(question?.text).toContain('(salada e tomate)')
    expect(question?.correct_removes).toEqual([SALADA.id, tomate.id])
  })

  it('outra refeição, sem tipo ou "outro": não pergunta', () => {
    expect(mealAddOrCorrectQuestion([CAFE, SALADA], { meal_type: 'jantar' }, NOW)).toBeNull()
    expect(mealAddOrCorrectQuestion([SALADA], { meal_type: null }, NOW)).toBeNull()
    expect(
      mealAddOrCorrectQuestion([{ ...SALADA, meal_type: 'outro' }], { meal_type: 'outro' }, NOW),
    ).toBeNull()
  })

  it('a janela é de 2 horas: mais antigo não entra; no limite, entra', () => {
    const at = (ms: number) => new Date(NOW.getTime() - ms).toISOString()
    expect(
      mealAddOrCorrectQuestion(
        [{ ...SALADA, logged_at: at(MEAL_ADD_OR_CORRECT_WINDOW_MS + 1) }],
        LUNCH,
        NOW,
      ),
    ).toBeNull()
    expect(
      mealAddOrCorrectQuestion(
        [{ ...SALADA, logged_at: at(MEAL_ADD_OR_CORRECT_WINDOW_MS) }],
        LUNCH,
        NOW,
      ),
    ).not.toBeNull()
    // Registrado "no futuro" (relógio do aparelho adiantado) não entra.
    expect(mealAddOrCorrectQuestion([{ ...SALADA, logged_at: at(-60_000) }], LUNCH, NOW)).toBeNull()
    expect(mealAddOrCorrectQuestion([{ ...SALADA, logged_at: 'ontem' }], LUNCH, NOW)).toBeNull()
  })

  it('o almoço antigo fora da janela fica de fora do "Corrigir"', () => {
    const cedo = {
      ...SALADA,
      id: 'a1b2c3d4-0000-4000-8000-000000000004',
      logged_at: '2026-05-18T10:00:00-03:00',
    }
    expect(mealAddOrCorrectQuestion([cedo, SALADA], LUNCH, NOW)?.correct_removes).toEqual([
      SALADA.id,
    ])
  })

  it('mais de 30 itens: não pergunta (o DELETE apaga de 1 a 30)', () => {
    const many = Array.from({ length: 31 }, (_, index) => ({
      ...SALADA,
      id: `a1b2c3d4-0000-4000-8000-${String(index).padStart(12, '0')}`,
    }))
    expect(mealAddOrCorrectQuestion(many, LUNCH, NOW)).toBeNull()
  })

  it('ceia no feminino e inglês', () => {
    const ceia = { ...SALADA, meal_type: 'ceia', food_name: 'iogurte' }
    expect(mealAddOrCorrectQuestion([ceia], { meal_type: 'ceia' }, NOW)?.text).toBe(
      'Você já registrou uma ceia há pouco (iogurte). Este é mais uma ceia ou corrige a que registrei antes? Corrigir apaga iogurte e fica só este.',
    )
    expect(mealAddOrCorrectQuestion([SALADA], LUNCH, NOW, 'en')).toMatchObject({
      text: 'You logged a lunch a little while ago (salada). Is this one more lunch, or does it correct what I logged? Correct removes salada and keeps only this one.',
      add_label: 'Add',
      correct_label: 'Correct',
    })
  })
})
