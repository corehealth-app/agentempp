/**
 * Resolução no catálogo de uma leitura da bateria, seguindo o mapeamento do
 * app (`draftFromVisionItems`, o mesmo do BFF): o prefixo "Nx" sai do nome e
 * as gramas continuam as totais da visão; quantidade 0 vira `missing_quantity`
 * e confiança abaixo do limiar (`vision.meal.confidence_threshold`) vira
 * `low_confidence`. Nos dois casos o app não grava direto: o item vai para
 * revisão/pergunta. A bateria ainda calcula as kcal desses itens (quando há
 * gramas) para medir o catálogo, mas marca `portion_question_expected`.
 *
 * Diferença conhecida: o intérprete do BFF pode ainda pedir confirmação por
 * outros motivos (nome sem qualificação, grupo ambíguo); isso não é simulado.
 */
import { calcMealMacros, draftFromVisionItems } from '@mpp/agent'
import { observeCatalogueLookups } from '@mpp/agent/catalogue-observation'
import type { SupabaseClient } from '@supabase/supabase-js'

type Row = Record<string, unknown>

interface NormalizedItem {
  label: string | null
  grams_estimated: number | null
  label_confidence: number | null
}

export async function loadConfidenceThreshold(client: SupabaseClient): Promise<number> {
  const { data } = await client
    .from('global_config')
    .select('value')
    .eq('key', 'vision.meal.confidence_threshold')
    .maybeSingle()
  const n = Number(data?.value)
  return Number.isFinite(n) && n > 0 && n <= 1 ? n : 0.6
}

export async function resolveReading(
  client: SupabaseClient,
  calcClient: SupabaseClient,
  row: Row,
  threshold: number,
  qaUser: string,
): Promise<Row | null> {
  const normalized = (row.items as NormalizedItem[] | undefined) ?? []
  const drafts = draftFromVisionItems(
    normalized.map((i) => ({
      name: i.label,
      quantity_g_estimate: i.grams_estimated,
      confidence: i.label_confidence,
    })),
    threshold,
  )
  if (drafts.length === 0) return null
  const reasons = drafts.map((d) => d.review_reason)
  const portionQuestion = reasons.some((r) => r === 'missing_quantity' || r === 'low_confidence')
  const base = {
    reading_id: row.reading_id,
    attachment_id: row.attachment_id,
    channel: 'qa',
    kind: 'resolution',
    portion_question_asked: null,
    portion_question_expected: portionQuestion,
    confidence_threshold: threshold,
    catalog_version: row.catalog_version ?? null,
    versions: row.versions,
  }
  const priced = drafts.filter((d) => d.quantity_g !== null && d.quantity_g > 0)
  const inputs = priced.map((d) => ({ food_name: d.name, quantity_g: d.quantity_g as number }))
  const reviewOnly = drafts
    .filter((d) => !priced.includes(d))
    .map((d) => ({
      label: d.name,
      count: d.count,
      grams: null,
      review_reason: d.review_reason,
      confidence: d.confidence,
      chosen_food_id: null,
      chosen_ref: null,
      kcal_computed: null,
      rule_applied: 'not_priced_missing_quantity',
      candidates: [],
    }))
  if (inputs.length === 0)
    return { ...base, status: 'needs_quantity', kcal_saved: null, items: reviewOnly }
  try {
    const { result: calc, lookups } = await observeCatalogueLookups(() =>
      calcMealMacros(calcClient as never, inputs, 'BR', qaUser, {
        consumptionPolicy: 'consumed-meal-v1',
      }),
    )
    const items: Row[] = calc.items.map((item, index) => {
      const at = calc.input_indexes?.[index]?.[0] ?? index
      const input = inputs[at]
      const draft = priced[at]
      const lookup =
        lookups.find(
          (l) =>
            l.chosen_id === item.matched_taco_id &&
            (l.query === item.food_name || l.query === input?.food_name),
        ) ??
        lookups.find((l) => l.query === item.food_name || l.query === input?.food_name) ??
        null
      return {
        label: input?.food_name ?? item.food_name,
        count: draft?.count ?? null,
        grams: input?.quantity_g ?? null,
        grams_resolved: item.quantity_g,
        review_reason: draft?.review_reason ?? null,
        confidence: draft?.confidence ?? null,
        candidates: lookup?.candidates ?? [],
        chosen_food_id: item.matched_taco_id,
        chosen_name: item.matched_taco_name,
        kcal_per_100g:
          lookup?.chosen_id === item.matched_taco_id && lookup
            ? lookup.chosen_kcal_per_100g
            : item.quantity_g > 0
              ? Math.round((item.kcal / item.quantity_g) * 10000) / 100
              : null,
        kcal_computed: item.kcal,
        similarity: item.similarity,
        rule_applied: item.source,
      }
    })
    const ids = items
      .map((i) => i.chosen_food_id)
      .filter((id): id is number => typeof id === 'number')
    if (ids.length) {
      const { data } = await client.from('food_db').select('id, source_ref').in('id', ids)
      const refs = new Map(
        (data ?? []).map((r: { id: number; source_ref: string }) => [r.id, r.source_ref]),
      )
      for (const item of items) item.chosen_ref = refs.get(item.chosen_food_id as number) ?? null
    }
    return {
      ...base,
      status: 'calculated',
      kcal_saved: calc.totals.kcal,
      items: [...items, ...reviewOnly],
    }
  } catch (error) {
    return {
      ...base,
      status: 'calculation_error',
      reason: error instanceof Error ? error.name : 'unknown',
      kcal_saved: null,
      items: reviewOnly,
    }
  }
}
