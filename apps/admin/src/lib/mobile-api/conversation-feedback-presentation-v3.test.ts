/** C1 (paridade com o WhatsApp): the v3 bubbles. Golden of the card Roberto
 * approved on 20/05 (P07-112): consumed 1,407 of 1,843 kcal, exercise 467 kcal
 * that does not free food, protein 102 of 149 g, block 3,120 of 7,700. */
import {
  type FeedbackV3Registration,
  prepareRegistrationFeedbackV3,
  type RegistrationFeedbackV3,
} from '@mpp/agent/registration-feedback-v3'
import { describe, expect, it } from 'vitest'
import rootActual from '../../../../ios/BodyFlow/BodyFlowTests/Fixtures/FlowMealEditLifecycleFixtures.json'
import v3Receipts from '../../../../ios/BodyFlow/BodyFlowTests/Fixtures/RegistrationFeedbackV3Fixtures.json'
import { clinical } from './__fixtures__/feedback-v2-source'
import {
  CONVERSATION_FEEDBACK_PRESENTATION_HEADER,
  conversationFeedbackPresentationResponseHeaders,
  negotiateConversationFeedbackPresentation,
} from './conversation-feedback-presentation-negotiation'
import {
  conversationFeedbackPresentationV3Selected,
  runWithConversationFeedbackPresentation,
} from './conversation-feedback-presentation-selection'
import {
  fixedEducationInBubbles,
  relativeConversationDay,
  renderConversationFeedbackPresentationV3Sections,
} from './conversation-feedback-presentation-v3'
import { projectCurrentClinicalPublicPolicy } from './current-clinical-read-model'
import { readCurrentClinicalState } from './current-clinical-state'

const OWNER = rootActual.original_saved.data.receipt.owner_id
const MEAL = rootActual.original_saved.data.feedback.recorded as Extract<
  FeedbackV3Registration,
  { kind: 'meal' }
>
const WORKOUT: FeedbackV3Registration = {
  kind: 'workout',
  log_id: '0b0f2c55-8a3e-4b8e-9a61-3f0f0d1e2a11',
  workout_type: 'Musculação',
  duration_min: 60,
  intensity: 'moderada',
  estimated_kcal: 467,
}

function policy() {
  const state = clinical()
  state.user_id = OWNER
  state.health_state.user_id = OWNER
  return structuredClone(projectCurrentClinicalPublicPolicy(readCurrentClinicalState(state, OWNER)))
}
/** The 20/05 card on a recomposição day. */
function card(
  registration: FeedbackV3Registration = MEAL,
  locale: 'pt-BR' | 'en' = 'pt-BR',
  consumed = 1407,
): RegistrationFeedbackV3 {
  const c = prepareRegistrationFeedbackV3({
    registrationId: '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f10',
    localDate: '2026-05-20',
    locale,
    registration,
    officialDay: null,
    policy: null,
    educationAvailable: false,
  })
  c.guidance = 'available'
  c.day = {
    local_date: '2026-05-20',
    current_protocol: 'recomposicao',
    consumed: { calories_kcal: consumed, protein_g: 102, carbs_g: 150, fat_g: 48 },
    targets: { calories_kcal: 1843, protein_g: 149 },
    calorie_percentage: Math.round((consumed / 1843) * 1000) / 10,
    protein_percentage: 68.5,
    remaining_food_kcal: Math.max(0, 1843 - consumed),
    food_excess_kcal: Math.max(0, consumed - 1843),
    exercise_kcal: 467,
    exercise_energy: { status: 'available' },
  }
  c.block = {
    status: 'available',
    target_kcal: 7700,
    current_kcal: 3120,
    percentage: 41,
    completed_blocks: 2,
    total_credited_kcal: 18520,
  }
  return c
}
const text = (
  sections: readonly { key: string; text: string }[],
  key: 'record' | 'day' | 'education',
) => sections.find((s) => s.key === key)?.text ?? ''
const FORBIDDEN = [
  /\d{4}-\d{2}-\d{2}/u,
  /consolidad/iu,
  /consolidat/iu,
  /No momento deste registro/u,
  /paciente/iu,
]

