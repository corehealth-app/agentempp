import { AsyncLocalStorage } from 'node:async_hooks'

/**
 * Observabilidade da resolução no catálogo (vision_reading.v1).
 *
 * Fora de `observeCatalogueLookups` não há coletor e `recordCatalogueLookup`
 * não faz nada. Dentro, só copia o que a busca já calculou; não altera a
 * escolha, a ordem nem os valores devolvidos.
 */

export interface CatalogueCandidateObservation {
  id: number | null
  name: string | null
  category: string | null
  country: string | null
  score: number | null
  kcal_per_100g: number | null
}

export interface CatalogueLookupObservation {
  query: string
  country: string
  prefer_consumed_wording: boolean
  raw_count: number
  /** Top 5 depois dos filtros e do desempate determinístico. */
  candidates: CatalogueCandidateObservation[]
  chosen_id: number | null
  chosen_name: string | null
  chosen_kcal_per_100g: number | null
}

const storage = new AsyncLocalStorage<CatalogueLookupObservation[]>()

export function recordCatalogueLookup(observation: () => CatalogueLookupObservation): void {
  const sink = storage.getStore()
  if (!sink) return
  try {
    sink.push(observation())
  } catch {
    // Observabilidade nunca altera nem interrompe o cálculo.
  }
}

export async function observeCatalogueLookups<T>(
  run: () => Promise<T>,
): Promise<{ result: T; lookups: CatalogueLookupObservation[] }> {
  const lookups: CatalogueLookupObservation[] = []
  const result = await storage.run(lookups, run)
  return { result, lookups }
}
