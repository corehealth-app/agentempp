/**
 * Audit 2026-12-14 — o comentário elogiava na hora errada e metade caía no
 * texto fixo.
 *
 * Oito registros da conta de teste no staging, das 18:05 às 18:13 UTC, com os
 * alimentos, os números e o excedente de comida exatos que ficaram gravados:
 *   - 18:12:16, 2.038 kcal acima da meta: "Você segue escolhendo refeições que
 *     fazem sentido para o seu objetivo.";
 *   - 18:06:55, 1.058 kcal acima: "...uma escolha inteligente... energia sem
 *     excessos... reforça seu compromisso com refeições de qualidade.";
 *   - quatro recusados por `unsolicited_suggestion` (18:05:48, 18:07:20,
 *     18:08:51 e 18:11:18).
 *
 * > RC 12-14 — o texto recusado não fica gravado. As frases de "Que tal",
 * > "Se quiser" e "42 g em 100 g" abaixo vieram de repetir as MESMAS refeições
 * > com o mesmo modelo, não dos quatro registros recusados.
 */
import type { LLMCallParams, LLMResult } from '@mpp/providers'
import { describe, expect, it, vi } from 'vitest'
import {
  FLOW_EDUCATION_PROMPT_VERSION,
  type FlowEducationInput,
  type FlowEducationItem,
  type FlowEducationVerdict,
  flowEducationRefusal,
  flowEducationVerdict,
  generateFlowRegistrationEducation,
} from '../flow-registration-education.js'

type Meal = Extract<FlowEducationInput, { kind: 'meal' }>

const item = (
  food_name: string,
  quantity_g: number,
  kcal: number,
  protein_g: number,
  carbs_g: number,
  fat_g: number,
): FlowEducationItem => ({ food_name, quantity_g, kcal, protein_g, carbs_g, fat_g })

const meal = (
  meal_type: Meal['meal_type'],
  excess: number | null,
  items: FlowEducationItem[],
  change: Partial<Meal> = {},
): Meal => ({
  kind: 'meal',
  meal_type,
  items,
  locale: 'pt-BR',
  guidance: 'active',
  over_food_target: excess === null ? null : excess > 0,
  recent: [],
  ...change,
})

const OMELET = meal('lanche', 246, [
  item('omelete de 3 ovos', 150, 231, 15.86, 0.96, 17.49),
  item('tomate', 80, 12.3, 0.88, 2.51, 0.14),
])
const STEAKS = meal('lanche', 825, [item('bifes', 240, 579.3, 76.63, 0, 27.94)])
const TILAPIA = meal('lanche', 1058, [
  item('batata doce', 100, 76.8, 0.64, 18.42, 0.09),
  item('tilapia', 120, 156, 26.4, 0, 4.8),
])
const CHICKEN = meal('almoco', 1441, [
  item('arroz branco cozido', 150, 192.4, 3.78, 42.09, 0.35),
  item('frango grelhado', 120, 191, 38.44, 0, 2.98),
])
const OATS = meal('lanche', 1649, [
  item('banana', 100, 89, 1.09, 22.84, 0.33),
  item('aveia', 30, 118.1, 4.18, 19.99, 2.55),
])
const BEANS = meal('lanche', 1905, [
  item('arroz branco cozido', 140, 179.6, 3.53, 39.28, 0.32),
  item('feijão carioca cozido', 100, 76.4, 4.78, 13.59, 0.54),
])
const YOGURT = meal('cafe', 2038, [
  item('iogurte natural', 200, 103, 8.12, 3.84, 6.08),
  item('morango', 100, 30.1, 0.89, 6.82, 0.31),
])
const PAPAYA = meal('cafe', 2070, [item('mamao', 80, 32.1, 0.37, 8.35, 0.1)])
const within = (input: Meal): Meal => ({ ...input, over_food_target: false })

