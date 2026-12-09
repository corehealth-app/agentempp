import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { dirname, relative, resolve, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, test } from 'vitest'
import { completionTransports } from '../scripts/training-completion-surface.mjs'
import { journeySocialTransports } from '../scripts/journey-social-surface.mjs'

const testDirectory = dirname(fileURLToPath(import.meta.url))
const sourceRoot = resolve(testDirectory, '../../admin/src/app/api/mobile/v1')
const wrapperRoot = resolve(testDirectory, 'app/api/mobile/v1')

const addedReadEditRoutes = new Set([
  'conversation/journal/route.ts',
  'conversation/meal-commands/[commandId]/meal/route.ts',
  'conversation/meal-commands/[commandId]/edits/[operationId]/route.ts',
  'conversation/meal-commands/[commandId]/edits/[operationId]/reconcile/route.ts',
])
const addedReplyRoutes = new Set([
  'conversation/commands/[commandId]/replies/[replyId]/route.ts',
  'conversation/commands/[commandId]/replies/route.ts',
])
const addedWorkoutRoutes = new Set([
  'conversation/workout-session/route.ts',
  'conversation/workout-commands/route.ts',
  'conversation/workout-commands/[commandId]/route.ts',
])
const addedIntakeRoutes = new Map([
  ['conversation/intakes/[intakeId]/route.ts', ['GET', 'maxDuration', 'runtime']],
  ['conversation/intakes/route.ts', ['GET', 'POST', 'maxDuration', 'runtime']],
  ['conversation/intakes/session/route.ts', ['GET', 'dynamic', 'runtime']],
])
const mealReminderRoute = 'conversation/meal-reminders/[noticeId]/route.ts'
// C5 (09/12/2026): additive daily opening GET, outside every older certificate.
const dailyOpeningRoute = 'conversation/daily-opening/route.ts'
const nutritionWindowRoute = 'nutrition/window/route.ts'
const trainingWindowRoute = 'training/window/route.ts'
const executionRouteFiles = new Set([
  'training/execution/route.ts',
  'training/execution/[sessionId]/route.ts',
  'training/execution/commands/route.ts',
])

const mealQuestionRoute = 'conversation/commands/[commandId]/replies/route.ts'
const originsRoute = 'conversation/intakes/route.ts'
const linkedOriginRoute = 'conversation/meal-commands/[commandId]/origin/route.ts'
function beforeOriginsGET(records: RouteRecord[]): RouteRecord[] {
  return records
    .filter((record) => record.path !== linkedOriginRoute && record.path !== trainingWindowRoute)
    .map((record) =>
      record.path === originsRoute
        ? { ...record, exports: record.exports.filter((name) => name !== 'GET') }
        : record,
    )
}
function beforeMealQuestionGET(records: RouteRecord[]): RouteRecord[] {
  return beforeOriginsGET(records).map((record) =>
    record.path === mealQuestionRoute
      ? { ...record, exports: record.exports.filter((name) => name !== 'GET') }
      : record,
  )
}
const boundedConversationRoutes = new Set([
  'conversation/meal-commands/route.ts',
  linkedOriginRoute,
  ...addedReadEditRoutes,
  ...addedReplyRoutes,
  ...addedWorkoutRoutes,
  ...[...addedIntakeRoutes.keys()].filter(
    (path) => path !== 'conversation/intakes/session/route.ts',
  ),
])

interface RouteRecord {
  path: string
  exports: string[]
  sourcePath?: string
}

function walkFiles(root: string): string[] {
  if (!existsSync(root)) return []

  return readdirSync(root, { withFileTypes: true }).flatMap((entry) => {
    const path = resolve(root, entry.name)
    return entry.isDirectory() ? walkFiles(path) : [path]
  })
}

function sourceExports(source: string): string[] {
  return Array.from(
    source.matchAll(/^export\s+(?:const|async\s+function|function)\s+([A-Za-z_$][\w$]*)/gm),
    (match) => match[1],
  ).sort()
}

