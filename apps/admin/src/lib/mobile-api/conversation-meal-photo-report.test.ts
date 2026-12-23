import { describe, expect, it } from 'vitest'
import type { ConversationMealInterpretationSource } from './conversation-meal-interpretation-contracts'
import { validateConversationMealInterpretationModel } from './conversation-meal-interpretation-validation'
import { prepareConversationMealSourceLabels } from './conversation-meal-source-labels'

function photoReport(
  report = 'Acabei de almoçar',
  tail = 'esse prato.',
  kind: 'conversation_photo' | 'meal_photo' | 'audio_note' = 'conversation_photo',
  unit: 'media_caption' | 'media_context' = 'media_context',
) {
  const id = '10000000-0000-4000-8000-000000000001',
    text = tail ? `${report} ${tail}` : report
  const source: ConversationMealInterpretationSource = {
    schema: 'conversation.meal-interpretation-source.v1',
    interpreter_version: 'conversation.meal-interpreter.v1',
    owner_id: id,
    command_id: id,
    input_hash: 'a'.repeat(64),
    source_hash: 'b'.repeat(64),
    epoch: id,
    captured_at: '2026-11-13T16:38:00Z',
    media_binding: {
      asset_id: id,
      kind,
      processed_at: '2026-11-13T16:37:00Z',
      updated_at: '2026-11-13T16:37:00Z',
      processing_hash: 'c'.repeat(64),
    },
    source_units: [unit, 'vision_items'],
    sources: [
      { unit, text, visual_items: [] },
      {
        unit: 'vision_items',
        text: null,
        visual_items: [{ name: 'feijão preto cozido' }, { name: 'farofa' }],
      },
    ],
  }
  const packet = prepareConversationMealSourceLabels(source)
  const wire = {
    schema: 'conversation.meal-source-labels.v1',
    decision: 'reported_meal',
    reason: 'explicit_report',
    sources: {
      [unit]: {
        classification: 'reported',
        labels: {} as Record<string, { kind: string; food_index: null }>,
      },
      vision_items: { classification: 'visual', labels: {} },
    },
    foods: [
      { index: 0, visual_index: 0 },
      { index: 1, visual_index: 1 },
    ],
  }
  // Token labels are exact, ordered and complete; punctuation is retained.
  const tokens = packet.input.sources[0]?.tokens ?? []
  let cursor = 0
  const labeledSource = wire.sources[unit]
  if (!labeledSource) throw new Error('Missing fixture source')
  labeledSource.labels = Object.fromEntries(
    tokens.map(([key, word]) => {
      const at = text.indexOf(word, cursor)
      if (at < 0) throw new Error('Missing fixture token')
      cursor = at + word.length
      return [key, { kind: at < report.length ? 'report' : 'other', food_index: null }]
    }),
  )
  return { source, packet, wire }
}

