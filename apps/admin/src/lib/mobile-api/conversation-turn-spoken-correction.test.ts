import { describe, expect, it, vi } from 'vitest'
import { bindConversationIntake } from './conversation-intake-contracts'
import { createSupabaseFlowInboundTextLookup } from './conversation-turn-replies'

// C4: a correção falada. A conversa guarda "Mensagem de áudio"; a transcrição
// vem do áudio que a entrada nomeia, só se for da pessoa, processado e sem
// legenda nem contexto.
const owner = '11111111-1111-4111-8111-111111111111'
const intakeId = '22222222-2222-4222-8222-222222222222'
const assetId = '33333333-3333-4333-8333-333333333333'
const epoch = '44444444-4444-4444-8444-444444444444'

function intake(source: Record<string, unknown>) {
  const input = { intake_protocol: 'conversation.intake.v1', intake_id: intakeId, source }
  const bound = bindConversationIntake(owner, `cintake1:${intakeId}`, input)
  const binding = {
    owner_id: owner,
    intake_id: intakeId,
    input_hash: bound.inputHash,
    epoch,
    admitted_at: '2026-12-09T13:00:00Z',
  }
  return { input, binding }
}

const audioSource = {
  channel: 'media',
  media_asset_id: assetId,
  user_action: 'report_actual_record',
}
const processedAudio = {
  kind: 'audio_note',
  status: 'processed',
  context_text: null,
  processing_result: { text: 'Digo, salame por calabresa', language: 'pt' },
}

function lookup(
  read: { data: unknown; error: unknown },
  asset: { data: unknown; error: unknown } = { data: processedAudio, error: null },
) {
  const eq = vi.fn()
  const chain = {
    select: vi.fn(() => chain),
    eq: eq.mockImplementation(() => chain),
    maybeSingle: vi.fn(async () => asset),
  }
  const db = { rpc: vi.fn(async () => read), from: vi.fn(() => chain) }
  return { db, eq, port: createSupabaseFlowInboundTextLookup(db as never) }
}

describe('C4 — transcrição do áudio para a proposta de correção', () => {
  it('lê a transcrição do áudio da própria pessoa', async () => {
    const { input, binding } = intake(audioSource)
    const h = lookup({
      data: { action: 'available', intake: binding, source_input: input },
      error: null,
    })
    await expect(h.port.findSpokenText?.(binding)).resolves.toBe('Digo, salame por calabresa')
    expect(h.db.rpc).toHaveBeenCalledWith('read_conversation_intake', {
      p_user_id: owner,
      p_intake_id: intakeId,
      p_input_hash: binding.input_hash,
      p_expected_epoch: epoch,
    })
    expect(h.db.from).toHaveBeenCalledWith('media_assets')
    expect(h.eq).toHaveBeenCalledWith('user_id', owner)
    expect(h.eq).toHaveBeenCalledWith('id', assetId)
  })

  it('áudio com legenda: a legenda já é o texto da conversa, não lê a transcrição', async () => {
    const { input, binding } = intake({ ...audioSource, caption: 'jantar' })
    const h = lookup({
      data: { action: 'available', intake: binding, source_input: input },
      error: null,
    })
    await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
    expect(h.db.from).not.toHaveBeenCalled()
  })

  it('entrada de texto não tem transcrição', async () => {
    const { input, binding } = intake({ channel: 'text', text: 'Digo, salame por calabresa' })
    const h = lookup({
      data: { action: 'available', intake: binding, source_input: input },
      error: null,
    })
    await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
    expect(h.db.from).not.toHaveBeenCalled()
  })

  it.each([
    ['a entrada foi invalidada', { action: 'stale_epoch' }],
    ['a entrada não existe', { action: 'absent' }],
  ])('%s: nada', async (_label, data) => {
    const { binding } = intake(audioSource)
    const h = lookup({ data, error: null })
    await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
    expect(h.db.from).not.toHaveBeenCalled()
  })

  it('outra pessoa ou outra época na resposta: nada', async () => {
    const { input, binding } = intake(audioSource)
    for (const intakeChange of [
      { owner_id: '55555555-5555-4555-8555-555555555555' },
      { epoch: '66666666-6666-4666-8666-666666666666' },
    ]) {
      const h = lookup({
        data: { action: 'available', intake: { ...binding, ...intakeChange }, source_input: input },
        error: null,
      })
      await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
      expect(h.db.from).not.toHaveBeenCalled()
    }
  })

  it('uma entrada que não bate com o hash do turno: nada', async () => {
    const { binding } = intake(audioSource)
    const other = intake({ ...audioSource, media_asset_id: '77777777-7777-4777-8777-777777777777' })
    const h = lookup({
      data: { action: 'available', intake: binding, source_input: other.input },
      error: null,
    })
    await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
    expect(h.db.from).not.toHaveBeenCalled()
  })

  it.each([
    ['foto', { ...processedAudio, kind: 'conversation_photo' }],
    ['áudio apagado', { ...processedAudio, status: 'deleted' }],
    ['áudio ainda processando', { ...processedAudio, status: 'processing' }],
    ['áudio com contexto escrito', { ...processedAudio, context_text: 'no almoço' }],
    ['sem transcrição', { ...processedAudio, processing_result: {} }],
    ['registro ausente (de outra pessoa)', null],
  ])('%s: nada', async (_label, asset) => {
    const { input, binding } = intake(audioSource)
    const h = lookup(
      { data: { action: 'available', intake: binding, source_input: input }, error: null },
      { data: asset, error: null },
    )
    await expect(h.port.findSpokenText?.(binding)).resolves.toBeNull()
  })

  it('falha do banco vira erro (a rota responde correction null)', async () => {
    const { input, binding } = intake(audioSource)
    await expect(
      lookup({ data: null, error: { message: 'down' } }).port.findSpokenText?.(binding),
    ).rejects.toThrow('Flow input unavailable')
    await expect(
      lookup(
        { data: { action: 'available', intake: binding, source_input: input }, error: null },
        { data: null, error: { message: 'down' } },
      ).port.findSpokenText?.(binding),
    ).rejects.toThrow('Flow input unavailable')
  })
})
