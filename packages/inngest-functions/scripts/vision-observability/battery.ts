/**
 * Bateria de leitura de foto (vision_reading.v1, canal `qa`).
 *
 * Cada foto é lida N vezes, com ids independentes, pelo MESMO caminho de
 * visão do worker de homologação: mesma config de modelo/prompt lida do banco
 * (`loadVisionConfig`), mesma troca do Gemini 2.5 aposentado, mesmo
 * `GeminiVision.analyzeConversationImage` com o gravador de chamadas. Depois,
 * a mesma busca no catálogo (`calcMealMacros`, política consumed-meal-v1) com
 * o observador de candidatos. O cálculo roda com cliente só de leitura: nada
 * é gravado no diário.
 *
 * A resolução segue o mapeamento do app (`draftFromVisionItems`): tira o "Nx",
 * mantém as gramas da visão e marca quando o app perguntaria a porção. Não
 * simula o restante do intérprete do BFF (ver resolution.ts). O canal `app` continua medido no worker/BFF.
 *
 * Uso (na raiz do worktree):
 *   set -a; . ./apps/admin/.env.local; set +a
 *   export OPENROUTER_API_KEY=...   # chave dedicada à bateria
 *   pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
 *     scripts/vision-observability/battery.ts --photos <pasta> --repeats 10 \
 *     --label bateria-2026-12-08 --out <pasta-saida> [--write-db] [--max-cost 3]
 *
 * Na pasta de fotos, um `manifest.json` opcional:
 *   [{ "file": "maca.jpg", "caption": "uma maçã", "type": "item_unico" }]
 * Sem manifesto, cada imagem roda sem legenda.
 */
import { randomUUID } from 'node:crypto'
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { extname, join, resolve } from 'node:path'
import {
  buildVisionReadingRow,
  conversationImageFailureCategory,
  createVisionCallRecorder,
  GeminiVision,
  sha256Hex,
} from '@mpp/providers'
import { loadVisionConfig } from '../../src/lib/runtime-config.js'
import { arg, flag, readOnlyClient, stagingClient } from './common.js'
import { loadConfidenceThreshold, resolveReading } from './resolution.js'
import { summarizeReadings } from './summary.js'

interface PhotoCase {
  file: string
  caption?: string
  type?: string
}

const MIME: Record<string, string> = {
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.heic': 'image/heic',
}

function loadCases(dir: string): PhotoCase[] {
  const manifest = join(dir, 'manifest.json')
  if (existsSync(manifest)) return JSON.parse(readFileSync(manifest, 'utf8')) as PhotoCase[]
  return readdirSync(dir)
    .filter((f) => MIME[extname(f).toLowerCase()])
    .sort()
    .map((file) => ({ file }))
}

