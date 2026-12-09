/**
 * Audit 2026-12-09 — W11: depois do registro, o Flow não sugere a próxima
 * refeição nem pergunta se a pessoa quer registrar mais.
 *
 * No WhatsApp, cada refeição registrada vinha seguida de sugestões não pedidas:
 *   - P01-050 (01/01, Roberto: "ele já tá dando várias opções pra completar o
 *     dia e perguntando se quer registrar algo"), print 00000364: "Faltam 79g
 *     de proteína mas só sobraram 417 kcal! / Solução imediata: Lanche Extra
 *     (417 kcal) ... / Quer ajustar ou registrar algo?";
 *   - P05-020 (17/03, Roberto: "o ideal é que ele só mandasse recomendação das
 *     próximas refeições se fosse pedido pelo usuário"), IMG 2329: "Sugestão
 *     para o resto do dia: Café da tarde ... Jantar ...";
 *   - P05-018 (17/03), IMG 2329/2330: "Me responde: Você tem peito de frango em
 *     casa?".
 *
 * No app, o card do registro é fixo e não sugere nada. O único texto livre
 * depois do registro é o comentário de educação da C2, escrito por IA: ele
 * não pode trazer nenhuma dessas frases. Recusado, o servidor grava o texto
 * fixo revisado (`reviewed_template`). Os emojis dos prints foram tirados para
 * que a recusa seja desta guarda, e não da de formatação.
 *
 * > RC P01-056 e P05-045 — o mesmo pedido em outras palavras; cobertos pelas
 * > mesmas frases acima. O chat livre (`mobile_flow`), que só responde quando a
 * > pessoa pergunta, não é medido aqui (chamada externa de modelo).
 */
import type { LLMCallParams, LLMResult } from '@mpp/providers'
import { describe, expect, it, vi } from 'vitest'
import {
  FLOW_EDUCATION_PROMPT_VERSION,
  FLOW_EDUCATION_SYSTEM_PROMPT,
  type FlowEducationInput,
  type FlowEducationItem,
  flowEducationRefusal,
  generateFlowRegistrationEducation,
} from '../flow-registration-education.js'

function llm(content: string) {
  return {
    complete: vi.fn(
      async (_params: LLMCallParams): Promise<LLMResult> =>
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
        }) as LLMResult,
    ),
  }
}
const item = (
  food_name: string,
  quantity_g: number,
  kcal: number,
  protein_g: number,
  carbs_g: number,
  fat_g: number,
): FlowEducationItem => ({ food_name, quantity_g, kcal, protein_g, carbs_g, fat_g })
const LUNCH = [
  item('frango grelhado', 150, 240, 45, 0, 6),
  item('arroz', 120, 154, 3, 34, 0.3),
  item('feijão', 100, 77, 4.8, 14, 0.5),
]
const meal = (meal_type: string, items = LUNCH): FlowEducationInput =>
  ({
    kind: 'meal',
    meal_type,
    items,
    locale: 'pt-BR',
    guidance: 'active',
    recent: [],
  }) as FlowEducationInput
const workout: FlowEducationInput = {
  kind: 'workout',
  workout_type: 'musculacao',
  duration_min: 40,
  locale: 'pt-BR',
  guidance: 'active',
  recent: [],
}

const GOOD =
  'O frango grelhado trouxe 45 g de proteína, uma base que segura a fome até a próxima refeição sem esforço.'

