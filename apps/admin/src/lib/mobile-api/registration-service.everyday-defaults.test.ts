/**
 * Rule M2 (everyday names) through the app's API — the mobile end of the
 * golden packages/agent/src/__golden__/audit-10-04-app-leite-whey.test.ts.
 *
 * THE REPORT: iPhone, staging, QA account, build 21b5ec7, 2026-10-04. Text
 * "1 copo de leite com whey no jantar", grams typed 200 and 30, meal type
 * jantar. The proposal showed "leite" as coconut milk (332.3 kcal, 36.7 g of
 * fat) and "whey" as not calculated (by the code, such a proposal cannot be
 * confirmed; the refusal itself was not captured in the report).
 *
 * Nothing of `@mpp/agent` is replaced: `proposeRegistration`,
 * `editRegistration` and `confirmRegistration` run with the real
 * `calcMealMacros` and the real `registra_refeicao`.
 *
 * READ FROM STAGING on 2026-10-04 (read-only, public catalog data): the
 * windows of search_food_trgm for "leite" and "whey" (six rows each) and the
 * two verified rows 4492 (FDC:171265) and 6407 (FDC:173180). See the golden
 * for which macros of the other rows come from the import migrations.
 *
 * ASSUMED — declared: the body of the propose request was not captured; it is
 * rebuilt from the report (two items, the grams as typed, quantity_basis
 * stated, channel text). User id, request keys, the clock (19:30 BRT) and the
 * day (no other record, targets 2980 kcal / 144 g as read for the QA account
 * on the same day) are synthetic. `replace_pending_registration_atomic` and
 * `register_meal_atomic` are emulated in TypeScript from the migrations
 * 20260712205000 and 20260713145901 (read, not executed). Every other table
 * is empty.
 *
 * REVIEW FINDING (adversarial review of 2026-10-04): "leite" 200 g and "leite
 * integral" 200 g in one proposal were shown as two identical lines (244
 * kcal) and the confirm recorded one (122 kcal). They are now one line of
 * 400 g and the day receives 244 kcal — run here through propose and confirm.
 *
 * Declared pendencies of this end (the full list is in the golden; the
 * section "Padrões do dia a dia" of docs/CALCULO-MPP.md has to carry the same
 * lines):
 *
 * > RC M2 — cenário frase "1 copo de leite com whey no jantar" passando pelo extrator de texto do app NÃO coberto nesta PR (pendência da audit 2026-10-04).
 *   O teste entra no propose (POST da proposta) com os itens "leite" e "whey";
 *   o POST /meal-drafts não roda aqui e os nomes gravados no pending real não
 *   foram lidos.
 * > RC M2 — cenário tela do iPhone mostrando o nome assumido NÃO coberto nesta PR (pendência da audit 2026-10-04).
 *   O contrato não muda (o app imprime `name` como recebe), mas nada foi
 *   executado no aparelho depois desta mudança; nem a proposta com UMA linha
 *   somada no lugar das duas digitadas.
 * The old RC M2 metadata-by-position pendency was characterized here on
 * 04/10. Closed locally22/10: the builder now reads input_indexes, preserves
 * each following candidate, and keeps a merged approximate quantity approximate.
 */
import type { Json } from '@mpp/db'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { confirmRegistration, editRegistration, proposeRegistration } from './registration-service'

const USER_ID = '0b9f6f0e-0000-4000-8000-0000000000a1'
const SNAPSHOT_ID = '0b9f6f0e-0000-4000-8000-0000000000d7'
const TIMEZONE = 'America/Sao_Paulo'
const LOCAL_DATE = '2026-10-04'
const PROPOSE_AT = '2026-10-04T22:30:00.000Z'
const CONFIRM_AT = '2026-10-04T22:30:20.000Z'
const KEY_PROPOSE = '0b9f6f0e-58a1-4a10-9d55-2230000000a1'
const KEY_EDIT = '0b9f6f0e-58a1-4a10-9d55-2230100000b2'

const MILK_NAME = 'Milk, whole, 3.25% milkfat, with added vitamin D'
const WHEY_NAME = 'Beverages, Protein powder whey based'
const MILK_ROW_ID = 4492
const WHEY_ROW_ID = 6407

type Row = Record<string, unknown>

type FoodRow = {
  id: number
  name_pt: string
  category: string
  country_code: string
  similarity: number
  kcal_per_100g: number
  protein_g: number
  carbs_g: number
  fat_g: number
  fiber_g: number | null
}

const food = (
  id: number,
  name_pt: string,
  category: string,
  similarity: number,
  kcal_per_100g: number,
  protein_g: number,
  carbs_g: number,
  fat_g: number,
  fiber_g: number | null,
  country_code = 'BR',
): FoodRow => ({
  id,
  name_pt,
  category,
  country_code,
  similarity,
  kcal_per_100g,
  protein_g,
  carbs_g,
  fat_g,
  fiber_g,
})

const LEITE = 'Leite e derivados'
const DAIRY = 'Dairy and Egg Products'

// search_food_trgm on staging, 2026-10-04 ~15:00 BRT.
const WINDOWS: Record<string, FoodRow[]> = {
  leite: [
    food(666, 'Leite, de coco', 'Outros alimentos industrializados', 0.428571, 166.16, 1.01, 2.19, 18.36, 0.68),
    food(596, 'Creme de Leite', LEITE, 0.4, 221.48, 1.51, 4.51, 22.48, null),
    food(602, 'Leite, de cabra', LEITE, 0.4, 66.42, 3.07, 5.25, 3.75, null),
    food(601, 'Leite, condensado', LEITE, 0.352941, 312.57, 7.67, 57, 6.74, null),
    food(606, 'Leite, fermentado', LEITE, 0.352941, 69.62, 1.89, 15.67, 0.1, null),
    food(640, 'Chocolate, ao leite', 'Produtos açucarados', 0.333333, 539.59, 7.22, 59.58, 30.27, 2.17),
  ],
  whey: [
    food(4112, 'Whey, acid, fluid', DAIRY, 0.333333, 24, 0.76, 5.12, 0.09, 0, 'US'),
    food(4508, 'Whey, acid, dried', DAIRY, 0.3125, 339, 11.73, 73.45, 0.54, 0, 'US'),
    food(4509, 'Whey, sweet, fluid', DAIRY, 0.294118, 27, 0.85, 5.14, 0.36, 0, 'US'),
    food(4510, 'Whey, sweet, dried', DAIRY, 0.294118, 353, 12.93, 74.46, 1.07, 0, 'US'),
    food(2948, 'Wheat, durum', 'Cereal Grains and Pasta', 0.214286, 339, 13.68, 71.13, 2.47, null, 'US'),
    food(5913, 'Bread, wheat', 'Baked Products', 0.214286, 274, 10.67, 47.54, 4.53, 4, 'US'),
  ],
  [MILK_NAME.toLowerCase()]: [food(MILK_ROW_ID, MILK_NAME, DAIRY, 1, 61, 3.15, 4.8, 3.25, 0, 'US')],
  [WHEY_NAME.toLowerCase()]: [food(WHEY_ROW_ID, WHEY_NAME, 'Beverages', 1, 352, 78.13, 6.25, 1.56, 3.1, 'US')],
}

type MealRow = {
  id: string
  user_id: string
  snapshot_id: string
  meal_type: string | null
  food_name: string
  food_db_id: number | null
  quantity_g: number
  kcal: number
  protein_g: number
  carbs_g: number
  fat_g: number
  source: string | null
  consumed_at: string
  created_at: string
  raw_provider_message_id: string | null
}

type PendingRow = {
  id: string
  user_id: string
  proposal: Json
  status: string
  created_at: string
  expires_at: string
  resolved_at: string | null
}

type AtomicItem = {
  food_name: string
  food_db_id: number | null
  quantity_g: number
  kcal: number
  protein_g: number
  carbs_g: number
  fat_g: number
  source: string | null
}

type AtomicParams = {
  p_user_id: string
  p_date: string
  p_meal_type: string | null
  p_items: AtomicItem[]
  p_replace: boolean
  p_consumed_at: string
  p_provider_message_id: string | null
}

type Filter = { op: 'eq' | 'gte' | 'gt' | 'in' | 'not_null' | 'ilike'; column: string; value: unknown }