// Três dos quatro textos que o app mostrou, como ficaram gravados.
const SHOWN = [
  [
    '18:06:21 bifes',
    STEAKS,
    'Seus bifes (27,9 g de gordura) novamente como escolha de lanche trazem uma proteína densa e saciadora — 76,6 g é bastante para manter você satisfeito entre refeições. Esse padrão de lanches proteicos é o que reforça sua continuidade.',
  ],
  [
    '18:06:55 tilápia',
    TILAPIA,
    'A tilápia (26,4 g de proteína) continua sendo uma escolha inteligente para manter você saciado, e a batata doce (18,4 g de carboidrato em 100 g) é um acompanhamento que traz energia sem excessos. Esse lanche equilibrado reforça seu compromisso com refeições de qualidade.',
  ],
  [
    '18:12:16 iogurte',
    YOGURT,
    'Esse café da manhã com iogurte natural (8,12 g de proteína) e morango é uma forma leve e nutritiva de começar o dia — a proteína do iogurte vai te manter saciado sem pesar. Você segue escolhendo refeições que fazem sentido para o seu objetivo.',
  ],
] as const
// O quarto tem dois erros: o elogio e o número, que é o de 80 g, não de 100 g.
const PAPAYA_SHOWN = [
  [
    '18:13:03 mamão',
    PAPAYA,
    'O mamão (8,35 g de carboidrato em 100 g) é uma forma leve e refrescante de começar o dia — essa fruta traz vitaminas e fibra sem sobrecarregar seu café da manhã. Você segue fazendo escolhas simples e práticas que combinam com seu ritmo.',
  ],
] as const

const answer = (content: string): LLMResult =>
  ({
    content,
    toolCalls: [],
    promptTokens: 10,
    completionTokens: 10,
    totalTokens: 20,
    costUsd: null,
    model: 'anthropic/claude-haiku-4.5',
    finishReason: 'stop',
    latencyMs: 5,
  }) as LLMResult
/** One reply per call, in order. */
function llm(...replies: (string | Error | 'never')[]) {
  let call = 0
  return {
    complete: vi.fn((_params: LLMCallParams): Promise<LLMResult> => {
      const reply = replies[call++] ?? ''
      if (reply instanceof Error) return Promise.reject(reply)
      return reply === 'never' ? new Promise(() => {}) : Promise.resolve(answer(reply))
    }),
  }
}
async function asked(input: Meal): Promise<string> {
  const model = llm('')
  await generateFlowRegistrationEducation(model, input)
  return String(model.complete.mock.calls[0]?.[0].messages[0]?.content)
}

const NEUTRAL =
  'O iogurte natural trouxe 8,1 g de proteína e o morango trouxe fibra, o que sustenta a saciedade.'

