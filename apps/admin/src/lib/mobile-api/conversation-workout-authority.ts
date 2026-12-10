/** Dormant executable authority foundation. No provider, formula, database or
 * legacy intent/writer is reachable; unsupported discourse requires a reply. */
import { isDeepStrictEqual } from 'node:util'
import {
  type CapturedConversationWorkoutSource,
  parseConversationWorkoutSource,
  workoutDigest,
  workoutSnapshot,
} from './conversation-workout-contracts'

const normalize = (s: string) =>
  s
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase()
    .replace(/\s+/gu, ' ')
    .trim()
type Intensity = 'leve' | 'moderada' | 'alta'
/** Decisão do Eduardo, 10/12/2026: treino sem intensidade conta como moderada
 * (paridade com o WhatsApp). Só para o gasto; a intensidade gravada fica nula. */
export const DEFAULT_WORKOUT_INTENSITY: Intensity = 'moderada'
interface Activity {
  workout_type: string
  duration_min: number
  intensity: Intensity | null
}
function pinned(source: CapturedConversationWorkoutSource) {
  const parsed = parseConversationWorkoutSource(source.command, {
    source_hash: source.sourceHash,
    context: source.context,
  })
  if (!isDeepStrictEqual(source, parsed)) throw new Error('Changed workout source ports')
  return parsed
}
function binding(source: CapturedConversationWorkoutSource) {
  return {
    owner_id: source.command.ownerId,
    command_id: source.command.commandId,
    input_hash: source.command.inputHash,
    source_hash: source.sourceHash,
    epoch: source.epoch,
  }
}
function question(source: CapturedConversationWorkoutSource, field: 'duration_min' | 'activity') {
  return workoutSnapshot({
    ...binding(source),
    status: 'needs_reply' as const,
    question: {
      key: workoutDigest({ source_hash: source.sourceHash, field }),
      field,
      text:
        field === 'duration_min'
          ? 'Quantos minutos durou essa atividade?'
          : 'Qual atividade você realizou e por quantos minutos?',
    },
  })
}
const forbidden =
  /\?|\b(?:nao|nunca|amanha|ontem|sempre|costumo|faco|fazia|farei|faria|vou|iria|se|sonh\w*|pai|mae|ele|ela|voce|voces|todos|toda|todo|semanalmente|diariamente)\b/u
const durationPattern =
  '(?:\\d{1,4}\\s*(?:minutos?|min)|\\d{1,2}(?:[.,]\\d{1,2})?\\s*(?:horas?|h)(?:\\s*(?:e\\s+)?\\d{1,2}\\s*(?:minutos?|min)?)?|meia hora)'
const durationOnly = new RegExp(`^${durationPattern}$`, 'u')
function durationMinutes(text: string): number | null {
  if (text === 'meia hora') return 30
  const minutes = /^(\d{1,4})\s*(?:minutos?|min)$/u.exec(text)
  if (minutes) return Number(minutes[1])
  const hours =
    /^(\d{1,2})(?:[.,](\d{1,2}))?\s*(?:horas?|h)(?:\s*(?:e\s+)?(\d{1,2})\s*(?:minutos?|min)?)?$/u.exec(
      text,
    )
  if (!hours) return null
  const fraction = hours[2] ?? '',
    scale = 10 ** fraction.length,
    extra = Number(hours[3] ?? 0),
    total = ((Number(hours[1]) * scale + Number(fraction)) * 60) / scale + extra
  return extra < 60 && Number.isInteger(total) ? total : null
}
interface PerformedClause {
  name: string
  duration: number | null
  intensity: Intensity | null
  intensityLabel: string | null
}
const intensitySuffix = /(?: em ritmo| com intensidade)? (leve|moderad[oa]|alt[oa])$/u
const sameDayTimeSuffix =
  / (?:no (?:inicio|meio|fim) d[ao] (?:manha|tarde|noite|dia)|as (?:[1-9]|1[0-2]) da (?:manha|tarde|noite))$/u