const TIMESTAMP_COLUMNS = new Set(['created_at', 'consumed_at', 'resolved_at'])

function passes(row: Row, filter: Filter): boolean {
  const value = row[filter.column]
  if (filter.op === 'eq') return value === filter.value
  if (filter.op === 'in') return Array.isArray(filter.value) && filter.value.includes(value)
  if (filter.op === 'not_null') return value != null
  if (filter.op === 'ilike') {
    return String(value ?? '').toLowerCase() === String(filter.value).toLowerCase()
  }
  if (value == null) return false
  const [left, right] = TIMESTAMP_COLUMNS.has(filter.column)
    ? [Date.parse(String(value)), Date.parse(String(filter.value))]
    : [Number(value), Number(filter.value)]
  return filter.op === 'gt' ? left > right : left >= right
}

/** A table that holds rows: filters and updates are really applied, and a
 * filter this fixture does not know fails the test instead of passing. */
class Query {
  private readonly filters: Filter[] = []
  private max: number | null = null
  private patch: Row | null = null

  constructor(private readonly source: () => Row[]) {}

  select(): this {
    return this
  }

  update(values: Row): this {
    this.patch = values
    return this
  }

  eq(column: string, value: unknown): this {
    this.filters.push({ op: 'eq', column, value })
    return this
  }

  gte(column: string, value: unknown): this {
    this.filters.push({ op: 'gte', column, value })
    return this
  }

  gt(column: string, value: unknown): this {
    this.filters.push({ op: 'gt', column, value })
    return this
  }

  in(column: string, value: unknown[]): this {
    this.filters.push({ op: 'in', column, value })
    return this
  }

  ilike(column: string, value: string): this {
    this.filters.push({ op: 'ilike', column, value })
    return this
  }

  not(column: string, operator: string, value: unknown): this {
    if (operator !== 'is' || value !== null) {
      throw new Error(`in-memory db: unsupported filter not(${column}, ${operator})`)
    }
    this.filters.push({ op: 'not_null', column, value: null })
    return this
  }

  order(): this {
    return this
  }

  limit(count: number): this {
    this.max = count
    return this
  }

  private run(): Row[] {
    const rows = this.source().filter((row) => this.filters.every((filter) => passes(row, filter)))
    if (this.patch) for (const row of rows) Object.assign(row, this.patch)
    return this.max == null ? rows : rows.slice(0, this.max)
  }

  maybeSingle(): Promise<{ data: Row | null; error: null }> {
    return Promise.resolve({ data: this.run()[0] ?? null, error: null })
  }

  // biome-ignore lint/suspicious/noThenProperty: mirrors the awaitable PostgREST builder
  then<Fulfilled = { data: Row[]; error: null }, Rejected = never>(
    onFulfilled?: ((value: { data: Row[]; error: null }) => Fulfilled | PromiseLike<Fulfilled>) | null,
    onRejected?: ((reason: unknown) => Rejected | PromiseLike<Rejected>) | null,
  ): Promise<Fulfilled | Rejected> {
    return Promise.resolve({ data: this.run(), error: null as null }).then(onFulfilled, onRejected)
  }
}

/** A table declared empty in the header: any read answers "no rows". */
function emptyTable(): unknown {
  const table: Record<string, unknown> = {}
  const chain = () => table
  for (const method of [
    'select',
    'eq',
    'neq',
    'gt',
    'gte',
    'lt',
    'lte',
    'in',
    'not',
    'is',
    'or',
    'like',
    'ilike',
    'order',
    'limit',
  ]) {
    table[method] = chain
  }
  table.maybeSingle = () => Promise.resolve({ data: null, error: null })
  // biome-ignore lint/suspicious/noThenProperty: mirrors the awaitable PostgREST builder
  table.then = (onFulfilled: (value: { data: Row[]; error: null }) => unknown) =>
    Promise.resolve(onFulfilled({ data: [], error: null }))
  return table
}

const toCents = (value: number) => Math.round(value * 100)

function stagingDay(options: { withoutRows?: number[]; windows?: Record<string, FoodRow[]>; localDate?: string; mediaKind?: 'meal_photo'|'audio_note' } = {}) {
  const localDate = options.localDate ?? LOCAL_DATE
  const meals: MealRow[] = []
  const pendings: PendingRow[] = []
  const searches: Array<{ term: string; min_similarity: number }> = []
  const snapshot = {
    id: SNAPSHOT_ID,
    user_id: USER_ID,
    date: localDate,
    calories_consumed: 0,
    protein_g: 0,
    carbs_g: 0,
    fat_g: 0,
    exercise_calories: 0,
    calories_target: 2980,
    protein_target: 144,
    daily_balance: -2980,
    day_status: 'open',
    gap_reminder_sent_at: null,
  }
  let sequence = 0

  const searchFood = (params: Row) => {
    const term = String(params.search_term)
    const minSimilarity = Number(params.min_similarity)
    searches.push({ term, min_similarity: minSimilarity })
    const window = options.windows?.[term] ?? WINDOWS[term]
    if (!window) throw new Error(`in-memory db: no catalog window for "${term}"`)
    return {
      data: window
        .filter((row) => !(options.withoutRows ?? []).includes(row.id))
        .filter((row) => row.similarity >= minSimilarity)
        .slice(0, Number(params.max_results)),
      error: null,
    }
  }

  // public.register_meal_atomic (20260713145901), for the day of the fixture.
  const registerMealAtomic = (params: AtomicParams) => {
    if (params.p_user_id !== USER_ID || params.p_date !== localDate) {
      return { data: null, error: { message: 'fixture holds only the day of the report' } }
    }
    const inserted: string[] = []
    for (const item of params.p_items) {
      const canonical = item.source === 'canonical_exact' || item.source === 'canonical_fuzzy'
      if (canonical && item.food_db_id == null) {
        return {
          data: null,
          error: { message: 'invalid meal item provenance: canonical source requires food_db_id' },
        }
      }
      const foodName = item.food_name.trim()
      const pmid = params.p_provider_message_id
      // uniq_meal_logs_provider_msg + ON CONFLICT DO NOTHING.
      if (
        pmid != null &&
        meals.some((row) => row.raw_provider_message_id === pmid && row.food_name === foodName)
      ) {
        continue
      }
      sequence += 1
      meals.push({
        id: `meal-log-${sequence}`,
        user_id: params.p_user_id,
        snapshot_id: SNAPSHOT_ID,
        meal_type: params.p_meal_type,
        food_name: foodName,
        food_db_id: item.food_db_id,
        quantity_g: toCents(item.quantity_g) / 100,
        kcal: toCents(item.kcal) / 100,
        protein_g: toCents(item.protein_g) / 100,
        carbs_g: toCents(item.carbs_g) / 100,
        fat_g: toCents(item.fat_g) / 100,
        source: item.source,
        consumed_at: params.p_consumed_at,
        created_at: new Date().toISOString(),
        raw_provider_message_id: pmid,
      })
      inserted.push(foodName)
    }
    const sum = (pick: (row: MealRow) => number) =>
      meals.reduce((total, row) => total + toCents(pick(row)), 0)
    snapshot.calories_consumed = Math.round(sum((row) => row.kcal) / 100)
    snapshot.protein_g = sum((row) => row.protein_g) / 100
    snapshot.carbs_g = sum((row) => row.carbs_g) / 100
    snapshot.fat_g = sum((row) => row.fat_g) / 100
    snapshot.daily_balance =
      snapshot.calories_consumed - snapshot.calories_target - snapshot.exercise_calories
    return {
      data: {
        snapshot_id: SNAPSHOT_ID,
        inserted_count: inserted.length,
        inserted_food_names: [...inserted].sort(),
        replaced_count: 0,
        calories_consumed: snapshot.calories_consumed,
        protein_g: snapshot.protein_g,
        carbs_g: snapshot.carbs_g,
        fat_g: snapshot.fat_g,
        calories_target: snapshot.calories_target,
        protein_target: snapshot.protein_target,
        daily_balance: snapshot.daily_balance,
      },
      error: null,
    }
  }

  // public.replace_pending_registration_atomic (20260712205000).
  const replacePending = (params: Row) => {
    const proposal = JSON.parse(JSON.stringify(params.p_proposal)) as { [key: string]: Json }
    const key = typeof params.p_request_key === 'string' ? params.p_request_key.trim() : ''
    if (key) proposal.source_provider_message_id = key
    const now = new Date().toISOString()
    const open = pendings.filter((row) => row.status === 'pending')
    for (const row of open) Object.assign(row, { status: 'cancelled', resolved_at: now })
    const id = `0b9f6f0e-0000-4000-8000-0000000c${String(pendings.length + 1).padStart(4, '0')}`
    pendings.push({
      id,
      user_id: String(params.p_user_id),
      proposal,
      status: 'pending',
      created_at: now,
      expires_at: String(params.p_expires_at),
      resolved_at: null,
    })
    return {
      data: { pending_id: id, created: true, status: 'pending', cancelled_count: open.length },
      error: null,
    }
  }

  const client = {
    from(table: string): unknown {
      if(table==='media_assets' && options.mediaKind) return new Query(()=>[{
        id:'11111111-1111-4111-8111-111111111111',user_id:USER_ID,kind:options.mediaKind,
        bucket_id:'synthetic-private-media',object_path:`${USER_ID}/synthetic-input`,
        mime_type:options.mediaKind==='meal_photo'?'image/jpeg':'audio/mp4',
        declared_size_bytes:100,actual_size_bytes:100,status:'processed',
        failure_stage:null,failure_code:null,context_text:null,retention_until:null,
        uploaded_at:PROPOSE_AT,processed_at:PROPOSE_AT,deleted_at:null,processing_result:{},
        created_at:PROPOSE_AT,updated_at:PROPOSE_AT,
      }])
      if (table === 'pending_registrations') return new Query(() => pendings)
      if (table === 'meal_logs') return new Query(() => meals)
      if (table === 'daily_snapshots') return new Query(() => [snapshot])
      if (table === 'product_events') {
        return { insert: () => Promise.resolve({ data: null, error: null }) }
      }
      return emptyTable()
    },
    rpc(fn: string, params: Row) {
      if (fn === 'search_food_trgm') return Promise.resolve(searchFood(params))
      if (fn === 'register_meal_atomic') {
        return Promise.resolve(registerMealAtomic(params as AtomicParams))
      }
      if (fn === 'replace_pending_registration_atomic') {
        return Promise.resolve(replacePending(params))
      }
      throw new Error(`in-memory db: unexpected rpc ${fn}`)
    },
  }

  return { client, meals, pendings, snapshot, searches }
}