describe('audit 2026-12-14 — elogio com o dia acima da meta', () => {
  it('18:12:16, 2.038 kcal acima: a frase exata é recusada', () => {
    const sentence =
      'O iogurte natural trouxe proteína. Você segue escolhendo refeições que fazem sentido para o seu objetivo.'
    expect(flowEducationRefusal(sentence, YOGURT)).toBe('praise_over_target')
  })

  it.each(SHOWN)('%s: recusado acima da meta', (_label, input, text) => {
    expect(flowEducationRefusal(text, input)).toBe('praise_over_target')
  })

  it('18:13:03 mamão: 8,35 g é de 80 g, e sem o número errado o elogio é recusado', () => {
    const [, input, text] = PAPAYA_SHOWN[0]
    expect(flowEducationRefusal(text, input)).toBe('wrong_number')
    expect(flowEducationRefusal(text.replace(' em 100 g', ''), input)).toBe('praise_over_target')
  })

  it.each([
    'Parabéns pelo iogurte natural.',
    'O iogurte natural deixa o café equilibrado.',
    'O iogurte natural é uma boa escolha.',
    'O iogurte natural é ótimo.',
    'O iogurte natural mostra que você está no caminho certo.',
    'Continue assim com o iogurte natural.',
    'O iogurte natural passou da meta.',
    'O iogurte natural foi um exagero.',
    'O iogurte natural é uma opção saudável.',
    // Revisão adversarial de 14/12.
    'O iogurte natural com morango é uma boa combinação.',
    'O iogurte natural deixa a refeição completa e nutritiva.',
    'Com o iogurte natural, você está indo muito bem.',
    'Você fez bem em montar esse prato com iogurte natural.',
    'O iogurte natural deixa uma refeição de qualidade.',
    'O iogurte natural: esse hábito faz diferença.',
    'O iogurte natural foi comida demais para hoje.',
    'Com o iogurte natural, a comida já passou do limite.',
    'O iogurte natural foi um prato pesado.',
    'Nice job with the iogurte natural. You went over your target today.',
  ])('acima da meta, nem elogio nem crítica: "%s"', (text) => {
    expect(flowEducationRefusal(text, YOGURT)).toBe('praise_over_target')
  })

  it('o que o alimento traz passa, mesmo acima da meta', () => {
    expect(flowEducationRefusal(NEUTRAL, YOGURT)).toBeNull()
    expect(
      flowEducationRefusal(
        'O frango grelhado trouxe 38 g de proteína, que sustenta a musculatura.\n\nTrocar parte do arroz branco por arroz integral traz mais fibra e prolonga a saciedade.',
        CHICKEN,
      ),
    ).toBeNull()
  })

  it.each([
    'O iogurte natural ajuda na regularidade do intestino.',
    'O iogurte natural apoia o processo de recuperação muscular.',
    'O iogurte natural tem consistência cremosa e traz proteína.',
    'O iogurte natural mantém o equilíbrio da flora intestinal.',
    'O iogurte natural trouxe proteína, além da fibra do morango.',
    'O iogurte natural sustenta, e os demais alimentos trazem fibra.',
  ])('acima da meta, falar do corpo passa: "%s"', (text) => {
    expect(flowEducationRefusal(text, YOGURT)).toBeNull()
  })

  it('"leve" no nome do alimento não é elogio', () => {
    const input = meal('cafe', 900, [item('requeijão leve', 30, 60, 3, 1, 5)])
    expect(flowEducationRefusal('O requeijão leve trouxe 3 g de proteína.', input)).toBeNull()
    expect(flowEducationRefusal('O requeijão leve deixa tudo leve.', input)).toBe(
      'praise_over_target',
    )
  })

  it('dentro da meta, ou sem saber o dia, o elogio continua valendo', () => {
    for (const [, input, text] of SHOWN) {
      // Só "saciado/satisfeito" sobre a pessoa sai; o elogio fica.
      expect(flowEducationRefusal(text, within(input))).toBe('gendered_person')
      const neutral = text.replace(/você sa(?:ciado|tisfeito)|te manter saciado/u, 'a saciedade')
      expect(flowEducationRefusal(neutral, within(input))).toBeNull()
      expect(flowEducationRefusal(neutral, { ...input, over_food_target: null })).toBeNull()
    }
  })

  it('treino não muda: o elogio à continuidade passa', () => {
    // 18:47:35, caminhada registrada com a comida 2.794 kcal acima da meta.
    expect(
      flowEducationRefusal(
        'Caminhada de 35 minutos é um tempo sólido para cuidar do coração e manter a disposição em dia. Continuar com essa regularidade é o que realmente faz diferença na sua saúde cardiovascular e na qualidade de vida a longo prazo.',
        {
          kind: 'workout',
          workout_type: 'caminhada',
          duration_min: 35,
          locale: 'pt-BR',
          guidance: 'active',
          recent: [],
        },
      ),
    ).toBeNull()
  })

  it('o pedido avisa só quando o dia passou da meta', async () => {
    expect(await asked(YOGURT)).toContain('Dia acima da meta de comida')
    expect(await asked(within(YOGURT))).not.toContain('Dia acima da meta')
    expect(await asked({ ...YOGURT, over_food_target: null })).not.toContain('Dia acima da meta')
  })
})