describe('C1 golden: the card approved on 20/05 as Flow bubbles', () => {
  it('renders record, day card and comment in that order, in the words of the approved card', () => {
    const sections = renderConversationFeedbackPresentationV3Sections(
      card(),
      policy(),
      [],
      '2026-05-20',
    )
    expect(sections.map((s) => s.key)).toEqual(['record', 'day', 'education'])
    expect(text(sections, 'record')).toBe(
      [
        'Registrei seu café da manhã:',
        'leite integral, 200 mL, estimado: 126 kcal · P 6,5 g · C 9,9 g · G 6,7 g',
        'whey protein em pó, 1 medida, estimado: 106 kcal · P 23,4 g · C 1,9 g · G 0,5 g',
        'Total da refeição: 231 kcal · P 29,9 g · C 11,8 g · G 7,2 g',
      ].join('\n'),
    )
    expect(text(sections, 'day')).toBe(
      [
        'Seu dia hoje:',
        'Consumido 1.407 de 1.843 kcal (76%)',
        'Restam 436 kcal para a meta, só alimentação',
        'Proteína 102 de 149 g (69%)',
        'Exercício 467 kcal: acelera o processo, não libera comer mais',
        'Bloco 7.700: 3.120 de 7.700 kcal (41%) · blocos concluídos: 2',
      ].join('\n'),
    )
    expect(text(sections, 'education')).toBe('Seu registro está salvo.')
  })
  it('food never counts the exercise: the remaining is meta − consumed, not + 467', () => {
    const day = text(
      renderConversationFeedbackPresentationV3Sections(card(), policy(), [], '2026-05-20'),
      'day',
    )
    expect(day).toContain('Restam 436 kcal')
    expect(day).not.toContain('903')
  })
  it('shows the food excess when consumed passes the target', () => {
    const day = text(
      renderConversationFeedbackPresentationV3Sections(
        card(MEAL, 'pt-BR', 2000),
        policy(),
        [],
        '2026-05-20',
      ),
      'day',
    )
    expect(day).toContain('Excedente de 157 kcal, só alimentação')
    expect(day).not.toContain('Restam')
  })
  it('carries the masked numbers as facts for the native card', () => {
    const [record, day] = renderConversationFeedbackPresentationV3Sections(
      card(),
      policy(),
      [],
      '2026-05-20',
    )
    expect(record?.facts).toMatchObject({ kind: 'meal', meal_kind: 'cafe', totals: MEAL.totals })
    expect(day?.facts).toMatchObject({
      day: { consumed: { calories_kcal: 1407 }, targets: { calories_kcal: 1843 } },
      block: { status: 'available', current_kcal: 3120 },
    })
  })
})

describe('C1: no ISO date, audit prefix or third person in any bubble', () => {
  const cases: [string, () => readonly { text: string }[]][] = [
    [
      'today',
      () => renderConversationFeedbackPresentationV3Sections(card(), policy(), [], '2026-05-20'),
    ],
    [
      'yesterday',
      () => renderConversationFeedbackPresentationV3Sections(card(), policy(), [], '2026-05-21'),
    ],
    [
      'older',
      () => renderConversationFeedbackPresentationV3Sections(card(), policy(), [], '2026-06-02'),
    ],
    [
      'english',
      () =>
        renderConversationFeedbackPresentationV3Sections(
          card(MEAL, 'en'),
          policy(),
          [],
          '2026-05-22',
        ),
    ],
    [
      'workout',
      () =>
        renderConversationFeedbackPresentationV3Sections(card(WORKOUT), policy(), [], '2026-05-21'),
    ],
    [
      'photo review',
      () =>
        renderConversationFeedbackPresentationV3Sections(
          card(),
          policy(),
          ['queijo ralado'],
          '2026-05-20',
        ),
    ],
    [
      'paused',
      () => {
        const p = policy()
        p.pause_weight_loss_guidance = true
        return renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20')
      },
    ],
    [
      'incomplete',
      () => {
        const p = policy()
        p.assessment = 'incomplete'
        p.target_source = 'unavailable'
        return renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20')
      },
    ],
  ]
  it.each(cases)('%s', (_name, render) => {
    for (const section of render())
      for (const pattern of FORBIDDEN) expect(section.text).not.toMatch(pattern)
  })
  it('names the day relative to the reader', () => {
    expect(relativeConversationDay('2026-05-20', '2026-05-20', false)).toBe('hoje')
    expect(relativeConversationDay('2026-05-20', '2026-05-21', false)).toBe('ontem')
    expect(relativeConversationDay('2026-05-20', '2026-05-27', false)).toBe('quarta, 20 de mai.')
    expect(relativeConversationDay('2026-05-20', '2026-05-27', true)).toBe('on Wednesday, May 20')
    const sections = renderConversationFeedbackPresentationV3Sections(
      card(),
      policy(),
      [],
      '2026-05-21',
    )
    expect(text(sections, 'record')).toMatch(/^Registrei seu café da manhã de ontem:/u)
    expect(text(sections, 'day')).toMatch(/^Seu dia de ontem:/u)
  })
  it('keeps the photo review in second person', () => {
    const record = text(
      renderConversationFeedbackPresentationV3Sections(
        card(),
        policy(),
        ['queijo ralado'],
        '2026-05-20',
      ),
      'record',
    )
    expect(record).toMatch(/^Registrei parte do seu café da manhã:/u)
    expect(record).toContain(
      'Ficou para revisar: queijo ralado. Se quiser, registre só o que ficou de fora.',
    )
  })
})