const AUTH = {
  userId: USER_ID,
  patient: { country: 'BR', countryConfirmed: true, timezone: TIMEZONE },
}

type MealInput = Extract<Parameters<typeof proposeRegistration>[2], { kind: 'meal' }>

/** What the app sent for the report (see ASSUMED). */
const REPORTED_MEAL: MealInput = {
  kind: 'meal',
  meal_type: 'jantar',
  items: [
    { food_name: 'leite', quantity_g: 200, quantity_basis: 'stated' },
    { food_name: 'whey', quantity_g: 30, quantity_basis: 'stated' },
  ],
  source: { channel: 'text' },
}

describe('Roberto31Oct / approved03Nov — cooked mobile consumption policy', () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(PROPOSE_AT))
  })
  afterEach(() => {
    vi.useRealTimers()
  })
  const rice = food(
    160,
    'Arroz, tipo 1, cozido',
    'Cereais e derivados',
    1,
    128.26,
    2.52,
    28.06,
    0.23,
    1.56,
  )
  const beans = food(
    703,
    'Feijão, carioca, cozido',
    'Leguminosas e derivados',
    1,
    76.42,
    4.78,
    13.59,
    0.54,
    8.51,
  )
  function catalog() {
    return {
      ...WINDOWS,
      arroz: [
        food(161, 'Arroz, tipo 1, cru', 'Cereais e derivados', 1, 357.79, 7.16, 78.76, 0.34, 1.64),
        rice,
      ],
      feijão: [
        food(
          704,
          'Feijão, carioca, cru',
          'Leguminosas e derivados',
          1,
          329.03,
          19.98,
          61.22,
          1.26,
          18.42,
        ),
        beans,
      ],
      [rice.name_pt.toLowerCase()]: [rice],
      [beans.name_pt.toLowerCase()]: [beans],
    }
  }
  const items: MealInput['items'] = [
    { food_name: 'arroz', quantity_g: 200, quantity_basis: 'stated' },
    { food_name: 'feijão', quantity_g: 200, quantity_basis: 'visual_estimate' },
  ]

  // These are normalized text/media candidates, not a model/upload E2E proof.
  it.each([
    'text',
    'camera',
    'gallery',
    'audio_recording',
    'audio_import',
  ] as const)('resolves the exact foods consistently after %s extraction, preserving quantity provenance', async (channel) => {
    const db = stagingDay({
      windows: catalog(),
      mediaKind:
        channel === 'text'
          ? undefined
          : channel === 'camera' || channel === 'gallery'
            ? 'meal_photo'
            : 'audio_note',
    })
    const proposed = await proposeRegistration(
      db.client as never,
      AUTH as never,
      {
        kind: 'meal',
        meal_type: 'almoco',
        items,
        source: {
          channel,
          ...(channel === 'text' ? {} : { media_asset_id: '11111111-1111-4111-8111-111111111111' }),
        },
      },
      KEY_PROPOSE,
    )
    expect(proposed.proposal).toMatchObject({
      kind: 'meal',
      items: [
        {
          name: 'arroz branco cozido',
          quantity_g: 200,
          kcal: 256.5,
          resolution: 'resolved',
          quantity_basis: 'stated',
        },
        {
          name: 'feijão carioca cozido',
          quantity_g: 200,
          kcal: 152.8,
          resolution: 'resolved',
          quantity_basis: 'visual_estimate',
        },
      ],
      totals: { kcal: 409.3 },
    })
    expect(db.meals).toEqual([])
  })

  // docs/CALCULO-MPP.md 9l (14/12/2026): the grilled default is for a name the
  // person wrote. Reading photos is frozen, so a photo sheet stays as it was.
  it.each([
    ['text', 'stated', 290],
    ['audio_recording', 'stated', 290],
    ['camera', 'visual_estimate', 240],
    ['gallery', 'stated', 240],
    ['text', 'visual_estimate', 240],
  ] as const)('a "bife" from %s (%s) is %i kcal in 120 g', async (channel, quantity_basis, kcal) => {
    const grilled = 'Carne, bovina, miolo de alcatra, sem gordura, grelhado'
    const db = stagingDay({
      windows: {
        bife: [],
        [grilled.toLowerCase()]: [food(519, grilled, 'Carnes e derivados', 1, 241.36, 31.93, 0, 11.64, 0)],
      },
      mediaKind:
        channel === 'text' ? undefined : channel === 'audio_recording' ? 'audio_note' : 'meal_photo',
    })
    const proposed = await proposeRegistration(
      db.client as never,
      AUTH as never,
      {
        kind: 'meal',
        meal_type: 'almoco',
        items: [{ food_name: 'bife', quantity_g: 120, quantity_basis }],
        source: {
          channel,
          ...(channel === 'text' ? {} : { media_asset_id: '11111111-1111-4111-8111-111111111111' }),
        },
      },
      KEY_PROPOSE,
    )
    const [item] = (proposed.proposal as { items: { kcal: number }[] }).items
    expect(Math.round(item?.kcal ?? 0)).toBe(kcal)
  })

  it('edits the same pending and confirms/replays only its final calculated values', async () => {
    const db = stagingDay({ windows: catalog() })
    const input: MealInput = { kind: 'meal', meal_type: 'almoco', items }
    const proposed = await proposeRegistration(
      db.client as never,
      AUTH as never,
      input,
      KEY_PROPOSE,
    )
    const edited = await editRegistration(
      db.client as never,
      AUTH as never,
      proposed.id,
      {
        ...input,
        items: [{ ...items[0]!, quantity_g: 150 }, items[1]!],
      },
      KEY_EDIT,
    )
    expect(edited.proposal).toMatchObject({
      items: [
        { name: 'arroz branco cozido', quantity_g: 150, kcal: 192.4 },
        { name: 'feijão carioca cozido', quantity_g: 200, kcal: 152.8 },
      ],
      totals: { kcal: 345.2 },
    })
    await confirmRegistration(db.client as never, AUTH as never, proposed.id)
    await confirmRegistration(db.client as never, AUTH as never, proposed.id)
    expect(db.meals).toHaveLength(2)
    expect(db.meals.map((row) => row.kcal)).toEqual([192.4, 152.8])
    expect(db.snapshot.calories_consumed).toBe(345)
  })

  it('reports temporary reference unavailability without creating a pending or meal', async () => {
    const windows = catalog()
    windows[beans.name_pt.toLowerCase()] = []
    const db = stagingDay({ windows })
    await expect(
      proposeRegistration(
        db.client as never,
        AUTH as never,
        { kind: 'meal', meal_type: 'almoco', items },
        KEY_PROPOSE,
      ),
    ).rejects.toMatchObject({ status: 503, code: 'nutrition_reference_unavailable' })
    expect(db.pendings).toEqual([])
    expect(db.meals).toEqual([])
  })
})

