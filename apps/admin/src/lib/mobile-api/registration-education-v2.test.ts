/** C2 (W2): the model-written education comment, stored once per receipt. */
import {
  prepareRegistrationFeedbackV3,
  type RegistrationFeedbackV3,
} from '@mpp/agent/registration-feedback-v3'
import type { LLMCallParams, LLMResult } from '@mpp/providers'
import { describe, expect, it, vi } from 'vitest'
import { clinical } from './__fixtures__/feedback-v2-source'
import {
  fixedEducationInBubbles,
  renderConversationFeedbackPresentationV3Sections,
} from './conversation-feedback-presentation-v3'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { readCurrentClinicalState } from './current-clinical-state'
import {
  createRegistrationEducationV2Resolver,
  createSupabaseRegistrationEducationV2Port,
  REGISTRATION_EDUCATION_V2_ENV,
  type RegistrationEducationV2Entry,
  type RegistrationEducationV2Port,
  registrationEducationV2FromEnv,
} from './registration-education-v2'

const OWNER = '9d0f5a52-6b8e-4c1e-8f3a-2b7c9d0e1f21'
const ID = '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f10'
const TODAY = '2026-12-09'
const MODEL_TEXT =
  'O frango desfiado trouxe 33 g de proteína para o almoço.\n\nA farofa pode vir numa porção menor da próxima vez.'

function receipt(change: Partial<RegistrationFeedbackV3> = {}): RegistrationFeedbackV3 {
  return {
    schema: 'registration.feedback.v3',
    registration_id: ID,
    local_date: TODAY,
    locale: 'pt-BR',
    assistant: 'Flow AI',
    registration: {
      kind: 'meal',
      meal_kind: 'almoco',
      items: [
        {
          log_id: '1b0f2c55-8a3e-4b8e-9a61-3f0f0d1e2a11',
          food_name: 'frango desfiado',
          quantity_g: 120,
          quantity: { value: 120, unit: 'g', estimated: false, reference_id: null },
          kcal: 190,
          protein_g: 33,
          carbs_g: 0,
          fat_g: 6,
          nutrition_source: 'taco',
        },
        {
          log_id: '2b0f2c55-8a3e-4b8e-9a61-3f0f0d1e2a11',
          food_name: 'farofa',
          quantity_g: 40,
          quantity: { value: 40, unit: 'g', estimated: false, reference_id: null },
          kcal: 160,
          protein_g: 1,
          carbs_g: 24.8,
          fat_g: 6,
          nutrition_source: 'taco',
        },
      ],
      totals: { kcal: 350, protein_g: 34, carbs_g: 24.8, fat_g: 12 },
    },
    day: null,
    block: { status: 'unavailable' },
    guidance: 'available',
    education: {
      status: 'available',
      text: 'Texto revisado.',
      provenance: {
        source: 'reviewed_template',
        catalog_version: 'registration.education.v1',
        template_id: 'meal_protein',
        preferences_known: false,
      },
    },
    ...change,
  } as RegistrationFeedbackV3
}

function stored(change: Partial<RegistrationEducationV2Entry> = {}): RegistrationEducationV2Entry {
  return {
    origin: 'pending_registration',
    registration_id: ID,
    catalog_version: 'registration.education.v2',
    source: 'model',
    text: MODEL_TEXT,
    model: 'anthropic/claude-haiku-4.5',
    prompt_version: 'flow-education.2026-12-09',
    refusal: null,
    ...change,
  }
}

