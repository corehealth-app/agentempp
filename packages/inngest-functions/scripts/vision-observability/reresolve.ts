/**
 * Refaz só a resolução no catálogo de um `vision_readings.jsonl` da bateria
 * (sem chamar o modelo de novo): útil quando o mapeamento muda e as leituras
 * já pagas devem ser reaproveitadas. Reescreve o JSONL e o summary.json.
 *
 * Uso:
 *   pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
 *     scripts/vision-observability/reresolve.ts --dir <pasta-saida-da-bateria>
 */
import { randomUUID } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { arg, readOnlyClient, stagingClient } from './common.js'
import { loadConfidenceThreshold, resolveReading } from './resolution.js'
import { summarizeReadings } from './summary.js'

async function main() {
  const dir = resolve(arg('dir') ?? '')
  const file = join(dir, 'vision_readings.jsonl')
  const lines = readFileSync(file, 'utf8')
    .split('\n')
    .filter(Boolean)
    .map((l) => JSON.parse(l) as Record<string, unknown>)
  const client = stagingClient()
  const calcClient = readOnlyClient(client)
  const threshold = await loadConfidenceThreshold(client)
  const qaUser = randomUUID()
  for (const [index, line] of lines.entries()) {
    const resolution = await resolveReading(client, calcClient, line, threshold, qaUser)
    line.outcomes = resolution ? [resolution] : []
    if ((index + 1) % 40 === 0) console.log(`${index + 1}/${lines.length}`)
  }
  writeFileSync(file, `${lines.map((l) => JSON.stringify(l)).join('\n')}\n`)
  writeFileSync(join(dir, 'summary.json'), `${JSON.stringify(summarizeReadings(lines), null, 2)}\n`)
  const versionsFile = join(dir, 'versions.json')
  const versions = JSON.parse(readFileSync(versionsFile, 'utf8'))
  writeFileSync(
    versionsFile,
    `${JSON.stringify({ ...versions, meal_confidence_threshold: threshold, resolution_recomputed_at: new Date().toISOString() }, null, 2)}\n`,
  )
  console.log(`Resolução refeita: ${lines.length} leituras, limiar ${threshold}.`)
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
})