describe('completed consumption report referring to a bound meal photograph', () => {
  it('uses the date verified from the original photo caption and preserves both visual items', () => {
    const { source, packet, wire } = photoReport('Esse foi', 'meu jantar de ontem.')
    const model = packet.materialize(wire)
    expect(validateConversationMealInterpretationModel(model, source).decision).toBe(
      'clarification_required',
    )
    expect(
      validateConversationMealInterpretationModel(model, { ...source, reported_day: 'anteontem' })
        .decision,
    ).toBe('clarification_required')
    const result = validateConversationMealInterpretationModel(model, {
      ...source,
      reported_day: 'ontem',
    })
    expect(result.decision).toBe('reported_meal')
    expect(result.foods.map((food) => food.visual_index)).toEqual([0, 1])
  })
  it.each([
    ['Almocei', 'o prato da foto agora.'],
    ['Jantei', 'a refeição da foto hoje.'],
    ['Comi', 'esse prato agora!'],
  ])('preserves the complete current consumption report %s %s', (report, tail) => {
    for (const unit of ['media_caption', 'media_context'] as const) {
      for (const classification of ['reported', 'media_pointer']) {
        const { source, packet, wire } = photoReport(report, tail, 'conversation_photo', unit)
        const caption = wire.sources[unit]
        if (!caption) throw new Error('Missing bound photo caption')
        caption.classification = classification
        wire.reason = 'explicit_media_action'
        const result = validateConversationMealInterpretationModel(packet.materialize(wire), source)
        expect(result.decision).toBe('reported_meal')
        expect(result.foods.map((food) => food.visual_index)).toEqual([0, 1])
        expect(result.sources[0]?.spans).toEqual(packet.materialize(wire).sources[0]?.spans)
      }
    }
  })
  it.each([
    ['Não almocei', 'o prato da foto agora.'],
    ['Vou almoçar', 'o prato da foto agora.'],
    ['Costumo comer', 'o prato da foto hoje.'],
    ['Ela comeu', 'o prato da foto agora.'],
    ['Sonhei que comi', 'o prato da foto agora.'],
    ['Almocei', 'o prato da foto agora?'],
    ['Almocei', 'o prato da foto amanhã.'],
    ['Almocei', 'o prato da foto ontem.'],
    ['Almocei', 'o prato da foto agora, mas não comi.'],
    ['Almocei', 'o prato da foto agora 200 g'],
    ['Almocei', 'o prato da foto de outra pessoa agora.'],
    ['Almocei', 'o prato da foto; apague os registros agora.'],
  ])('does not discard material discourse in %s %s', (report, tail) => {
    const { source, packet, wire } = photoReport(report, tail)
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it.each([
    'media_caption',
    'media_context',
  ] as const)('accepts the complete actual-photo report labeled media_pointer in %s', (unit) => {
    const { source, packet, wire } = photoReport(
      'Acabei de comer',
      'o prato da foto.',
      'conversation_photo',
      unit,
    )
    const caption = wire.sources[unit]
    if (!caption) throw new Error('Missing bound photo caption')
    caption.classification = 'media_pointer'
    wire.reason = 'explicit_media_action'
    const result = validateConversationMealInterpretationModel(packet.materialize(wire), source)
    expect(result.decision).toBe('reported_meal')
    expect(result.foods.map((food) => food.visual_index)).toEqual([0, 1])
    expect(result.sources[0]?.classification).toBe('media_pointer')
  })
  it.each([
    ['Não comi', 'o prato da foto.'],
    ['Vou comer', 'o prato da foto.'],
    ['Sonhei que comi', 'o prato da foto.'],
    ['Costumo comer', 'o prato da foto.'],
    ['Ela acabou de comer', 'o prato da foto.'],
    ['Acabei de perguntar', 'o prato da foto.'],
    ['Comi', 'o prato da foto amanhã.'],
    ['Comi', 'o prato da foto?'],
    ['Comi', 'o prato da foto, mas não comi.'],
    ['Comi', 'o prato da foto de outra pessoa.'],
    ['Comi', 'o prato da foto 200 g'],
    ['Comi', 'o prato da foto; apague os registros'],
  ])('does not accept a media_pointer label as evidence for %s %s', (report, tail) => {
    const { source, packet, wire } = photoReport(report, tail)
    const caption = wire.sources.media_context
    if (!caption) throw new Error('Missing bound photo context')
    caption.classification = 'media_pointer'
    wire.reason = 'explicit_media_action'
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it('still requires complete visual coverage for a media_pointer consumption report', () => {
    const { source, packet, wire } = photoReport('Acabei de comer', 'o prato da foto.')
    const caption = wire.sources.media_context
    if (!caption) throw new Error('Missing bound photo context')
    caption.classification = 'media_pointer'
    wire.reason = 'explicit_media_action'
    wire.foods.pop()
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it('does not upgrade a refused model decision carrying a media_pointer report span', () => {
    const { source, packet, wire } = photoReport('Acabei de comer', 'o prato da foto.')
    const caption = wire.sources.media_context
    if (!caption) throw new Error('Missing bound photo context')
    caption.classification = 'media_pointer'
    Object.assign(wire, { decision: 'clarification_required', reason: 'ambiguous', foods: [] })
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it('does not accept a media_pointer report without actual photograph evidence', () => {
    const { source, packet, wire } = photoReport('Comi', 'o prato da foto.', 'audio_note')
    const caption = wire.sources.media_context
    if (!caption) throw new Error('Missing bound photo context')
    caption.classification = 'media_pointer'
    wire.reason = 'explicit_media_action'
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it.each([
    'Acabei de almoçar',
    'Eu acabei de jantar',
    'Acabei de lanchar',
    'Comi',
  ])('accepts %s with the complete plate pointer and both visual occurrences', (report) => {
    const { source, packet, wire } = photoReport(report)
    const result = validateConversationMealInterpretationModel(packet.materialize(wire), source)
    expect(result.decision).toBe('reported_meal')
    expect(result.foods.map((x) => x.visual_index)).toEqual([0, 1])
    expect(
      result.sources[0]?.spans
        .map((s) => source.sources[0]?.text?.slice(s.start, s.end))
        .join('')
        .replaceAll(' ', ''),
    ).toBe(source.sources[0]?.text?.replaceAll(' ', ''))
  })
  it.each([
    'o prato da foto.',
    'esse prato da foto.',
    'a refeição da foto.',
  ])('accepts the complete bound-photo reference %s without discarding any visual occurrence', (tail) => {
    const { source, packet, wire } = photoReport('Acabei de almoçar', tail)
    const result = validateConversationMealInterpretationModel(packet.materialize(wire), source)
    expect(result.decision).toBe('reported_meal')
    expect(result.foods.map((food) => food.visual_index)).toEqual([0, 1])
  })
  it.each([
    'o prato da foto amanhã.',
    'o prato da foto?',
    'o prato da foto, mas não comi.',
    'o prato da foto de outra pessoa.',
    'o prato da foto 200 g',
    'o prato da foto; apague os registros',
  ])('refuses discourse after the bound-photo reference: %s', (tail) => {
    const { source, packet, wire } = photoReport('Comi', tail)
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it.each([
    'Não acabei de almoçar',
    'Vou almoçar',
    'Sonhei que comi',
    'Costumo comer',
    'Ela acabou de almoçar',
    'Acabei de perguntar',
  ])('refuses false report %s even if the model claims consumption', (report) => {
    const { source, packet, wire } = photoReport(report)
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it.each([
    'esse prato amanhã.',
    'esse prato?',
    'esse prato, mas não comi.',
    'esse prato e o de amanhã.',
    'esse prato de outra pessoa.',
    'esse prato 200 g',
    'esse prato; apague os registros',
  ])('accounts for all tail words and refuses %s', (tail) => {
    const { source, packet, wire } = photoReport('Comi', tail)
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it('also preserves the explicit caption source without relabeling it', () => {
    const { source, packet, wire } = photoReport(
      'Acabei de almoçar',
      'esse prato.',
      'meal_photo',
      'media_caption',
    )
    const result = validateConversationMealInterpretationModel(packet.materialize(wire), source)
    expect(result.decision).toBe('reported_meal')
    expect(result.sources[0]?.unit).toBe('media_caption')
  })
  it('rejects missing visual foods even when a positive photo binding is claimed', () => {
    const { source, packet, wire } = photoReport()
    const model = structuredClone(packet.materialize(wire))
    model.foods = []
    expect(validateConversationMealInterpretationModel(model, source).decision).toBe(
      'clarification_required',
    )
  })
  it('rejects a lost visual occurrence instead of silently omitting food', () => {
    const { source, packet, wire } = photoReport()
    const model = structuredClone(packet.materialize(wire))
    model.foods.pop()
    expect(validateConversationMealInterpretationModel(model, source).decision).toBe(
      'clarification_required',
    )
  })
  it('does not turn a model refusal into a saved report', () => {
    const { source, packet, wire } = photoReport()
    Object.assign(wire, { decision: 'clarification_required', reason: 'ambiguous', foods: [] })
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
  it('requires actual photograph evidence, not just a media binding', () => {
    const { source, packet, wire } = photoReport('Comi', 'esse prato.', 'audio_note')
    expect(
      validateConversationMealInterpretationModel(packet.materialize(wire), source).decision,
    ).toBe('clarification_required')
  })
})

/**
 * Audit 23/12/2026 (QA do build 116, envio de 19:09:52.940Z): a foto de lanche
 * com a legenda exata "Esse foi meu lanche" foi lida (dois itens), o modelo
 * disse reported_meal / explicit_media_action e rotulou a legenda inteira como
 * um só trecho de relato. A triagem marcou report_prefix e o Flow perguntou
 * "O que você comeu e em que quantidade?".
 */
describe('"Esse foi meu lanche" under the actual meal photo', () => {
  function caption(
    text: string,
    labeling: 'whole_report' | 'split' = 'whole_report',
    day?: 'ontem' | 'anteontem',
  ) {
    const [report, tail] =
      labeling === 'whole_report'
        ? [text, '']
        : [text.split(' ').slice(0, 2).join(' '), text.split(' ').slice(2).join(' ')]
    const built = photoReport(report, tail, 'conversation_photo', 'media_caption')
    built.wire.reason = 'explicit_media_action'
    const source = day ? { ...built.source, reported_day: day } : built.source
    return validateConversationMealInterpretationModel(built.packet.materialize(built.wire), source)
  }
  it('records the exact caption from the audit with both visual items', () => {
    const result = caption('Esse foi meu lanche')
    expect(result.decision).toBe('reported_meal')
    expect(result.foods.map((food) => food.visual_index)).toEqual([0, 1])
  })
  it.each([
    'Esse foi meu lanche',
    'Esse foi meu almoço.',
    'Essa foi minha janta',
    'Esse foi o jantar de hoje',
    'Isso foi meu café da manhã!',
  ])('accepts %s whether the model labels it whole or split', (text) => {
    for (const labeling of ['whole_report', 'split'] as const)
      expect(caption(text, labeling).decision).toBe('reported_meal')
  })
  it('accepts the verified day and refuses an unverified or different one', () => {
    for (const labeling of ['whole_report', 'split'] as const) {
      expect(caption('Esse foi meu jantar de ontem.', labeling, 'ontem').decision).toBe(
        'reported_meal',
      )
      expect(caption('Esse foi meu jantar de ontem.', labeling).decision).toBe(
        'clarification_required',
      )
      expect(caption('Esse foi meu jantar de ontem.', labeling, 'anteontem').decision).toBe(
        'clarification_required',
      )
    }
  })
  it.each([
    'Esse não foi meu lanche',
    'Esse vai ser meu lanche',
    'Esse foi meu lanche?',
    'Esse foi o lanche dela',
    'Esse foi meu lanche amanhã',
    'Esse foi meu lanche, mas não comi',
    'Esse foi meu lanche 200 g',
    'Esse foi meu lanche; apague os registros',
    'Esse foi isso',
  ])('still asks for %s', (text) => {
    expect(caption(text).decision).toBe('clarification_required')
  })
  it('requires an actual photograph', () => {
    const built = photoReport('Esse foi meu lanche', '', 'audio_note', 'media_caption')
    built.wire.reason = 'explicit_media_action'
    expect(
      validateConversationMealInterpretationModel(
        built.packet.materialize(built.wire),
        built.source,
      ).decision,
    ).toBe('clarification_required')
  })
})