function port(
  read: RegistrationEducationV2Entry | null = null,
  kept?: RegistrationEducationV2Entry | null,
) {
  return {
    read: vi.fn(async () => read),
    record: vi.fn(async (_o: string, _origin: string, _id: string, result: unknown) =>
      kept !== undefined
        ? kept
        : (result as { source: string }).source === 'model'
          ? stored({ text: (result as { text: string }).text })
          : stored({ source: 'reviewed_template', text: null, refusal: 'x' }),
    ),
    recent: vi.fn(async () => ['Comentário anterior sobre o arroz.']),
  } satisfies RegistrationEducationV2Port
}
function llm(content: string) {
  return {
    complete: vi.fn(
      async (_p: LLMCallParams): Promise<LLMResult> =>
        ({
          content,
          toolCalls: [],
          promptTokens: 1,
          completionTokens: 1,
          totalTokens: 2,
          costUsd: null,
          model: 'anthropic/claude-haiku-4.5',
          finishReason: 'stop',
          latencyMs: 1,
        }) as LLMResult,
    ),
  }
}
const request = (
  saved = receipt(),
  change: { viewerDate?: string; allowed?: boolean; fresh?: boolean } = {},
) => ({
  owner: OWNER,
  saved,
  viewerDate: change.viewerDate ?? TODAY,
  allowed: change.allowed ?? true,
  fresh: change.fresh ?? true,
})

