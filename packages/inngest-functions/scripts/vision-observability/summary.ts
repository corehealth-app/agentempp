/**
 * Métricas da seção 6 por foto (image_sha256 + legenda): rótulo, gramas,
 * referência do catálogo, kcal final, provedor/modelo e correções do usuário.
 * Aplica a regra de leitura: rótulo > gramas > catálogo > infraestrutura.
 */

import { visionFoodIdentity } from '@mpp/agent'

type Line = Record<string, unknown>

function stats(values: number[]) {
  if (values.length === 0) return null
  const mean = values.reduce((a, b) => a + b, 0) / values.length
  const sd = Math.sqrt(values.reduce((a, b) => a + (b - mean) ** 2, 0) / values.length)
  return {
    n: values.length,
    mean: round(mean),
    sd: round(sd),
    cv: mean === 0 ? null : round(sd / mean),
    min: round(Math.min(...values)),
    max: round(Math.max(...values)),
    range: round(Math.max(...values) - Math.min(...values)),
  }
}

function round(value: number) {
  return Math.round(value * 1000) / 1000
}

function distribution(values: (string | null | undefined)[]) {
  const counts: Record<string, number> = {}
  for (const v of values) counts[v ?? '∅'] = (counts[v ?? '∅'] ?? 0) + 1
  return counts
}

/** Rótulos como o app os identifica: sem o prefixo de contagem ("2x"). */
function labelsOf(line: Line, raw = false): string {
  const items = (line.items as { label: string | null }[] | undefined) ?? []
  return items
    .map((i) =>
      (raw ? (i.label ?? '') : visionFoodIdentity(i.label ?? '').name).toLowerCase().trim(),
    )
    .sort()
    .join(' + ')
}

function portionScopeOf(line: Line): string {
  const raw = line.vision_raw_json as
    | { choices?: { message?: { content?: string } }[] }
    | null
    | undefined
  const content = raw?.choices?.[0]?.message?.content
  if (typeof content !== 'string') return 'sem_resposta'
  try {
    const parsed = JSON.parse(content.replace(/^\s*```(?:json)?|```\s*$/g, '')) as {
      personal_portion_scope?: unknown
    }
    return typeof parsed.personal_portion_scope === 'string'
      ? parsed.personal_portion_scope
      : 'ausente'
  } catch {
    return 'nao_json'
  }
}

function resolutionOf(line: Line): Line | null {
  const outcomes = (line.outcomes as Line[] | undefined) ?? []
  return (
    outcomes.find((o) => o.kind === 'resolution' && Array.isArray(o.items) && o.items.length) ??
    null
  )
}

export function summarizeReadings(lines: Line[]) {
  const groups = new Map<string, Line[]>()
  for (const line of lines) {
    const key = `${line.image_sha256}|${line.caption_hash ?? 'sem_legenda'}`
    groups.set(key, [...(groups.get(key) ?? []), line])
  }
  return [...groups.entries()].map(([key, group]) => {
    const [sha, caption] = key.split('|')
    const labels = group.map((l) => labelsOf(l))
    const labelDist = distribution(labels)
    const top = Math.max(...Object.values(labelDist))
    const grams = group.map((l) =>
      ((l.items as { grams_estimated: number | null }[]) ?? []).reduce(
        (sum, i) => sum + (i.grams_estimated ?? 0),
        0,
      ),
    )
    const resolutions = group.map(resolutionOf)
    const refs = resolutions.map((r) =>
      r
        ? ((r.items as { chosen_ref?: string | null; chosen_food_id?: number | null }[]) ?? [])
            .map((i) => i.chosen_ref ?? String(i.chosen_food_id ?? '∅'))
            .sort()
            .join(' + ')
        : null,
    )
    const kcal100 = resolutions.flatMap((r) =>
      r
        ? ((r.items as { kcal_per_100g?: number | null }[]) ?? [])
            .map((i) => i.kcal_per_100g)
            .filter((v): v is number => typeof v === 'number')
        : [],
    )
    const kcal = resolutions
      .map((r) => (r?.kcal_saved as number | null | undefined) ?? null)
      .filter((v): v is number => typeof v === 'number')
    const finalKcal = group
      .map((l) => (l.final_kcal as number | null | undefined) ?? null)
      .filter((v): v is number => typeof v === 'number')
    const models = distribution(group.map((l) => l.model_effective as string | null))
    const providers = distribution(group.map((l) => l.provider_upstream as string | null))
    const portionExpected = resolutions.filter((r) => r?.portion_question_expected === true).length
    const edits = group.filter((l) => l.user_edited_grams || l.user_changed_item || l.user_deleted)
    const refDist = distribution(refs)
    const labelVaries = Object.keys(labelDist).length > 1
    const gramsVary = (stats(grams)?.range ?? 0) > 0
    const refVaries = Object.keys(refDist).filter((k) => k !== '∅').length > 1
    const infraVaries = Object.keys(models).length > 1 || Object.keys(providers).length > 1
    const diagnosis = labelVaries
      ? 'rotulo'
      : gramsVary
        ? 'gramas'
        : refVaries
          ? 'catalogo'
          : infraVaries
            ? 'infraestrutura'
            : 'estavel'
    return {
      image_sha256: sha,
      caption: caption === 'sem_legenda' ? null : caption,
      photo_file: (group[0]?.versions as { photo_file?: string } | undefined)?.photo_file ?? null,
      readings: group.length,
      label: {
        agreement_pct: round((top / group.length) * 100),
        distinct: Object.keys(labelDist).length,
        distribution: labelDist,
        raw_distribution: distribution(group.map((l) => labelsOf(l, true))),
      },
      personal_portion_scope: distribution(group.map(portionScopeOf)),
      grams_total: stats(grams),
      catalogue: {
        distinct_refs: Object.keys(refDist).length,
        distribution: refDist,
        kcal_per_100g: stats(kcal100),
      },
      kcal_resolved: stats(kcal),
      kcal_final: stats(finalKcal),
      portion_question_expected: {
        readings: portionExpected,
        rate: round(portionExpected / group.length),
      },
      model_effective: models,
      provider_upstream: providers,
      errors: distribution(group.map((l) => l.error_category as string | null)),
      user_corrections: {
        readings_with_edit: edits.length,
        edit_rate: round(edits.length / group.length),
      },
      diagnosis,
    }
  })
}
