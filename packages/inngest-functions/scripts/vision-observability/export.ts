/**
 * Exporta vision_reading.v1 em JSON Lines (uma linha por leitura), já com a
 * resolução no catálogo, o fechamento e o que o usuário fez depois.
 *
 * Fontes (somente leitura, homologação):
 * - public.vision_readings / public.vision_reading_outcomes
 * - public.vision_observability_meal_effects(command_ids): recibo + edições
 * - public.meal_logs (log_ids do recibo) e public.food_db (source_ref)
 * - opcional: GET /api/v1/generation do OpenRouter para provedor e custo
 *
 * Uso:
 *   set -a; . ./apps/admin/.env.local; set +a
 *   pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
 *     scripts/vision-observability/export.ts --from 2026-12-08T00:00:00Z \
 *     --to 2026-12-10T00:00:00Z --out <pasta> [--channel qa] [--backfill-generations]
 */
import { mkdirSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { arg, flag, stagingClient } from './common.js'
import { summarizeReadings } from './summary.js'

type Row = Record<string, unknown>

async function pageAll(
  query: (from: number, to: number) => PromiseLike<{ data: Row[] | null; error: unknown }>,
): Promise<Row[]> {
  const rows: Row[] = []
  for (let from = 0; ; from += 500) {
    const { data, error } = await query(from, from + 499)
    if (error) throw new Error(`consulta falhou: ${JSON.stringify(error)}`)
    rows.push(...(data ?? []))
    if (!data || data.length < 500) return rows
  }
}

function chunk<T>(values: T[], size: number): T[][] {
  const out: T[][] = []
  for (let i = 0; i < values.length; i += size) out.push(values.slice(i, i + size))
  return out
}

interface EditItem {
  food_name?: string
  name?: string
  quantity_g?: number | string
  kcal?: number | string
}

function num(value: unknown): number | null {
  const n = typeof value === 'string' ? Number(value) : value
  return typeof n === 'number' && Number.isFinite(n) ? n : null
}

function nameOf(item: EditItem) {
  return (item.food_name ?? item.name ?? '').toLowerCase().trim()
}

/** Resume edições: gramas antes/depois, troca de item, exclusão. */
function summarizeEdits(edits: { before_items: EditItem[]; after_items: EditItem[] }[]) {
  const first = edits[0]
  const last = edits.at(-1)
  if (!first || !last)
    return { user_edited_grams: null, user_changed_item: false, user_deleted: false }
  const before = first.before_items ?? []
  const after = last.after_items ?? []
  const grams = (items: EditItem[]) => items.map((i) => num(i.quantity_g))
  const gramsChanged = JSON.stringify(grams(before)) !== JSON.stringify(grams(after))
  return {
    user_edited_grams: gramsChanged ? { before: grams(before), after: grams(after) } : null,
    user_changed_item:
      JSON.stringify(before.map(nameOf).sort()) !== JSON.stringify(after.map(nameOf).sort()) &&
      after.length > 0,
    user_deleted: after.length === 0,
  }
}

async function main() {
  const from = arg('from')
  const to = arg('to', new Date().toISOString())
  const channel = arg('channel')
  const out = resolve(arg('out', 'vision-readings-export') ?? '')
  if (!from) throw new Error('--from <ISO> é obrigatório')
  const client = stagingClient()

  const readings = await pageAll((a, b) => {
    let q = client
      .from('vision_readings')
      .select('*')
      .gte('created_at', from)
      .lt('created_at', to as string)
      .order('created_at')
      .range(a, b)
    if (channel) q = q.eq('channel', channel)
    return q as never
  })
  const attachmentIds = [
    ...new Set(readings.map((r) => r.attachment_id).filter(Boolean)),
  ] as string[]
  const readingIds = readings.map((r) => r.reading_id as string)
  const outcomes: Row[] = []
  for (const ids of chunk(attachmentIds, 200)) {
    const { data, error } = await client
      .from('vision_reading_outcomes')
      .select('*')
      .in('attachment_id', ids)
    if (error) throw new Error(`outcomes falhou: ${error.code}`)
    outcomes.push(...(data ?? []))
  }
  for (const ids of chunk(readingIds, 200)) {
    const { data, error } = await client
      .from('vision_reading_outcomes')
      .select('*')
      .in('reading_id', ids)
    if (error) throw new Error(`outcomes falhou: ${error.code}`)
    for (const o of data ?? [])
      if (!outcomes.some((x) => x.outcome_id === o.outcome_id)) outcomes.push(o)
  }

  // Recibo final e edições dos comandos de foto do app.
  const commandIds = [...new Set(outcomes.map((o) => o.command_id).filter(Boolean))] as string[]
  const effects = new Map<string, Row>()
  for (const ids of chunk(commandIds, 500)) {
    const { data, error } = await client.rpc('vision_observability_meal_effects', {
      p_command_ids: ids,
    })
    if (error) throw new Error(`efeitos falhou: ${error.code}`)
    for (const e of (data ?? []) as Row[]) effects.set(e.command_id as string, e)
  }
  const logIds = [...effects.values()].flatMap(
    (e) => ((e.receipt as { log_ids?: string[] } | null)?.log_ids ?? []) as string[],
  )
  const logs = new Map<string, Row>()
  for (const ids of chunk(logIds, 200)) {
    const { data, error } = await client.from('meal_logs').select('*').in('id', ids)
    if (error) throw new Error(`meal_logs falhou: ${error.code}`)
    for (const l of data ?? []) logs.set(l.id as string, l)
  }
  const foodIds = [
    ...new Set([...logs.values()].map((l) => l.food_db_id).filter(Boolean)),
  ] as number[]
  const refs = new Map<number, Row>()
  for (const ids of chunk(foodIds, 200)) {
    const { data } = await client
      .from('food_db')
      .select('id, source_ref, name_pt, kcal_per_100g')
      .in('id', ids)
    for (const f of data ?? []) refs.set(f.id as number, f)
  }

  const backfill = flag('backfill-generations') && process.env.OPENROUTER_API_KEY
  mkdirSync(join(out, 'prompts'), { recursive: true })
  const lines: Row[] = []
  for (const reading of readings) {
    const own = outcomes
      .filter(
        (o) =>
          o.reading_id === reading.reading_id ||
          (o.reading_id == null && o.attachment_id === reading.attachment_id),
      )
      .sort((a, b) => String(a.created_at).localeCompare(String(b.created_at)))
    const resolution =
      own.filter((o) => o.kind === 'resolution' && (o.items as unknown[]).length).at(-1) ?? null
    const commandId = (resolution?.command_id ?? reading.command_id ?? null) as string | null
    const effect = commandId ? effects.get(commandId) : undefined
    const receiptLogs = ((effect?.receipt as { log_ids?: string[] } | undefined)?.log_ids ?? [])
      .map((id) => logs.get(id))
      .filter((l): l is Row => !!l)
      .map((l) => {
        const ref = refs.get(l.food_db_id as number)
        return {
          log_id: l.id,
          food_name: l.food_name,
          quantity_g: num(l.quantity_g),
          kcal: num(l.kcal),
          source: l.source ?? null,
          food_db_id: l.food_db_id ?? null,
          source_ref: ref?.source_ref ?? null,
          reference_name: ref?.name_pt ?? null,
          kcal_per_100g: num(ref?.kcal_per_100g),
          active: l.deleted_at == null && l.is_active !== false,
        }
      })
    const edits = ((effect?.edits as never[]) ?? []) as {
      before_items: EditItem[]
      after_items: EditItem[]
    }[]
    const editSummary = summarizeEdits(edits)
    if (backfill) {
      for (const call of (reading.calls as Row[]) ?? []) {
        if (!call.generation_id) continue
        try {
          const res = await fetch(
            `https://openrouter.ai/api/v1/generation?id=${encodeURIComponent(call.generation_id as string)}`,
            { headers: { Authorization: `Bearer ${process.env.OPENROUTER_API_KEY}` } },
          )
          if (res.ok) {
            const { data } = (await res.json()) as { data?: Row }
            call.generation_lookup = {
              provider_name: data?.provider_name ?? null,
              model: data?.model ?? null,
              total_cost: data?.total_cost ?? null,
              latency: data?.latency ?? null,
              generation_time: data?.generation_time ?? null,
            }
          }
        } catch {
          // Opcional: o banco continua sendo a fonte da verdade.
        }
      }
    }
    for (const call of (reading.calls as Row[]) ?? []) {
      const req = call.request as
        | { system_prompt?: string; system_prompt_sha256?: string }
        | undefined
      if (req?.system_prompt && req.system_prompt_sha256)
        writeFileSync(join(out, 'prompts', `${req.system_prompt_sha256}.txt`), req.system_prompt)
    }
    const activeLogs = receiptLogs.filter((l) => l.active)
    lines.push({
      ...reading,
      command_id: commandId,
      registration_id:
        reading.registration_id ??
        resolution?.registration_id ??
        (effect?.receipt as { registration_id?: string } | undefined)?.registration_id ??
        null,
      outcomes: own,
      kcal_saved: resolution?.kcal_saved ?? null,
      portion_question_asked: own.some((o) => o.portion_question_asked === true),
      saved_items: receiptLogs,
      ...editSummary,
      edits,
      final_kcal: effect
        ? activeLogs.reduce((sum, l) => sum + (l.kcal ?? 0), 0) ||
          (editSummary.user_deleted ? 0 : null)
        : null,
    })
  }

  writeFileSync(
    join(out, 'vision_readings.jsonl'),
    lines.map((l) => JSON.stringify(l)).join('\n') + (lines.length ? '\n' : ''),
  )
  writeFileSync(join(out, 'summary.json'), `${JSON.stringify(summarizeReadings(lines), null, 2)}\n`)
  writeFileSync(
    join(out, 'versions.json'),
    `${JSON.stringify(
      {
        exported_at: new Date().toISOString(),
        from,
        to,
        channel: channel ?? null,
        versions: [...new Set(readings.map((r) => JSON.stringify(r.versions)))].map((v) =>
          JSON.parse(v),
        ),
        prompt_versions: [...new Set(readings.map((r) => r.prompt_version))],
        catalog_versions: [...new Set(readings.map((r) => r.catalog_version))],
      },
      null,
      2,
    )}\n`,
  )
  console.log(`Exportadas ${lines.length} leituras para ${out}`)
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
})