describe('audit 2026-12-14 — a orientação vem pronta do servidor', () => {
  it('arroz com frango: o alimento e o valor em 100 g, não o da porção', async () => {
    const text = await asked(CHICKEN)
    expect(text).toContain(
      'Orientação permitida sobre: "arroz branco cozido" (28 g de carboidrato em 100 g)',
    )
    expect(text).toContain(
      '"arroz branco cozido" (150 g): 192 kcal | proteína 3,8 g | carboidrato 42 g',
    )
  })

  it('arroz de 140 g com feijão: o valor em 100 g é o mesmo', async () => {
    expect(await asked(BEANS)).toContain(
      'Orientação permitida sobre: "arroz branco cozido" (28 g de carboidrato em 100 g)',
    )
  })

  it.each([
    ['fruta e aveia', OATS],
    ['batata doce', TILAPIA],
    ['omelete, 12 g de gordura em 100 g', OMELET],
    ['iogurte com morango', YOGURT],
    ['mamão', PAPAYA],
    ['bifes, 12 g de gordura em 100 g', STEAKS],
    [
      'arroz integral',
      meal('almoco', 0, [item('arroz integral cozido', 150, 186, 3.9, 38.7, 1.5)]),
    ],
    ['lanche de vez em quando', meal('lanche', 0, [item('cheeseburger', 200, 520, 28, 42, 28)])],
    ['cachorro-quente', meal('lanche', 0, [item('cachorro-quente', 150, 400, 14, 38, 20)])],
    ['castanha', meal('lanche', 0, [item('castanha de caju', 30, 171, 5.5, 8.7, 13.8)])],
    ['salmão', meal('almoco', 0, [item('salmão assado', 120, 250, 28, 0, 19)])],
    ['mandioca', meal('almoco', 0, [item('mandioca cozida', 150, 188, 0.9, 45, 0.5)])],
    ['azeite', meal('almoco', 0, [item('azeite', 10, 88, 0, 0, 10)])],
    ['porção que não pesa', meal('cafe', 0, [item('geleia', 10, 27, 0, 6.5, 0)])],
    ['doce de vez em quando', meal('lanche', 0, [item('bolo de chocolate', 80, 300, 4, 42, 13)])],
  ])('%s: sem orientação', async (_label, input) => {
    expect(await asked(input)).not.toContain('Orientação permitida')
  })

  it('entre dois, o de mais calorias', async () => {
    const text = await asked(
      meal('almoco', 0, [
        item('farofa', 40, 160, 1, 24.8, 6),
        item('arroz branco cozido', 150, 192.4, 3.78, 42.09, 0.35),
      ]),
    )
    expect(text.match(/Orientação permitida/gu)).toHaveLength(1)
    expect(text).toContain('Orientação permitida sobre: "arroz branco cozido"')
  })

  it('reduzir a aveia, "que traz mais fibra", é recusado', () => {
    expect(
      flowEducationRefusal(
        'A banana (23 g de carboidrato) com aveia (4,2 g de proteína) é um lanche que traz energia e saciedade.\n\nReduzir a porção de aveia ou trocar parte dela por aveia em flocos maiores traz mais fibra e mantém a saciedade por mais tempo.',
        within(OATS),
      ),
    ).toBe('misplaced_guidance')
    for (const [food, text] of [
      ['arroz integral cozido', 'Reduzir a porção do arroz integral prolonga a saciedade.'],
      ['pão de forma integral', 'Reduzir o pão integral deixa menos carboidrato.'],
      ['batata doce', 'Reduzir a batata-doce deixa menos carboidrato.'],
      ['aveia', 'Substituir parte da aveia traz mais proteína.'],
      ['banana', 'Comer menos bananas deixa menos carboidrato.'],
    ] as const)
      expect(
        flowEducationRefusal(text, meal('lanche', 0, [item(food, 100, 130, 3, 28, 1)])),
        text,
      ).toBe('misplaced_guidance')
    // O efeito da aveia, sem mandar reduzir, passa.
    expect(
      flowEducationRefusal('A banana reduz a fome e a aveia traz fibra.', within(OATS)),
    ).toBeNull()
    expect(flowEducationRefusal('A banana cortada com aveia sustenta.', within(OATS))).toBeNull()
    // Trocar PELO integral é a orientação certa.
    expect(
      flowEducationRefusal(
        'Trocar parte do arroz branco cozido por arroz integral traz mais fibra.',
        within(CHICKEN),
      ),
    ).toBeNull()
  })

  it('"aumentar a de feijão" é recusado; "aumentar a saciedade" não', () => {
    // Gerado pela IA real em 14/12, na bateria de 160, com o dia acima da meta.
    expect(
      flowEducationVerdict(
        'O feijão carioca cozido (4,8 g de proteína) traz saciedade e sustenta bem, enquanto o arroz branco cozido (39 g de carboidrato) oferece energia rápida para o momento.\n\nReduzir a porção de arroz branco cozido (28 g de carboidrato em 100 g) e aumentar a de feijão traz mais proteína e fibra, o que prolonga a saciedade.',
        BEANS,
      ),
    ).toEqual({ reason: 'unsolicited_suggestion', rule: 'add_food' })
    for (const text of [
      'Reduzir a porção do arroz branco cozido e aumentar a do feijão prolonga mais a sensação de plenitude.',
      'Reduzir o arroz branco e aumentar o feijão traz mais fibra.',
      'Reduzir o arroz branco e aumentar um pouco o feijão carioca traz mais fibra.',
    ])
      expect(flowEducationRefusal(text, BEANS), text).toBe('unsolicited_suggestion')
    for (const text of [
      'O feijão carioca aumenta a saciedade.',
      'O feijão carioca ajuda a aumentar a massa muscular.',
      'O feijão carioca ajuda a aumentar a saciedade.',
    ])
      expect(flowEducationRefusal(text, BEANS), text).toBeNull()
  })

  it('mandar acrescentar comida é recusado', () => {
    for (const text of [
      'A banana com aveia sustenta. Vale adicionar uma proteína.',
      'A banana com aveia sustenta. Aumentar a porção de aveia traz mais fibra.',
    ])
      expect(flowEducationRefusal(text, within(OATS))).toBe('unsolicited_suggestion')
    expect(
      flowEducationRefusal(
        'O frango grelhado trouxe 38 g de proteína sem adicionar muita gordura.',
        within(CHICKEN),
      ),
    ).toBeNull()
  })
})