// New report 22/10: only item 4 was visible. The first three are declared
// synthetic sentinels, not a reconstruction of Roberto's other foods.
const HOUSEHOLD_DRINK = '1 caneca de leite com uma medida de whey'
for (const [index,name] of ['sentinela a','sentinela b','sentinela c'].entries()) {
  WINDOWS[name]=[food(80001+index,name,'Synthetic fixture',1,100,10,10,2,0)]
}
WINDOWS[HOUSEHOLD_DRINK]=[]
WINDOWS['1 caneca de leite']=[food(602,'Leite, de cabra',LEITE,0.8,66.42,3.07,5.25,3.75,null)]
WINDOWS['uma medida de whey']=[]
WINDOWS.medida=[]
WINDOWS.uma=[]
WINDOWS['leite integral']=[]
WINDOWS['whey protein em pó']=[]

const COMPACT_DRINK = 'Leite com 1 medida de whey'
WINDOWS[COMPACT_DRINK] = []
WINDOWS['leite com 1 medida de whey'] = []
WINDOWS['1 medida de whey'] = []

describe('Roberto29Oct — compact200g beverage and pending recovery', () => {
  beforeEach(() => { vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(new Date(PROPOSE_AT)) })
  afterEach(() => { vi.useRealTimers() })

  it.each(['stated', 'visual_estimate'] as const)(
    'recalculates the exact blocked item, keeps total200g and the neighboring foods (%s)', async (basis) => {
      const db = stagingDay()
      // The reported compound is exact; other food nutrition/weights were not
      // fully captured, so these three stable neighbors are synthetic.
      const others: MealInput['items'] = ['sentinela a', 'sentinela b', 'sentinela c'].map((food_name, index) => ({
        food_name, quantity_g: 10 + index, quantity_basis: 'stated',
      }))
      const proposed = await proposeRegistration(db.client as never, AUTH as never, {
        kind: 'meal', meal_type: 'cafe', items: [...others, { food_name: 'leite', quantity_g: 200 }],
      }, KEY_PROPOSE)
      const old = db.pendings[0]!.proposal as { items: Row[] }
      const neighbors = structuredClone(old.items.slice(0, 3))
      old.items = [...neighbors, { name: COMPACT_DRINK, quantity_g: 200, quantity_basis: basis,
        kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0, user_kcal: null, nutrition_source: 'composite_rejected' }]
      const edited = await editRegistration(db.client as never, AUTH as never, proposed.id, {
        kind: 'meal', meal_type: 'cafe', items: [...others, { food_name: COMPACT_DRINK, quantity_g: 200, quantity_basis: basis }],
      }, KEY_EDIT)
      const shown = edited.proposal.kind === 'meal' ? edited.proposal.items ?? [] : []
      expect(shown).toHaveLength(5)
      expect((db.pendings[0]!.proposal as { items: Row[] }).items.slice(0, 3)).toEqual(neighbors)
      expect(shown.slice(3)).toMatchObject([
        { name: 'leite integral', quantity_g: 170, protein_g: 5.35, quantity_basis: 'portion_reference', resolution: 'resolved' },
        { name: 'whey protein em pó', quantity_g: 30, protein_g: 23.44, quantity_basis: 'portion_reference', resolution: 'resolved' },
      ])
      expect(shown.slice(3).reduce((sum, item) => sum + item.quantity_g, 0)).toBe(200)
      expect(edited.proposal.kind === 'meal' && edited.proposal.meal_type).toBe('cafe')
      const warnings = edited.proposal.kind === 'meal' ? edited.proposal.warnings ?? [] : []
      expect(warnings.join(' ')).toContain('200 g')
      expect(warnings.join(' ')).toContain('170 g')
      expect(warnings.join(' ')).toContain(basis === 'visual_estimate' ? 'estimado' : 'informado')

      // An explicit follow-up edit of the separated portions is not a new dose.
      const input: MealInput = { kind: 'meal', meal_type: 'cafe', items: shown.map((item, index) => {
        const quantity_basis = index === 4 ? 'stated' : item.quantity_basis
        if (quantity_basis !== 'stated' && quantity_basis !== 'portion_reference' && quantity_basis !== 'visual_estimate') {
          throw new Error('Expected the resolved proposal to retain quantity provenance')
        }
        return { food_name: item.name, quantity_g: index === 4 ? 25 : item.quantity_g, quantity_basis }
      }) }
      const again = await editRegistration(db.client as never, AUTH as never, proposed.id, input,
        '0b9f6f0e-58a1-4a10-9d55-2230100000b3')
      expect(again.proposal.kind === 'meal' && again.proposal.items).toHaveLength(5)
      vi.setSystemTime(new Date(CONFIRM_AT))
      await confirmRegistration(db.client as never, AUTH as never, proposed.id)
      await confirmRegistration(db.client as never, AUTH as never, proposed.id)
      expect(db.meals).toHaveLength(5)
      expect(db.meals.slice(3)).toMatchObject([
        { food_name: 'leite integral', quantity_g: 170 }, { food_name: 'whey protein em pó', quantity_g: 25 },
      ])
    },
  )

  it('explains the total-based estimate in English and preserves merged input identity', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, { ...AUTH, patient: { ...AUTH.patient, locale: 'en' } } as never, {
      kind: 'meal', meal_type: 'almoco', items: [
        { food_name: 'leite integral', quantity_g: 100, quantity_basis: 'stated', candidate_id: 'c1-12345678' },
        { food_name: COMPACT_DRINK, quantity_g: 200, quantity_basis: 'visual_estimate' },
        { food_name: 'sentinela a', quantity_g: 10, quantity_basis: 'stated', candidate_id: 'c3-23456789' },
      ],
    }, KEY_PROPOSE)
    expect(proposed.proposal.kind === 'meal' && proposed.proposal.items).toMatchObject([
      { name: 'leite integral', quantity_g: 270, quantity_basis: 'portion_reference' },
      { name: 'whey protein em pó', quantity_g: 30, quantity_basis: 'portion_reference' },
      { name: 'sentinela a', quantity_g: 10, quantity_basis: 'stated' },
    ])
    const stored = (db.pendings[0]!.proposal as { items: Row[] }).items
    expect(stored[0]?.candidate_id).toBeUndefined()
    expect(stored[2]?.candidate_id).toBe('c3-23456789')
    expect(proposed.proposal.kind === 'meal' && proposed.proposal.warnings?.join(' ')).toContain('total of 200 g')
  })

  it('preserves an explicit zero-calorie override instead of adding powder', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, AUTH as never, {
      kind: 'meal', meal_type: 'almoco', items: [{ food_name: COMPACT_DRINK, quantity_g: 200, user_kcal: 0 }],
    }, KEY_PROPOSE)
    expect(proposed.proposal.kind === 'meal' && proposed.proposal.items).toMatchObject([
      { name: COMPACT_DRINK, quantity_g: 200, kcal: 0, nutrition_source: 'user_kcal' },
    ])
    expect(proposed.proposal.kind === 'meal' && proposed.proposal.items).toHaveLength(1)
  })

  it('refuses31 expanded items before replacing the existing pending', async () => {
    const db = stagingDay()
    await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)
    const before = structuredClone(db.pendings)
    const searches = db.searches.length
    await expect(proposeRegistration(db.client as never, AUTH as never, {
      kind: 'meal', meal_type: 'almoco', items: [
        ...Array.from({ length: 29 }, () => ({ food_name: 'sentinela a', quantity_g: 10 })),
        { food_name: COMPACT_DRINK, quantity_g: 200 },
      ],
    }, KEY_EDIT)).rejects.toMatchObject({ status: 422, code: 'meal_item_limit_exceeded' })
    expect(db.pendings).toEqual(before)
    expect(db.searches).toHaveLength(searches)
  })

  it('does not apply this new recipe to a pending whose origin is unknown', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)
    const stored = db.pendings[0]!.proposal as Row
    delete stored.registration_origin
    const edited = await editRegistration(db.client as never, AUTH as never, proposed.id, {
      kind: 'meal', meal_type: 'almoco', items: [{ food_name: COMPACT_DRINK, quantity_g: 200 }],
    }, KEY_EDIT)
    expect(edited.proposal.kind === 'meal' && edited.proposal.items).toHaveLength(1)
    expect((db.pendings[0]!.proposal as Row).registration_origin).toBeUndefined()
    expect(edited.proposal.kind === 'meal' && edited.proposal.warnings?.join(' ')).not.toContain('peso total')
  })

  it.each([20, 30])('does not add a30g dose to an insufficient total of %sg', async (quantity_g) => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, AUTH as never, {
      kind: 'meal', meal_type: 'cafe', items: [{ food_name: COMPACT_DRINK, quantity_g }],
    }, KEY_PROPOSE)
    const items = proposed.proposal.kind === 'meal' ? proposed.proposal.items ?? [] : []
    expect(items).toHaveLength(1)
    expect(items[0]).toMatchObject({ name: COMPACT_DRINK, quantity_g, resolution: 'needs_clarification' })
    expect(db.meals).toHaveLength(0)
  })
})

