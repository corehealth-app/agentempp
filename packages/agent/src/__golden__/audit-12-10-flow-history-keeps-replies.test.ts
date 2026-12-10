/**
 * Staging, 10/12/2026, the iPhone of the account owner (current clinical
 * read): from 14:51 on, every Flow reply answered every earlier question of
 * the day again ("Vou responder tudo em ordem", "Aqui vai tudo de uma vez"),
 * and each one ended with the answer to "O que é o bloco 7700?". At 23:25
 * "Como estou hoje?" got the same pile.
 *
 * Cause: with the current clinical read, loadContext kept only the person's
 * lines in the history (5f1af80a), so the model saw each earlier question
 * without an answer. The replies now stay, with every number replaced by "#"
 * so no figure of before is quoted again.
 *
 * The person's lines below are the exact ones of that day; the replies are
 * the stored ones with the first name replaced.
 */
import { buildDailyState } from '@mpp/core'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { clearCalcConfigCache } from '../calc-config-loader.js'
import type { FlowClinicalRead, MobileFlowClinicalPort } from '../flow-current-clinical.js'
import { FLOW_CLINICAL_HISTORY_RULE, flowClinicalHistoryReply, loadContext } from '../pipeline.js'

const now = new Date('2026-12-10T23:25:16.000Z')
const NOW_TEXT = 'Como estou hoje?'

// Ascending, as they were said; the database returns them newest first.
const DAY: Array<{ direction: 'in' | 'out'; at: string; content: string }> = [
  { direction: 'in', at: '2026-12-10T14:49:20.350Z', content: 'Bom dia' },
  { direction: 'out', at: '2026-12-10T14:49:20.556Z', content: 'Oi! Como posso ajudar?' },
  {
    direction: 'in',
    at: '2026-12-10T14:50:04.318Z',
    content: 'Quanto ainda possquantas proteínas eu já comi hoje?o comer hoje?',
  },
  {
    direction: 'out',
    at: '2026-12-10T14:50:08.684Z',
    content:
      'Bom dia, QA!\n\nPelo que está registrado até agora, você consumiu 70,37 g de proteína hoje.\n\nPara saber quanto ainda falta, preciso da sua meta de proteína, mas ela está indisponível no momento. Você consegue verificar no app?',
  },
  { direction: 'in', at: '2026-12-10T14:50:19.632Z', content: 'O que é o bloco 7700?' },
  {
    direction: 'out',
    at: '2026-12-10T14:50:24.734Z',
    content:
      'Bom dia, QA!\n\nHoje você já registrou 70,37 g de proteína e 923 kcal consumidas.\n\nVocê está em ganho de massa, então o foco é superávit calórico e proteína consistente para construir músculo, não déficit. Não tem nada a ver com o seu momento agora.\n\nQuer que eu busque suas metas oficiais de hoje para você saber onde está em relação ao alvo?\n\nO Bloco 7.700 é exibido apenas na recomposição corporal.',
  },
  { direction: 'in', at: '2026-12-10T14:51:33.534Z', content: 'Quanto ainda posso comer hoje?' },
  {
    direction: 'out',
    at: '2026-12-10T14:51:40.314Z',
    content:
      'Bom dia, QA!\n\nDeixa eu responder cada pergunta:\n\nProteína consumida hoje: 70,37 g.',
  },
  {
    direction: 'in',
    at: '2026-12-10T14:52:01.132Z',
    content: 'Posso trocar o arroz por batata doce?',
  },
  {
    direction: 'out',
    at: '2026-12-10T14:52:10.133Z',
    content: 'Bom dia, QA!\n\nVou responder tudo em ordem.\n\nProteína consumida hoje: 70,37 g.',
  },
  { direction: 'in', at: '2026-12-10T14:52:27.947Z', content: 'Quanto de água devo beber?' },
  {
    direction: 'out',
    at: '2026-12-10T14:52:40.544Z',
    content: 'Aqui vai tudo de uma vez:\n\nProteína consumida hoje: 70,37 g.',
  },
  { direction: 'in', at: now.toISOString(), content: NOW_TEXT },
]

function clinicalRead(): FlowClinicalRead {
  const today = buildDailyState({
    localDate: '2026-12-10',
    generatedAt: now.toISOString(),
    protocol: 'ganho_massa',
    calculatedTargets: { calories_target: null, protein_target: null },
    snapshot: null,
    meals: [],
    workouts: [],
    pendingRegistrations: [],
    hydrationTarget: null,
    routineItems: [],
    progress: null,
    mealGap: {
      expected: [],
      registered: [],
      skipped: [],
      open: [],
      reliable: false,
      activeDays: 0,
    },
  })
  return {
    version: 1,
    locale: 'pt-BR',
    timezone: 'America/Sao_Paulo',
    policy: {
      version: 1,
      observed_at: now.toISOString(),
      assessment: 'complete',
      recording_allowed: true,
      pause_weight_loss_guidance: false,
      professional_assessment_recommended: false,
      phase_selection_pending: false,
      target_source: 'unavailable',
      hide: { objective: false, calories: true, protein: true, balance: true, block: true },
    },
    today: { ...today, current_protocol: 'ganho_massa', protocol: 'ganho_massa' },
    profile: {
      name: 'QA',
      sex: 'masculino',
      age: 36,
      weight_kg: 80,
      height_cm: 180,
      protocol: 'ganho_massa',
      bf_percent: null,
    },
    progress: {
      xp_total: 265,
      level: 2,
      current_streak: 1,
      longest_streak: 10,
      blocks_completed: null,
      deficit_block: null,
      badges_earned: [],
    },
  }
}

