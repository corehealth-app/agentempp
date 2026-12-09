/** C3 (paridade com o WhatsApp, W4): um alimento sai da refeição da
 * conversa, com desfazer em 5 minutos, na trilha auditada da edição ligada.
 * O SQL é coberto por supabase/tests/conversation_meal_item_removal.sql. */
import type { ServiceClient } from '@mpp/db'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { candidateAuth } from './__fixtures__/conversation-candidate'
import {
  editAuthId,
  editBinding,
  editNewId,
  editOperationId,
  editReadState,
  editReceipt,
  editState,
  editTargetId,
  writerBinding,
} from './__fixtures__/conversation-meal-edit'
import {
  bindConversationMealEdit,
  parseConversationMealEditInput,
  parseConversationMealEditReceipt,
  parseConversationMealEditState,
} from './conversation-meal-edit-contracts'
import { projectConversationMealGroup } from './conversation-meal-edit-public'
import { createConversationMealEditPublicRoutes } from './conversation-meal-edit-public-routes'
import { createSupabaseConversationMealEditStore } from './conversation-meal-edit-store'
import type { MobileRouteRuntime } from './route'

const auth = {
  ...candidateAuth,
  authUserId: editAuthId,
  identity: { ...candidateAuth.identity, id: editAuthId },
  patient: { ...candidateAuth.patient, authUserId: editAuthId },
}
const secondId = 'ffffffff-0000-4000-8000-000000000099'
const undoId = '10000000-0000-4000-8000-000000000083'
const base = {
  schema: 'conversation.meal-edit.v1',
  expected_version: `v1:${'a'.repeat(64)}`,
}
function removeInput(revision = 1) {
  return { ...base, kind: 'remove', expected_revision: revision, record_id: secondId }
}
function undoInput(revision = 2) {
  return { ...base, kind: 'undo_remove', expected_revision: revision, target_operation_id: undoId }
}
/** The registered meal with a second food (ids keep SQL order). */
function twoItemState() {
  const state = editState(),
    first = state.items[0]
  return { ...state, items: [first, { ...first, id: secondId, food_name: 'Feijão' }] }
}
function bound(input: unknown, operationId = editOperationId) {
  return bindConversationMealEdit({ binding: editBinding(), operationId, input })
}
function removedReceipt(inputHash: string, operationId = editOperationId, revision = 2) {
  return {
    ...editReceipt(inputHash),
    operation_id: operationId,
    kind: 'item_removed',
    revision,
    removed_item_ids: [secondId],
    new_item_ids: [],
    next_record_id: null,
  }
}
function undoneReceipt(inputHash: string, operationId = editOperationId) {
  return {
    ...editReceipt(inputHash),
    operation_id: operationId,
    kind: 'item_remove_undone',
    revision: 3,
    undo_expires_at: null,
    target_operation_id: undoId,
    removed_item_ids: [],
    new_item_ids: [editNewId],
    next_record_id: editNewId,
  }
}
/** State read right after a removal: one food left, the removal is the last operation. */
function afterRemovalWire(observedAt = '2026-11-04T12:02:00.000004+00:00') {
  const original = editReadState()
  return {
    ...original,
    revision: 2,
    observed_at: observedAt,
    current_state: editState(),
    last_operation: removedReceipt('cd'.repeat(32), undoId),
  }
}

describe('C3 removal contracts', () => {
  it('accepts the closed remove and undo inputs and nothing extra', () => {
    expect(parseConversationMealEditInput(removeInput())).toEqual(removeInput())
    expect(parseConversationMealEditInput(undoInput())).toEqual(undoInput())
    expect(() => parseConversationMealEditInput({ ...removeInput(), items: [] })).toThrow()
    expect(() => parseConversationMealEditInput({ ...undoInput(), record_id: secondId })).toThrow()
    expect(() => parseConversationMealEditInput({ ...removeInput(), record_id: 'x' })).toThrow()
  })
  it('qualifies a removal receipt only for the food the operation named', () => {
    const op = bound(removeInput())
    expect(parseConversationMealEditReceipt(removedReceipt(op.inputHash), op)).toMatchObject({
      kind: 'item_removed',
      removed_item_ids: [secondId],
    })
    expect(() =>
      parseConversationMealEditReceipt(
        { ...removedReceipt(op.inputHash), removed_item_ids: [editNewId] },
        op,
      ),
    ).toThrow()
    expect(() =>
      parseConversationMealEditReceipt(
        { ...removedReceipt(op.inputHash), new_item_ids: [editNewId], next_record_id: editNewId },
        op,
      ),
    ).toThrow()
    expect(() =>
      parseConversationMealEditReceipt(
        { ...removedReceipt(op.inputHash), undo_expires_at: null },
        op,
      ),
    ).toThrow()
    expect(() =>
      parseConversationMealEditReceipt({ ...removedReceipt(op.inputHash), kind: 'saved' }, op),
    ).toThrow()
  })
  it('accepts a removal at the first revision, when the meal was registered with two foods', () => {
    const op = bound(removeInput(0))
    expect(
      parseConversationMealEditReceipt(removedReceipt(op.inputHash, editOperationId, 1), op),
    ).toMatchObject({ revision: 1 })
  })
  it('qualifies an undo receipt only for its target and with the restored food', () => {
    const op = bound(undoInput())
    expect(parseConversationMealEditReceipt(undoneReceipt(op.inputHash), op)).toMatchObject({
      kind: 'item_remove_undone',
      new_item_ids: [editNewId],
    })
    expect(() =>
      parseConversationMealEditReceipt(
        { ...undoneReceipt(op.inputHash), target_operation_id: editTargetId },
        op,
      ),
    ).toThrow()
    expect(() =>
      parseConversationMealEditReceipt(
        { ...undoneReceipt(op.inputHash), new_item_ids: [], next_record_id: null },
        op,
      ),
    ).toThrow()
  })
})

