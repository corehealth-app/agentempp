import { describe, expect, it } from 'vitest'
import {
  conversationMeasurementProposal,
  conversationMeasurementProposalsEnabled,
  conversationMeasurementReason,
  conversationMeasurementReplyText,
  parseConversationMeasurement,
} from './conversation-measurement-grammar'

const INTAKE = '0b5e1f1a-3a51-4d9e-9a3c-1d2f3e4a5b6c'

describe('parseConversationMeasurement', () => {
  it.each([
    ['bebi 500 ml de água', 500],
    ['Bebi 500ml de água.', 500],
    ['tomei 1,5 litro de água', 1500],
    ['bebi 1.500 ml de água', 1500],
    ['2.000 ml de água', 2000],
    ['tomei mais 300 ml de agua hoje', 300],
    ['hoje eu já bebi 2 litros de água', 2000],
    ['750 ml de água', 750],
    ['anota 250 ml de água', 250],
    // Áudio do Eduardo, build 117, 23/12/2026 20:07:39Z, transcrito assim.
    ['Bebi dois copos de água', 400],
    ['bebi 2 copos de água', 400],
    ['tomei um copo de água.', 200],
    ['bebi meio copo de água', 100],
    ['hoje eu já bebi três copos de água', 600],
    ['bebi mais duas copos de agua hoje', 400],
    ['bebi meio litro de água', 500],
    ['tomei dois litros de água', 2000],
    ['um litro de água', 1000],
  ])('água: %s → %i ml', (text, ml) => {
    expect(parseConversationMeasurement(text)).toEqual({ kind: 'hydration', amount_ml: ml })
  })

  it.each([
    ['pesei 82,4 hoje', 82.4],
    ['pesei 82,4', 82.4],
    ['Me pesei hoje: 82.4 kg', 82.4],
    ['meu peso hoje: 82,4 kg', 82.4],
    ['peso 90', 90],
    ['estou com 82,4 kg', 82.4],
    ['tô pesando 101,25 kg', 101.25],
    ['a balança marcou 79,9', 79.9],
  ])('peso: %s → %d kg', (text, kg) => {
    expect(parseConversationMeasurement(text)).toEqual({ kind: 'weight', weight_kg: kg })
  })

  it.each([
    'fiz 40 minutos de musculação',
    'bebi 500 ml',
    'bebi 500 ml de suco',
    'quanto de água eu bebi hoje?',
    'bebi 500 ml de água?',
    'não bebi 500 ml de água',
    'vou beber 500 ml de água',
    'ontem bebi 500 ml de água',
    'bebi 500 ml de água ontem',
    'comi 2 ovos e bebi 300 ml de água',
    'bebi uma garrafa de água',
    'bebi 2 garrafas de água',
    'não bebi dois copos de água',
    'vou beber dois copos de água',
    'bebi dois copos de água ontem',
    'bebi dois copos de suco',
    'bebi dois ml de água',
    'bebi 30 copos de água',
    'bebi 6000 ml de água',
    'pesei 82,4 ontem',
    'meu filho pesou 30 kg',
    'estou com 30 anos',
    'pesei 8 kg',
    'pesei 500 kg',
    'pesei 25 kg',
    'bebi 1,5 ml de agua',
    'bebi 1.500 l de agua',
    'pesei 310 kg',
    'qual meu peso?',
    'peso ideal 75',
    'comi 82 g de arroz',
  ])('fica de fora: %s', (text) => {
    expect(parseConversationMeasurement(text)).toBeNull()
  })
})

describe('proposta e resposta fixa', () => {
  it.each([
    'bebi 500 ml de água',
    'bebi 1,5 litro de água',
    'pesei 82,4',
    'pesei 101,25 kg',
    'peso 90',
  ])('a resposta fixa devolve a mesma proposta: %s', (text) => {
    const measurement = parseConversationMeasurement(text)
    expect(measurement).not.toBeNull()
    if (!measurement) return
    const reply = conversationMeasurementReplyText(measurement)
    expect(reply).not.toMatch(/registr|salvei|anotei/iu)
    const proposal = conversationMeasurementProposal(
      conversationMeasurementReason(measurement),
      reply,
      INTAKE,
    )
    expect(proposal).toEqual({
      schema: 'conversation.measurement-proposal.v1',
      ...measurement,
      idempotency_key: `cmeasure1:${INTAKE}`,
    })
  })

  it('textos fixos legíveis', () => {
    expect(conversationMeasurementReplyText({ kind: 'hydration', amount_ml: 500 })).toBe(
      'Entendi: 500 ml de água. Confira e salve.',
    )
    expect(conversationMeasurementReplyText({ kind: 'weight', weight_kg: 82.4 })).toBe(
      'Entendi: peso de 82,4 kg. Confira e salve.',
    )
    expect(conversationMeasurementReplyText({ kind: 'weight', weight_kg: 90 })).toBe(
      'Entendi: peso de 90 kg. Confira e salve.',
    )
  })

  it('outro motivo ou outra resposta não vira proposta', () => {
    expect(
      conversationMeasurementProposal(
        'question',
        'Entendi: 500 ml de água. Confira e salve.',
        INTAKE,
      ),
    ).toBeNull()
    expect(
      conversationMeasurementProposal('hydration_proposal', 'Oi! Como posso ajudar?', INTAKE),
    ).toBeNull()
    expect(
      conversationMeasurementProposal(
        'weight_proposal',
        'Entendi: 500 ml de água. Confira e salve.',
        INTAKE,
      ),
    ).toBeNull()
  })

  it('a chave fica desligada por padrão', () => {
    expect(conversationMeasurementProposalsEnabled({})).toBe(false)
    expect(
      conversationMeasurementProposalsEnabled({
        MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED: '1',
      }),
    ).toBe(false)
    expect(
      conversationMeasurementProposalsEnabled({
        MOBILE_CONVERSATION_MEASUREMENT_PROPOSALS_ENABLED: 'true',
      }),
    ).toBe(true)
  })
})