function harness() {
  const tables: string[] = []
  const client = {
    from(table: string) {
      tables.push(table)
      const result = () => {
        switch (table) {
          case 'users':
            return { data: { id: 'qa', timezone: 'America/Sao_Paulo', metadata: {} }, error: null }
          case 'user_profiles':
            return { data: { current_protocol: 'ganho_massa', weight_kg: 80 }, error: null }
          case 'messages':
            return {
              data: DAY.slice()
                .reverse()
                .map((m, i) => ({
                  direction: m.direction,
                  content: m.content,
                  content_type: 'text',
                  created_at: m.at,
                  provider_message_id: m.content === NOW_TEXT ? 'flow-current' : `m${i}`,
                })),
              error: null,
            }
          default:
            return { data: null, error: null }
        }
      }
      const chain = Object.assign(Promise.resolve().then(result), {
        select: () => chain,
        eq: () => chain,
        neq: () => chain,
        gte: () => chain,
        lte: () => chain,
        in: () => chain,
        is: () => chain,
        like: () => chain,
        order: () => chain,
        limit: () => chain,
        single: async () => result(),
        maybeSingle: async () => result(),
      })
      return chain
    },
  }
  return { client, tables }
}

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(now)
  clearCalcConfigCache()
})
afterEach(() => {
  vi.useRealTimers()
  clearCalcConfigCache()
})

describe('audit 12-10: the Flow history keeps its own replies (current clinical read)', () => {
  it('the model sees each earlier question with its reply, so nothing looks unanswered', async () => {
    const port: MobileFlowClinicalPort = {
      read: vi.fn(async () => clinicalRead()),
      period: vi.fn(async () => {
        throw new Error('unused')
      }),
      revalidate: vi.fn(async () => {}),
    }
    const h = harness()
    const context = await loadContext(
      h.client as never,
      'qa',
      'flow-current',
      NOW_TEXT,
      now,
      'mobile_flow',
      port,
    )
    const roles = context.recentMessages.map((m) => m.role)
    // Every question of the day is followed by a reply; the current turn is not
    // in the history.
    expect(roles).toEqual([
      'user',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
    ])
    expect(context.recentMessages.some((m) => m.content.includes(NOW_TEXT))).toBe(false)
    expect(context.flowOutsideSessionLines).toHaveLength(context.recentMessages.length)
  })

  it('the replies carry no number of before: no 70,37 g, no 923 kcal, no 7.700', async () => {
    const port: MobileFlowClinicalPort = {
      read: vi.fn(async () => clinicalRead()),
      period: vi.fn(async () => {
        throw new Error('unused')
      }),
      revalidate: vi.fn(async () => {}),
    }
    const h = harness()
    const context = await loadContext(
      h.client as never,
      'qa',
      'flow-current',
      NOW_TEXT,
      now,
      'mobile_flow',
      port,
    )
    const replies = context.recentMessages.filter((m) => m.role === 'assistant')
    for (const reply of replies) expect(reply.content).not.toMatch(/\d/)
    expect(replies[2]?.content).toContain('você já registrou # g de proteína e # kcal consumidas')
    expect(replies[2]?.content).toContain('O Bloco # é exibido apenas na recomposição corporal.')
    // The person's own lines are untouched (the 7700 question stays as said).
    expect(context.recentMessages[4]).toEqual({ role: 'user', content: 'O que é o bloco 7700?' })
  })

  it('masks every number shape of a reply, and nothing else', () => {
    expect(flowClinicalHistoryReply('Meta 2.988 kcal, 70,37 g, às 14:51, 1 dia.')).toBe(
      'Meta # kcal, # g, às #, # dia.',
    )
    expect(flowClinicalHistoryReply('Oi! Como posso ajudar?')).toBe('Oi! Como posso ajudar?')
  })

  it('the model is told the masked replies are answered, carry no current number, and # is never written', () => {
    expect(FLOW_CLINICAL_HISTORY_RULE).toContain('números trocados por #')
    expect(FLOW_CLINICAL_HISTORY_RULE).toContain('responda só a mensagem atual')
    expect(FLOW_CLINICAL_HISTORY_RULE).toContain('vale só a observação clínica atual')
    expect(FLOW_CLINICAL_HISTORY_RULE).toContain('Nunca escreva #')
  })
})