describe('C3 meal group negotiation', () => {
  it('hides a removal from clients that did not ask for it', () => {
    const state = parseConversationMealEditState(afterRemovalWire(), editBinding())
    expect(() => projectConversationMealGroup(auth, editBinding(), state)).toThrow()
    expect(() => projectConversationMealGroup(auth, editBinding(), state, true)).toThrow()
  })
  it('offers the undo for five minutes and refuses removing the last food', () => {
    const state = parseConversationMealEditState(afterRemovalWire(), editBinding())
    expect(projectConversationMealGroup(auth, editBinding(), state, false, true)).toMatchObject({
      schema: 'conversation.meal-group.v5',
      revision: 2,
      last_operation: { kind: 'item_removed', removed_item_ids: [secondId], new_item_ids: [] },
      actions: {
        remove_item: { allowed: false, reason: 'last_item' },
        undo_remove: { allowed: true },
        undo_save: { allowed: false, reason: 'no_save_to_undo' },
        change_placement: { allowed: true },
        undo_placement: { allowed: false, reason: 'no_save_to_undo' },
      },
    })
    const late = parseConversationMealEditState(
      afterRemovalWire('2026-11-04T12:06:00.123456+00:00'),
      editBinding(),
    )
    expect(projectConversationMealGroup(auth, editBinding(), late, true, true)).toMatchObject({
      actions: { undo_remove: { allowed: false, reason: 'undo_expired' } },
    })
  })
  it('offers removal on a meal with two foods and keeps older schemas unchanged', () => {
    const wire = { ...editReadState(), current_state: twoItemState() }
    const state = parseConversationMealEditState(wire, editBinding())
    const v5 = projectConversationMealGroup(auth, editBinding(), state, true, true)
    expect(v5).toMatchObject({
      schema: 'conversation.meal-group.v5',
      actions: {
        remove_item: { allowed: true },
        undo_remove: { allowed: false, reason: 'no_removal_to_undo' },
      },
    })
    const v3 = projectConversationMealGroup(auth, editBinding(), state, true)
    expect(v3.schema).toBe('conversation.meal-group.v3')
    expect(v3.actions).not.toHaveProperty('remove_item')
    expect(projectConversationMealGroup(auth, editBinding(), state).actions).not.toHaveProperty(
      'undo_remove',
    )
  })
  it('blocks removal on a closed day', () => {
    const wire = {
      ...editReadState(),
      current_state: { ...twoItemState(), snapshot: { ...editState().snapshot, day_closed: true } },
    }
    const state = parseConversationMealEditState(wire, editBinding())
    expect(projectConversationMealGroup(auth, editBinding(), state, true, true)).toMatchObject({
      actions: { remove_item: { allowed: false, reason: 'day_closed' } },
    })
  })
})

describe('C3 store transport', () => {
  function transport(handler: (name: string) => unknown) {
    const calls: { name: string; args: Record<string, unknown> }[] = []
    const client = {
      rpc: async (name: string, args: Record<string, unknown>) => {
        calls.push({ name, args })
        return handler(name)
      },
    } as unknown as ServiceClient
    return { calls, store: createSupabaseConversationMealEditStore(client) }
  }
  const write = (input: unknown, expectedState: unknown = twoItemState()) => ({
    binding: editBinding(),
    operationId: editOperationId,
    input,
    expectedState,
    requestId: 'removal-test',
  })
  it('calls only the removal writer, with the request id', async () => {
    const op = bound(removeInput())
    const t = transport(() => ({
      data: {
        action: 'committed',
        command: writerBinding(),
        receipt: removedReceipt(op.inputHash),
      },
      error: null,
    }))
    expect(await t.store.itemRemoval(write(removeInput()))).toMatchObject({
      action: 'committed',
      receipt: { kind: 'item_removed', removed_item_ids: [secondId] },
    })
    expect(t.calls).toHaveLength(1)
    expect(t.calls[0].name).toBe('apply_conversation_meal_item_removal')
    expect(t.calls[0].args).toMatchObject({
      p_operation_id: editOperationId,
      p_input: removeInput(),
      p_request_id: 'removal-test',
    })
  })
  it('passes the last-food refusal through and never accepts a removal from a one-food state', async () => {
    const refused = transport(() => ({ data: { action: 'last_item' }, error: null }))
    expect(await refused.store.itemRemoval(write(removeInput()))).toEqual({ action: 'last_item' })
    const op = bound(removeInput())
    const forged = transport(() => ({
      data: {
        action: 'committed',
        command: writerBinding(),
        receipt: { ...removedReceipt(op.inputHash), removed_item_ids: [editState().items[0].id] },
      },
      error: null,
    }))
    const single = { ...removeInput(), record_id: editState().items[0].id }
    await expect(forged.store.itemRemoval(write(single, editState()))).rejects.toThrow()
  })
  it('refuses other edit kinds through the removal entry', () => {
    const t = transport(() => ({ data: null, error: null }))
    // Same synchronous refusal as the placement entry.
    expect(() =>
      t.store.itemRemoval(
        write({ ...base, kind: 'undo_registration', expected_revision: 0 }, twoItemState()),
      ),
    ).toThrow('Meal edit state is unavailable')
    expect(t.calls).toEqual([])
  })
})