function intensityForLabel(label: string | null): Intensity | null {
  if (label === null) return null
  if (label === 'leve') return 'leve'
  return label.startsWith('moderad') ? 'moderada' : 'alta'
}
/** Closed complete clauses only. These aliases identify an activity, never a
 * rate, intensity, weight or calorie default. The captured catalogue must still
 * resolve the name uniquely. All other discourse stays unresolved. */
function performedClause(original: string): PerformedClause | null {
  let text = original.replace(/[.!]$/u, '').trim()
  if (text.startsWith('hoje ')) text = text.slice(5)
  if (text.endsWith(' hoje')) text = text.slice(0, -5)
  const explicit = intensitySuffix.exec(text),
    label = explicit?.[1] ?? null,
    intensity = intensityForLabel(label)
  if (explicit) text = text.slice(0, explicit.index)
  const natural = /^(?:eu )?(caminhei|corri|pedalei|nadei)(?:\s+|(?=\d)|$)(.*)$/u.exec(text)
  if (natural) {
    const names: Record<string, string> = {
      caminhei: 'caminhada',
      corri: 'corrida',
      pedalei: 'bicicleta',
      nadei: 'natacao',
    }
    const tail = (natural[2] ?? '').replace(/^(?:por|durante) /u, ''),
      name = names[natural[1] ?? '']
    if (!name || (tail !== '' && !durationOnly.test(tail))) return null
    return {
      name,
      duration: tail === '' ? null : durationMinutes(tail),
      intensity,
      intensityLabel: label,
    }
  }
  const literal = /^(?:eu )?(?:fiz|realizei|pratiquei|treinei) (.+)$/u.exec(text)
  if (!literal?.[1]) return null
  const prefix = new RegExp(`^(${durationPattern}) de ([\\p{L} _-]+)$`, 'u').exec(literal[1]),
    suffix = new RegExp(`^([\\p{L} _-]+?) (?:por |durante |de )?(${durationPattern})$`, 'u').exec(
      literal[1],
    ),
    name = (prefix?.[2] ?? suffix?.[1] ?? literal[1]).replace(/^(?:um|uma) /u, ''),
    duration = prefix?.[1] ?? suffix?.[2],
    embedded = intensitySuffix.exec(name),
    resolvedLabel = label ?? embedded?.[1] ?? null
  if (!/^[\p{L} _-]+$/u.test(name)) return null
  // A duration after the activity must not turn its intensity adjective into
  // a different catalogue identity. Repeated/conflicting labels stay unresolved.
  if (embedded && label !== null) return null
  return {
    name: embedded ? name.slice(0, embedded.index) : name,
    duration: duration === undefined ? null : durationMinutes(duration),
    intensity: intensityForLabel(resolvedLabel),
    intensityLabel: resolvedLabel,
  }
}

/** W10: the TypeScript twin of private.conversation_workout_activities_v3
 * (migration 20261210000000). Both must give the same list or the same
 * question; the golden phrases are tested on both sides. */
type CatalogueRow = { slug: string; display_name: string }
type ActivitiesResult =
  | { status: 'ready'; activities: Activity[] }
  | { status: 'question'; field: 'activity' | 'duration_min' }
const word = '(?![\\p{L}\\d_])'
const activityVerb = '(?:caminhei|corri|pedalei|nadei|fiz|realizei|pratiquei|treinei)'
const FAMILIES: Record<string, string> = {}
for (const [family, slugs] of Object.entries({
  generico: ['cardio', 'aerobico'],
  forca: [
    'musculacao',
    'peito',
    'peito_triceps',
    'biceps_triceps',
    'costas',
    'costas_biceps',
    'ombros',
    'ombro_trapezio',
    'pernas',
    'perna_completa',
    'gluteos',
    'abdomen',
    'abdominal',
    'full_body',
    'treino_a',
    'treino_b',
    'treino_c',
    'calistenia',
    'funcional',
    'crossfit',
    'crossfit_wod',
    'hiit',
    'handstand',
  ],
  bicicleta: ['bicicleta', 'spinning'],
  a_pe: ['caminhada', 'caminhada_rapida', 'corrida', 'corrida_leve', 'corrida_intensa', 'esteira'],
  luta: ['luta', 'boxe', 'bjj', 'jiu_jitsu', 'muay_thai'],
  pilates: ['pilates', 'pilates_solo'],
  alongamento: ['alongamento', 'flex', 'mobility'],
}))
  for (const slug of slugs) FAMILIES[slug] = family
