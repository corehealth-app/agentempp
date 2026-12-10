/** MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE ("Flow mais rápido", 09/12/2026): an
 * obvious text meal skips the routing model; every correction, question and
 * other case still goes to the model exactly as before. */
import type { LLMCallParams, LLMResult } from '@mpp/providers'
import { describe, expect, it, vi } from 'vitest'
import {
  bindConversationIntake,
  parseConversationIntakeSource,
} from './conversation-intake-contracts'
import {
  createOpenRouterConversationIntakeRouter,
  isObviousTextMeal,
} from './conversation-intake-router'

const owner = 'c3cc0000-0000-4000-8000-000000000001',
  id = 'c3cc0000-0000-4000-8000-000000000051',
  epoch = 'c3cc0000-0000-4000-8000-000000000052'
function source(text: string) {
  const input = bindConversationIntake(owner, `cintake1:${id}`, {
      intake_protocol: 'conversation.intake.v1',
      intake_id: id,
      source: { channel: 'text', text },
    }),
    binding = {
      owner_id: owner,
      intake_id: id,
      input_hash: input.inputHash,
      epoch,
      admitted_at: '2026-11-05T13:00:00.000001Z',
    }
  return parseConversationIntakeSource(input, binding, {
    source_hash: 'a'.repeat(64),
    context: {
      schema: 'conversation.intake-source.v1',
      ...binding,
      source_input: input.input,
      captured_at: '2026-11-05T13:00:00.000002Z',
      time_zone: 'UTC',
      local_date: '2026-11-05',
      media: null,
    },
  })
}
function audio(text: string) {
  const input = bindConversationIntake(owner, `cintake1:${id}`, {
      intake_protocol: 'conversation.intake.v1',
      intake_id: id,
      source: {
        channel: 'media',
        media_asset_id: 'c3cc0000-0000-4000-8000-000000000053',
        user_action: 'report_actual_record',
      },
    }),
    binding = {
      owner_id: owner,
      intake_id: id,
      input_hash: input.inputHash,
      epoch,
      admitted_at: '2026-11-05T13:00:00.000001Z',
    }
  return parseConversationIntakeSource(input, binding, {
    source_hash: 'b'.repeat(64),
    context: {
      schema: 'conversation.intake-source.v1',
      ...binding,
      source_input: input.input,
      captured_at: '2026-11-05T13:00:00.000002Z',
      time_zone: 'UTC',
      local_date: '2026-11-05',
      media: {
        asset_id: 'c3cc0000-0000-4000-8000-000000000053',
        owner_id: owner,
        kind: 'audio_note',
        status: 'processed',
        processed_at: '2026-11-05T12:59:59Z',
        updated_at: '2026-11-05T12:59:59Z',
        context_text: null,
        processing_result: { text },
      },
    },
  })
}
const modelSays = {
  schema: 'conversation.intake-routing.v1',
  kind: 'meal.report',
  reason: 'reported_consumption',
}
function setup(shortcut: boolean, decision: unknown = modelSays) {
  const complete = vi.fn<(_input: LLMCallParams) => Promise<LLMResult>>(async () => ({
      content: JSON.stringify(decision),
      finishReason: 'stop',
      toolCalls: [],
      model: 'configured-model',
      promptTokens: 20,
      completionTokens: 30,
      totalTokens: 50,
      costUsd: null,
      latencyMs: 5,
    })),
    router = createOpenRouterConversationIntakeRouter(
      'synthetic-private-key',
      { complete },
      vi.fn(),
      undefined,
      false,
      shortcut,
    )
  return { complete, router }
}

// Short, single statements in the shape real text reports take.
const obvious = [
  'comi 2 ovos e pão',
  'Comi 2 ovos e pão.',
  'Comi mais um pedaço de torta',
  'Hoje comi 200 g de arroz e 1 bife',
  'eu comi um prato de arroz, feijão e frango',
  'acabei de comer um pão com ovo',
  'bebi 1 lata de coca zero',
  'Comi 2 bananas!',
  // The meal verbs (10/12/2026). The router only says "this is a meal"; the
  // meal reader decides again what to record, and the slot is chosen after it
  // exactly as on the model path.
  'almocei 150 g de arroz e 120 g de frango grelhado',
  'Almocei 150g de arroz e 120g de frango grelhado',
  'Jantei 2 ovos e 1 pão',
  'hoje almocei um prato de arroz e feijão',
  'eu jantei uma sopa de legumes',
  'lanchei uma banana',
  'acabei de almoçar 1 bife e salada',
  'acabei de jantar uma omelete de 2 ovos',
  'acabei de lanchar um iogurte',
]

