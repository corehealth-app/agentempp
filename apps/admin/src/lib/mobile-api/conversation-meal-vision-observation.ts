import { calcMealMacros, type MealCalcResult } from '@mpp/agent'
import {
  type CatalogueLookupObservation,
  observeCatalogueLookups,
} from '@mpp/agent/catalogue-observation'
import type { ServiceClient } from '@mpp/db'
import {
  flushVisionObservabilityWrites,
  scheduleVisionObservabilityWrite,
  visionObservabilityEnabled,
  visionObservabilityVersions,
  visionUserHash,
} from '@mpp/providers'
import { after } from 'next/server'
import {
  type ConversationMealRegistrationDependencies,
  type ConversationMealRegistrationResult,
  registerPersistedConversationMeal,
} from './conversation-meal-registration-service'

/**
 * Observabilidade da resolução no catálogo para comandos de foto
 * (vision_reading.v1, evento `resolution`).
 *
 * Só envolve a dependência `calculate` já prevista pelo serviço de registro:
 * a mesma função é chamada com os mesmos argumentos e o mesmo resultado é
 * devolvido. A gravação é agendada em segundo plano e nunca muda a resposta.
 */

type CalculateArgs = Parameters<typeof calcMealMacros>

interface ObservedCalculation {
  inputs: CalculateArgs[1]
  result: MealCalcResult
  lookups: CatalogueLookupObservation[]
}

function mediaAssetIdOf(result: ConversationMealRegistrationResult): string | null {
  const source = (result.command.command as { source?: { media_asset_id?: unknown } }).source
  return typeof source?.media_asset_id === 'string' ? source.media_asset_id : null
}

function normalizeName(value: string): string {
  return value.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s+/g, ' ').trim()
}

/** Projeção por item: rótulo, gramas, candidatos, referência e regra aplicada. */
export function projectObservedCalculation(observed: ObservedCalculation) {
  const lookupsByQuery = new Map<string, CatalogueLookupObservation[]>()
  for (const lookup of observed.lookups) {
    const key = normalizeName(lookup.query)
    lookupsByQuery.set(key, [...(lookupsByQuery.get(key) ?? []), lookup])
  }
  return observed.result.items.map((item, index) => {
    const inputIndexes = observed.result.input_indexes?.[index] ?? [index]
    const input = observed.inputs[inputIndexes[0] ?? index] as
      | { food_name?: unknown; quantity_g?: unknown }
      | undefined
    const label = typeof input?.food_name === 'string' ? input.food_name : item.food_name
    const lookups =
      lookupsByQuery.get(normalizeName(item.food_name)) ??
      lookupsByQuery.get(normalizeName(label)) ??
      []
    const lookup = lookups.find((l) => l.chosen_id === item.matched_taco_id) ?? lookups[0] ?? null
    const kcalPer100 =
      lookup?.chosen_id === item.matched_taco_id && lookup?.chosen_kcal_per_100g != null
        ? lookup.chosen_kcal_per_100g
        : item.quantity_g > 0
          ? Math.round((item.kcal / item.quantity_g) * 100 * 100) / 100
          : null
    return {
      label,
      grams: typeof input?.quantity_g === 'number' ? input.quantity_g : null,
      grams_resolved: item.quantity_g,
      candidates: lookup?.candidates ?? [],
      chosen_ref: null as string | null,
      chosen_food_id: item.matched_taco_id,
      chosen_name: item.matched_taco_name,
      kcal_per_100g: kcalPer100,
      kcal_computed: item.kcal,
      similarity: item.similarity,
      rule_applied: item.source,
      preparation_options: item.preparation_options ?? null,
      input_indexes: inputIndexes,
    }
  })
}

function portionQuestionAsked(result: ConversationMealRegistrationResult): boolean {
  return (
    result.status === 'not_recorded' &&
    /portion|quantity|quantidade|porcao|clarification|preparation/u.test(result.reason)
  )
}

export async function registerPersistedConversationMealObserved(
  db: ServiceClient,
  originalAuth: Parameters<typeof registerPersistedConversationMeal>[1],
  idempotencyKey: string | null,
  raw: unknown,
  dependencies: ConversationMealRegistrationDependencies,
  env: Readonly<Record<string, string | undefined>> = process.env,
): Promise<ConversationMealRegistrationResult> {
  if (!visionObservabilityEnabled(env))
    return registerPersistedConversationMeal(db, originalAuth, idempotencyKey, raw, dependencies)
  const calculations: ObservedCalculation[] = []
  const calculate = dependencies.calculate?.bind(dependencies) ?? calcMealMacros
  // Mesmo objeto de dependências (protótipo), só com `calculate` observado.
  const observedDependencies: ConversationMealRegistrationDependencies = Object.assign(
    Object.create(dependencies) as ConversationMealRegistrationDependencies,
    {
      calculate: (async (...args: CalculateArgs) => {
        const { result, lookups } = await observeCatalogueLookups(() => calculate(...args))
        try {
          calculations.push({
            inputs: structuredClone(args[1]),
            result: structuredClone(result),
            lookups,
          })
        } catch {
          // Observabilidade nunca altera o cálculo.
        }
        return result
      }) as typeof calcMealMacros,
    },
  )
  const result = await registerPersistedConversationMeal(
    db,
    originalAuth,
    idempotencyKey,
    raw,
    observedDependencies,
  )
  try {
    const attachmentId = mediaAssetIdOf(result)
    const observed = calculations.at(-1)
    if (attachmentId) {
      const saved = result.status === 'saved' ? result.receipt : null
      const row = {
        attachment_id: attachmentId,
        command_id: result.command.commandId,
        registration_id: saved?.registration_id ?? null,
        user_hash: visionUserHash(
          result.command.ownerId,
          env.VISION_OBSERVABILITY_USER_SALT ?? 'performe-vision',
        ),
        channel: 'app' as const,
        kind: 'resolution' as const,
        items: observed ? projectObservedCalculation(observed) : [],
        kcal_saved: saved && observed ? observed.result.totals.kcal : null,
        portion_question_asked: portionQuestionAsked(result),
        status: result.status,
        reason: result.status === 'not_recorded' ? result.reason : null,
        catalog_version: env.VISION_OBSERVABILITY_CATALOG_VERSION ?? null,
        versions: visionObservabilityVersions(env, {
          bff_sha: env.VERCEL_GIT_COMMIT_SHA ?? null,
          log_ids: saved?.log_ids ?? [],
          replay: calculations.length === 0,
        }),
      }
      scheduleVisionObservabilityWrite('vision_reading_outcomes', async () => {
        const { error } = await (
          db as unknown as {
            from(table: string): {
              insert(row: unknown): PromiseLike<{ error: { code?: string } | null }>
            }
          }
        )
          .from('vision_reading_outcomes')
          .insert(row)
        if (error) throw new Error(`insert_failed:${error.code ?? 'unknown'}`)
      })
      try {
        // Termina depois que a resposta já foi enviada ao app.
        after(() => flushVisionObservabilityWrites())
      } catch {
        // Fora de uma requisição (testes, scripts): a gravação segue sem espera.
      }
    }
  } catch {
    // Observabilidade nunca altera a resposta do registro.
  }
  return result
}
