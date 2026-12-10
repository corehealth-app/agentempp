/**
 * Audit 2026-12-09 — W3 da paridade do Flow: estimar em vez de bloquear.
 *
 * Decisão do Eduardo em 09/12/2026: "Sim, estimar". Quando o app não
 * reconhece um alimento, o registro é gravado com estimativa marcada, que a
 * pessoa ajusta no lápis. Porção que a pessoa não disse usa a porção padrão.
 *
 * Frases exatas dos relatos (inventário da paridade, W3):
 *   - "pão francês com manteiga e 2 fatias de queijo" (25/06)
 *   - "bebida achocolatada" (22/10)
 *   - "carne desfiada com molho e milho" (23/10)
 * Antes, na conversa do app, cada uma terminava em "O nome de um alimento não
 * foi reconhecido pelo cálculo nutricional. Este envio não registrou consumo."
 *
 * Este golden trava a regra do motor (`unrecognized-food-estimate.ts`): a
 * porção padrão e a estimativa por categoria, com os números exatos. O
 * caminho inteiro do app (interpretação → materialização → cálculo →
 * gravação), com as mesmas frases e catálogo vazio, está em
 * `apps/admin/src/lib/mobile-api/conversation-meal-estimate-unrecognized.test.ts`.
 *
 * > RC W3 — cenário resposta real do interpretador (LLM) às três frases NÃO
 * > coberto nesta PR (pendência da audit 2026-12-09). O teste do app cobre o
 * > nome inteiro e a divisão em dois alimentos; a divisão escolhida pelo
 * > modelo em produção não foi lida.
 * > RC W3 — cenário foto (leitura de foto congelada para o Luan) NÃO coberto
 * > nesta PR (pendência da audit 2026-12-09): foto continua como antes.
 * > RC W3 — cenário contagem sem peso por unidade ("8 guiozas") NÃO coberto
 * > nesta PR (pendência da audit 2026-12-09): continua perguntando a quantidade.
 * > RC W3 — cenário resposta a uma pergunta já aberta (continuação) NÃO coberto
 * > nesta PR (pendência da audit 2026-12-09): segue o fluxo de perguntas.
 * > Inclui a resposta ao tipo de refeição de um relato de outro dia: a
 * > continuação recalcula sem estimativa e pode abrir a pergunta do nome.
 */