describe('C1: the current clinical policy hides the same lines as v2', () => {
  it.each([
    'budget',
    'balance',
    'calories',
    'protein',
    'block',
    'objective',
  ] as const)('hide.%s removes its line from the text and the facts', (flag) => {
    const p = policy()
    p.hide[flag] = true
    const [, day] = renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20')
    const t = day?.text ?? ''
    expect(t).toContain('Consumido 1.407')
    if (['budget', 'balance', 'calories'].includes(flag)) {
      expect(t).not.toContain('436')
      expect(day?.facts).toMatchObject({ day: { remaining_food_kcal: null } })
    }
    if (flag === 'calories') expect(t).not.toContain('1.843')
    if (flag === 'protein') expect(t).not.toContain('149')
    if (['block', 'objective'].includes(flag)) {
      expect(t).not.toContain('3.120')
      expect(day?.facts).toMatchObject({ block: { status: 'protected' } })
    }
  })
  it('a pause keeps what was eaten and drops targets, budget and block', () => {
    const p = policy()
    p.pause_weight_loss_guidance = true
    const [, day] = renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20')
    expect(day?.text).toContain('Consumido 1.407 kcal')
    for (const hidden of ['1.843', '436', '3.120', '149']) expect(day?.text).not.toContain(hidden)
    expect(day?.text).toContain('As orientações de longo prazo estão pausadas.')
  })
})

describe('C1 negotiation: "3" is opt-in per request; "2" and none are unchanged', () => {
  const headers = (value?: string) =>
    new Headers(value ? { [CONVERSATION_FEEDBACK_PRESENTATION_HEADER]: value } : {})
  it('selects v3 only inside a request that sent "3"', () => {
    expect(conversationFeedbackPresentationV3Selected()).toBe(false)
    for (const value of [undefined, '2', '1', '33', 'v3'])
      expect(
        runWithConversationFeedbackPresentation(headers(value), () =>
          conversationFeedbackPresentationV3Selected(),
        ),
      ).toBe(false)
    expect(
      runWithConversationFeedbackPresentation(headers('3'), () =>
        conversationFeedbackPresentationV3Selected(),
      ),
    ).toBe(true)
    expect(conversationFeedbackPresentationV3Selected()).toBe(false)
  })
  it('services keep the sections path and the response echoes what was served', () => {
    expect(negotiateConversationFeedbackPresentation(headers('3'))).toBe('2')
    expect(negotiateConversationFeedbackPresentation(headers('2'))).toBe('2')
    expect(negotiateConversationFeedbackPresentation(headers())).toBe('legacy')
    expect(conversationFeedbackPresentationResponseHeaders('2')).toEqual({
      [CONVERSATION_FEEDBACK_PRESENTATION_HEADER]: '2',
      Vary: CONVERSATION_FEEDBACK_PRESENTATION_HEADER,
    })
    expect(
      runWithConversationFeedbackPresentation(headers('3'), () =>
        conversationFeedbackPresentationResponseHeaders('2'),
      ),
    ).toEqual({
      [CONVERSATION_FEEDBACK_PRESENTATION_HEADER]: '3',
      Vary: CONVERSATION_FEEDBACK_PRESENTATION_HEADER,
    })
    expect(
      runWithConversationFeedbackPresentation(headers('3'), () =>
        conversationFeedbackPresentationResponseHeaders('legacy'),
      ),
    ).toEqual({})
  })
  it('the selection survives awaits inside the request', async () => {
    const seen = await runWithConversationFeedbackPresentation(headers('3'), async () => {
      await new Promise((resolve) => setTimeout(resolve, 1))
      return conversationFeedbackPresentationV3Selected()
    })
    expect(seen).toBe(true)
  })
})