describe('Roberto 22/10 — item 4 household milk plus whey, 200 g typed for milk', () => {
  beforeEach(() => { vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(new Date(PROPOSE_AT)) })
  afterEach(() => { vi.useRealTimers() })

  it('refuses a31-item expansion before calculation or replacing existing work', async () => {
    const db=stagingDay()
    await proposeRegistration(db.client as never,AUTH as never,REPORTED_MEAL,KEY_PROPOSE)
    const before=structuredClone(db.pendings);const searches=db.searches.length
    await expect(proposeRegistration(db.client as never,AUTH as never,{
      kind:'meal',meal_type:'almoco',items:[...Array.from({length:29},()=>({food_name:'sentinela a',quantity_g:10})),{food_name:HOUSEHOLD_DRINK,quantity_g:200}],
    },KEY_EDIT)).rejects.toMatchObject({status:422,code:'meal_item_limit_exceeded'})
    expect(db.pendings).toEqual(before);expect(db.searches).toHaveLength(searches)
  })

  it('keeps patient-reported calories on the compound and does not silently add a dose', async () => {
    const db=stagingDay()
    const proposed=await proposeRegistration(db.client as never,AUTH as never,{
      kind:'meal',meal_type:'almoco',items:[{food_name:HOUSEHOLD_DRINK,quantity_g:200,user_kcal:250}],
    },KEY_PROPOSE)
    expect(proposed.proposal.kind==='meal' && proposed.proposal.items).toMatchObject([
      {name:HOUSEHOLD_DRINK,quantity_g:200,kcal:250,nutrition_source:'user_kcal'},
    ])
    expect(proposed.proposal.kind==='meal' && proposed.proposal.items).toHaveLength(1)
  })

  it.each([HOUSEHOLD_DRINK, COMPACT_DRINK])('keeps a trusted label tied to %s instead of overriding it with the generic recipe', async (drink) => {
    const db=stagingDay();const from=db.client.from.bind(db.client)
    const mediaId='0b9f6f0e-0000-4000-8000-0000000000f1'
    const media:Row={id:mediaId,user_id:USER_ID,kind:'meal_photo',bucket_id:'synthetic-private',object_path:'synthetic-label',mime_type:'image/jpeg',declared_size_bytes:100,actual_size_bytes:100,status:'processed',failure_stage:null,failure_code:null,context_text:null,retention_until:null,uploaded_at:PROPOSE_AT,processed_at:PROPOSE_AT,deleted_at:null,created_at:PROPOSE_AT,updated_at:PROPOSE_AT,processing_result:{nutrition_label:{product_name:drink,serving_size_g:200,per_serving:{kcal:300,protein_g:20,carbs_g:30,fat_g:10},per_100g:{kcal:150,protein_g:10,carbs_g:15,fat_g:5},confidence:1}}}
    db.client.from=(table:string)=>table==='media_assets'?new Query(()=>[media]):from(table)
    const proposed=await proposeRegistration(db.client as never,AUTH as never,{
      kind:'meal',meal_type:'almoco',items:[{food_name:drink,quantity_g:200,use_nutrition_label:true}],source:{channel:'gallery',media_asset_id:mediaId},
    },KEY_PROPOSE)
    expect(proposed.proposal.kind==='meal' && proposed.proposal.items).toMatchObject([
      {name:drink,quantity_g:200,kcal:300,protein_g:20,nutrition_source:'product_label'},
    ])
    expect(proposed.proposal.kind==='meal' && proposed.proposal.items).toHaveLength(1)
  })

  it('shows the assumed dose warning in English without treating it as measured', async () => {
    const db=stagingDay()
    const proposed=await proposeRegistration(db.client as never,{...AUTH,patient:{...AUTH.patient,locale:'en'}} as never,{
      kind:'meal',meal_type:'almoco',items:[{food_name:HOUSEHOLD_DRINK,quantity_g:200}],
    },KEY_PROPOSE)
    expect(proposed.proposal.kind==='meal' && proposed.proposal.warnings).toEqual([
      'I used 200 g of whole milk and a separate estimated 30 g serving of whey powder. Review both portions before confirming.',
    ])
  })

  it('keeps the whey reference and the following sentinel identity when milk is merged with an existing line', async () => {
    const db=stagingDay()
    const proposed=await proposeRegistration(db.client as never,AUTH as never,{
      kind:'meal',meal_type:'almoco',items:[
        {food_name:'leite integral',quantity_g:100,quantity_basis:'stated',candidate_id:'c1-12345678'},
        {food_name:HOUSEHOLD_DRINK,quantity_g:200,quantity_basis:'stated'},
        {food_name:'sentinela a',quantity_g:10,quantity_basis:'visual_estimate',candidate_id:'c3-23456789'},
      ],source:{channel:'text'},
    },KEY_PROPOSE)
    const shown=proposed.proposal.kind==='meal'?proposed.proposal.items:[]
    expect(shown).toMatchObject([
      {name:'leite integral',quantity_g:300,quantity_basis:'stated'},
      {name:'whey protein em pó',quantity_g:30,quantity_basis:'portion_reference'},
      {name:'sentinela a',quantity_g:10,quantity_basis:'visual_estimate'},
    ])
    const stored=(db.pendings[0]!.proposal as {items:Row[]}).items
    expect(stored[0]?.candidate_id).toBeUndefined()
    expect(stored[2]?.candidate_id).toBe('c3-23456789')
  })

  it('editing the exact old compound keeps the other three items, adds whey separately and confirms once', async () => {
    const db=stagingDay()
    const others: MealInput['items']=['sentinela a','sentinela b','sentinela c'].map((food_name,index) => ({
      food_name,quantity_g:10+index,quantity_basis:'stated',candidate_id:`c${index+1}-12345678`,
    }))
    const proposed=await proposeRegistration(db.client as never,AUTH as never,{
      kind:'meal',meal_type:'almoco',items:[...others,{food_name:'leite',quantity_g:200,quantity_basis:'stated'}],source:{channel:'text'},
    },KEY_PROPOSE)
    const old=db.pendings[0]!.proposal as { items: Row[]; totals: Row }
    const firstThree=structuredClone(old.items.slice(0,3))
    // The screenshot's stored item, not a claim that the actual lookup was read.
    old.items=[...firstThree,{name:HOUSEHOLD_DRINK,quantity_g:200,kcal:132.8,protein_g:6.14,carbs_g:10.5,fat_g:7.5,user_kcal:null,nutrition_source:'canonical_composite_partial'}]
    old.totals={kcal:165.8,protein_g:9.44,carbs_g:13.8,fat_g:8.16}
    const edited=await editRegistration(db.client as never,AUTH as never,proposed.id,{
      kind:'meal',meal_type:'almoco',items:[...others,{food_name:HOUSEHOLD_DRINK,quantity_g:200,quantity_basis:'stated'}],source:{channel:'text'},
    },KEY_EDIT)
    const shown=edited.proposal.kind==='meal' ? (edited.proposal.items ?? []) : []
    expect(shown).toHaveLength(5)
    expect((db.pendings[0]!.proposal as {items:Row[]}).items.slice(0,3)).toEqual(firstThree)
    expect(shown.slice(3)).toMatchObject([
      {name:'leite integral',quantity_g:200,kcal:122,protein_g:6.3,carbs_g:9.6,fat_g:6.5,quantity_basis:'stated',resolution:'resolved'},
      {name:'whey protein em pó',quantity_g:30,kcal:105.6,protein_g:23.44,carbs_g:1.88,fat_g:0.47,quantity_basis:'portion_reference',resolution:'resolved'},
    ])
    expect(edited.proposal.kind==='meal' && edited.proposal.warnings?.some(warning => warning.includes('30 g'))).toBe(true)
    // Sending the expanded names back must not invent another dose; 25 g is
    // a deliberate patient change, not a new default or an implicit 50/50 split.
    const input: MealInput={kind:'meal',meal_type:'almoco',source:{channel:'text'},items:shown.map((item,index) => ({
      food_name:String(item.name),quantity_g:index===4?25:Number(item.quantity_g),quantity_basis:'stated',
    }))}
    const second=await editRegistration(db.client as never,AUTH as never,proposed.id,input,'0b9f6f0e-58a1-4a10-9d55-2230100000b3')
    expect(second.proposal.kind==='meal' && second.proposal.items).toHaveLength(5)
    expect(second.proposal.kind==='meal' && second.proposal.items?.[4]).toMatchObject({name:'whey protein em pó',quantity_g:25,kcal:88,protein_g:19.53})
    vi.setSystemTime(new Date(CONFIRM_AT))
    await confirmRegistration(db.client as never,AUTH as never,proposed.id)
    await confirmRegistration(db.client as never,AUTH as never,proposed.id)
    expect(db.meals).toHaveLength(5)
    expect(db.meals.slice(3)).toMatchObject([{food_name:'leite integral',quantity_g:200,kcal:122},{food_name:'whey protein em pó',quantity_g:25,kcal:88}])
  })
})

