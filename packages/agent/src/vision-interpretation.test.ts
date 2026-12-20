import { CONVERSATION_MEAL_JSON_SCHEMA, PERSONAL_PORTION_SCOPES } from '@mpp/providers/vision'
import { describe, expect, it } from 'vitest'
import { VISION_FOOD_SYNONYMS } from './vision-catalogue-choice.js'
import { VISION_GRAMS_RANGES } from './vision-grams-range.js'
import {
  canonicalNamesPromptAppendix,
  mealInterpretationFlagsForLevel,
  mealInterpretationFlagsFromEnv,
  postProcessMealItems,
} from './vision-interpretation.js'

const item = (name: string, quantity_g_estimate: number) => ({
  name,
  quantity_g_estimate,
  confidence: 0.9,
})
const both = { canonicalNames: true, gramsRange: true }

describe('flags', () => {
  it('nível 0 desliga tudo', () => {
    expect(mealInterpretationFlagsForLevel('0', 'm')).toEqual({
      strictContract: false,
      canonicalNames: false,
      gramsRange: false,
      dualRead: null,
    })
  })
  it('níveis acumulam', () => {
    expect(mealInterpretationFlagsForLevel('1', null).strictContract).toBe(true)
    expect(mealInterpretationFlagsForLevel('2', null).canonicalNames).toBe(true)
    expect(mealInterpretationFlagsForLevel('3', null).gramsRange).toBe(true)
    expect(mealInterpretationFlagsForLevel('4a', 'm').dualRead).toEqual({
      secondModel: 'm',
      portionRule: 'cautious',
      judge: false,
    })
    expect(mealInterpretationFlagsForLevel('5', 'm').dualRead?.judge).toBe(true)
  })
  it('nível 4b usa a regra confiante', () => {
    expect(mealInterpretationFlagsForLevel('4b', 'm').dualRead?.portionRule).toBe('confident')
  })
  it('sem modelo secundário não há leitura dupla', () => {
    expect(mealInterpretationFlagsForLevel('4a', null).dualRead).toBeNull()
    expect(mealInterpretationFlagsFromEnv({ VISION_DUAL_READ: 'true' }).dualRead).toBeNull()
  })
  it('lê as chaves do ambiente', () => {
    const f = mealInterpretationFlagsFromEnv({
      VISION_STRICT_MEAL_CONTRACT: 'true',
      VISION_CANONICAL_NAMES: 'true',
      VISION_GRAMS_RANGE: '1',
      VISION_DUAL_READ: 'true',
      VISION_DUAL_READ_JUDGE: 'true',
      VISION_SECOND_READER_MODEL: 'x/y',
      VISION_DUAL_READ_PORTION_RULE: 'confident',
    })
    expect(f).toEqual({
      strictContract: true,
      canonicalNames: true,
      gramsRange: false,
      dualRead: { secondModel: 'x/y', portionRule: 'confident', judge: true },
    })
    expect(mealInterpretationFlagsFromEnv({})).toEqual(mealInterpretationFlagsForLevel('0', null))
  })
})

describe('postProcessMealItems', () => {
  it('padroniza o nome e preserva a contagem', () => {
    const r = postProcessMealItems([item('2x creme de açaí', 300)], both)
    expect(r.items[0]?.name).toBe('2x açaí na tigela')
    expect(r.adjustments).toEqual([
      { index: 0, name_original: '2x creme de açaí', quantity_g_original: null, grams_bound: null },
    ])
  })
  it('não normaliza alternativa', () => {
    const r = postProcessMealItems([item('peixe ou banana-da-terra', 0)], both)
    expect(r.items[0]?.name).toBe('peixe ou banana-da-terra')
    expect(r.adjustments).toEqual([])
  })
  it('limita gramas absurdas e guarda o original', () => {
    const r = postProcessMealItems([item('banana', 3000)], both)
    const max = VISION_GRAMS_RANGES.find((c) => c.id === 'frutas')?.max_g
    expect(r.items[0]?.quantity_g_estimate).toBe(max)
    expect(r.adjustments).toEqual([
      { index: 0, name_original: null, quantity_g_original: 3000, grams_bound: 'max' },
    ])
  })
  it('não toca gramas zero', () => {
    const r = postProcessMealItems([item('banana', 0)], both)
    expect(r.items[0]?.quantity_g_estimate).toBe(0)
    expect(r.adjustments).toEqual([])
  })
  it('flags desligadas devolvem os mesmos itens', () => {
    const input = [item('2x creme de açaí', 3000)]
    const r = postProcessMealItems(input, { canonicalNames: false, gramsRange: false })
    expect(r.items).toEqual(input)
    expect(r.adjustments).toEqual([])
  })
})

describe('canonicalNamesPromptAppendix', () => {
  it('o exemplo segue o schema estrito e é uma peça contável', () => {
    const text = canonicalNamesPromptAppendix()
    const example = JSON.parse(text.slice(text.indexOf('{'))) as Record<string, unknown>
    const schema = CONVERSATION_MEAL_JSON_SCHEMA.schema
    expect(Object.keys(example).sort()).toEqual([...schema.required].sort())
    expect(PERSONAL_PORTION_SCOPES).toContain(example.personal_portion_scope)
    expect(example.personal_portion_scope).toBe('single')
    expect(example.shared_preparation).toBeNull()
    const items = example.items as Array<Record<string, unknown>>
    expect(items).toHaveLength(1)
    expect(Object.keys(items[0]!).sort()).toEqual(['confidence', 'name', 'quantity_g_estimate'])
    expect(JSON.stringify(example)).not.toMatch(/tigela|cesta|travessa/i)
  })

  it('lista os nomes padrão', () => {
    const text = canonicalNamesPromptAppendix()
    for (const e of VISION_FOOD_SYNONYMS) expect(text).toContain(e.canonical)
    expect(text).toContain('escreva o nome exatamente como está na lista:')
    expect(text).toContain('não force um nome da lista')
    for (const k of [
      'items',
      'meal_context',
      'nutrition_label_visible',
      'shared_preparation',
      'personal_portion_scope',
    ])
      expect(text).toContain(k)
  })
})