export function performedActivitiesV3(
  normalized: string,
  catalogue: readonly CatalogueRow[],
): ActivitiesResult {
  const ask = (field: 'activity' | 'duration_min' = 'activity'): ActivitiesResult => ({
    status: 'question',
    field,
  })
  const dur = durationPattern
  let body = normalized.replace(/[.!]$/u, '').trim()
  if (body.startsWith('hoje ')) body = body.slice(5)
  if (body.endsWith(' hoje')) body = body.slice(0, -5)
  body = body.replace(/^eu /u, '')
  body = body
    .replace(
      new RegExp(`(${dur}) +(?:andando|passeando) +de +(?:bicicleta|bike)${word}`, 'gu'),
      '$1 de bicicleta',
    )
    .replace(new RegExp(`(${dur}) +pedalando${word}`, 'gu'), '$1 de bicicleta')
    .replace(new RegExp(`(${dur}) +(?:caminhando|andando)${word}`, 'gu'), '$1 de caminhada')
    .replace(new RegExp(`(${dur}) +correndo${word}`, 'gu'), '$1 de corrida')
    .replace(new RegExp(`(${dur}) +nadando${word}`, 'gu'), '$1 de natacao')
    .replace(new RegExp(`(?<![\\p{L}\\d_])bike${word}`, 'gu'), 'bicicleta')
  if (body.includes('~')) return ask()
  body = body.replace(
    /(\d{1,2}(?:[.,]\d{1,2})? *(?:horas?|h)) e (\d{1,2} *(?:minutos?|min))/gu,
    '$1 ~ $2',
  )
  const starts = new RegExp(`^(?:${dur}|${activityVerb})(?: |$)`, 'u'),
    startsAfterE = new RegExp(`^(?:e +)?(?:${dur}|${activityVerb})(?: |$)`, 'u'),
    endsInDuration = new RegExp(`${dur}$`, 'u'),
    verbed = new RegExp(`^${activityVerb}(?: |$)`, 'u').test(body),
    pieces: string[] = []
  let current = ''
  for (const token of body.split(/(?=, )|(?=,(?![ 0-9]))|(?= e )/u)) {
    const split =
      current !== '' &&
      ((token.startsWith(', ') && startsAfterE.test(token.slice(2))) ||
        (/^,(?! )/u.test(token) && starts.test(token.slice(1))) ||
        (token.startsWith(' e ') &&
          (starts.test(token.slice(3)) || endsInDuration.test(current))) ||
        (token.startsWith(', ') && endsInDuration.test(current)))
    if (split) {
      pieces.push(current.trim())
      current = token.replace(/^(?:, *(?:e +)?|,| e +)/u, '')
    } else current += token
  }
  pieces.push(current.trim())
  if (pieces.length > 4) return ask()
  const startsWithVerb = new RegExp(`^${activityVerb}(?: |$)`, 'u'),
    listItem = new RegExp(`^${dur} de `, 'u'),
    out: Activity[] = [],
    seen: string[] = []
  let total = 0
  for (const [i, raw] of pieces.entries()) {
    let piece = raw.replaceAll(' ~ ', ' e ')
    if (piece === '') return ask()
    if (i > 0 && verbed && !startsWithVerb.test(piece)) piece = `fiz ${piece}`
    else if (i === 0 && !verbed) {
      if (!listItem.test(piece) || pieces.length < 2) return ask()
      piece = `fiz ${piece}`
    } else if (i > 0 && !verbed) {
      if (!listItem.test(piece) && !startsWithVerb.test(piece)) return ask()
      if (!startsWithVerb.test(piece)) piece = `fiz ${piece}`
    }
    const clause = performedClause(piece)
    if (!clause) return ask()
    const name = clause.name,
      rows = catalogue.filter(
        (row) =>
          normalize(row.slug.replace(/_/gu, ' ')) === name || normalize(row.display_name) === name,
      )
    if (
      clause.intensityLabel &&
      catalogue.some((row) =>
        [clause.intensityLabel, clause.intensity].some(
          (label) =>
            normalize(row.slug.replace(/_/gu, ' ')) === `${name} ${label}` ||
            normalize(row.display_name) === `${name} ${label}`,
        ),
      )
    )
      return ask()
    const selected = rows[0]
    if (rows.length !== 1 || !selected || selected.slug === 'outro') return ask()
    const family = FAMILIES[selected.slug] ?? selected.slug
    if (seen.includes(family) || (family === 'generico' && pieces.length > 1)) return ask()
    seen.push(family)
    const minutes = clause.duration
    if (minutes === null) return ask('duration_min')
    total += minutes
    if (minutes < 1 || minutes > 1440 || total > 1440) return ask('duration_min')
    out.push({ workout_type: selected.slug, duration_min: minutes, intensity: clause.intensity })
  }
  return { status: 'ready', activities: out }
}