describe('C2 resolver — gravado uma vez, nunca reescrito', () => {
  it('um texto gravado é mostrado sem chamar a IA', async () => {
    const p = port(stored())
    const model = llm('outro')
    await expect(createRegistrationEducationV2Resolver(p, model)(request())).resolves.toBe(
      MODEL_TEXT,
    )
    expect(model.complete).not.toHaveBeenCalled()
    expect(p.read).toHaveBeenCalledWith(OWNER, 'pending_registration', ID)
  })

  it('um texto revisado gravado (recusa) continua revisado, sem tentar de novo', async () => {
    const p = port(stored({ source: 'reviewed_template', text: null, refusal: 'timeout' }))
    const model = llm(MODEL_TEXT)
    await expect(createRegistrationEducationV2Resolver(p, model)(request())).resolves.toBeNull()
    expect(model.complete).not.toHaveBeenCalled()
    expect(p.record).not.toHaveBeenCalled()
  })

  it('registro de hoje sem texto: gera, grava e mostra o que ficou gravado', async () => {
    const p = port()
    const model = llm(MODEL_TEXT)
    await expect(createRegistrationEducationV2Resolver(p, model)(request())).resolves.toBe(
      MODEL_TEXT,
    )
    expect(p.record).toHaveBeenCalledWith(
      OWNER,
      'pending_registration',
      ID,
      expect.objectContaining({ source: 'model', text: MODEL_TEXT }),
    )
    // Os comentários recentes vão no pedido, para variar.
    expect(model.complete.mock.calls[0]?.[0].messages[0]?.content).toContain(
      'Comentário anterior sobre o arroz.',
    )
  })

  it('duas leituras ao mesmo tempo: mostra o texto que venceu, não o desta chamada', async () => {
    const winner = stored({ text: 'O frango desfiado foi a base de proteína do almoço.' })
    const p = port(null, winner)
    await expect(
      createRegistrationEducationV2Resolver(p, llm(MODEL_TEXT))(request()),
    ).resolves.toBe(winner.text)
  })

  it.each([
    ['acima da meta', 2038, true],
    ['na meta ou abaixo', 0, false],
    ['saldo oculto ou sem meta', null, false],
  ])('14/12: %s, o excedente já salvo decide o aviso do pedido', async (_l, excess, warned) => {
    const model = llm(MODEL_TEXT)
    const day = { food_excess_kcal: excess } as RegistrationFeedbackV3['day']
    await createRegistrationEducationV2Resolver(port(), model)(request(receipt({ day })))
    const asked = String(model.complete.mock.calls[0]?.[0].messages[0]?.content)
    expect(asked.includes('Dia acima da meta de comida')).toBe(warned)
  })

  it('14/12: sem o dia no registro, o pedido não fala da meta', async () => {
    const model = llm(MODEL_TEXT)
    await createRegistrationEducationV2Resolver(port(), model)(request(receipt({ day: null })))
    expect(String(model.complete.mock.calls[0]?.[0].messages[0]?.content)).not.toContain('da meta')
  })

  it('14/12: recusado e reescrito, grava o segundo; o log diz a regra, nunca o texto', async () => {
    const log = vi.spyOn(console, 'info').mockImplementation(() => {})
    const p = port()
    const refused = 'O frango desfiado sustenta. Que tal trocar a farofa?'
    const good = await llm(MODEL_TEXT).complete({} as LLMCallParams)
    const model = llm(MODEL_TEXT)
    model.complete.mockResolvedValueOnce({ ...good, content: refused }).mockResolvedValueOnce(good)
    await expect(createRegistrationEducationV2Resolver(p, model)(request())).resolves.toBe(
      MODEL_TEXT,
    )
    expect(p.record).toHaveBeenCalledTimes(1)
    expect(log).toHaveBeenCalledWith('[mobile-api] registration_education_refused', {
      kind: 'meal',
      refused: ['unsolicited_suggestion:question'],
      result: 'rewritten',
    })
    expect(JSON.stringify(log.mock.calls)).not.toContain('frango')
    log.mockRestore()
  })

  it('a IA recusada grava o texto revisado e mostra o revisado', async () => {
    const p = port()
    const reply = 'Café ótimo.\n\nDa próxima, reduz um pouco da manteiga.'
    await expect(
      createRegistrationEducationV2Resolver(p, llm(reply))(request()),
    ).resolves.toBeNull()
    expect(p.record).toHaveBeenCalledWith(
      OWNER,
      'pending_registration',
      ID,
      expect.objectContaining({ source: 'reviewed_template', reason: 'phantom_food' }),
    )
  })

  it('registro antigo (de outro dia) nunca gera: fica o texto revisado', async () => {
    const p = port()
    const model = llm(MODEL_TEXT)
    await expect(
      createRegistrationEducationV2Resolver(
        p,
        model,
      )(request(receipt(), { viewerDate: '2026-12-10' })),
    ).resolves.toBeNull()
    expect(model.complete).not.toHaveBeenCalled()
    expect(p.record).not.toHaveBeenCalled()
  })

  it('revisão 09/12: releitura (não recém-registrado) só lê, nunca gera', async () => {
    const p = port()
    const model = llm(MODEL_TEXT)
    await expect(
      createRegistrationEducationV2Resolver(p, model)(request(receipt(), { fresh: false })),
    ).resolves.toBeNull()
    expect(p.read).toHaveBeenCalled()
    expect(model.complete).not.toHaveBeenCalled()
  })

  it('histórico (10/12): mostra o texto gravado, mesmo recém-registrado', async () => {
    const p = port(stored())
    const model = llm('outro')
    await expect(
      createRegistrationEducationV2Resolver(p, model, { readOnly: true })(request()),
    ).resolves.toBe(MODEL_TEXT)
    expect(model.complete).not.toHaveBeenCalled()
  })

  it('histórico (10/12): recém-registrado sem texto não chama a IA nem grava', async () => {
    // O app relê o histórico logo depois de enviar; essa releitura não pode
    // gastar uma chamada ao modelo nem disputar a gravação com a resposta.
    const p = port()
    const model = llm(MODEL_TEXT)
    await expect(
      createRegistrationEducationV2Resolver(p, model, { readOnly: true })(request()),
    ).resolves.toBeNull()
    expect(p.read).toHaveBeenCalled()
    expect(p.recent).not.toHaveBeenCalled()
    expect(model.complete).not.toHaveBeenCalled()
    expect(p.record).not.toHaveBeenCalled()
  })

  it('revisão 09/12: no máximo uma geração por requisição', async () => {
    const p = port()
    const model = llm(MODEL_TEXT)
    const resolve = createRegistrationEducationV2Resolver(p, model)
    await resolve(request())
    await expect(resolve(request())).resolves.toBeNull()
    expect(model.complete).toHaveBeenCalledTimes(1)
  })

  it('revisão 09/12: falha passageira não é gravada', async () => {
    const p = port()
    const failing = { complete: vi.fn(async () => Promise.reject(new Error('down'))) }
    await expect(createRegistrationEducationV2Resolver(p, failing)(request())).resolves.toBeNull()
    expect(p.record).not.toHaveBeenCalled()
  })

  it.each([
    ['a política clínica esconde a educação', request(receipt(), { allowed: false })],
    ['a orientação do recibo está pausada', request(receipt({ guidance: 'paused' }))],
    ['o recibo não tem educação', request(receipt({ education: { status: 'unavailable' } }))],
  ])('%s: nada é lido nem gerado', async (_label, input) => {
    const p = port(stored())
    const model = llm(MODEL_TEXT)
    await expect(createRegistrationEducationV2Resolver(p, model)(input)).resolves.toBeNull()
    expect(p.read).not.toHaveBeenCalled()
    expect(model.complete).not.toHaveBeenCalled()
  })

  it('treino usa a origem do treino', async () => {
    const p = port(stored({ origin: 'conversation_workout' }))
    const workout = receipt({
      registration: {
        kind: 'workout',
        log_id: '0b0f2c55-8a3e-4b8e-9a61-3f0f0d1e2a11',
        workout_type: 'Musculação',
        duration_min: 40,
        intensity: 'moderada',
        estimated_kcal: 339,
      },
    } as Partial<RegistrationFeedbackV3>)
    await createRegistrationEducationV2Resolver(p, llm(MODEL_TEXT))(request(workout))
    expect(p.read).toHaveBeenCalledWith(OWNER, 'conversation_workout', ID)
  })

  it('falha do banco: texto revisado, sem lançar', async () => {
    const p = port()
    p.read.mockRejectedValue(new Error('down'))
    await expect(
      createRegistrationEducationV2Resolver(p, llm(MODEL_TEXT))(request()),
    ).resolves.toBeNull()
  })
})