function sourceRecords(
  includeExecution = false,
  includeCompletion = false,
  includeReminder = false,
): RouteRecord[] {
  return walkFiles(sourceRoot)
    .filter((path) => path.endsWith(`${sep}route.ts`))
    .filter(
      (path) => includeReminder || relative(sourceRoot, path).split(sep).join('/') !== mealReminderRoute,
    )
    .filter((path) => !journeySocialTransports.has(relative(sourceRoot, path).split(sep).join('/')))
    .filter((path) => relative(sourceRoot, path).split(sep).join('/') !== dailyOpeningRoute)
    .filter(
      (path) =>
        includeCompletion ||
        !completionTransports.has(relative(sourceRoot, path).split(sep).join('/')),
    )
    .filter(
      (path) =>
        includeExecution ||
        !executionRouteFiles.has(relative(sourceRoot, path).split(sep).join('/')),
    )
    .map((path) => ({
      path: relative(sourceRoot, path).split(sep).join('/'),
      exports: sourceExports(readFileSync(path, 'utf8')),
    }))
    .sort((left, right) => left.path.localeCompare(right.path, 'en'))
}

function wrapperRecords(
  includeExecution = false,
  includeCompletion = false,
  includeReminder = false,
): RouteRecord[] {
  return walkFiles(wrapperRoot)
    .filter((path) => path.endsWith(`${sep}route.ts`))
    .filter(
      (path) => includeReminder || relative(wrapperRoot, path).split(sep).join('/') !== mealReminderRoute,
    )
    .filter((path) => !journeySocialTransports.has(relative(wrapperRoot, path).split(sep).join('/')))
    .filter((path) => relative(wrapperRoot, path).split(sep).join('/') !== dailyOpeningRoute)
    .filter(
      (path) =>
        includeCompletion ||
        !completionTransports.has(relative(wrapperRoot, path).split(sep).join('/')),
    )
    .filter(
      (path) =>
        includeExecution ||
        !executionRouteFiles.has(relative(wrapperRoot, path).split(sep).join('/')),
    )
    .map((path) => {
      const relativePath = relative(wrapperRoot, path).split(sep).join('/')
      const wrapper = readFileSync(path, 'utf8')
      expect(wrapper).not.toMatch(/export\s+\*/)
      const statements = Array.from(
        wrapper.matchAll(/^export\s*\{\s*([^}]+?)\s*\}\s*from\s*['"]([^'"]+)['"]\s*;?\s*$/gm),
      )
      expect(statements, `single named re-export required in ${path}`).toHaveLength(1)
      const statement = statements[0]

      const residue = wrapper
        .replace(statement[0], '')
        .replace(/^export\s+const\s+runtime\s*=\s*['"]nodejs['"]\s*;?\s*$/gm, '')
        .replace(
          relativePath === 'conversation/intakes/session/route.ts'
            ? /^export\s+const\s+dynamic\s*=\s*['"]force-dynamic['"]\s*;?\s*$/gm
            : /$^/,
          '',
        )
        .replace(
          relativePath === 'auth/password-recovery/route.ts'
            ? /^export\s+const\s+maxDuration\s*=\s*45\s*;?\s*$/gm
            : boundedConversationRoutes.has(relativePath)
              ? /^export\s+const\s+maxDuration\s*=\s*120\s*;?\s*$/gm
              : /^export\s+const\s+maxDuration\s*=\s*300\s*;?\s*$/gm,
          '',
        )
        .replace(/^\s*\/\/[^\n]*$/gm, '')
        .trim()
      expect(residue, `only static route config may accompany ${path}`).toBe('')

      return {
        path: relative(wrapperRoot, path).split(sep).join('/'),
        exports: [
          ...statement[1]
            .split(',')
            .map((name) => name.trim())
            .filter(Boolean),
          ...sourceExports(wrapper),
        ].sort(),
        sourcePath: statement[2],
      }
    })
    .sort((left, right) => left.path.localeCompare(right.path, 'en'))
}

function hashRecords(records: RouteRecord[]) {
  const canonicalStream = records
    .map((record) => `${record.path}\0${record.exports.join(',')}\n`)
    .join('')
  return createHash('sha256').update(canonicalStream).digest('hex')
}

function withUnexpectedAuthComposition<T>(
  replaceClarification: boolean,
  inspect: (script: string) => T,
): T {
  const root = mkdtempSync(resolve(testDirectory, '../.mobile-bff-mirror-scope-'))
  try {
    const script = resolve(root, 'apps/mobile-bff/scripts/verify-route-mirror.mjs')
    mkdirSync(dirname(script), { recursive: true })
    writeFileSync(
      script,
      readFileSync(resolve(testDirectory, '../scripts/verify-route-mirror.mjs')),
    )
    writeFileSync(
      resolve(dirname(script), 'training-completion-surface.mjs'),
      readFileSync(resolve(testDirectory, '../scripts/training-completion-surface.mjs')),
    )
    writeFileSync(resolve(dirname(script), 'journey-social-surface.mjs'), readFileSync(resolve(testDirectory, '../scripts/journey-social-surface.mjs')))
    for (const [from, to] of [
      [sourceRoot, resolve(root, 'apps/admin/src/app/api/mobile/v1')],
      [wrapperRoot, resolve(root, 'apps/mobile-bff/src/app/api/mobile/v1')],
    ] as const) {
      for (const file of walkFiles(from).filter((path) => path.endsWith(`${sep}route.ts`))
    .filter((path) => !journeySocialTransports.has(relative(wrapperRoot, path).split(sep).join('/')))) {
        const target = resolve(to, relative(from, file))
        mkdirSync(dirname(target), { recursive: true })
        writeFileSync(target, readFileSync(file))
      }
      if (replaceClarification) {
        rmSync(resolve(to, 'workouts/[id]/strength-clarification/route.ts'))
      }
      const auth = resolve(to, 'auth/unapproved-recovery/route.ts')
      mkdirSync(dirname(auth), { recursive: true })
      writeFileSync(
        auth,
        from === sourceRoot
          ? [
              "export const runtime = 'nodejs'",
              "export const dynamic = 'force-dynamic'",
              'export const maxDuration = 30',
              'export function GET() {}',
              'export function HEAD() {}',
              'export function POST() {}',
            ].join('\n')
          : "export { GET, HEAD, POST, dynamic, maxDuration, runtime } from '@/app/api/mobile/v1/auth/unapproved-recovery/route'\n",
      )
    }
    return inspect(script)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
}

function withNutritionMutation<T>(
  mutation:
    | 'method'
    | 'extra-route'
    | 'question-missing'
    | 'question-extra'
    | 'origins-missing'
    | 'origins-extra',
  inspect: (script: string) => T,
  namespace: 'nutrition' | 'training' = 'nutrition',
): T {
  const root = mkdtempSync(resolve(testDirectory, '../.mobile-bff-nutrition-scope-'))
  try {
    const script = resolve(root, 'apps/mobile-bff/scripts/verify-route-mirror.mjs')
    mkdirSync(dirname(script), { recursive: true })
    writeFileSync(
      script,
      readFileSync(resolve(testDirectory, '../scripts/verify-route-mirror.mjs')),
    )
    writeFileSync(
      resolve(dirname(script), 'training-completion-surface.mjs'),
      readFileSync(resolve(testDirectory, '../scripts/training-completion-surface.mjs')),
    )
    writeFileSync(resolve(dirname(script), 'journey-social-surface.mjs'), readFileSync(resolve(testDirectory, '../scripts/journey-social-surface.mjs')))
    for (const [from, to] of [
      [sourceRoot, resolve(root, 'apps/admin/src/app/api/mobile/v1')],
      [wrapperRoot, resolve(root, 'apps/mobile-bff/src/app/api/mobile/v1')],
    ] as const) {
      for (const file of walkFiles(from).filter((path) => path.endsWith(`${sep}route.ts`))
    .filter((path) => !journeySocialTransports.has(relative(wrapperRoot, path).split(sep).join('/')))) {
        const target = resolve(to, relative(from, file))
        mkdirSync(dirname(target), { recursive: true })
        writeFileSync(target, readFileSync(file))
      }
      if (mutation.startsWith('question-') || mutation.startsWith('origins-')) {
        const target = resolve(
            to,
            mutation.startsWith('origins-') ? originsRoute : mealQuestionRoute,
          ),
          source = readFileSync(target, 'utf8')
        writeFileSync(
          target,
          from === sourceRoot
            ? mutation.endsWith('-missing')
              ? source.replace(/^export const GET =.*\n/gm, '')
              : `${source}\nexport function HEAD() {}\n`
            : source.replace(
                'GET, POST',
                mutation.endsWith('-missing') ? 'POST' : 'GET, HEAD, POST',
              ),
        )
      } else if (mutation === 'method') {
        const target = resolve(to, `${namespace}/window/route.ts`)
        writeFileSync(target, readFileSync(target, 'utf8').replace(/\bGET\b/g, 'POST'))
      } else {
        const target = resolve(to, `${namespace}/unapproved/route.ts`)
        mkdirSync(dirname(target), { recursive: true })
        writeFileSync(
          target,
          from === sourceRoot
            ? "export const runtime = 'nodejs'\nexport function GET() {}\n"
            : `export { GET, runtime } from '@/app/api/mobile/v1/${namespace}/unapproved/route'\n`,
        )
      }
    }
    return inspect(script)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
}

describe('dedicated Mobile BFF wrapper mirror', () => {
  test('mirrors the separately approved reminder route and leaves the earlier surface intact', () => {
    const source = sourceRecords(true, true, true)
    const wrappers = wrapperRecords(true, true, true)
    expect(source).toHaveLength(102)
    expect(wrappers.map(({ path, exports }) => ({ path, exports }))).toEqual(source)
    expect(source.find(({ path }) => path === mealReminderRoute)?.exports).toEqual([
      'GET',
      'POST',
      'runtime',
    ])
    expect(wrappers.find(({ path }) => path === mealReminderRoute)?.sourcePath).toBe(
      '@/app/api/mobile/v1/conversation/meal-reminders/[noticeId]/route',
    )
    expect(hashRecords(source.filter(({ path }) => path !== mealReminderRoute))).toBe(
      'f8c426ceead69e48c7adf898363126003b7f30d6542198b2e2d9f820cf0a4aae',
    )
  })

  test('adds the complete five-route versioned family while the original96 and frozen93 remain pinned', () => {
    const source = sourceRecords(true, true),
      wrappers = wrapperRecords(true, true)
    expect(source).toHaveLength(101)
    expect(wrappers.map(({ path, exports }) => ({ path, exports }))).toEqual(source)
    expect(hashRecords(source)).toBe(
      'f8c426ceead69e48c7adf898363126003b7f30d6542198b2e2d9f820cf0a4aae',
    )
    for (const records of [source, wrappers])
      for (const [path, exports] of completionTransports)
        expect(records.find((r) => r.path === path)?.exports).toEqual(exports)
  })

  test('adds exactly three execution transports to the complete current96 stream while retaining frozen93 checks', () => {
    const sources = sourceRecords(true),
      wrappers = wrapperRecords(true)
    expect(sources).toHaveLength(96)
    expect(wrappers).toHaveLength(96)
    expect(wrappers.map(({ path, exports }) => ({ path, exports }))).toEqual(sources)
    expect(hashRecords(sources)).toBe(
      '41164ab1c4d8cf5f04f7a7d4e12cb8ee8ceffd6f448121c1b6503c3fa465d195',
    )
    expect(hashRecords(wrappers)).toBe(
      '41164ab1c4d8cf5f04f7a7d4e12cb8ee8ceffd6f448121c1b6503c3fa465d195',
    )
    for (const records of [sources, wrappers])
      for (const path of executionRouteFiles)
        expect(records.find((r) => r.path === path)?.exports).toEqual([
          path.includes('/commands/') ? 'POST' : 'GET',
          'dynamic',
          'runtime',
        ])
  })
  test('adds precisely the readonly training GET and preserves the entire original92 stream', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      expect(records).toHaveLength(93)
      expect(records.find((r) => r.path === trainingWindowRoute)?.exports).toEqual([
        'GET',
        'dynamic',
        'runtime',
      ])
      const prior92 = records.filter((r) => r.path !== trainingWindowRoute)
      expect(prior92).toHaveLength(92)
      expect(hashRecords(prior92)).toBe(
        'd59c9ee8bdb67a450c40c45bdc4f287233a2fe21aaa531c7ae08c19b23342152',
      )
    }
  })
  test.each([
    'method',
    'extra-route',
  ] as const)('rejects an unapproved training %s without hiding its namespace', (mutation) => {
    withNutritionMutation(
      mutation,
      (script) => {
        const result = spawnSync(process.execPath, [script], { encoding: 'utf8', timeout: 30_000 })
        expect(result.error).toBeUndefined()
        expect(result.status).toBe(1)
        expect(result.stderr).toContain(
          mutation === 'method' ? 'TRAINING_EXPORTS' : 'SOURCE_COUNT:94',
        )
        expect(result.stdout).not.toContain('ROUTE_MIRROR_STATUS=VERIFIED')
      },
      'training',
    )
  })

  test.each([
    'origins-missing',
    'origins-extra',
  ] as const)('rejects a changed cold-origin method: %s', (mutation) => {
    withNutritionMutation(mutation, (script) => {
      const result = spawnSync(process.execPath, [script], { encoding: 'utf8', timeout: 30_000 })
      expect(result.status).toBe(1)
      for (const surface of ['SOURCE', 'WRAPPER'])
        expect(result.stderr).toContain(
          `ROUTE_MIRROR_ERROR=${surface}_INTAKE_EXPORTS:${originsRoute}:`,
        )
      expect(result.stdout).not.toContain('ROUTE_MIRROR_STATUS=VERIFIED')
    })
  })
  test.each([
    'question-missing',
    'question-extra',
  ] as const)('rejects a changed parent-only question method: %s', (mutation) => {
    withNutritionMutation(mutation, (script) => {
      const result = spawnSync(process.execPath, [script], { encoding: 'utf8', timeout: 30_000 })
      expect(result.status).toBe(1)
      for (const surface of ['SOURCE', 'WRAPPER'])
        expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_MEAL_QUESTION_EXPORTS:`)
      expect(result.stdout).not.toContain('ROUTE_MIRROR_STATUS=VERIFIED')
    })
  })
  test('preserves the original neutral intake and prior88 streams after adding the training GET', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      expect(records).toHaveLength(93)
      expect(hashRecords(records)).toBe(
        '379b260d910f1364041880fb6aab30c458c9a8b511760735a9396aa8a058b5cf',
      )
      expect(hashRecords(beforeOriginsGET(records))).toBe(
        '1aee269695cf61901f5ecb802e8509ae9004481024926043353d1f7cf32db9f7',
      )
      expect(
        records
          .filter((record) => addedIntakeRoutes.has(record.path))
          .map(({ path, exports }) => ({ path, exports })),
      ).toEqual([...addedIntakeRoutes].map(([path, exports]) => ({ path, exports })))
      const beforeQuestion = beforeMealQuestionGET(records)
      expect(hashRecords(beforeQuestion)).toBe(
        '93200635df44342607fb57b71a1b623e1dbd1ff442f6fdbe5997a9f7fe81dd67',
      )
      const prior88 = beforeQuestion.filter((record) => !addedIntakeRoutes.has(record.path))
      expect(prior88).toHaveLength(88)
      expect(hashRecords(prior88)).toBe(
        '99623e7e5caf5d3b3df20eeb6bf840e6fb416f5e489498232a0c984a0a6e53b4',
      )
    }
  })
  test('adds exactly the three separate workout exports and preserves the original 85', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      const prior85 = beforeMealQuestionGET(records).filter(
        (record) => !addedWorkoutRoutes.has(record.path) && !addedIntakeRoutes.has(record.path),
      )
      expect(prior85).toHaveLength(85)
      expect(hashRecords(prior85)).toBe(
        'afb3a6182ad8e1335a24edeb3f2394f411ee6935f9994c1ecfb0c164079c3d12',
      )
      expect(records.filter((record) => addedWorkoutRoutes.has(record.path))).toEqual([
        {
          path: 'conversation/workout-commands/[commandId]/route.ts',
          exports: ['GET', 'maxDuration', 'runtime'],
          ...(records[0]?.sourcePath
            ? { sourcePath: '@/app/api/mobile/v1/conversation/workout-commands/[commandId]/route' }
            : {}),
        },
        {
          path: 'conversation/workout-commands/route.ts',
          exports: ['POST', 'maxDuration', 'runtime'],
          ...(records[0]?.sourcePath
            ? { sourcePath: '@/app/api/mobile/v1/conversation/workout-commands/route' }
            : {}),
        },
        {
          path: 'conversation/workout-session/route.ts',
          exports: ['GET', 'maxDuration', 'runtime'],
          ...(records[0]?.sourcePath
            ? { sourcePath: '@/app/api/mobile/v1/conversation/workout-session/route' }
            : {}),
        },
      ])
    }
  })
  test('adds only the readonly nutrition GET while preserving all 84 prior exports', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      expect(records.find((record) => record.path === nutritionWindowRoute)).toMatchObject({
        path: nutritionWindowRoute,
        exports: ['GET', 'dynamic', 'runtime'],
      })
      const prior84 = beforeMealQuestionGET(records).filter(
        (record) =>
          record.path !== linkedOriginRoute &&
          record.path !== trainingWindowRoute &&
          record.path !== nutritionWindowRoute &&
          !addedWorkoutRoutes.has(record.path) &&
          !addedIntakeRoutes.has(record.path),
      )
      expect(prior84).toHaveLength(84)
      expect(hashRecords(prior84)).toBe(
        '092bd3ded789b200042cf29119e279e22d6900f8cdc86889108f28d2764673f3',
      )
    }
  })

  test.each([
    'method',
    'extra-route',
  ] as const)('rejects an unapproved nutrition %s without excluding the nutrition namespace', (mutation) => {
    withNutritionMutation(mutation, (script) => {
      const result = spawnSync(process.execPath, [script], { encoding: 'utf8', timeout: 30_000 })
      expect(result.error).toBeUndefined()
      expect(result.status).toBe(1)
      for (const surface of ['SOURCE', 'WRAPPER']) {
        expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_HASH:`)
        if (mutation === 'method') {
          expect(result.stderr).toContain(
            `ROUTE_MIRROR_ERROR=${surface}_NUTRITION_EXPORTS:["POST","dynamic","runtime"]`,
          )
          expect(result.stdout).toContain(`${surface}_PRIOR84_ROUTE_EXPORT_COUNT=84`)
          expect(result.stdout).toContain(
            `${surface}_PRIOR84_ROUTE_EXPORT_STREAM_SHA256=092bd3ded789b200042cf29119e279e22d6900f8cdc86889108f28d2764673f3`,
          )
        } else {
          expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_COUNT:94`)
          expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_PRIOR84_COUNT:85`)
          expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_PRIOR84_HASH:`)
        }
      }
      expect(result.stdout).not.toContain('ROUTE_MIRROR_STATUS=VERIFIED')
    })
  })

  test('adds only password recovery while preserving every approved 74-route export', () => {
    const records = sourceRecords()
    expect(records.find((record) => record.path === 'auth/password-recovery/route.ts')).toEqual({
      path: 'auth/password-recovery/route.ts',
      exports: ['GET', 'HEAD', 'POST', 'dynamic', 'maxDuration', 'runtime'],
    })
    const legacy = records.filter(
      (record) =>
        record.path !== linkedOriginRoute &&
        record.path !== trainingWindowRoute &&
        record.path !== nutritionWindowRoute &&
        !record.path.startsWith('conversation/'),
    )
    expect(legacy).toHaveLength(75)
    expect(hashRecords(legacy)).toBe(
      '109cdb03a29399358c586046a6f98aace5eb6628fed4f290e1ca05193cc1a0a1',
    )
    const previous = legacy.filter((record) => record.path !== 'auth/password-recovery/route.ts')
    expect(previous).toHaveLength(74)
    expect(hashRecords(previous)).toBe(
      '9c7daf99f0c9baab62f037d3d9301417c4a025283e863f44cd4dfab77588e485',
    )
  })

  test('preserves all 78 previously approved route exports exactly', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      const previous = records.filter(
        (record) =>
          record.path !== linkedOriginRoute &&
          record.path !== trainingWindowRoute &&
          record.path !== nutritionWindowRoute &&
          !addedWorkoutRoutes.has(record.path) &&
          !addedIntakeRoutes.has(record.path) &&
          !addedReadEditRoutes.has(record.path) &&
          !addedReplyRoutes.has(record.path),
      )
      expect(previous).toHaveLength(78)
      expect(hashRecords(previous)).toBe(
        '3ab0b1fdb146ab6a06846b5702cfa70a1a7b997d73b3235655ec248c32f68874',
      )
    }
  })

  test('preserves all 82 prior routes and adds only the two closed reply exports', () => {
    for (const records of [sourceRecords(), wrapperRecords()]) {
      const previous = records.filter(
        (record) =>
          record.path !== linkedOriginRoute &&
          record.path !== trainingWindowRoute &&
          record.path !== nutritionWindowRoute &&
          !addedWorkoutRoutes.has(record.path) &&
          !addedIntakeRoutes.has(record.path) &&
          !addedReplyRoutes.has(record.path),
      )
      expect(previous).toHaveLength(82)
      expect(hashRecords(previous)).toBe(
        '1edcfecc752f7657306d9a4f852c9ff3b37f2770270441a3bb37972366957c98',
      )
      expect(
        records
          .filter((record) => addedReplyRoutes.has(record.path))
          .map(({ path, exports }) => ({ path, exports })),
      ).toEqual([
        {
          path: 'conversation/commands/[commandId]/replies/[replyId]/route.ts',
          exports: ['GET', 'maxDuration', 'runtime'],
        },
        {
          path: 'conversation/commands/[commandId]/replies/route.ts',
          exports: ['GET', 'POST', 'maxDuration', 'runtime'],
        },
      ])
    }
  })

  test.each([
    {
      name: 'Unapproved Auth replacing clarification at the same count',
      replace: true,
      count: 84,
      hash: 'c3635c150461af36b4593ce6c2f7621e59a19a2e45482b50ad82f1f6c022cd2b',
      prior88Hash: '11cb5dc130ca668a61a0c3a8d692c3a82ee66b9090e199ba2313aef3a1e81010',
      prior92Hash: '9498372c66602830c3b7a5a6467a7949bf05ba30e3e3639ff27a41e5b9b45ff1',
      currentHash: 'a1eb4187319e6bf433f2e8abea7bb2c63305e89cf1f5e81ad53376bce672f4ad',
    },
    {
      name: 'Unapproved Auth added alongside clarification',
      replace: false,
      count: 85,
      hash: '18329037e36d0abc3dc1cf713945338caffce15b37fd214fd50567484c3dcc91',
      prior88Hash: 'c31e1667bb9a9056a820f87f669f4c7dca3400ca13c15b8eb904931244080805',
      prior92Hash: '9cfe4e1c8cb739093b37825683deb22256e63a66f8d6f4283d6a4910ae5b116a',
      currentHash: '46033593422b9926c47821db02fa5d5f6d48d088bb56a0cec031f2d3659cc826',
    },
  ])('rejects $name through the closed inventory', ({
    replace,
    count,
    hash,
    currentHash,
    prior92Hash,
    prior88Hash,
  }) => {
    withUnexpectedAuthComposition(replace, (script) => {
      const result = spawnSync(process.execPath, [script], { encoding: 'utf8', timeout: 30_000 })
      expect(result.error).toBeUndefined()
      expect(result.status).toBe(1)
      for (const surface of ['SOURCE', 'WRAPPER']) {
        expect(result.stdout).toContain(`${surface}_ROUTE_EXPORT_COUNT=${count + 9}`)
        expect(result.stdout).toContain(`${surface}_ROUTE_EXPORT_STREAM_SHA256=${currentHash}`)
        expect(result.stdout).toContain(
          `${surface}_PRIOR92_ROUTE_EXPORT_STREAM_SHA256=${prior92Hash}`,
        )
        expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_PRE_TRAINING_CHANGED`)
        expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_HASH:${currentHash}`)
        expect(result.stdout).toContain(`${surface}_PRIOR88_ROUTE_EXPORT_COUNT=${count + 4}`)
        expect(result.stdout).toContain(
          `${surface}_PRIOR88_ROUTE_EXPORT_STREAM_SHA256=${prior88Hash}`,
        )
        expect(result.stderr.includes(`ROUTE_MIRROR_ERROR=${surface}_COUNT:`)).toBe(!replace)
        expect(result.stdout).toContain(`${surface}_PRIOR84_ROUTE_EXPORT_COUNT=${count}`)
        expect(result.stdout).toContain(`${surface}_PRIOR84_ROUTE_EXPORT_STREAM_SHA256=${hash}`)
        expect(result.stderr).toContain(`ROUTE_MIRROR_ERROR=${surface}_PRIOR84_HASH:${hash}`)
      }
      expect(result.stdout).not.toContain('ROUTE_MIRROR_STATUS=VERIFIED')
    })
  })

  test('accepts the approved91-route mirror with three separate neutral intakes in the CLI gate', () => {
    const registration = sourceRecords().find(
      (record) => record.path === 'registrations/[id]/route.ts',
    )
    expect(registration?.exports).toEqual(['DELETE', 'GET', 'PATCH', 'runtime'])

    const result = spawnSync(
      process.execPath,
      [resolve(testDirectory, '../scripts/verify-route-mirror.mjs')],
      { encoding: 'utf8', timeout: 30_000 },
    )

    expect(result.error).toBeUndefined()
    expect(result.status, result.stderr).toBe(0)
    expect(result.stdout).toContain('SOURCE_ROUTE_EXPORT_COUNT=93')
    expect(result.stdout).toContain('WRAPPER_ROUTE_EXPORT_COUNT=93')
    for (const surface of ['SOURCE', 'WRAPPER']) {
      expect(result.stdout).toContain(
        `${surface}_ROUTE_EXPORT_STREAM_SHA256=379b260d910f1364041880fb6aab30c458c9a8b511760735a9396aa8a058b5cf`,
      )
    }
    for (const surface of ['SOURCE', 'WRAPPER']) {
      expect(result.stdout).toContain(`${surface}_PRIOR_ROUTE_EXPORT_COUNT=78`)
      expect(result.stdout).toContain(
        `${surface}_PRIOR_ROUTE_EXPORT_STREAM_SHA256=3ab0b1fdb146ab6a06846b5702cfa70a1a7b997d73b3235655ec248c32f68874`,
      )
    }
    for (const surface of ['SOURCE', 'WRAPPER']) {
      expect(result.stdout).toContain(`${surface}_PRIOR82_ROUTE_EXPORT_COUNT=82`)
      expect(result.stdout).toContain(
        `${surface}_PRIOR82_ROUTE_EXPORT_STREAM_SHA256=1edcfecc752f7657306d9a4f852c9ff3b37f2770270441a3bb37972366957c98`,
      )
    }
    expect(result.stdout).toContain('ROUTE_MIRROR_STATUS=VERIFIED')
  })

  test('mirrors every frozen source route with one exact named handler re-export', () => {
    const sources = sourceRecords()
    const wrappers = wrapperRecords()

    console.info(`WRAPPER_ROUTE_EXPORT_COUNT=${wrappers.length}`)
    expect(wrappers, `expected93 wrappers but observed ${wrappers.length}`).toHaveLength(93)

    expect(wrappers.map(({ path, exports }) => ({ path, exports }))).toEqual(sources)

    for (const wrapper of wrappers) {
      const sourceModule = wrapper.path.replace(/\.ts$/, '')
      expect(wrapper.sourcePath).toBe(`@/app/api/mobile/v1/${sourceModule}`)
    }

    const hash = hashRecords(wrappers)
    console.info(`WRAPPER_ROUTE_EXPORT_STREAM_SHA256=${hash}`)
    expect(hash).toBe('379b260d910f1364041880fb6aab30c458c9a8b511760735a9396aa8a058b5cf')
  })

  test.each([...boundedConversationRoutes])('declares bounded timeout locally for %s', (path) => {
    const wrapper = readFileSync(resolve(wrapperRoot, path), 'utf8')
    if (path === 'conversation/meal-commands/route.ts') {
      expect(wrapper).toContain("export const runtime = 'nodejs'")
    }
    expect(wrapper).toContain('export const maxDuration = 120')
    const config = JSON.parse(
      readFileSync(
        resolve(testDirectory, '../.next/server/functions-config-manifest.json'),
        'utf8',
      ),
    )
    expect(config.functions[`/api/mobile/v1/${path.replace(/\/route\.ts$/, '')}`].maxDuration).toBe(
      120,
    )
  })
  test('declares Flow route runtime limits locally for Next static analysis', () => {
    const flowWrapper = readFileSync(resolve(wrapperRoot, 'flow/chat/route.ts'), 'utf8')

    expect(flowWrapper).toContain("export const runtime = 'nodejs'")
    expect(flowWrapper).toContain('export const maxDuration = 300')
    expect(flowWrapper).toContain("export { GET, POST } from '@/app/api/mobile/v1/flow/chat/route'")
  })

  test('publishes the recovery timeout as 45 seconds in the actual Next build', () => {
    const config = JSON.parse(
      readFileSync(
        resolve(testDirectory, '../.next/server/functions-config-manifest.json'),
        'utf8',
      ),
    ) as { functions: Record<string, { maxDuration?: number }> }
    expect(config.functions['/api/mobile/v1/auth/password-recovery']?.maxDuration).toBe(45)
    expect(config.functions['/api/mobile/v1/flow/chat']?.maxDuration).toBe(300)
  })
})