function activityPartReport(
  source: CapturedConversationWorkoutSource,
  part: { index: number; count: number },
) {
  const evidence: { unit: string; text: string }[] = []
  let list: Activity[] | null = null
  if (!source.sources.length) return question(source, 'activity')
  for (const unit of source.sources) {
    const text = normalize(unit.text)
    if (forbidden.test(text))
      return workoutSnapshot({
        ...binding(source),
        status: 'not_reported' as const,
        reason: 'non_performed_or_conflicting_source' as const,
      })
    const got = performedActivitiesV3(text, source.context.catalogue)
    if (got.status !== 'ready') return question(source, got.field)
    if (list && !isDeepStrictEqual(list, got.activities)) return question(source, 'activity')
    list = got.activities
    evidence.push({ unit: unit.unit, text: unit.text })
  }
  const activity = list?.[part.index]
  if (!list || list.length !== part.count || !activity) return question(source, 'activity')
  return workoutSnapshot({ ...binding(source), status: 'ready' as const, activity, evidence })
}

function spokenPerformedClause(original: string): PerformedClause | null {
  // Same-day context belongs in the evidence. The writer still dates the log
  // using admission and requires the entire remaining clause to match.
  const simplified = original
    .replace(/[.!]$/u, '')
    .replace(sameDayTimeSuffix, '')
    .replace(/ em intensidade (leve|moderad[oa]|alt[oa])$/u, ' com intensidade $1')
  return performedClause(simplified)
}
/** Every owned source unit must independently describe the same completed
 * activity. This is not permission to dispatch from an unsealed generic intake. */
export function resolveConversationWorkoutReport(original: CapturedConversationWorkoutSource) {
  return resolvePerformedReport(original, true)
}

/** A later grammar cannot turn a previously sealed question into a new write. */
export function resolveStoredConversationWorkoutReport(
  source: CapturedConversationWorkoutSource,
  archived: unknown,
) {
  const current = resolveConversationWorkoutReport(source)
  if (current.status !== 'ready') return current
  const original = resolvePerformedReport(source, false)
  return original.status !== 'ready' && isDeepStrictEqual(original, archived) ? original : current
}