describe('C2 port — Supabase', () => {
  function db(replies: Record<string, { data: unknown; error: unknown }>) {
    return {
      rpc: vi.fn(async function (this: unknown, name: string, _args?: unknown) {
        return replies[name] ?? { data: null, error: { message: 'unexpected' } }
      }),
    }
  }

  it('lê só a entrada da mesma origem e do mesmo recibo', async () => {
    const client = db({ read_registration_education_v2: { data: [stored()], error: null } })
    const p = createSupabaseRegistrationEducationV2Port(client as never)
    await expect(p.read(OWNER, 'pending_registration', ID)).resolves.toEqual(stored())
    expect(client.rpc).toHaveBeenCalledWith('read_registration_education_v2', {
      p_user_id: OWNER,
      p_keys: [{ origin: 'pending_registration', registration_id: ID }],
    })
    const other = db({
      read_registration_education_v2: {
        data: [stored({ registration_id: '00000000-0000-4000-8000-000000000000' })],
        error: null,
      },
    })
    await expect(
      createSupabaseRegistrationEducationV2Port(other as never).read(
        OWNER,
        'pending_registration',
        ID,
      ),
    ).resolves.toBeNull()
  })

  it('grava o texto do modelo ou a recusa sem texto', async () => {
    const client = db({
      record_registration_education_v2: {
        data: { action: 'recorded', entry: stored() },
        error: null,
      },
    })
    const p = createSupabaseRegistrationEducationV2Port(client as never)
    await p.record(OWNER, 'pending_registration', ID, {
      source: 'model',
      text: MODEL_TEXT,
      model: 'anthropic/claude-haiku-4.5',
      prompt_version: 'flow-education.2026-12-09',
    })
    await p.record(OWNER, 'pending_registration', ID, {
      source: 'reviewed_template',
      reason: 'timeout',
      model: 'anthropic/claude-haiku-4.5',
      prompt_version: 'flow-education.2026-12-09',
    })
    expect(client.rpc.mock.calls.map((call) => call[1])).toEqual([
      expect.objectContaining({
        p_entry: {
          source: 'model',
          text: MODEL_TEXT,
          model: 'anthropic/claude-haiku-4.5',
          prompt_version: 'flow-education.2026-12-09',
          refusal: null,
        },
      }),
      expect.objectContaining({
        p_entry: {
          source: 'reviewed_template',
          text: null,
          model: 'anthropic/claude-haiku-4.5',
          prompt_version: 'flow-education.2026-12-09',
          refusal: 'timeout',
        },
      }),
    ])
  })

  it('erro do banco vira exceção (o resolvedor responde com o texto revisado)', async () => {
    const p = createSupabaseRegistrationEducationV2Port(db({}) as never)
    await expect(p.read(OWNER, 'pending_registration', ID)).rejects.toThrow(
      'Registration education unavailable',
    )
  })
})