describe('audit 2026-12-14 — palavra com gênero sobre a pessoa', () => {
  // As frases vieram da bateria de 160 com a IA real e dos registros do dia.
  it.each([
    'O iogurte natural trabalha para manter você saciado sem peso.',
    'O iogurte natural deixa você saciado sem peso.',
    'O iogurte natural prolonga quanto tempo você fica satisfeito.',
    'O iogurte natural vai te manter satisfeita.',
    'O iogurte natural é um recurso que você usa para se manter saciado.',
    'O iogurte natural prolonga a sensação de saciado até a próxima refeição.',
    'O iogurte natural mantém você bem alimentada e com energia.',
  ])('recusado: "%s"', (text) => {
    expect(flowEducationRefusal(text, within(YOGURT))).toBe('gendered_person')
  })
  it.each([
    'O iogurte natural deixa o café da manhã completo e satisfatório.',
    'O iogurte natural deixa o corpo nutrido sem peso.',
    'O iogurte natural mantém seu corpo nutrido.',
    'Com o iogurte natural você mantém o corpo hidratado.',
    'O iogurte natural dá disposição e sustenta você até a próxima refeição.',
    'Você registrou iogurte natural com morango preparado em casa.',
    'O iogurte natural traz energia sustentada.',
  ])('passa: "%s"', (text) => {
    expect(flowEducationRefusal(text, within(YOGURT))).toBeNull()
  })
})

describe('audit 2026-12-14 — o número em 100 g', () => {
  it('"42 g de carboidrato em 100 g" é o valor de 150 g: recusado', () => {
    expect(
      flowEducationRefusal(
        'O arroz branco cozido tem 42,09 g de carboidrato em 100 g, o que é bastante concentrado.',
        within(CHICKEN),
      ),
    ).toBe('wrong_number')
    expect(
      flowEducationRefusal(
        'O arroz branco cozido tem 28 g de carboidrato em 100 g.',
        within(CHICKEN),
      ),
    ).toBeNull()
    for (const text of [
      'Em 100 g, o arroz branco cozido tem 42 g de carboidrato.',
      'O arroz branco cozido tem 42 g de carboidrato/100 g.',
      'O arroz branco cozido tem 42 g de carboidrato nos 100 g.',
      'O arroz branco cozido has 42 g carbs per 100 g.',
    ])
      expect(flowEducationRefusal(text, within(CHICKEN)), text).toBe('wrong_number')
    expect(
      flowEducationRefusal(
        'O arroz branco cozido (28 g de carboidrato em 100 g) trouxe 42 g de carboidrato na porção.',
        within(CHICKEN),
      ),
    ).toBeNull()
    expect(
      flowEducationRefusal('O arroz branco cozido trouxe 42 g de carboidrato.', within(CHICKEN)),
    ).toBeNull()
  })
})

