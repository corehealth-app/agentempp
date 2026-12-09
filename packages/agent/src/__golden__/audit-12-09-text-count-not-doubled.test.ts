/**
 * Audit 2026-12-09 — P09-016: a quantidade escrita não dobra.
 *
 * Print do grupo do projeto (16/06/2026, Roberto: "Ele tá dobrando as
 * quantidades as vezes"): às 21:23 o paciente escreveu
 * "8 guiozas assados na air fryer" e o agente respondeu
 * "Registrando como lanche — 16 guiozas assados no total, certo?".
 *
 * No app, o texto vira rascunho pelo extrator (LLM) e o motor confere cada
 * número contra o que o paciente escreveu (`sanitizeExtractedItems`):
 *   - um 16 que o texto não tem não passa;
 *   - o mesmo alimento devolvido duas vezes pelo extrator, cada um com o 8,
 *     somava 16 no dia. Agora fica um item só, porque o texto diz o 8 uma vez.
 * O tipo da refeição às 21h é jantar (golden `audit-12-09-meal-type-by-hour`).
 *
 * > RC P09-016 — a resposta real do extrator a essa frase não é conferida
 * > aqui (chamada externa); o teste cobre as respostas que dobrariam a conta.
 * > Ficam sem fusão, do lado seguro (nada é apagado): um "um"/"uma" de outro
 * > alimento na mesma frase ("1 pão com queijo, com um ovo") e nomes em
 * > "-ão/-ões" ("pão"/"pães" não casam pelo radical).
 * > Guioza não tem peso por unidade na tabela de porções: o rascunho fica com
 * > "8 unidades" e pede a quantidade (W3, que depende da medição do Luan).
 */
import { describe, expect, it } from 'vitest'
import { buildDraftCandidates, sanitizeExtractedItems } from '../meal-draft.js'
import { resolveConversationMealTypeByHour } from '../personal-meal-windows.js'
import { getLocalHour } from '../timezone-utils.js'

const PHRASE = '8 guiozas assados na air fryer'

function draft(text: string, items: unknown[]) {
  return buildDraftCandidates(sanitizeExtractedItems(text, items))
}

describe('audit 2026-12-09 — P09-016 "8 guiozas assados na air fryer"', () => {
  it('um 16 que o paciente não escreveu não chega ao rascunho', () => {
    const items = draft(PHRASE, [
      { name: 'guiozas assados', count: 16, unit: 'unidade', grams_stated: null },
    ])
    expect(items).toHaveLength(1)
    expect(items[0]?.count).toBeNull()
  })

  it('o 8 escrito fica 8', () => {
    const items = draft(PHRASE, [
      { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
    ])
    expect(items.map((item) => [item.name, item.count])).toEqual([['guiozas assados', 8]])
  })

  it('o mesmo alimento devolvido duas vezes com o 8 vira um item só', () => {
    const items = draft(PHRASE, [
      { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
      { name: 'guioza', count: 8, unit: 'unidade', grams_stated: null },
    ])
    expect(items.map((item) => [item.name, item.count])).toEqual([['guiozas assados', 8]])
    // Na ordem inversa, também fica o nome mais completo.
    const reversed = draft(PHRASE, [
      { name: 'guioza', count: 8, unit: 'unidade', grams_stated: null },
      { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
    ])
    expect(reversed.map((item) => [item.name, item.count])).toEqual([['guiozas assados', 8]])
  })

  it('um horário com o mesmo número não salva a duplicata ("às 8h", "8:30")', () => {
    for (const text of [`${PHRASE} às 8h`, `${PHRASE} às 8:30`, `${PHRASE} lá pelas 8 horas`]) {
      const items = draft(text, [
        { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
        { name: 'guioza', count: 8, unit: 'unidade', grams_stated: null },
      ])
      expect(items.map((item) => [item.name, item.count])).toEqual([['guiozas assados', 8]])
    }
  })

  it('o mesmo nome repetido também conta uma vez', () => {
    const items = draft(PHRASE, [
      { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
      { name: 'guiozas assados', count: 8, unit: 'unidade', grams_stated: null },
    ])
    expect(items).toHaveLength(1)
  })

  it('às 21:23 de São Paulo é jantar, sem perguntar', () => {
    // 16/06/2026 21:23 em São Paulo = 17/06/2026 00:23Z.
    const hour = getLocalHour('America/Sao_Paulo', new Date('2026-06-17T00:23:00Z'))
    expect(hour).toBe(21)
    expect(resolveConversationMealTypeByHour(hour, { windows: new Map(), totalLogs: 0 })).toBe(
      'jantar',
    )
  })
})

describe('o filtro não junta o que o paciente escreveu duas vezes', () => {
  it('"2 pães e 2 pães de queijo" mantém os dois', () => {
    const items = draft('2 pães e 2 pães de queijo', [
      { name: 'pães', count: 2, unit: 'unidade', grams_stated: null },
      { name: 'pães de queijo', count: 2, unit: 'unidade', grams_stated: null },
    ])
    expect(items.map((item) => [item.name, item.count])).toEqual([
      ['pães', 2],
      ['pães de queijo', 2],
    ])
  })

  it('"8 guiozas e 8 pastéis" mantém os dois (nomes diferentes)', () => {
    const items = draft('8 guiozas e 8 pastéis', [
      { name: 'guiozas', count: 8, unit: 'unidade', grams_stated: null },
      { name: 'pastéis', count: 8, unit: 'unidade', grams_stated: null },
    ])
    expect(items).toHaveLength(2)
  })

  it('"dois ovos e 2 ovos cozidos" mantém os dois (o 2 aparece duas vezes)', () => {
    const items = draft('dois ovos e 2 ovos cozidos', [
      { name: 'ovos', count: 2, unit: 'unidade', grams_stated: null },
      { name: 'ovos cozidos', count: 2, unit: 'unidade', grams_stated: null },
    ])
    expect(items).toHaveLength(2)
  })

  it('gramas repetidas do mesmo alimento contam uma vez', () => {
    const items = draft('150g de frango grelhado', [
      { name: 'frango grelhado', count: null, unit: null, grams_stated: 150 },
      { name: 'frango', count: null, unit: null, grams_stated: 150 },
    ])
    expect(items.map((item) => item.name)).toEqual(['frango grelhado'])
  })

  it('"1 kg de arroz e 1 kg de arroz integral" mantém os dois (kg conta como as gramas)', () => {
    const items = draft('1 kg de arroz e 1 kg de arroz integral', [
      { name: 'arroz', count: null, unit: null, grams_stated: 1000 },
      { name: 'arroz integral', count: null, unit: null, grams_stated: 1000 },
    ])
    expect(items).toHaveLength(2)
  })

  it('itens sem quantidade não são tocados', () => {
    const items = draft('arroz e arroz integral', [
      { name: 'arroz', count: null, unit: null, grams_stated: null },
      { name: 'arroz integral', count: null, unit: null, grams_stated: null },
    ])
    expect(items).toHaveLength(2)
  })
})