describe('C1 review fixes (09/12/2026)', () => {
  const exercising = (protocol: 'ganho_massa' | 'manutencao') => {
    const c = card()
    if (!c.day) throw new Error('day')
    c.day.current_protocol = protocol
    c.block = { status: 'not_applicable' }
    return c
  }
  it('HIGH: no weight-loss wording for exercise under a clinical pause', () => {
    const p = policy()
    p.pause_weight_loss_guidance = true
    const day = text(
      renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20'),
      'day',
    )
    expect(day).toContain('Exercício 467 kcal. Esse gasto não aumenta a comida disponível')
    expect(day).not.toContain('acelera')
  })
  it.each([
    'ganho_massa',
    'manutencao',
  ] as const)('HIGH: no "acelera o processo" when the objective is %s', (protocol) => {
    const day = text(
      renderConversationFeedbackPresentationV3Sections(
        exercising(protocol),
        policy(),
        [],
        '2026-05-20',
      ),
      'day',
    )
    expect(day).toContain('Exercício 467 kcal. Esse gasto não aumenta a comida disponível')
    expect(day).not.toContain('acelera')
  })
  it('HIGH: no "acelera o processo" when the block is hidden', () => {
    const p = policy()
    p.hide.block = true
    const day = text(
      renderConversationFeedbackPresentationV3Sections(card(), p, [], '2026-05-20'),
      'day',
    )
    expect(day).not.toContain('acelera')
  })
  it.each(
    v3Receipts.cases.map((c, i) => [i, c.payload] as const),
  )('MEDIUM: real receipt %i with its reviewed comment has no forbidden words', (_i, payload) => {
    const sections = renderConversationFeedbackPresentationV3Sections(
      payload as RegistrationFeedbackV3,
      policy(),
      [],
      '2027-01-15',
    )
    for (const section of sections)
      for (const pattern of FORBIDDEN) expect(section.text).not.toMatch(pattern)
  })
  it('LOW: quantities keep two decimals and the plural follows what is shown', () => {
    const meal = structuredClone(MEAL)
    const [milk, whey] = meal.items
    if (!milk || !whey) throw new Error('items')
    whey.quantity = { ...whey.quantity, value: 0.25 }
    milk.quantity = { ...milk.quantity, unit: 'unit', value: 1.004 }
    const record = text(
      renderConversationFeedbackPresentationV3Sections(card(meal), policy(), [], '2026-05-20'),
      'record',
    )
    expect(record).toContain('whey protein em pó, 0,25 medidas, estimado')
    expect(record).toContain('leite integral, 1 unidade, estimado')
  })
  it('LOW: a day from another year carries the year', () => {
    expect(relativeConversationDay('2026-05-20', '2027-01-15', false)).toBe(
      'quarta, 20 de mai. de 2026',
    )
  })
})

/** Staging, 10/12/2026: "lanchei 1 pera" showed the fixed comment "Entre os
 * itens registrados, pera tem a maior contribuição de energia e pera a maior
 * contribuição de proteína. … Quer me contar o que você prefere…?" when the
 * model comment was refused. After a registration the Flow asks nothing. */