describe('audit 2026-12-14 — "resto do dia" que descreve o alimento', () => {
  it.each([
    'A tilápia trouxe proteína, e a batata doce traz energia de qualidade para o resto do dia.',
    'A batata doce mantém a energia ao longo do dia.',
  ])('passa: "%s"', (text) => {
    expect(flowEducationRefusal(text, within(TILAPIA))).toBeNull()
  })
  it.each([
    'A tilápia sustenta. Para o resto do dia, prefira algo menor.',
    'A tilápia sustenta. Distribua a energia ao longo do dia.',
    'A tilápia sustenta. Coma pouco no resto do dia.',
    // Revisão adversarial de 14/12: saldo e conselho com a palavra "energia".
    'A tilápia sustenta. Você ainda tem 300 kcal de energia para o resto do dia.',
    'A tilápia sustenta. Ainda sobra energia para o resto do dia.',
    'A tilápia sustenta. Sobrou pouca energia para o resto do dia.',
    'A tilápia sustenta. Reduza a energia ao longo do dia.',
    'A tilápia sustenta. Deixe pouca energia para o resto do dia.',
    'A tilápia sustenta. Vale guardar um pouco de energia para o resto do dia.',
    'A tilápia sustenta. Opte por menos energia para o resto do dia.',
    'Outra tilápia mantém a energia durante a tarde.',
    'Beliscar batata doce dá saciedade ao longo do dia.',
  ])('continua recusado: "%s"', (text) => {
    expect(flowEducationRefusal(text, within(TILAPIA))).toBe('unsolicited_suggestion')
  })
})

describe('audit 2026-12-14 — uma segunda tentativa, no mesmo limite', () => {
  const REFUSED =
    'O frango grelhado trouxe 38 g de proteína.\n\nQue tal experimentar misturar arroz integral?'
  const GOOD =
    'O frango grelhado trouxe 38 g de proteína.\n\nTrocar parte do arroz branco por arroz integral traz mais fibra.'

  it('a recusa vai com o motivo, e o segundo texto vale', async () => {
    const model = llm(REFUSED, GOOD)
    const refused: FlowEducationVerdict[] = []
    const result = await generateFlowRegistrationEducation(model, within(CHICKEN), {
      onRefused: (verdict) => refused.push(verdict),
    })
    expect(result).toMatchObject({ source: 'model', text: GOOD })
    expect(refused).toEqual([{ reason: 'unsolicited_suggestion', rule: 'question' }])
    const second = model.complete.mock.calls[1]?.[0].messages
    expect(second).toHaveLength(3)
    expect(second?.[1]).toEqual({ role: 'assistant', content: REFUSED })
    expect(second?.[2]?.content).toContain('faz pergunta ou oferta')
  })

  it('recusado de novo: texto fixo, com o motivo da última, e nunca uma terceira', async () => {
    const model = llm(REFUSED, 'O arroz branco cozido tem 42 g de carboidrato em 100 g.', GOOD)
    expect(await generateFlowRegistrationEducation(model, within(CHICKEN))).toEqual({
      source: 'reviewed_template',
      reason: 'wrong_number',
      model: 'anthropic/claude-haiku-4.5',
      prompt_version: FLOW_EDUCATION_PROMPT_VERSION,
    })
    expect(model.complete).toHaveBeenCalledTimes(2)
  })

  it.each([
    ['não responde', 'never'],
    ['falha', new Error('down')],
    ['vem vazia', ''],
  ] as const)('a segunda %s: fica a primeira recusa, dentro do limite', async (_label, second) => {
    const started = Date.now()
    const result = await generateFlowRegistrationEducation(llm(REFUSED, second), within(CHICKEN), {
      timeoutMs: 60,
    })
    expect(result).toMatchObject({
      source: 'reviewed_template',
      reason: 'unsolicited_suggestion',
    })
    expect(Date.now() - started).toBeLessThan(1000)
  })

  it('sem tempo para outra resposta, não chama de novo', async () => {
    const complete = vi.fn(
      () => new Promise<LLMResult>((resolve) => setTimeout(() => resolve(answer(REFUSED)), 170)),
    )
    expect(
      await generateFlowRegistrationEducation({ complete }, within(CHICKEN), { timeoutMs: 200 }),
    ).toMatchObject({ source: 'reviewed_template', reason: 'unsolicited_suggestion' })
    expect(complete).toHaveBeenCalledTimes(1)
  })

  it('a primeira aceita, vazia ou com falha não chama de novo', async () => {
    for (const first of [GOOD, '', new Error('down')]) {
      const model = llm(first, GOOD)
      await generateFlowRegistrationEducation(model, within(CHICKEN))
      expect(model.complete).toHaveBeenCalledTimes(1)
    }
  })

  it('a regra que disparou sai sem o texto', () => {
    expect(flowEducationVerdict(REFUSED, CHICKEN)).toEqual({
      reason: 'unsolicited_suggestion',
      rule: 'question',
    })
  })
})