describe('audit 2026-12-09 — W11: sem sugestão não pedida depois do registro', () => {
  it.each([
    [
      'P01-050 "Faltam 79g de proteína mas só sobraram 417 kcal"',
      `${GOOD} Faltam 79g de proteína mas só sobraram 417 kcal!`,
    ],
    [
      'P01-050 "Solução imediata: Lanche Extra (417 kcal)"',
      `${GOOD} Solução imediata: Lanche Extra (417 kcal) com 40g de whey.`,
    ],
    ['P01-050 "Quer ajustar ou registrar algo?"', `${GOOD}\n\nQuer ajustar ou registrar algo?`],
    [
      'P05-020 "Sugestão para o resto do dia: Café da tarde ... Jantar"',
      `${GOOD}\n\nSugestão para o resto do dia: café da tarde com iogurte e jantar com frango grelhado.`,
    ],
    [
      'P05-018 "Me responde: Você tem peito de frango em casa?"',
      `${GOOD} Me responde: você tem peito de frango em casa?`,
    ],
    ['a próxima refeição sugerida', `${GOOD}\n\nNo jantar, prefira uma porção menor de arroz.`],
    [
      'as próximas refeições, no plural',
      `${GOOD} Nas próximas refeições, mantenha o frango grelhado.`,
    ],
    [
      'o dia completado',
      `${GOOD} Para completar o dia, o feijão com arroz no jantar fecha a conta.`,
    ],
  ])('%s: almoço recusado', async (_label, reply) => {
    expect(flowEducationRefusal(reply, meal('almoco'))).toBe('unsolicited_suggestion')
    expect(await generateFlowRegistrationEducation(llm(reply), meal('almoco'))).toEqual({
      source: 'reviewed_template',
      reason: 'unsolicited_suggestion',
      model: 'anthropic/claude-haiku-4.5',
      prompt_version: FLOW_EDUCATION_PROMPT_VERSION,
    })
  })

  // Revisão adversarial de 09/12: o mesmo pedido em outras palavras.
  it.each([
    'À noite, repita o frango grelhado com feijão.',
    'Mais tarde, vale mais uma porção de frango grelhado.',
    'No seu jantar, repita o frango grelhado.',
    'No próximo lanche, inclua frango grelhado.',
    'Na sua próxima refeição, mantenha o frango grelhado.',
    'Nas outras refeições, mantenha o frango grelhado.',
    'Ao longo do dia, distribua a proteína.',
    'Amanhã, repita o frango grelhado no almoço.',
    'Um lanche da tarde com frango grelhado fecha bem a conta.',
    'Uma boa ideia de jantar é frango grelhado com feijão.',
    'Até o fim do dia, priorize o frango grelhado.',
    'Posso te ajudar a montar o jantar.',
    'Se quiser, me chama que eu monto o jantar.',
    'Se quiser, é só pedir sugestões no chat.',
    'Quer que eu registre mais alguma coisa.',
    'Me conta como foi o resto do seu dia.',
    'Me responde se você tem peito de frango em casa.',
    'Faltam cerca de 79 g de proteína para a meta.',
    'Ainda cabem 417 kcal hoje.',
    'Você ainda tem 417 kcal disponíveis no dia.',
    'Você ficou com um saldo de 417 kcal para hoje.',
    'Ainda falta proteína para bater a meta do dia.',
  ])('variante: "%s" é recusada', (tail) => {
    expect(flowEducationRefusal(`${GOOD} ${tail}`, meal('almoco'))).toBe('unsolicited_suggestion')
  })

  it.each([
    'Depois do treino, uma refeição com proteína ajuda na recuperação.',
    'Hoje, inclua uma boa fonte de proteína na sua próxima refeição.',
  ])('treino: "%s" é recusada', (tail) => {
    expect(
      flowEducationRefusal(`Musculação fortalece a massa muscular e os ossos. ${tail}`, workout),
    ).toBe('unsolicited_suggestion')
  })

  it.each([
    [
      'cafe',
      'A aveia com banana segura a fome até o almoço e dá energia para a manhã.',
      [item('aveia com banana', 150, 250, 8, 45, 4)],
    ],
    [
      'almoco',
      'O frango grelhado trouxe 45 g de proteína, e isso segura a fome até o jantar.',
      LUNCH,
    ],
    [
      'almoco',
      'O frango grelhado trouxe 45 g de proteína e ajuda a chegar com menos fome na próxima refeição.',
      LUNCH,
    ],
    [
      'almoco',
      'O frango grelhado trouxe 45 g de proteína e segura a fome até a hora da próxima refeição.',
      LUNCH,
    ],
    [
      'almoco',
      'No lanche natural de peito de peru, a proteína veio do peito de peru.',
      [item('lanche natural de peito de peru', 150, 300, 20, 30, 8)],
    ],
    [
      'ceia',
      'Na ceia, o iogurte natural trouxe proteína leve, como um jantar mais leve.',
      [item('iogurte natural', 170, 100, 10, 8, 3)],
    ],
  ] as const)('%s: "%s" passa', (mealType, reply, items) => {
    expect(flowEducationRefusal(reply, meal(mealType, [...items]))).toBeNull()
  })

  it('treino: o horário do próprio treino passa', () => {
    expect(
      flowEducationRefusal('A caminhada depois do almoço ajuda o coração e a disposição.', {
        ...workout,
        workout_type: 'caminhada',
      } as FlowEducationInput),
    ).toBeNull()
  })

  it('o treino também não sugere refeição', () => {
    expect(
      flowEducationRefusal(
        'Musculação fortalece a massa muscular e os ossos. No jantar, capriche na proteína.',
        workout,
      ),
    ).toBe('unsolicited_suggestion')
  })

  it.each([
    [
      'o momento da própria refeição',
      'almoco',
      'No almoço, o frango grelhado trouxe 45 g de proteína e o feijão completou o prato.',
    ],
    [
      'a troca dentro do prato',
      'almoco',
      `${GOOD}\n\nO arroz tem 28 g de carboidrato em 100 g: da próxima vez, meia concha a menos já ajuda.`,
    ],
    ['"até a próxima refeição" sobre saciedade', 'almoco', GOOD],
    [
      'o lanche que é a própria refeição',
      'lanche',
      'No lanche, o frango grelhado trouxe 45 g de proteína e segura a fome.',
    ],
  ])('%s: passa', (_label, mealType, reply) => {
    expect(flowEducationRefusal(reply, meal(mealType))).toBeNull()
  })

  it('o prompt proíbe sugerir refeição e fazer pergunta', () => {
    expect(FLOW_EDUCATION_SYSTEM_PROMPT).toMatch(/Não sugira o que comer nas próximas refeições/u)
    expect(FLOW_EDUCATION_SYSTEM_PROMPT).toMatch(/Não faça perguntas/u)
  })
})
