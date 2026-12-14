/**
 * Audit 2026-12-14 — "comi 100 g de batata doce e 120 g de tilapia", sem acento,
 * gravou a tilápia como prato genérico (180 kcal e 8,4 g de proteína em 120 g);
 * com acento, 156 kcal e 26,4 g. Eduardo autorizou igualar em 14/12/2026
 * (CALCULO-MPP §9m).
 *
 * A frase inteira, pelo caminho do app, está em
 * `apps/admin/src/lib/mobile-api/conversation-meal-two-quantities.test.ts`.
 *
 * > RC 9m — só peixe e fruto do mar. "cacao" (cação ou cacau?) e as outras
 * > categorias com o mesmo defeito (melao, maca, rucula, coxao...) NÃO mudam
 * > nesta PR (pendência da audit 2026-12-14, à espera do Eduardo).
 */
import { describe, expect, it } from 'vitest'
import { estimateMacros } from '../meal-pipeline.js'
import {
  estimatedFoodPortionGrams,
  estimateUnrecognizedConsumedFood,
} from '../unrecognized-food-estimate.js'

describe('peixe sem acento vale como com acento', () => {
  it('"120 g de tilapia": 156 kcal e 26,4 g de proteína', () => {
    const per100 = estimateMacros('tilapia')
    expect(per100.category).toBe('peixe')
    expect(+(per100.kcal * 1.2).toFixed(1)).toBe(156)
    expect(+(per100.protein * 1.2).toFixed(1)).toBe(26.4)
  })
  it.each([
    ['tilapia', 'tilápia'],
    ['salmao', 'salmão'],
    ['camarao', 'camarão'],
    ['Tilapia', 'Tilápia'],
    ['file de tilapia', 'file de tilápia'],
    ['tilapia grelhada', 'tilápia grelhada'],
    ['salmao empanado', 'salmão empanado'],
    ['tilapia a milanesa', 'tilápia a milanesa'],
    ['camarao empanado', 'camarão empanado'],
    ['arroz com camarao', 'arroz com camarão'],
  ])('%s = %s', (plain, accented) => {
    expect(estimateMacros(plain)).toEqual(estimateMacros(accented))
    expect(estimatedFoodPortionGrams(plain)).toBe(estimatedFoodPortionGrams(accented))
    const row = estimateUnrecognizedConsumedFood(plain, 120)
    expect(row?.kcal).toBeGreaterThan(0)
    expect(row).toEqual({
      ...estimateUnrecognizedConsumedFood(accented, 120),
      food_name: plain,
    })
  })
  it('"cacao" não vira cação', () => {
    expect(estimateMacros('cacao').category).not.toBe('peixe')
    expect(estimateMacros('chocolate 70% cacao').category).toBe('doce')
    expect(estimateMacros('cação').category).toBe('peixe')
  })
  it('as outras categorias continuam como antes (relatadas, não mudadas)', () => {
    expect(estimateMacros('melao').category).not.toBe('fruta')
    expect(estimateMacros('coxao mole').category).not.toBe('carne')
  })
})
