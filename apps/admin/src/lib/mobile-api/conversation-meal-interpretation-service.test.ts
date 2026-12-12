import type { ServiceClient } from '@mpp/db'
import { describe, expect, it, vi } from 'vitest'
import {
  candidateAuth,
  candidateBinding,
  candidateCommand,
  candidateEpoch,
  candidateId,
  candidateOwner,
} from './__fixtures__/conversation-candidate'
import { bindConversationCommand } from './conversation-command-contracts'
import type { ConversationMealInterpretation } from './conversation-meal-interpretation-contracts'
import { interpretPersistedConversationMeal } from './conversation-meal-interpretation-service'
import { createOpenRouterConversationMealInterpreter } from './conversation-meal-interpreter'
import { workoutDigest } from './conversation-workout-contracts'
import { MobileApiError } from './http'

const attemptId = '10000000-0000-4000-8000-000000000010'
const sourceHash = 'a'.repeat(64)
const unavailableDb = {} as ServiceClient
function interpretation(): ConversationMealInterpretation {
  return {
    schema: 'conversation.meal-interpretation.v1',
    interpreter_version: 'conversation.meal-interpreter.v1',
    owner_id: candidateOwner,
    command_id: candidateId,
    attempt_id: attemptId,
    input_hash: candidateCommand().inputHash,
    source_hash: sourceHash,
    source_units: ['command_text'],
    decision: 'clarification_required',
    reason: 'ambiguous',
    sources: [
      {
        unit: 'command_text',
        classification: 'ambiguous',
        spans: [{ start: 0, end: 15, kind: 'other', food_index: null }],
        visual_indexes: [],
      },
    ],
    foods: [],
    provider_metadata: {
      model: 'anthropic/claude-haiku-4.5',
      prompt_tokens: 10,
      completion_tokens: 20,
      cost_usd: null,
      latency_ms: 100,
    },
  }
}
function record(action: string, status = 'completed') {
  return {
    action,
    owner_id: candidateOwner,
    command_id: candidateId,
    attempt_id: attemptId,
    interpreter_version: 'conversation.meal-interpreter.v1',
    input_hash: candidateCommand().inputHash,
    source_hash: sourceHash,
    epoch: candidateEpoch,
    status,
    result: status === 'completed' ? interpretation() : null,
    result_hash: status === 'completed' ? 'b'.repeat(64) : null,
    started_at: '2026-11-04T00:00:00Z',
    finished_at: status === 'started' ? null : '2026-11-04T00:00:01Z',
    error_code: status === 'unknown' ? 'provider_outcome_unknown' : null,
  }
}
function dependencies(command = candidateCommand()) {
  const interpreted = { ...interpretation(), input_hash: command.inputHash }
  const saved = (action: string, status = 'completed') => ({
    ...record(action, status),
    input_hash: command.inputHash,
    result: status === 'completed' ? interpreted : null,
  })
  const journal = {
    read: vi.fn().mockResolvedValue({ action: 'absent' }),
    admit: vi.fn().mockResolvedValue({
      action: 'admitted',
      binding: { ...candidateBinding(), input_hash: command.inputHash },
    }),
    attach: vi.fn(() => {
      throw new Error('legacy candidate attach forbidden')
    }),
  }
  const sources = {
    capture: vi.fn().mockResolvedValue({
      action: 'captured',
      sourceHash,
      capturedAt: '2026-11-04T00:00:00Z',
      epoch: candidateEpoch,
      context: {
        schema: 'conversation.meal-source.v1',
        owner_id: candidateOwner,
        command_id: candidateId,
        input_hash: command.inputHash,
        epoch: candidateEpoch,
        source_input: command.command,
        source_units: ['command_text'],
        source_evidence: {},
        media: null,
        catalog: {},
        owner: {},
        clinical: {},
        day: {},
      },
    }),
  }
  const store = {
    read: vi.fn().mockResolvedValue({ action: 'absent' }),
    start: vi.fn().mockResolvedValue(saved('claimed', 'started')),
    commit: vi.fn().mockResolvedValue(saved('committed')),
    markUnknown: vi.fn().mockResolvedValue(saved('committed', 'unknown')),
  }
  const interpreter = { interpret: vi.fn().mockResolvedValue(interpreted) }
  return { journal, sources, store, interpreter }
}
function run(d: ReturnType<typeof dependencies>, raw: unknown = candidateCommand().command) {
  return interpretPersistedConversationMeal(
    unavailableDb,
    candidateAuth,
    `cmsg1:${candidateId}`,
    raw,
    d,
  )
}