async function main() {
  const photos = arg('photos')
  const out = resolve(arg('out', `vision-battery-${new Date().toISOString().slice(0, 10)}`) ?? '')
  const repeats = Number(arg('repeats', '10'))
  const label = arg('label', `bateria-${new Date().toISOString()}`) ?? ''
  const maxCost = Number(arg('max-cost', '3'))
  const writeDb = flag('write-db')
  const apiKey = process.env.OPENROUTER_API_KEY
  if (!photos) throw new Error('--photos <pasta> é obrigatório')
  if (!apiKey) throw new Error('OPENROUTER_API_KEY ausente')
  if (!Number.isInteger(repeats) || repeats < 1 || repeats > 50) throw new Error('--repeats 1..50')

  const client = stagingClient()
  const calcClient = readOnlyClient(client)
  // Congela a config uma vez: todas as leituras usam exatamente esta.
  const config = await loadVisionConfig(client)
  const model =
    config.model === 'google/gemini-2.5-flash' ? 'google/gemini-3.8-flash' : config.model
  const threshold = await loadConfidenceThreshold(client)
  const configSha = sha256Hex(JSON.stringify({ ...config, model }))
  const runId = randomUUID()
  // Conta sintética: sem histórico nem correções pessoais no cálculo.
  const qaUser = randomUUID()
  const cases = loadCases(photos)
  if (cases.length === 0) throw new Error('Nenhuma foto encontrada')
  mkdirSync(join(out, 'prompts'), { recursive: true })
  const versions = {
    freeze_label: label,
    battery_run_id: runId,
    vision_config_sha256: configSha,
    vision_model_config: config.model,
    vision_model_effective_config: model,
    nutrition_label_model: config.nutrition_label_model ?? null,
    meal_confidence_threshold: threshold,
    git_sha: process.env.GIT_COMMIT_SHA ?? null,
  }
  writeFileSync(join(out, 'versions.json'), `${JSON.stringify({ ...versions, cases }, null, 2)}\n`)
  console.log(
    `Bateria ${runId}: ${cases.length} fotos × ${repeats} = ${cases.length * repeats} leituras; modelo ${model}; teto US$ ${maxCost}`,
  )

  const lines: Record<string, unknown>[] = []
  const jsonl = join(out, 'vision_readings.jsonl')
  writeFileSync(jsonl, '')
  let spent = 0
  for (const photo of cases) {
    const bytes = new Uint8Array(readFileSync(join(photos, photo.file)))
    const mime = MIME[extname(photo.file).toLowerCase()] ?? 'image/jpeg'
    for (let repeat = 1; repeat <= repeats; repeat += 1) {
      if (spent > maxCost) {
        console.warn(`Teto de custo atingido (US$ ${spent.toFixed(4)}). Parando.`)
        break
      }
      const recorder = createVisionCallRecorder(globalThis.fetch)
      const vision = new GeminiVision({
        fetch: recorder.fetch,
        apiKey,
        model,
        nutritionLabelModel: config.nutrition_label_model,
        prompts: config.prompts,
      })
      let result: unknown = null
      let errorCategory: string | null = null
      try {
        result = await vision.analyzeConversationImage(
          `data:${mime};base64,${Buffer.from(bytes).toString('base64')}`,
          { userMessage: photo.caption, purposeEnabled: () => true },
        )
      } catch (error) {
        errorCategory = conversationImageFailureCategory(error).category
      }
      const calls = await recorder.calls()
      const readingId = randomUUID()
      const row = buildVisionReadingRow(
        {
          readingId,
          channel: 'qa',
          attachmentId: randomUUID(),
          userId: qaUser,
          imageBytes: bytes,
          imageMime: mime,
          caption: photo.caption ?? null,
          catalogVersion: process.env.VISION_OBSERVABILITY_CATALOG_VERSION ?? null,
          versions: { ...versions, repeat, photo_file: photo.file, photo_type: photo.type ?? null },
          calls,
          result,
          errorCategory,
        },
        { userHashSalt: process.env.VISION_OBSERVABILITY_USER_SALT ?? 'performe-vision' },
      )
      for (const call of calls) {
        if (call.request.system_prompt && call.request.system_prompt_sha256) {
          const file = join(out, 'prompts', `${call.request.system_prompt_sha256}.txt`)
          if (!existsSync(file)) writeFileSync(file, call.request.system_prompt)
        }
      }
      spent += Number(row.cost_usd ?? 0)

      // Resolução no catálogo com o mesmo mapeamento do app (draftFromVisionItems).
      const resolution = await resolveReading(client, calcClient, row, threshold, qaUser)

      const line = { ...row, outcomes: resolution ? [resolution] : [] }
      lines.push(line)
      writeFileSync(jsonl, `${JSON.stringify(line)}\n`, { flag: 'a' })
      if (writeDb) {
        const { outcomes: _ignored, ...dbRow } = line
        const { error } = await client.from('vision_readings').insert(dbRow)
        if (error) console.warn('vision_readings insert falhou', error.code)
        if (resolution) {
          const { error: outcomeError } = await client
            .from('vision_reading_outcomes')
            .insert({ ...resolution, user_hash: row.user_hash })
          if (outcomeError) console.warn('vision_reading_outcomes insert falhou', outcomeError.code)
        }
      }
      const items = (row.items as { label: string | null; grams_estimated: number | null }[])
        .map((i) => `${i.label} ${i.grams_estimated ?? '?'}g`)
        .join(', ')
      console.log(
        `${photo.file} #${repeat}: ${row.model_effective ?? '-'} via ${row.provider_upstream ?? '-'} | ${items || errorCategory || row.result_status} | kcal ${resolution?.kcal_saved ?? '-'} | US$ ${spent.toFixed(4)}`,
      )
    }
  }
  const summary = summarizeReadings(lines)
  writeFileSync(join(out, 'summary.json'), `${JSON.stringify(summary, null, 2)}\n`)
  console.log(`\nConcluído: ${lines.length} leituras, US$ ${spent.toFixed(4)}. Saída em ${out}`)
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
})