describe('C3 public routes', () => {
  afterEach(() => vi.unstubAllEnvs())
  const b = editBinding(),
    url = `https://app.invalid/api/mobile/v1/conversation/meal-commands/${b.commandId}`,
    original = { commandId: b.commandId, inputHash: b.inputHash, epoch: b.epoch }
  function setup() {
    const readGroup = vi.fn().mockResolvedValue({ schema: 'conversation.meal-group.v5' }),
      execute = vi.fn().mockResolvedValue({ status: 'saved' }),
      reconcile = vi.fn().mockResolvedValue({ status: 'absent' })
    const runtime: MobileRouteRuntime = {
      authenticate: vi.fn().mockResolvedValue(candidateAuth),
      authorizeEntitlement: vi.fn().mockResolvedValue(undefined),
      createServiceClient: () => ({}) as ServiceClient,
      createRequestId: () => 'removal-route-request',
    }
    return {
      readGroup,
      execute,
      reconcile,
      routes: createConversationMealEditPublicRoutes(
        { enabled: () => true, service: () => ({ readGroup, execute, reconcile }) },
        runtime,
      ),
    }
  }
  function request(method: string, input: unknown, headers: Record<string, string>) {
    return new Request(`${url}/${method === 'GET' ? 'meal' : `edits/${editOperationId}`}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        'X-Conversation-Owner': b.ownerId,
        'X-Conversation-Epoch': b.epoch,
        'X-Conversation-Input-Hash': b.inputHash,
        'Idempotency-Key': `cmedit1:${editOperationId}`,
        ...headers,
      },
      ...(method === 'GET' ? {} : { body: JSON.stringify(input) }),
    })
  }
  const params = () => ({
    params: Promise.resolve({ commandId: b.commandId, operationId: editOperationId }),
  })
  const both = { 'X-Conversation-Meal-Placement': '1', 'X-Conversation-Meal-Item-Removal': '1' }

  it('refuses a removal without the key, the header or placement', async () => {
    vi.stubEnv('MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED', 'true')
    const f = setup()
    const off = await f.routes.EDIT(request('POST', removeInput(), both), params())
    expect(off.status).toBe(503)
    expect((await off.json()).error.code).toBe('conversation_meal_item_removal_unavailable')
    vi.stubEnv('MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED', 'true')
    for (const headers of <Record<string, string>[]>[
      { 'X-Conversation-Meal-Placement': '1' },
      { 'X-Conversation-Meal-Item-Removal': '1' },
    ]) {
      const refused = await f.routes.EDIT(request('POST', undoInput(), headers), params())
      expect(refused.status).toBe(503)
    }
    const reconcile = await f.routes.RECONCILE(request('POST', removeInput(), {}), params())
    expect(reconcile.status).toBe(503)
    expect(f.execute).not.toHaveBeenCalled()
    expect(f.reconcile).not.toHaveBeenCalled()
  })
  it('executes and reads the v5 group for a client that asks for both', async () => {
    vi.stubEnv('MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED', 'true')
    vi.stubEnv('MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED', 'true')
    const f = setup()
    expect((await f.routes.EDIT(request('POST', removeInput(), both), params())).status).toBe(200)
    expect(f.execute).toHaveBeenCalledWith(
      candidateAuth,
      original,
      editOperationId,
      removeInput(),
      'removal-route-request',
    )
    expect((await f.routes.GROUP(request('GET', undefined, both), params())).status).toBe(200)
    expect(f.readGroup).toHaveBeenLastCalledWith(candidateAuth, original, false, true, false, true)
    const placementOnly = { 'X-Conversation-Meal-Placement': '1' }
    await f.routes.GROUP(request('GET', undefined, placementOnly), params())
    expect(f.readGroup).toHaveBeenLastCalledWith(candidateAuth, original, false, true)
  })
})