describe('actual durable meal interpretation composition', () => {
  it.each([
    { caption: null, decision: 'local', missingPortion: false },
    { caption: null, decision: 'local', missingPortion: true },
    { caption: 'Só queria saber o que tem na foto', decision: 'provider', missingPortion: false },
    {
      caption: 'Esse foi meu jantar de ontem.',
      capturedDay: '2026-11-03',
      decision: 'local',
      missingPortion: true,
    },
    {
      caption: 'Essa foi minha refeição de anteontem.',
      capturedDay: '2026-11-02',
      decision: 'local',
      missingPortion: false,
    },
    {
      caption: 'Esse foi meu jantar de ontem.',
      capturedDay: '2026-11-02',
      decision: 'provider',
      missingPortion: false,
    },
    {
      caption: 'Esse foi meu jantar de ontem.',
      decision: 'provider',
      missingPortion: false,
    },
    {
      caption: 'Esse foi meu jantar de ontem, mas deixei o pão.',
      capturedDay: '2026-11-03',
      decision: 'provider',
      missingPortion: false,
    },
    {
      caption: null,
      decision: 'local',
      missingPortion: false,
      sharedPreparation: true,
    },
    {
      caption: 'Comi 220 g de moqueca de peixe.',
      decision: 'caption',
      missingPortion: false,
      sharedPreparation: true,
    },
  ])('uses independently bound photo intent locally (%o)', async ({
    caption,
    capturedDay,
    decision,
    missingPortion,
    sharedPreparation,
  }) => {
    const base = candidateCommand()
    const assetId = '10000000-0000-4000-8000-000000000011'
    const origin = {
      schema: 'conversation.intake-media-origin.v1',
      intake_id: '10000000-0000-4000-8000-000000000012',
      claim_id: '10000000-0000-4000-8000-000000000013',
      input_hash: 'd'.repeat(64),
      source_hash: 'e'.repeat(64),
      decision_hash: 'f'.repeat(64),
      epoch: candidateEpoch,
    }
    const observations: {
      name: string
      quantity_g_estimate: number
      confidence: number
      notes?: string
    }[] = sharedPreparation
      ? [
          {
            name: 'moqueca de peixe',
            quantity_g_estimate: 0,
            confidence: 0.92,
            notes: 'Porção consumida ainda não informada',
          },
        ]
      : [{ name: 'pão francês', quantity_g_estimate: 50, confidence: 0.95 }]

    if (missingPortion) observations.push({ name: 'salada', quantity_g_estimate: 0, confidence: 0 })
    const media = {
      asset_id: assetId,
      owner_id: candidateOwner,
      catalog_version: 2,
      kind: 'conversation_photo',
      status: 'processed',
      processed_at: '2026-11-04T00:00:00Z',
      updated_at: '2026-11-04T00:00:00Z',
      context_text: null,
      processing_result: {
        schema: 'conversation.image-result.v1',
        status: 'ready',
        classification: 'meal',
        analysis: {
          type: 'meal',
          items: observations,
          ...(sharedPreparation && { meal_context: 'Porção individual não visível no recipiente' }),
        },
      },
    }
    const command = bindConversationCommand(candidateOwner, `cmsg1:${candidateId}`, {
      ...base.command,
      source: {
        channel: 'media',
        user_action: 'report_actual_record',
        media_asset_id: assetId,
        ...(caption ? { caption } : {}),
      },
      intake_origin: origin,
    })
    const d = dependencies(command)
    const source_units = caption ? ['media_caption', 'vision_items'] : ['vision_items']
    d.sources.capture.mockResolvedValue({
      sourceHash,
      capturedAt: '2026-11-04T00:00:00Z',
      epoch: candidateEpoch,
      context: {
        schema: 'conversation.meal-source.v2',
        owner_id: candidateOwner,
        command_id: candidateId,
        input_hash: command.inputHash,
        epoch: candidateEpoch,
        source_input: command.command,
        source_units,
        source_evidence: { caption, context_text: null, transcript: null },
        media,
        intake_projection: {
          schema: 'conversation.intake-media-projection.v1',
          origin,
          media: {
            asset_id: assetId,
            owner_id: candidateOwner,
            catalog_version: 2,
            kind: media.kind,
            processed_at: media.processed_at,
            updated_at: media.updated_at,
            processing_hash: workoutDigest({
              context_text: media.context_text,
              processing_result: media.processing_result,
            }),
          },
          child_input_hash: command.inputHash,
        },
        catalog: {},
        owner: {},
        clinical: capturedDay ? { date: '2026-11-04' } : {},
        day: capturedDay ? { date: capturedDay } : {},
      },
    })
    d.interpreter.interpret.mockResolvedValue({
      ...interpretation(),
      input_hash: command.inputHash,
      source_units,
    })
    d.store.commit.mockImplementation(async (_command, _attempt, result) => ({
      ...record('committed'),
      input_hash: command.inputHash,
      result,
    }))
    const outcome = await run(d, command.command)
    if (decision === 'provider') {
      expect(d.interpreter.interpret).toHaveBeenCalledTimes(1)
      expect(outcome.interpretation).toMatchObject({ decision: 'clarification_required' })
    } else if (decision === 'caption') {
      expect(d.interpreter.interpret).not.toHaveBeenCalled()
      expect(outcome.interpretation).toMatchObject({
        decision: 'reported_meal',
        reason: 'explicit_report',
        source_hash: sourceHash,
        source_units: ['media_caption', 'vision_items'],
        foods: [
          {
            index: 0,
            name: { unit: 'media_caption', start: 14, end: 30 },
            quantity: { unit: 'media_caption', start: 5, end: 8 },
            unit: { unit: 'media_caption', start: 9, end: 10 },
            visual_index: 0,
          },
        ],
      })
      d.store.read.mockResolvedValue({
        ...record('replay'),
        input_hash: command.inputHash,
        result: outcome.interpretation,
      })
      expect(await run(d, command.command)).toEqual(outcome)
      expect(d.store.start).toHaveBeenCalledTimes(1)
      expect(d.sources.capture).toHaveBeenCalledTimes(1)
    } else {
      expect(d.interpreter.interpret).not.toHaveBeenCalled()
      expect(outcome.interpretation).toMatchObject({
        decision: 'reported_meal',
        reason: 'explicit_media_action',
        foods: observations.map((_, index) => ({
          index,
          name: null,
          quantity: null,
          unit: null,
          visual_index: index,
        })),
        provider_metadata: { prompt_tokens: 0, completion_tokens: 0, cost_usd: 0 },
      })
    }
    expect(d.store.commit).toHaveBeenCalledTimes(1)
  })

  it('does not reconcile or process after a known admission quota refusal', async () => {
    const d = dependencies()
    d.journal.admit.mockRejectedValue(
      new MobileApiError(429, 'conversation_admission_rate_limited', 'Wait'),
    )
    await expect(run(d)).rejects.toMatchObject({
      status: 429,
      code: 'conversation_admission_rate_limited',
    })
    expect(d.journal.admit).toHaveBeenCalledTimes(1)
    expect(d.journal.read).toHaveBeenCalledTimes(1)
    for (const call of [d.sources.capture, d.store.start, d.interpreter.interpret, d.store.commit])
      expect(call).not.toHaveBeenCalled()
  })

  it('reads before any admission/capture and replays without a provider call', async () => {
    const d = dependencies()
    d.store.read.mockResolvedValue(record('available'))
    expect(await run(d)).toMatchObject({ status: 'interpreted', interpretation: interpretation() })
    for (const call of [
      d.journal.read,
      d.journal.admit,
      d.sources.capture,
      d.store.start,
      d.interpreter.interpret,
      d.store.commit,
    ])
      expect(call).not.toHaveBeenCalled()
  })
  it('admission + actual captured source + DB claim precede the one provider call and result commit', async () => {
    const d = dependencies()
    expect(await run(d)).toMatchObject({ status: 'interpreted', interpretation: interpretation() })
    expect(d.journal.admit).toHaveBeenCalledWith(candidateCommand())
    expect(d.sources.capture).toHaveBeenCalledWith(candidateCommand())
    expect(d.store.start).toHaveBeenCalledWith(candidateCommand(), sourceHash)
    expect(d.interpreter.interpret).toHaveBeenCalledTimes(1)
    expect(d.interpreter.interpret).toHaveBeenCalledWith(
      expect.objectContaining({
        source_units: ['command_text'],
        sources: [{ unit: 'command_text', text: 'Comi arroz 200 g', visual_items: [] }],
      }),
      expect.objectContaining({ attemptId, remainingMs: expect.any(Number) }),
    )
    expect(d.store.commit).toHaveBeenCalledWith(candidateCommand(), attemptId, interpretation())
    expect(d.journal.attach).not.toHaveBeenCalled()
  })
  it.each([
    'started',
    'unknown',
    'error',
  ])('never reclaims or pays again for durable %s', async (status) => {
    const d = dependencies()
    d.store.read.mockResolvedValue(record('reconciliation_required', status))
    await expect(run(d)).rejects.toMatchObject({
      status: 409,
      code: 'conversation_meal_interpretation_reconciliation_required',
    })
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
    expect(d.store.start).not.toHaveBeenCalled()
    expect(d.sources.capture).not.toHaveBeenCalled()
  })
  it('a competing claim returns only its terminal winner without calling provider', async () => {
    const d = dependencies()
    d.store.start.mockResolvedValue(record('replay'))
    expect(await run(d)).toMatchObject({ status: 'interpreted' })
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
  it('lost start response reconciles by read and never converts stored started into permission', async () => {
    const d = dependencies()
    d.store.start.mockRejectedValue(new Error('lost response'))
    d.store.read
      .mockResolvedValueOnce({ action: 'absent' })
      .mockResolvedValueOnce(record('reconciliation_required', 'started'))
    await expect(run(d)).rejects.toMatchObject({ status: 409 })
    expect(d.store.start).toHaveBeenCalledTimes(1)
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
  it('lost success commit response returns only a persisted read result', async () => {
    const d = dependencies()
    d.store.commit.mockRejectedValue(new Error('lost commit'))
    d.store.read
      .mockResolvedValueOnce({ action: 'absent' })
      .mockResolvedValueOnce(record('available'))
    expect(await run(d)).toMatchObject({ interpretation: interpretation() })
    expect(d.interpreter.interpret).toHaveBeenCalledTimes(1)
    expect(d.store.commit).toHaveBeenCalledTimes(1)
    expect(d.store.markUnknown).not.toHaveBeenCalled()
  })
  it('an unresolved commit remains reconciliation, with no second commit or provider attempt', async () => {
    const d = dependencies()
    d.store.commit.mockRejectedValue(new Error('uncertain'))
    d.store.read
      .mockResolvedValueOnce({ action: 'absent' })
      .mockResolvedValueOnce(record('reconciliation_required', 'started'))
    await expect(run(d)).rejects.toMatchObject({ status: 409 })
    expect(d.store.commit).toHaveBeenCalledTimes(1)
    expect(d.interpreter.interpret).toHaveBeenCalledTimes(1)
  })
  it('provider failure marks unknown once and never reruns extraction/domain work', async () => {
    const d = dependencies()
    d.interpreter.interpret.mockRejectedValue(new Error('private provider detail'))
    d.store.read
      .mockResolvedValueOnce({ action: 'absent' })
      .mockResolvedValueOnce(record('reconciliation_required', 'unknown'))
    await expect(run(d)).rejects.toMatchObject({ status: 409 })
    expect(d.store.markUnknown).toHaveBeenCalledWith(
      candidateCommand(),
      attemptId,
      'provider_outcome_unknown',
    )
    expect(d.store.commit).not.toHaveBeenCalled()
    expect(d.interpreter.interpret).toHaveBeenCalledTimes(1)
  })
  it.each([
    ['model_schema', 'unknown'],
    ['reference_binding', 'question'],
  ] as const)('settles a real %s failure once as %s and never pays again on its durable read', async (reason, outcome) => {
    const d = dependencies(),
      sink = vi.fn(),
      complete = vi.fn(async () => ({
        content: JSON.stringify(
          reason === 'model_schema'
            ? { private_model_output: 'secret-sentinel' }
            : {
                schema: 'conversation.meal-source-labels.v1',
                decision: 'reported_meal',
                reason: 'explicit_report',
                sources: {
                  command_text: {
                    classification: 'reported',
                    labels: {
                      t0: { kind: 'report', food_index: -1 },
                      t1: { kind: 'food', food_index: 0 },
                      t2: { kind: 'unit', food_index: 0 },
                      t3: { kind: 'food', food_index: 0 },
                    },
                  },
                },
                foods: [{ index: 0, visual_index: -1 }],
              },
          (key, value) =>
            key === 'labels' && value !== null && typeof value === 'object' && !Array.isArray(value)
              ? Object.values(value)
              : value,
        ),
        toolCalls: [],
        model: 'anthropic/claude-haiku-4.5',
        promptTokens: 100,
        completionTokens: 100,
        totalTokens: 200,
        costUsd: null,
        latencyMs: 100,
        finishReason: 'stop' as const,
      })),
      interpreter = createOpenRouterConversationMealInterpreter('synthetic', { complete }, sink)
    d.interpreter.interpret.mockImplementation(interpreter.interpret)
    d.store.read
      .mockResolvedValueOnce({ action: 'absent' })
      .mockResolvedValue(record('reconciliation_required', 'unknown'))
    // Audit 12-10: an answer that binds two names or amounts to one food is
    // stored as an unclear report, so the Flow asks instead of returning 409
    // and leaving the app on "Aguardando a confirmação do registro".
    const asked = outcome === 'question'
    if (asked) {
      d.store.commit.mockImplementation(async (_command, _attempt, result) => ({
        ...record('committed', 'completed'),
        result,
      }))
      expect(await run(d)).toMatchObject({
        status: 'interpreted',
        interpretation: { decision: 'clarification_required', reason: 'ambiguous', foods: [] },
      })
    } else {
      await expect(run(d)).rejects.toMatchObject({ status: 409 })
      await expect(run(d)).rejects.toMatchObject({ status: 409 })
    }
    expect(sink.mock.calls).toEqual([
      [
        {
          event: 'conversation_meal_interpreter_failure',
          stage: 'validation',
          error_name: 'MobileApiError',
          http_status: 503,
          validation_reason: reason,
        },
      ],
    ])
    expect(d.store.markUnknown).toHaveBeenCalledTimes(asked ? 0 : 1)
    if (!asked)
      expect(d.store.markUnknown).toHaveBeenCalledWith(
        candidateCommand(),
        attemptId,
        'provider_outcome_unknown',
      )
    expect(d.store.commit).toHaveBeenCalledTimes(asked ? 1 : 0)
    for (const call of [complete, d.store.start, d.sources.capture, d.journal.admit])
      expect(call).toHaveBeenCalledTimes(1)
  })
  it('does not persist a returned interpretation belonging to another source', async () => {
    const d = dependencies()
    d.interpreter.interpret.mockResolvedValue({ ...interpretation(), source_hash: 'f'.repeat(64) })
    await expect(run(d)).rejects.toMatchObject({ status: 409 })
    expect(d.store.commit).not.toHaveBeenCalled()
    expect(d.store.markUnknown).toHaveBeenCalledTimes(1)
  })
  it('does not call provider if the DB claim has another epoch', async () => {
    const d = dependencies()
    d.store.start.mockResolvedValue({
      ...record('claimed', 'started'),
      epoch: '10000000-0000-4000-8000-000000000099',
    })
    await expect(run(d)).rejects.toMatchObject({ status: 503 })
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
  it('uses a finite backend budget before doing any lookup', async () => {
    const d = dependencies()
    await expect(
      interpretPersistedConversationMeal(
        unavailableDb,
        candidateAuth,
        `cmsg1:${candidateId}`,
        candidateCommand().command,
        { ...d, remainingMs: Number.NaN },
      ),
    ).rejects.toMatchObject({ status: 503 })
    expect(d.store.read).not.toHaveBeenCalled()
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
  it.each([
    'stale_epoch',
    'source_conflict',
    'day_closed',
  ])('refusal %s makes no provider call', async (action) => {
    const d = dependencies()
    d.store.start.mockResolvedValue({ action })
    await expect(run(d)).rejects.toMatchObject({ status: 409 })
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
  it('does not route bare food lists through the old first-person pre-gate', async () => {
    const command = structuredClone(candidateCommand().command)
    Object.assign(command, { source: { channel: 'text', text: 'arroz 200 g; feijão 100 g' } })
    const bound = bindConversationCommand(candidateOwner, `cmsg1:${candidateId}`, command),
      d = dependencies(bound)
    expect(await run(d, command)).toMatchObject({ status: 'interpreted' })
    expect(d.interpreter.interpret).toHaveBeenCalledWith(
      expect.objectContaining({
        sources: [{ unit: 'command_text', text: 'arroz 200 g; feijão 100 g', visual_items: [] }],
      }),
      expect.any(Object),
    )
    expect(d.journal.attach).not.toHaveBeenCalled()
  })
  it('rejects changed identity before any lookup', async () => {
    const d = dependencies()
    await expect(
      interpretPersistedConversationMeal(
        unavailableDb,
        candidateAuth,
        'wrong-key',
        candidateCommand().command,
        d,
      ),
    ).rejects.toMatchObject({ status: 422 })
    expect(d.store.read).not.toHaveBeenCalled()
  })
  it('detaches callbacks and the authenticated command before the first await', async () => {
    const d = dependencies()
    let release!: () => void
    d.store.read.mockImplementationOnce(async () => {
      await new Promise<void>((resolve) => {
        release = resolve
      })
      return { action: 'absent' }
    })
    const raw = structuredClone(candidateCommand().command),
      response = run(d, raw)
    const original = d.interpreter.interpret
    d.interpreter.interpret = vi.fn().mockRejectedValue(new Error('mutated dependency'))
    Object.assign(raw, { source: { channel: 'text', text: 'changed' } })
    release()
    expect(await response).toMatchObject({ status: 'interpreted' })
    expect(original).toHaveBeenCalledTimes(1)
    expect(d.interpreter.interpret).not.toHaveBeenCalled()
  })
})