describe('C2 — chave', () => {
  it('desligada ou sem chave do modelo: nenhum resolvedor', () => {
    expect(registrationEducationV2FromEnv({} as never, {})).toBeUndefined()
    expect(
      registrationEducationV2FromEnv({} as never, { [REGISTRATION_EDUCATION_V2_ENV]: 'true' }),
    ).toBeUndefined()
    expect(
      registrationEducationV2FromEnv({} as never, {
        [REGISTRATION_EDUCATION_V2_ENV]: 'false',
        OPENROUTER_API_KEY: 'k',
      }),
    ).toBeUndefined()
    expect(
      typeof registrationEducationV2FromEnv({ rpc: vi.fn() } as never, {
        [REGISTRATION_EDUCATION_V2_ENV]: 'true',
        OPENROUTER_API_KEY: 'k',
      }),
    ).toBe('function')
  })
})

describe('C2 — o balão de educação da v3', () => {
  const policy = () => {
    const state = clinical()
    const owner = state.user_id
    return {
      owner,
      policy: structuredClone(
        projectCurrentClinicalPublicPolicy(readCurrentClinicalState(state, owner)),
      ),
    }
  }
  const educationOf = (sections: readonly { key: string; text: string }[]) =>
    sections.find((section) => section.key === 'education')?.text
  /** A receipt sealed with the reviewed comment, as the server makes it. */
  const sealed = () => {
    const base = receipt()
    const c = prepareRegistrationFeedbackV3({
      registrationId: ID,
      localDate: TODAY,
      locale: 'pt-BR',
      registration: base.registration,
      officialDay: null,
      policy: null,
      educationAvailable: true,
    })
    c.guidance = 'available'
    return c
  }

  it('usa o texto gravado no lugar do revisado', () => {
    const { policy: p } = policy()
    const saved = sealed()
    expect(saved.education.status).toBe('available')
    const sections = renderConversationFeedbackPresentationV3Sections(
      saved,
      p,
      [],
      TODAY,
      MODEL_TEXT,
    )
    expect(educationOf(sections)).toBe(MODEL_TEXT)
  })

  it('sem texto gravado, continua o revisado, sem a pergunta do fim (10/12)', () => {
    const { policy: p } = policy()
    const saved = sealed()
    const sections = renderConversationFeedbackPresentationV3Sections(saved, p, [], TODAY)
    expect(educationOf(sections)).toBe(
      saved.education.status === 'available'
        ? fixedEducationInBubbles(saved.education.text, saved.registration)
        : '',
    )
    expect(educationOf(sections)).not.toContain('?')
  })

  it('sob pausa clínica, o texto gravado nunca aparece', () => {
    const { policy: p } = policy()
    p.pause_weight_loss_guidance = true
    const sections = renderConversationFeedbackPresentationV3Sections(
      sealed(),
      p,
      [],
      TODAY,
      MODEL_TEXT,
    )
    expect(educationOf(sections)).toBeTruthy()
    expect(educationOf(sections)).not.toBe(MODEL_TEXT)
  })
})