function resolvePerformedReport(
  original: CapturedConversationWorkoutSource,
  allowSpokenPhrasing: boolean,
) {
  const source = pinned(original),
    evidence: { unit: string; text: string }[] = []
  // W10: a command made for one activity of a longer message proves only it.
  if ('activity' in source.command.command)
    return activityPartReport(source, source.command.command.activity)
  let activity: Activity | null = null,
    missingDuration = false
  if (!source.sources.length) return question(source, 'activity')
  for (const unit of source.sources) {
    const text = normalize(unit.text)
    if (forbidden.test(text))
      return workoutSnapshot({
        ...binding(source),
        status: 'not_reported' as const,
        reason: 'non_performed_or_conflicting_source' as const,
      })
    const catalogueRows = (name: string) =>
      source.context.catalogue.filter(
        (row) =>
          normalize(row.slug.replace(/_/gu, ' ')) === name || normalize(row.display_name) === name,
      )
    let clause = performedClause(text)
    if (allowSpokenPhrasing && (!clause || catalogueRows(clause.name).length === 0)) {
      clause = spokenPerformedClause(text) ?? clause
    }
    if (!clause) return question(source, 'activity')
    const name = clause.name,
      rows = catalogueRows(name)
    // A real catalogue label may contain an intensity word. Preserve ambiguity
    // instead of silently choosing a different slug/rate.
    if (
      clause.intensityLabel &&
      source.context.catalogue.some((row) =>
        [clause.intensityLabel, clause.intensity].some(
          (word) =>
            normalize(row.slug.replace(/_/gu, ' ')) === `${name} ${word}` ||
            normalize(row.display_name) === `${name} ${word}`,
        ),
      )
    )
      return question(source, 'activity')
    const selected = rows[0]
    if (rows.length !== 1 || !selected || selected.slug === 'outro')
      return question(source, 'activity')
    const duration = clause.duration
    if (duration === null) {
      missingDuration = true
      continue
    }
    if (duration < 1 || duration > 1440) return question(source, 'duration_min')
    const next: Activity = {
      workout_type: selected.slug,
      duration_min: duration,
      intensity: clause.intensity,
    }
    if (activity && !isDeepStrictEqual(next, activity)) return question(source, 'activity')
    activity = next
    evidence.push({ unit: unit.unit, text: unit.text })
  }
  if (missingDuration || !activity) return question(source, 'duration_min')
  return workoutSnapshot({ ...binding(source), status: 'ready' as const, activity, evidence })
}
export interface WorkoutEstimateRequest {
  readonly slug: string
  readonly duration_min: number
  readonly intensity: Intensity
  readonly weight_kg: number
  readonly source_hash: string
}
export interface ConversationWorkoutPreparationPorts {
  /** Must observe current Auth/admin/patient/epoch. This source is historical. */
  checkCurrentScope(scope: ReturnType<typeof binding>): Promise<boolean>
  /** Optional existing calc_workout_kcal result, with captured catalogue/current
   * body validated by its backend under the writer's lock. A report without an
   * intensity is estimated as 'moderada', like the WhatsApp agent
   * (docs/CALCULO-MPP.md §2d); the activity keeps intensity null. */
  estimate?(request: WorkoutEstimateRequest): Promise<number | null>
}
export async function prepareConversationWorkout(
  original: CapturedConversationWorkoutSource,
  ports: ConversationWorkoutPreparationPorts,
) {
  const source = pinned(original),
    check = ports.checkCurrentScope.bind(ports),
    estimate = ports.estimate?.bind(ports)
  const held = () =>
    workoutSnapshot({
      ...binding(source),
      status: 'held' as const,
      reason: 'scope_changed' as const,
    })
  let closed = false
  async function current() {
    if (closed) throw new Error('Closed workout scope')
    try {
      if ((await check(binding(source))) !== true || closed)
        throw new Error('Changed workout scope')
    } catch {
      closed = true
      throw new Error('Closed workout scope')
    }
  }
  try {
    await current()
    const decision = resolveConversationWorkoutReport(source)
    if (decision.status !== 'ready') {
      await current()
      return decision
    }
    const weight = source.clinical.body.weight_kg,
      intensity = decision.activity.intensity ?? DEFAULT_WORKOUT_INTENSITY
    let kcal: number | null = null
    if (estimate && weight !== null) {
      await current()
      try {
        const value = await estimate(
          workoutSnapshot({
            slug: decision.activity.workout_type,
            duration_min: decision.activity.duration_min,
            intensity,
            weight_kg: weight,
            source_hash: source.sourceHash,
          }),
        )
        if (value !== null && Number.isSafeInteger(value) && value >= 0 && value <= 10000)
          kcal = value
      } catch {
        /* Optional estimate cannot invent energy or repeat a writer. */
      }
      await current()
    }
    await current()
    return workoutSnapshot({
      ...decision,
      activity: { ...decision.activity, estimated_kcal: kcal },
      performed_at: source.admittedAt,
      local_date: source.localDate,
      time_zone: source.clinical.timezone,
      energy:
        kcal === null
          ? { status: 'unavailable' as const }
          : {
              status: 'available' as const,
              source: 'calc_workout_kcal' as const,
              weight_kg: weight,
            },
    })
  } catch {
    return held()
  }
}