describe('rule M2 (iPhone 2026-10-04) — "leite" and "whey" through the app API', () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(PROPOSE_AT))
  })
  afterEach(() => {
    vi.useRealTimers()
  })

  it('the proposal shows the assumed items, resolved, and the confirm records them', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)

    expect(proposed.status).toBe('pending')
    expect(proposed.proposal).toEqual({
      kind: 'meal',
      meal_type: 'jantar',
      items: [
        {
          name: 'leite integral',
          quantity_g: 200,
          quantity_display: {unit:'mL',grams_per_unit:1.03,reference_id:'fao-infoods-v2-whole-milk-tb',estimated:true},
          kcal: 122,
          protein_g: 6.3,
          carbs_g: 9.6,
          fat_g: 6.5,
          user_kcal: null,
          nutrition_source: 'canonical_fuzzy',
          resolution: 'resolved',
          preparation_options: null,
          quantity_basis: 'stated',
        },
        {
          name: 'whey protein em pó',
          quantity_g: 30,
          quantity_display: { unit: 'scoop', grams_per_unit: 30, reference_id: 'app-household-whey-scoop-v1', estimated: true },
          kcal: 105.6,
          protein_g: 23.44,
          carbs_g: 1.88,
          fat_g: 0.47,
          user_kcal: null,
          nutrition_source: 'canonical_fuzzy',
          resolution: 'resolved',
          preparation_options: null,
          quantity_basis: 'stated',
        },
      ],
      totals: { kcal: 227.6, protein_g: 29.7, carbs_g: 11.5, fat_g: 7 },
      source: { channel: 'text', media_asset_id: null },
      warnings: [],
    })
    // Stored with the catalog rows the values came from and the display unit.
    expect((db.pendings[0]?.proposal as { items: Row[] }).items).toMatchObject([
      { name: 'leite integral', food_db_id: MILK_ROW_ID, display_qty: 200, display_unit: 'ml' },
      { name: 'whey protein em pó', food_db_id: WHEY_ROW_ID, display_qty: 30, display_unit: 'g' },
    ])

    const searchesAtPropose = db.searches.length
    vi.setSystemTime(new Date(CONFIRM_AT))
    const confirmed = await confirmRegistration(db.client as never, AUTH as never, proposed.id)

    expect(confirmed).toMatchObject({ status: 'confirmed', already_confirmed: false, deduped: false })
    expect(db.meals).toMatchObject([
      {
        meal_type: 'jantar',
        food_name: 'leite integral',
        food_db_id: MILK_ROW_ID,
        quantity_g: 200,
        kcal: 122,
        protein_g: 6.3,
        carbs_g: 9.6,
        fat_g: 6.5,
        source: 'canonical_fuzzy',
        raw_provider_message_id: KEY_PROPOSE,
      },
      {
        meal_type: 'jantar',
        food_name: 'whey protein em pó',
        food_db_id: WHEY_ROW_ID,
        quantity_g: 30,
        kcal: 105.6,
        protein_g: 23.44,
        carbs_g: 1.88,
        fat_g: 0.47,
        source: 'canonical_fuzzy',
        raw_provider_message_id: KEY_PROPOSE,
      },
    ])
    // 227.6 kcal in the day, not the 332.3 of coconut milk with the whey left out.
    expect(db.snapshot).toMatchObject({ calories_consumed: 228, protein_g: 29.74, fat_g: 6.97 })
    // The confirm persists what was shown; the catalog is not read again.
    expect(db.searches).toHaveLength(searchesAtPropose)
  })

  it('reads only the two catalog rows of the list, by their exact names', async () => {
    const db = stagingDay()
    await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)
    expect(db.searches).toEqual([
      { term: MILK_NAME.toLowerCase(), min_similarity: 0.9 },
      { term: WHEY_NAME.toLowerCase(), min_similarity: 0.9 },
    ])
  })

  // The edit screen sends back item.name of every item of the proposal.
  it('an edit that re-sends the shown names keeps the same items', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)
    const shown = 'items' in proposed.proposal ? (proposed.proposal.items ?? []) : []
    const shownName = (index: number) => String(shown[index]?.name ?? '')

    expect([shownName(0), shownName(1)]).toEqual(['leite integral', 'whey protein em pó'])
    vi.setSystemTime(new Date('2026-10-04T22:30:10.000Z'))
    const edited = await editRegistration(
      db.client as never,
      AUTH as never,
      proposed.id,
      {
        kind: 'meal',
        meal_type: 'jantar',
        items: [
          { food_name: shownName(0), quantity_g: 250, quantity_basis: 'stated' },
          { food_name: shownName(1), quantity_g: 30, quantity_basis: 'stated' },
        ],
        source: { channel: 'text' },
      },
      KEY_EDIT,
    )

    expect(edited.proposal).toMatchObject({
      items: [
        { name: 'leite integral', quantity_g: 250, kcal: 152.5, resolution: 'resolved' },
        { name: 'whey protein em pó', quantity_g: 30, kcal: 105.6, resolution: 'resolved' },
      ],
      totals: { kcal: 258.1 },
      warnings: [],
    })
  })

  // The report itself: what the same request gives when the catalog does not
  // hold the two rows (and what an empty list gives on any catalog).
  it('without the two catalog rows the proposal is the reported one and the confirm is refused', async () => {
    const db = stagingDay({ withoutRows: [MILK_ROW_ID, WHEY_ROW_ID] })
    const proposed = await proposeRegistration(db.client as never, AUTH as never, REPORTED_MEAL, KEY_PROPOSE)

    expect(proposed.proposal).toMatchObject({
      items: [
        {
          name: 'leite',
          quantity_g: 200,
          kcal: 332.3,
          fat_g: 36.72,
          nutrition_source: 'canonical_fuzzy',
          resolution: 'resolved',
        },
        {
          name: 'whey',
          quantity_g: 30,
          kcal: 0,
          nutrition_source: 'protein_mismatch',
          resolution: 'needs_clarification',
        },
      ],
      totals: { kcal: 332.3, fat_g: 36.7 },
    })
    expect((db.pendings[0]?.proposal as { items: Row[] }).items[0]).toMatchObject({ food_db_id: 666 })

    await expect(
      confirmRegistration(db.client as never, AUTH as never, proposed.id),
    ).rejects.toMatchObject({ status: 422, code: 'registration_unresolved_items' })
    expect(db.meals).toEqual([])
  })
  // Review finding: the proposal showed 244 kcal and the day received 122.
  it('"leite" 200 g and "leite integral" 200 g: one line of 400 g on the proposal and 244 kcal in the day', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(
      db.client as never,
      AUTH as never,
      {
        kind: 'meal',
        meal_type: 'jantar',
        items: [
          { food_name: 'leite', quantity_g: 200, quantity_basis: 'stated' },
          { food_name: 'leite integral', quantity_g: 200, quantity_basis: 'stated' },
        ],
        source: { channel: 'text' },
      },
      KEY_PROPOSE,
    )

    expect(proposed.proposal).toEqual({
      kind: 'meal',
      meal_type: 'jantar',
      items: [
        {
          name: 'leite integral',
          quantity_g: 400,
          quantity_display: {unit:'mL',grams_per_unit:1.03,reference_id:'fao-infoods-v2-whole-milk-tb',estimated:true},
          kcal: 244,
          protein_g: 12.6,
          carbs_g: 19.2,
          fat_g: 13,
          user_kcal: null,
          nutrition_source: 'canonical_fuzzy',
          resolution: 'resolved',
          preparation_options: null,
          quantity_basis: 'stated',
        },
      ],
      totals: { kcal: 244, protein_g: 12.6, carbs_g: 19.2, fat_g: 13 },
      source: { channel: 'text', media_asset_id: null },
      warnings: [],
    })
    expect((db.pendings[0]?.proposal as { items: Row[] }).items).toMatchObject([
      { name: 'leite integral', food_db_id: MILK_ROW_ID, display_qty: 400, display_unit: 'ml' },
    ])

    vi.setSystemTime(new Date(CONFIRM_AT))
    const confirmed = await confirmRegistration(db.client as never, AUTH as never, proposed.id)

    expect(confirmed).toMatchObject({ status: 'confirmed', already_confirmed: false, deduped: false })
    expect(db.meals).toMatchObject([
      {
        meal_type: 'jantar',
        food_name: 'leite integral',
        food_db_id: MILK_ROW_ID,
        quantity_g: 400,
        kcal: 244,
        protein_g: 12.6,
        carbs_g: 19.2,
        fat_g: 13,
        source: 'canonical_fuzzy',
      },
    ])
    expect(db.meals).toHaveLength(1)
    // What the proposal showed is what the day received.
    expect(db.snapshot).toMatchObject({ calories_consumed: 244, protein_g: 12.6, fat_g: 13 })
  })

  // Earlier test characterized the wrong positional metadata. The22/10
  // repair must preserve the whey candidate after the merged pair.
  it('maps the item after two merged ones through input_indexes and keeps approximate milk approximate', async () => {
    const db = stagingDay()
    const proposed = await proposeRegistration(
      db.client as never,
      AUTH as never,
      {
        kind: 'meal',
        meal_type: 'jantar',
        items: [
          { food_name: 'leite', quantity_g: 200, quantity_basis: 'stated', candidate_id: 'c1-0a1b2c3d' },
          {
            food_name: 'leite integral',
            quantity_g: 200,
            quantity_basis: 'visual_estimate',
            candidate_id: 'c2-1b2c3d4e',
          },
          { food_name: 'whey', quantity_g: 30, quantity_basis: 'stated', candidate_id: 'c3-2c3d4e5f' },
        ],
        source: { channel: 'text' },
      },
      KEY_PROPOSE,
    )

    expect(proposed.proposal).toMatchObject({
      items: [
        { name: 'leite integral', quantity_g: 400, kcal: 244, quantity_basis: 'visual_estimate' },
        { name: 'whey protein em pó', quantity_g: 30, kcal: 105.6, quantity_basis: 'stated' },
      ],
      totals: { kcal: 349.6 },
    })
    expect((db.pendings[0]?.proposal as { items: Row[] }).items).toMatchObject([
      { name: 'leite integral' },
      { name: 'whey protein em pó', candidate_id: 'c3-2c3d4e5f' },
    ])
    expect((db.pendings[0]?.proposal as {items:Row[]}).items[0]?.candidate_id).toBeUndefined()

    vi.setSystemTime(new Date(CONFIRM_AT))
    await confirmRegistration(db.client as never, AUTH as never, proposed.id)
    // The day is right: 244 + 105.6.
    expect(db.meals).toMatchObject([
      { food_name: 'leite integral', quantity_g: 400, kcal: 244 },
      { food_name: 'whey protein em pó', quantity_g: 30, kcal: 105.6 },
    ])
    expect(db.snapshot).toMatchObject({ calories_consumed: 350 })
  })
})


