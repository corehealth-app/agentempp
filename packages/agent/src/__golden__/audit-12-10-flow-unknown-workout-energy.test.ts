/**
 * Staging, 10/12/2026, conta QA (recomposição): "Monta um cardapio para a
 * semana com lista de compras" on a day with 3.619 kcal consumed against a
 * 1.693 kcal target and two workouts without an estimated expenditure
 * (registered before the "moderada" default). The Flow's day read refused the
 * day (409 day_energy_client_update_required) and the reply was lost.
 *
 * The Flow now reads that day with exercise_kcal null. Null is "unavailable",
 * never zero: no text may say "0 kcal" of exercise, and a day balance that
 * subtracts exercise is unavailable too (docs/CALCULO-MPP.md: comida SEM
 * exercício; bloco COM exercício).
 */
import { buildDailyState, type DailyStateInput } from '@mpp/core'
import { describe, expect, it } from 'vitest'
import { renderExerciseFoodAnswer } from '../exercise-food-guard.js'
import { type FlowClinicalRead, flowClinicalFacts } from '../flow-current-clinical.js'
import { renderFlowDayStatus } from '../flow-day-status-message.js'
import { flowEnergyContextLines, flowEnergyNumbers } from '../flow-energy-context.js'

const RECOMP = { protocol: 'recomposicao', gainSurplusMultiplier: 1.05, programmedDeficitKcal: 500 }
const QA_DAY = { caloriesTarget: 1693, caloriesConsumed: 3619, exerciseCalories: null }

describe('audit 12-10: a workout without expenditure is unavailable, never zero', () => {
  it('energy numbers: the food balance stays (SEM exercício), the balance with exercise is unknown', () => {
    const n = flowEnergyNumbers({ ...QA_DAY, ...RECOMP })
    expect(n.food).toBe(1926)
    expect(n.exercise).toBeNull()
    expect(n.net).toBeNull()
    expect(n.netIncludesExercise).toBe(true)
  })

  it('energy numbers: a protocol whose balance leaves exercise out keeps its balance', () => {
    const n = flowEnergyNumbers({
      ...QA_DAY,
      protocol: 'ganho_massa',
      gainSurplusMultiplier: 1.05,
      programmedDeficitKcal: 0,
    })
    expect(n.exercise).toBeNull()
    expect(n.netIncludesExercise).toBe(false)
    expect(n.net).not.toBeNull()
  })

  it('energy context: says the expenditure is unavailable and never prints 0 kcal of exercise', () => {
    const lines = flowEnergyContextLines({ ...QA_DAY, ...RECOMP, hasSnapshot: true }).join('\n')
    expect(lines).toContain('excedente de 1926 kcal acima da meta')
    expect(lines).toContain('- Exercício hoje: gasto indisponível')
    expect(lines).toContain('Balanço calórico de hoje COM exercício: indisponível')
    expect(lines).not.toMatch(/\b0 kcal queimadas/)
    expect(lines).not.toMatch(/Balanço calórico de hoje COM exercício \(/)
  })

  it('"posso comer mais porque treinei?": no number for the workout, the rule is the same', () => {
    const text = renderExerciseFoodAnswer({
      ...QA_DAY,
      protocol: 'recomposicao',
    })
    expect(text).toContain('sua meta continua em 1.693 kcal')
    expect(text).toContain('O treino registrado hoje está sem gasto estimado.')
    expect(text).toContain('não apaga esse excedente')
    expect(text).not.toMatch(/\b0 kcal/)
    expect(text).not.toContain('Não encontrei treino')
  })

  it('day status: "gasto indisponível", not "Exercício registrado: 0 kcal"', () => {
    const base = buildDailyState({
      localDate: '2026-12-10',
      generatedAt: '2026-12-10T22:30:00.000Z',
      protocol: 'recomposicao',
      calculatedTargets: { calories_target: 1693, protein_target: 126 },
      programmedDeficitKcal: 500,
      gainSurplusMultiplier: 1.05,
      snapshot: {
        caloriesConsumed: 3619,
        caloriesTarget: 1693,
        proteinG: 278,
        proteinTarget: 126,
        carbsG: 388,
        fatG: 102,
        exerciseCalories: 0,
        waterConsumedMl: 0,
        protocol: 'recomposicao',
        dayClosed: false,
        dayStatus: null,
        updatedAt: '2026-12-10T22:00:00.000Z',
      },
      meals: [],
      workouts: [],
      pendingRegistrations: [],
      hydrationTarget: null,
      routineItems: [],
      mealGap: {
        expected: [],
        registered: [],
        skipped: [],
        open: [],
        reliable: false,
        activeDays: 0,
      },
      progress: { deficitBlock: 0, blocksCompleted: 0, updatedAt: null },
    } satisfies DailyStateInput)
    const text = renderFlowDayStatus(
      { ...base, exercise_kcal: null, daily_balance_kcal: null },
      'pt-BR',
    )
    expect(text).toContain('Exercício registrado: gasto indisponível')
    expect(text).not.toContain('Exercício registrado: 0 kcal')
    expect(text).toContain('Balanço do dia: indisponível.')
  })

  it('tool facts: a null exercise carries its own "unavailable, never zero" note', () => {
    const facts = flowClinicalFacts({
      policy: {
        version: 1,
        observed_at: '2026-12-10T22:30:00Z',
        assessment: 'complete',
        recording_allowed: true,
        pause_weight_loss_guidance: false,
        professional_assessment_recommended: false,
        phase_selection_pending: false,
        target_source: 'assigned_phase',
        hide: { objective: false, calories: false, protein: false, balance: false, block: false },
      },
      today: { exercise_kcal: null, targets: {}, consumed: {}, block_7700: { enabled: false } },
      progress: null,
    } as unknown as FlowClinicalRead)
    expect(facts.exercicio_kcal).toBeNull()
    expect(String(facts.exercicio_indisponivel)).toContain('NULL não é zero')
    const known = flowClinicalFacts({
      policy: {
        version: 1,
        observed_at: '2026-12-10T22:30:00Z',
        assessment: 'complete',
        recording_allowed: true,
        pause_weight_loss_guidance: false,
        professional_assessment_recommended: false,
        phase_selection_pending: false,
        target_source: 'assigned_phase',
        hide: { objective: false, calories: false, protein: false, balance: false, block: false },
      },
      today: { exercise_kcal: 0, targets: {}, consumed: {}, block_7700: { enabled: false } },
      progress: null,
    } as unknown as FlowClinicalRead)
    expect(known).not.toHaveProperty('exercicio_indisponivel')
  })
})