import { readdirSync, readFileSync } from 'node:fs'
import { join, relative, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { estimateMacros, genericPreparedDishMacros } from '../meal-pipeline.js'
import {
  defaultFoodPortionGrams,
  ESTIMATED_PORTION_GRAMS_BY_CATEGORY,
  estimatedFoodPortionGrams,
  estimateUnrecognizedConsumedFood,
  isProductCodeFoodName,
} from '../unrecognized-food-estimate.js'

const BREAD = 'pão francês com manteiga e 2 fatias de queijo'
const CHOCOLATE_DRINK = 'bebida achocolatada'
const SHREDDED_BEEF = 'carne desfiada com molho e milho'

describe('audit 2026-12-09 — W3 porção padrão quando a pessoa não diz a quantidade', () => {
  it('as três frases exatas recebem uma porção, sem pergunta', () => {
    // pão francês 50 g (1 unidade) + manteiga 10 g + 2 fatias de queijo 2 × 15 g.
    expect(estimatedFoodPortionGrams(BREAD)).toBe(90)
    // Bebida: um copo de 200 ml.
    expect(estimatedFoodPortionGrams(CHOCOLATE_DRINK)).toBe(200)
    // carne 120 g + molho 30 g + milho 80 g.
    expect(estimatedFoodPortionGrams(SHREDDED_BEEF)).toBe(230)
  })

  it('a divisão em dois alimentos também tem porção', () => {
    expect(estimatedFoodPortionGrams('pão francês com manteiga')).toBe(60)
    expect(estimatedFoodPortionGrams('queijo')).toBe(30)
  })

  it('alimento reconhecido usa a porção do próprio alimento', () => {
    expect(
      ['arroz', 'feijão', 'pão francês', 'ovo', 'leite', 'whey', 'banana', 'café'].map((name) => [
        name,
        defaultFoodPortionGrams(name),
      ]),
    ).toEqual([
      ['arroz', 150],
      ['feijão', 100],
      ['pão francês', 50],
      ['ovo', 50],
      ['leite', 200],
      ['whey', 30],
      ['banana', 100],
      ['café', 200],
    ])
  })

  it('alimento reconhecido sem porção segura continua perguntando', () => {
    // Ingrediente, tempero, pó, cru, doce e prato sem categoria: a porção de
    // prato daria números absurdos com a densidade do catálogo.
    for (const name of [
      'aveia',
      'chia',
      'farofa',
      'sal',
      'coco ralado',
      'cacau em pó',
      'creatina',
      'leite condensado',
      'doce de leite',
      'creme de leite',
      'adoçante',
      'açúcar',
      'arroz cru',
      'macarrão cru',
      'farinha de mandioca',
      'nutella',
      'romeu e julieta',
      'pão francês com manteiga',
    ])
      expect(defaultFoodPortionGrams(name), name).toBeNull()
  })

  it('palha, chips, passa, massa crua, instantâneo e pó de bebida perguntam', () => {
    for (const name of [
      'batata palha',
      'batata chips',
      'chips de mandioca',
      'banana chips',
      'banana passa',
      'uva passa',
      'massa de tapioca',
      'massa de pizza',
      'macarrão instantâneo',
      'nescau',
      'achocolatado',
      'cappuccino',
    ])
      expect(defaultFoodPortionGrams(name), name).toBeNull()
    // A bebida pronta continua com um copo.
    expect(defaultFoodPortionGrams('toddynho')).toBe(200)
    expect(defaultFoodPortionGrams(CHOCOLATE_DRINK)).toBe(200)
  })

  it('salada é folhoso só quando é salada de folhas', () => {
    for (const name of ['salada', 'salada verde', 'salada de alface'])
      expect(estimateUnrecognizedConsumedFood(name, 30)?.matched_taco_name, name).toBe(
        '[estimativa vegetal_folhoso]',
      )
    for (const name of [
      'salada de frutas',
      'salada de maionese',
      'salada de batata',
      'salada caesar',
    ])
      expect(estimateUnrecognizedConsumedFood(name, 100)?.matched_taco_name, name).not.toBe(
        '[estimativa vegetal_folhoso]',
      )
  })

  it('bebida estimada aparece em ml', () => {
    for (const name of ['água', 'café', 'água tônica', 'nescau', 'toddynho', CHOCOLATE_DRINK])
      expect(estimateUnrecognizedConsumedFood(name, 200), name).toMatchObject({
        display_qty: 200,
        display_unit: 'ml',
      })
  })

  it('nome não reconhecido de ingrediente ou pasta recebe uma colher (30 g)', () => {
    for (const name of ['aveia', 'farofa', 'coco ralado', 'cacau em pó', 'creme de leite'])
      expect(estimatedFoodPortionGrams(name), name).toBe(30)
  })

  it('recipiente dito no nome vale a porção do recipiente', () => {
    expect(estimatedFoodPortionGrams('um copo de suco')).toBe(200)
    expect(estimatedFoodPortionGrams('três colheres de arroz')).toBe(45)
    expect(estimatedFoodPortionGrams('dois pratos de lasanha')).toBe(400)
  })

  it('a unidade de um ingrediente não vira a porção do prato', () => {
    // "bolo de banana" é doce (60 g), não uma banana (100 g).
    expect(estimatedFoodPortionGrams('bolo de banana')).toBe(60)
    // "doce de leite" não é bebida: nem copo, nem ml.
    expect(estimatedFoodPortionGrams('doce de leite')).toBe(60)
    expect(estimateUnrecognizedConsumedFood('doce de leite', 60)?.display_unit).toBe('g')
  })

  it('código de produto (SKU) não é estimado: o motor pede a foto do rótulo', () => {
    expect(isProductCodeFoodName('rap10')).toBe(true)
    expect(isProductCodeFoodName('rap 10 integral')).toBe(true)
    expect(isProductCodeFoodName('whey 3w')).toBe(true)
    expect(isProductCodeFoodName(BREAD.replace('2', 'duas'))).toBe(false)
    expect(isProductCodeFoodName(CHOCOLATE_DRINK)).toBe(false)
    expect(isProductCodeFoodName(SHREDDED_BEEF)).toBe(false)
  })

  it('cada categoria da reserva do motor tem porção', () => {
    for (const name of [
      'fruta',
      'alface',
      'abobrinha',
      'frango à milanesa',
      'salame',
      'tilápia',
      'picanha',
      'sobrecoxa',
      'brigadeiro',
      'iogurte',
      'queijo',
      'lasanha',
      'risoto',
      'mandioca',
      'torrada',
      'maionese',
      'molho',
      'omelete',
      'castanha',
      'azeite',
      'água',
      'prato desconhecido',
    ]) {
      const category = estimateMacros(name).category
      expect(ESTIMATED_PORTION_GRAMS_BY_CATEGORY[category], name).toBeGreaterThan(0)
      expect(estimatedFoodPortionGrams(name), name).toBeGreaterThan(0)
    }
  })
})

describe('audit 2026-12-09 — W3 estimativa marcada para nome não reconhecido', () => {
  it('"pão francês com manteiga e 2 fatias de queijo" soma as partes', () => {
    expect(estimateUnrecognizedConsumedFood(BREAD, 90)).toEqual({
      food_name: BREAD,
      matched_taco_name: '[estimativa panificação + gordura_pura + queijo]',
      matched_taco_id: null,
      quantity_g: 90,
      // 50 g × 270 + 10 g × 726 + 30 g × 290, por 100 g.
      kcal: 294.6,
      protein_g: 10.04,
      carbs_g: 25.91,
      fat_g: 16.8,
      fiber_g: 1,
      similarity: 0,
      source: 'llm_estimate',
      display_qty: 90,
      display_unit: 'g',
    })
  })

  it('"bebida achocolatada" usa a categoria de leite e sai em ml', () => {
    expect(estimateUnrecognizedConsumedFood(CHOCOLATE_DRINK, 200)).toMatchObject({
      food_name: CHOCOLATE_DRINK,
      matched_taco_name: '[estimativa laticineo]',
      matched_taco_id: null,
      quantity_g: 200,
      kcal: 130,
      protein_g: 8,
      carbs_g: 10,
      fat_g: 6,
      source: 'llm_estimate',
      display_qty: 200,
      display_unit: 'ml',
    })
  })

  it('"carne desfiada com molho e milho" não reconhecida soma carne, molho e milho', () => {
    expect(estimateUnrecognizedConsumedFood(SHREDDED_BEEF, 230)).toMatchObject({
      matched_taco_name: '[estimativa carne + molho + vegetal]',
      matched_taco_id: null,
      kcal: 292,
      source: 'llm_estimate',
    })
  })

  it('a mesma densidade vale para a quantidade dita', () => {
    // 45 g é metade da porção padrão: metade das calorias.
    expect(estimateUnrecognizedConsumedFood(BREAD, 45)?.kcal).toBe(147.3)
  })

  it('nunca 0 kcal, nunca linha do catálogo, sempre marcada como estimativa', () => {
    for (const name of [
      BREAD,
      CHOCOLATE_DRINK,
      SHREDDED_BEEF,
      'queijo',
      'pão francês com manteiga',
      'romeu e julieta',
      'algo que ninguém conhece',
      'café com leite',
    ]) {
      const portion = estimatedFoodPortionGrams(name)
      expect(portion, name).toBeGreaterThan(0)
      const item = estimateUnrecognizedConsumedFood(name, portion ?? 0)
      expect(item?.kcal, name).toBeGreaterThan(0)
      expect(item?.matched_taco_id, name).toBeNull()
      expect(item?.source, name).toBe('llm_estimate')
    }
  })

  it('uma parte sem categoria própria deixa o nome inteiro', () => {
    // "romeu" e "julieta" não têm categoria: não vira 2 pratos de 250 g.
    expect(estimatedFoodPortionGrams('romeu e julieta')).toBe(
      ESTIMATED_PORTION_GRAMS_BY_CATEGORY.prato_genérico,
    )
    expect(estimateUnrecognizedConsumedFood('romeu e julieta', 100)?.kcal).toBe(
      genericPreparedDishMacros().kcal,
    )
    // "café com leite" é um copo: 100 ml de café (1 kcal) + 100 ml de leite
    // integral (61 kcal), mostrado em ml.
    expect(estimatedFoodPortionGrams('café com leite')).toBe(200)
    expect(estimateUnrecognizedConsumedFood('café com leite', 200)).toMatchObject({
      kcal: 62,
      display_qty: 200,
      display_unit: 'ml',
    })
  })

  it('quantidade fora do limite não vira estimativa', () => {
    expect(estimateUnrecognizedConsumedFood(BREAD, 0)).toBeNull()
    expect(estimateUnrecognizedConsumedFood(BREAD, 10000)).toBeNull()
  })
})

describe('audit 2026-12-09 — W3 o motor compartilhado e o WhatsApp não mudam', () => {
  it('só o índice do motor e a materialização do app usam a regra nova', () => {
    const repoRoot = fileURLToPath(new URL('../../../../', import.meta.url))
    const sources = (directory: string): string[] =>
      readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
        const path = join(directory, entry.name)
        if (entry.isDirectory()) return entry.name === 'node_modules' ? [] : sources(path)
        return entry.name.endsWith('.ts') && !entry.name.endsWith('.test.ts') ? [path] : []
      })
    const mentioning = [
      'packages/agent/src',
      'packages/inngest-functions/src',
      'apps/admin/src',
      'apps/mobile-bff/src',
      'apps/cli/src',
    ]
      .flatMap((directory) => sources(join(repoRoot, directory)))
      .filter((path) => {
        const text = readFileSync(path, 'utf8')
        return (
          text.includes('estimateUnrecognizedConsumedFood') ||
          text.includes('estimatedFoodPortionGrams') ||
          text.includes('defaultFoodPortionGrams') ||
          text.includes('isProductCodeFoodName') ||
          text.includes('unrecognized-food-estimate')
        )
      })
      .map((path) => relative(repoRoot, path).split(sep).join('/'))
      .sort()
    expect(mentioning).toEqual([
      'apps/admin/src/lib/mobile-api/conversation-meal-materialization.ts',
      'packages/agent/src/index.ts',
      'packages/agent/src/unrecognized-food-estimate.ts',
    ])
  })
})