describe('C2: the fixed comment in the bubbles', () => {
  const food = (
    food_name: string,
    grams: number,
    kcal: number,
    protein_g: number,
    log_id: string,
  ) => ({
    kcal,
    protein_g,
    carbs_g: 10,
    fat_g: 0.2,
    log_id,
    food_name,
    quantity_g: grams,
    quantity: { value: grams, unit: 'g' as const, estimated: false, reference_id: null },
    nutrition_source: 'canonical_fuzzy' as const,
  })
  const withEducation = (
    items: ReturnType<typeof food>[],
    locale: 'pt-BR' | 'en' = 'pt-BR',
    preferencesKnown = false,
  ) => {
    const registration: FeedbackV3Registration = {
      kind: 'meal',
      meal_kind: 'lanche',
      items,
      totals: {
        kcal: Math.round(items.reduce((s, i) => s + i.kcal, 0) * 10) / 10,
        protein_g: Math.round(items.reduce((s, i) => s + i.protein_g, 0) * 10) / 10,
        carbs_g: Math.round(items.reduce((s, i) => s + i.carbs_g, 0) * 10) / 10,
        fat_g: Math.round(items.reduce((s, i) => s + i.fat_g, 0) * 10) / 10,
      },
    }
    const c = card(MEAL, locale)
    const fresh = prepareRegistrationFeedbackV3({
      registrationId: '7c1d8a43-25a4-4f43-9a3c-2d1b8e0c5f10',
      localDate: '2026-05-20',
      locale,
      registration,
      officialDay: null,
      policy: null,
      preferencesKnown,
    })
    // The card's day is recomposição with the block available: the catalog
    // adds the block sentence before the closing offer, as the parser expects.
    if (fresh.education.status !== 'available') throw new Error('education unavailable')
    const block =
      locale === 'en'
        ? ' Your long-term block uses consolidated days, not an immediate credit for this record.'
        : ' Seu bloco de longo prazo usa dias consolidados, sem crédito imediato por este registro.'
    const offer = fresh.education.text.search(locale === 'en' ? / Would you like/u : / Quer /u)
    const education = {
      ...fresh.education,
      text: fresh.education.text.slice(0, offer) + block + fresh.education.text.slice(offer),
    }
    return { ...c, registration: fresh.registration, education }
  }
  const pera = food('pera', 130, 74.1, 0.5, '6f1c2a10-1111-4a3e-9a61-3f0f0d1e2a11')
  const kiwi = food('kiwi', 100, 51.1, 1.1, '6f1c2a10-2222-4a3e-9a61-3f0f0d1e2a11')
  const ovo = food('ovo cozido', 50, 77.5, 6.3, '6f1c2a10-3333-4a3e-9a61-3f0f0d1e2a11')

  it('the canonical v1 text still has the offer and the repeated name (the app checks it)', () => {
    const saved = withEducation([pera])
    expect(saved.education.status).toBe('available')
    if (saved.education.status !== 'available') return
    expect(saved.education.text).toContain('pera tem a maior contribuição de energia e pera')
    expect(saved.education.text).toContain('Quer me contar o que você prefere')
  })

  it('one food: names it once and asks nothing', () => {
    const education = text(
      renderConversationFeedbackPresentationV3Sections(
        withEducation([pera]),
        policy(),
        [],
        '2026-05-20',
      ),
      'education',
    )
    expect(education).toBe(
      'A porção de pera define a energia e a proteína deste registro; mudar a quantidade muda as duas. Seu bloco de longo prazo conta os dias já fechados; este registro não gera crédito imediato.',
    )
    expect(education).not.toContain('?')
  })

  it('one food leading both in a longer meal: "de energia e de proteína"', () => {
    const education = text(
      renderConversationFeedbackPresentationV3Sections(
        withEducation([kiwi, ovo]),
        policy(),
        [],
        '2026-05-20',
      ),
      'education',
    )
    expect(education).toContain(
      'Entre os itens registrados, ovo cozido tem a maior contribuição de energia e de proteína.',
    )
    expect(education.match(/ovo cozido/gu)).toHaveLength(1)
    expect(education).not.toContain('?')
  })

  it('two different leaders keep the sentence, without the question', () => {
    const lean = food('peito de peru', 40, 40, 8, '6f1c2a10-4444-4a3e-9a61-3f0f0d1e2a11')
    const education = text(
      renderConversationFeedbackPresentationV3Sections(
        withEducation([pera, lean], 'pt-BR', true),
        policy(),
        [],
        '2026-05-20',
      ),
      'education',
    )
    expect(education).toContain(
      'Entre os itens registrados, pera tem a maior contribuição de energia e peito de peru a maior contribuição de proteína.',
    )
    expect(education).not.toContain('?')
  })

  it('English: the same', () => {
    const education = text(
      renderConversationFeedbackPresentationV3Sections(
        withEducation([pera], 'en'),
        policy(),
        [],
        '2026-05-20',
      ),
      'education',
    )
    expect(education).toContain(
      'The portion of pera sets the energy and protein of this record; changing the amount changes both.',
    )
    expect(education).not.toContain('?')
  })

  it('a workout comment only loses the question', () => {
    const workout = card(WORKOUT)
    expect(
      fixedEducationInBubbles(
        'Este treino de força registra um estímulo de fortalecimento muscular. Quer me contar o que você prefere para conversarmos sobre um ajuste adequado?',
        workout.registration,
      ),
    ).toBe('Este treino de força registra um estímulo de fortalecimento muscular.')
  })
})