// Roberto23/10: names,200g/180g and260kcal are visible in the report.
// Catalog identities/macros (130kcal/100g for pasta), account, keys and clock
// below are declared synthetic. This runs the real calculator and writers
// against the in-memory RPC model above, not Roberto's account or a live DB.
describe('Roberto23/10 — recover unchanged AI compound with the established editable estimates', () => {
  const compound = 'carne desfiada com molho e milho'
  const pasta = 'macarrão espaguete cozido'
  const date = '2026-10-23'
  const at = '2026-10-23T16:30:00.000Z'
  const request: MealInput = {
    kind: 'meal', meal_type: 'almoco',
    items: [
      { food_name: pasta, quantity_g: 200, quantity_basis: 'visual_estimate' },
      { food_name: compound, quantity_g: 180, quantity_basis: 'visual_estimate' },
    ],
    source: { channel: 'gallery' },
  }
  function catalog() {
    return {
      [pasta]: [food(90001, pasta, 'Synthetic fixture', 1, 130, 5, 25, 1.5, 0)],
      [compound]: [], 'carne desfiada': [], desfiada: [], carne: [], molho: [], milho: [],
    } as Record<string, FoodRow[]>
  }
  function recognizeParts(windows: Record<string, FoodRow[]>) {
    windows['carne desfiada'] = [food(90002, 'carne desfiada', 'Synthetic fixture', 1, 200, 25, 0, 10, 0)]
    windows.molho = [food(90003, 'molho', 'Synthetic fixture', 1, 50, 1, 8, 1, 0)]
    windows.milho = [food(90004, 'milho', 'Synthetic fixture', 1, 100, 3, 20, 2, 0)]
  }
  beforeEach(() => { vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(new Date(at)) })
  afterEach(() => { vi.useRealTimers() })

  it('offers the approved generic estimate on the unchanged initial POST and PATCH, then persists it once', async () => {
    const db = stagingDay({ windows: catalog(), localDate: date })
    const textRequest: MealInput = { ...request, source: { channel: 'text' } }
    const initial = await proposeRegistration(db.client as never, AUTH as never, textRequest, KEY_PROPOSE)
    const edited = await editRegistration(db.client as never, AUTH as never, initial.id, textRequest, KEY_EDIT)
    for (const response of [initial, edited]) {
      expect(response.proposal).toMatchObject({ items: [
        { name: pasta, quantity_g: 200, kcal: 260, nutrition_source: 'canonical_exact', resolution: 'resolved' },
        { name: compound, quantity_g: 180, kcal: 270, protein_g: 12.6, carbs_g: 32.4, fat_g: 9,
          nutrition_source: 'llm_estimate', resolution: 'resolved', quantity_basis: 'visual_estimate', user_kcal: null },
      ], totals: { kcal: 530, protein_g: 22.6, carbs_g: 82.4, fat_g: 12 } })
      if (response.proposal.kind !== 'meal' || !response.proposal.warnings) throw new Error('Expected a meal proposal with explicit estimate warnings')
      expect(response.proposal.warnings).toContainEqual(expect.stringContaining('referência genérica de prato preparado'))
      expect(response.proposal.warnings.join(' ')).not.toContain('Peça pro paciente')
    }
    expect(db.meals).toEqual([])
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    expect(db.meals).toMatchObject([
      { food_name: pasta, quantity_g: 200, kcal: 260 },
      { food_name: compound, quantity_g: 180, kcal: 270, protein_g: 12.6, carbs_g: 32.4, fat_g: 9 },
    ])
    expect(db.meals).toHaveLength(2)
    expect(db.snapshot.calories_consumed).toBe(530)
  })

  it('keeps a genuinely unknown composition blocked beside the recognized prepared dish', async () => {
    const unknown = 'zzm3aqa8237 com zzm3aqa9274'
    const windows = { ...catalog(), [unknown]: [], zzm3aqa8237: [], zzm3aqa9274: [] }
    const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, {
      ...request, source: { channel: 'text' }, items: [...request.items, { food_name: unknown, quantity_g: 11 }],
    }, KEY_PROPOSE)
    expect(initial.proposal).toMatchObject({ items: [
      { name: pasta, kcal: 260 }, { name: compound, kcal: 270, resolution: 'resolved' },
      { name: unknown, kcal: 0, nutrition_source: 'composite_rejected', resolution: 'needs_clarification' },
    ] })
    await expect(confirmRegistration(db.client as never, AUTH as never, initial.id)).rejects.toMatchObject({ status: 422, code: 'registration_unresolved_items' })
    expect(db.meals).toEqual([])
  })

  it.each(['all', 'partial'] as const)('recovers the unchanged180g total through two PATCHes when %s parts now match', async matching => {
    const windows = catalog(); const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, request, KEY_PROPOSE)
    expect(initial.proposal).toMatchObject({ items: [
      { name: pasta, quantity_g: 200, kcal: 260, user_kcal: null, nutrition_source: 'canonical_exact' },
      { name: compound, quantity_g: 180, kcal: 270, resolution: 'resolved', nutrition_source: 'llm_estimate' },
    ] })
    // The approved generic reference covers the initial mobile proposal. A
    // later valid catalog calculation still takes precedence unchanged.
    expect(db.meals).toEqual([])
    recognizeParts(windows)
    if (matching === 'partial') windows.milho = []
    for (const key of [KEY_EDIT, '0b9f6f0e-58a1-4a10-9d55-2230100000b4']) {
      const edited = await editRegistration(db.client as never, AUTH as never, initial.id, request, key)
      expect(edited.proposal).toMatchObject({ items: [
        { name: pasta, quantity_g: 200, kcal: 260, user_kcal: null, quantity_basis: 'visual_estimate' },
        { name: compound, quantity_g: 180, kcal: matching === 'all' ? 210 : 225,
          resolution: 'resolved', nutrition_source: matching === 'all' ? 'canonical_composite' : 'canonical_composite_partial',
          quantity_basis: 'visual_estimate', user_kcal: null },
      ], totals: { kcal: matching === 'all' ? 470 : 485 } })
      if (matching === 'all') {
        expect(edited.proposal.kind === 'meal' && edited.proposal.warnings).toContainEqual(expect.stringContaining('As proporções dos ingredientes são aproximadas'))
      } else {
        expect(edited.proposal.kind === 'meal' && edited.proposal.warnings).toContainEqual(expect.stringContaining(`Calculei "${compound}" usando só [`))
      }
      expect(db.meals).toEqual([])
    }
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    expect(db.meals).toHaveLength(2)
    expect(db.snapshot.calories_consumed).toBe(matching === 'all' ? 470 : 485)
  })

  it('keeps an already resolved compound intact when reordered beside the rejected compound', async () => {
    const windows = catalog()
    windows['abacate com tomate'] = []
    windows.abacate = [food(90006, 'abacate', 'Synthetic fixture', 1, 150, 2, 5, 15, 0)]
    windows.tomate = [food(90007, 'tomate', 'Synthetic fixture', 1, 20, 1, 4, 0, 0)]
    const valid = { food_name: 'abacate com tomate', quantity_g: 150, quantity_basis: 'visual_estimate' as const }
    const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, { ...request, items: [...request.items, valid] }, KEY_PROPOSE)
    const before = structuredClone((db.pendings[0]!.proposal as { items: Row[] }).items[2])
    expect(before).toMatchObject({ nutrition_source: 'canonical_composite' })
    recognizeParts(windows)
    const edited = await editRegistration(db.client as never, AUTH as never, initial.id, { ...request, items: [valid, ...request.items] }, KEY_EDIT)
    expect((db.pendings[0]!.proposal as { items: Row[] }).items[0]).toEqual(before)
    expect(edited.proposal).toMatchObject({ items: [
      { name: valid.food_name, nutrition_source: 'canonical_composite', resolution: 'resolved' },
      { name: pasta, kcal: 260 }, { name: compound, nutrition_source: 'canonical_composite', resolution: 'resolved' },
    ] })
  })

  it('explains a complete mixture estimate in English while retaining its calculated nutrition', async () => {
    const windows = catalog(); recognizeParts(windows)
    const db = stagingDay({ windows, localDate: date })
    const response = await proposeRegistration(db.client as never, { ...AUTH, patient: { ...AUTH.patient, locale: 'en-US' } } as never, request, KEY_PROPOSE)
    expect(response.proposal).toMatchObject({ items: [{ name: pasta }, { name: compound, kcal: 210, resolution: 'resolved' }] })
    expect(response.proposal.kind === 'meal' && response.proposal.warnings).toContainEqual(expect.stringContaining('The ingredient proportions are approximate and can be edited.'))
  })

  it('accepts explicitly separated ingredients then records and deduplicates the reviewed meal', async () => {
    const windows = catalog(); const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, request, KEY_PROPOSE)
    recognizeParts(windows)
    const edited = await editRegistration(db.client as never, AUTH as never, initial.id, {
      ...request, items: [request.items[0]!,
        { food_name: 'carne desfiada', quantity_g: 130, quantity_basis: 'stated' },
        { food_name: 'molho', quantity_g: 30, quantity_basis: 'stated' },
        { food_name: 'milho', quantity_g: 20, quantity_basis: 'stated' },
      ],
    }, KEY_EDIT)
    expect(edited.proposal).toMatchObject({ items: [
      { name: pasta, quantity_g: 200, kcal: 260 },
      { name: 'carne desfiada', quantity_g: 130, kcal: 260, resolution: 'resolved' },
      { name: 'molho', quantity_g: 30, kcal: 15, resolution: 'resolved' },
      { name: 'milho', quantity_g: 20, kcal: 20, resolution: 'resolved' },
    ] })
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    expect(db.meals).toHaveLength(4)
    expect(db.snapshot.calories_consumed).toBe(555)
  })

  it('allows an integral recipe match without inferring ingredient weights', async () => {
    const windows = catalog(); const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, request, KEY_PROPOSE)
    windows[compound] = [food(90005, compound, 'Synthetic whole recipe', 1, 150, 15, 10, 5, 0)]
    const edited = await editRegistration(db.client as never, AUTH as never, initial.id, request, KEY_EDIT)
    expect(edited.proposal).toMatchObject({ items: [{ name: pasta, kcal: 260 }, { name: compound, quantity_g: 180, kcal: 270, nutrition_source: 'canonical_exact', resolution: 'resolved' }] })
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    expect(db.meals).toHaveLength(2)
  })

  it('preserves the established composite calculation for a normal new POST and PATCH', async () => {
    const windows = catalog(); recognizeParts(windows)
    const db = stagingDay({ windows, localDate: date })
    const initial = await proposeRegistration(db.client as never, AUTH as never, request, KEY_PROPOSE)
    const edited = await editRegistration(db.client as never, AUTH as never, initial.id, request, KEY_EDIT)
    for (const response of [initial, edited]) {
      expect(response.proposal).toMatchObject({ items: [{ name: pasta }, { name: compound, nutrition_source: 'canonical_composite', resolution: 'resolved' }] })
    }
    await confirmRegistration(db.client as never, AUTH as never, initial.id)
    expect(db.meals).toHaveLength(2)
  })
})