// Every phrase of the golden audit-12-09-chat-record-correction test, plus
// questions, negations, other days, activity, water and medicine.
const correctionsGolden = [
  'Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi q estava escrito pepperoni',
  'Digo, salame por calabresa',
  'Não é achocolatado quente, é leite com whey',
  'apaga o lanche da tarde',
  'Exclui o café de hoje',
  'corrige o almoço, foi só 1 ovo',
  'registrei errado, foi frango grelhado',
  'não era frito, era grelhado',
  'troca o arroz por batata no almoço',
  'Troca o salame pela calabresa',
  'Subistitui pepperoni por calabresa',
  'nao eh pepperoni eh calabresa',
  'quis dizer calabresa',
  'Escrevi errado, é calabresa',
  'cancela o lanche',
  'desfaz o último registro',
]
const reportsGolden = [
  'Tem um ovo cozido tb',
  '1 sanduíche de pão bola com frango empanado grelhado na air fryer com milho e tomate',
  'não, um pão francês',
  'Era o de frango com arroz, uns 200 g',
  'Não, só metade do prato',
  'Tinha sido grelhado',
  'Errei a dieta hoje, comi uma coxinha e um refrigerante',
  'Errei feio: 3 fatias de pizza',
  'Comi 2 pães, digo, 3 pães',
  'é... comi um pão com ovo, digo, dois ovos',
  'Não era pra comer mas comi um brigadeiro',
  'Não era muito, uma colher de arroz e um bife',
  'Corri 5 km, na verdade foram 6',
  'Treino de perna, fiz leg press no lugar do agachamento',
  'Lanche: banana com aveia, excluí o açúcar',
  'Pedi pra trocar a batata por salada no restaurante: filé com salada',
  'Não é dia do lixo, é só um pedaço de bolo',
  'Não é muito: 1 colher de arroz, é pouco',
  'acabei de comer pão com ovo, apaga isso de ontem',
  'Comi 1 pão, na verdade foram 2',
  'Troquei o arroz por batata doce e comi 150 g',
  'Jantei frango sem a pele e salada',
  'Almocei arroz, feijão, carne desfiada',
  'Leite com whey',
  'Comi pizza de calabresa',
  'Tomei um café sem açúcar',
  'Não comi nada no lanche, só no jantar: arroz e frango',
]
const others = [
  'comi 2 ovos?',
  'comi 2 ovos, quanto ainda posso comer',
  'não comi 2 ovos',
  'Hoje não comi 100 g de arroz',
  'comi 2 ovos ontem',
  'Ontem eu jantei arroz.',
  'comi 2 ovos há 3 dias',
  'comi 2 ovos e corri 5 km',
  'bebi 2 copos de água',
  'comi com 2 amigos',
  'comi uma coxinha mas não devia',
  'vou comer 2 ovos',
  'amanhã comi 2 ovos',
  'ele comeu 2 ovos',
  'sempre comi 2 ovos no café',
  'comi 1.5 pão',
  'comi 2 ovos. Depois bebi um suco',
  'E como foi meu dia de treino?',
  'Bom dia! Comi 2 ovos',
  'comi 2 ovos\ne bebi 1 suco',
  // Found by the independent review (09/12/2026).
  'Comi 3 ovos em vez de 2',
  'Comi 3 ovos ao invés de 2',
  'comi 2 pães no lugar de 3',
  'comi 2 ovos, me enganei, 3',
  'Comi 2 ovos, era 3',
  'comi 2 ovos vdd 3',
  'comi 2 ovos opa, 3',
  'comi 2 ovos em 05/12',
  'comi 2 fatias de peru no natal',
  'comi 1 pão e tomei 1 dipirona',
  'comi 0 ovos',
  'comi 2 ovos e meu marido comeu 3',
  'comi 2 ovos, mentira',
  // The meal verbs keep every fence of "comi".
  'almocei 2 ovos?',
  'não almocei 2 ovos',
  'Hoje não jantei 1 pizza',
  'almocei 2 ovos ontem',
  'jantei 1 pizza há 2 dias',
  'almocei com 2 amigos',
  'jantei fora, 1 pizza',
  'almocei no restaurante 1 prato feito',
  'vou almoçar 2 ovos',
  'quero jantar 1 pizza',
  'almocei 2 ovos e corri 5 km',
  'almocei 2 ovos, era 3',
  'jantei 2 pães em vez de 3',
  'almocei 1 bife, digo, 2 bifes',
  'jantei 1 pizza no natal',
  'almocei 1 pão e tomei 1 dipirona',
  'almocei 2 ovos e meu marido comeu 3',
  'lanchei 2 copos de água',
  'jantei 2 ovos. Depois bebi um suco',
  'almocei 1.5 bife',
  'ele almoçou 2 ovos',
  'almoçamos 2 pizzas',
  'jantamos 1 pizza',
  'Almocei',
  'almocei bem',
  'jantei pouco, 1 sopa',
  'almocei frango e salada',
  // Found by the independent review (10/12/2026).
  'almocei 1 prato e fui correr 30 min',
  'lanchei 1 banana e fui pro pilates',
  'comi 2 ovos e vou treinar',
  'jantei às 20h',
  'jantei as 20 h',
  'almocei há 1 hora',
  'almocei 1 vez só hoje',
  'almocei um pouco tarde hoje',
  'jantei 1 ovo só, registrou 2',
  'jantei 2 ovos, ja tinha mandado',
  'jantei 1 pizza inteira kkk brincadeira',
  'almocei 2 ovos de novo',
]

describe('isObviousTextMeal', () => {
  it.each(obvious)('accepts: %s', (text) => {
    expect(isObviousTextMeal(text)).toBe(true)
  })
  it.each([...correctionsGolden, ...reportsGolden, ...others])('sends to the model: %s', (text) => {
    expect(isObviousTextMeal(text)).toBe(false)
  })
})

describe('MOBILE_FLOW_FAST_TEXT_MEAL_ROUTE in the router', () => {
  it.each(obvious)('on: %s skips the model and is a meal report', async (text) => {
    const f = setup(true)
    expect(await f.router.route(source(text))).toEqual({
      schema: 'conversation.intake-routing.v1',
      kind: 'meal.report',
      reason: 'text_meal_shortcut',
    })
    expect(f.complete).not.toHaveBeenCalled()
  })

  it.each(obvious)('off: %s still asks the model (unchanged)', async (text) => {
    const f = setup(false)
    expect(await f.router.route(source(text))).toEqual(modelSays)
    expect(f.complete).toHaveBeenCalledOnce()
  })

  it.each(
    correctionsGolden,
  )('on: the correction %s still goes to the model and is never added', async (text) => {
    const f = setup(true)
    expect(await f.router.route(source(text))).toEqual({
      schema: 'conversation.intake-routing.v1',
      kind: 'not_reported',
      reason: 'correction_request',
    })
    expect(f.complete).toHaveBeenCalledOnce()
  })

  it.each([...reportsGolden, ...others])('on: %s still goes to the model', async (text) => {
    const f = setup(true, {
      schema: 'conversation.intake-routing.v1',
      kind: 'not_reported',
      reason: 'model_decides',
    })
    const value = await f.router.route(source(text))
    expect(value).not.toMatchObject({ reason: 'text_meal_shortcut' })
    // A standalone question never reaches the model, before and after.
    if (text !== 'E como foi meu dia de treino?') expect(f.complete).toHaveBeenCalledOnce()
  })

  it('on: an obvious meal spoken in an audio note still goes to the model', async () => {
    const f = setup(true)
    expect(await f.router.route(audio('comi 2 ovos e pão'))).toEqual(modelSays)
    expect(f.complete).toHaveBeenCalledOnce()
  })
})
