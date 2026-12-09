import { createHash } from 'node:crypto'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { dirname, relative, resolve, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { withoutJourneySocialRecords } from './journey-social-surface.mjs'
import { completionTransports } from './training-completion-surface.mjs'

const expectedCount = 93
const expectedHash = '379b260d910f1364041880fb6aab30c458c9a8b511760735a9396aa8a058b5cf'
const linkedOriginRoute = 'conversation/meal-commands/[commandId]/origin/route.ts'
const mealQuestionRoute = 'conversation/commands/[commandId]/replies/route.ts'
const originsRoute = 'conversation/intakes/route.ts'
const intakeTransports = new Map([
  ['conversation/intakes/route.ts', ['GET', 'POST', 'maxDuration', 'runtime']],
  ['conversation/intakes/[intakeId]/route.ts', ['GET', 'maxDuration', 'runtime']],
  ['conversation/intakes/session/route.ts', ['GET', 'dynamic', 'runtime']],
])
const workoutTransports = new Map([
  ['conversation/workout-session/route.ts', 'GET'],
  ['conversation/workout-commands/route.ts', 'POST'],
  ['conversation/workout-commands/[commandId]/route.ts', 'GET'],
])
const nutritionWindowRoute = 'nutrition/window/route.ts'
const trainingWindowRoute = 'training/window/route.ts'
const previousCount = 78
const previousHash = '3ab0b1fdb146ab6a06846b5702cfa70a1a7b997d73b3235655ec248c32f68874'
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
const boundedConversationRoutes = new Set([
  'conversation/meal-commands/route.ts',
  linkedOriginRoute,
  ...addedReadEditRoutes,
  ...addedReplyRoutes,
  ...workoutTransports.keys(),
  'conversation/intakes/route.ts',
  'conversation/intakes/[intakeId]/route.ts',
])

const scriptDirectory = dirname(fileURLToPath(import.meta.url))
const appRoot = resolve(scriptDirectory, '..')
const sourceRoot = resolve(appRoot, '../admin/src/app/api/mobile/v1')
const wrapperRoot = resolve(appRoot, 'src/app/api/mobile/v1')
const allowedRouteExports = new Set([
  'GET',
  'POST',
  'PUT',
  'PATCH',
  'DELETE',
  'HEAD',
  'OPTIONS',
  'runtime',
  'dynamic',
  'revalidate',
  'fetchCache',
  'preferredRegion',
  'maxDuration',
  'dynamicParams',
])

function fail(message) {
  console.error(`ROUTE_MIRROR_ERROR=${message}`)
  process.exitCode = 1
}

function walkFiles(root) {
  if (!existsSync(root)) return []

  return readdirSync(root, { withFileTypes: true }).flatMap((entry) => {
    const path = resolve(root, entry.name)
    return entry.isDirectory() ? walkFiles(path) : [path]
  })
}

function exportedNames(source) {
  return Array.from(
    source.matchAll(/^export\s+(?:const|async\s+function|function)\s+([A-Za-z_$][\w$]*)/gm),
    (match) => match[1],
  ).sort()
}

function sourceRecords() {
  return walkFiles(sourceRoot)
    .filter((path) => path.endsWith(`${sep}route.ts`))
    .map((path) => ({
      path: relative(sourceRoot, path).split(sep).join('/'),
      exports: exportedNames(readFileSync(path, 'utf8')),
    }))
    .sort((left, right) => left.path.localeCompare(right.path, 'en'))
}

function wrapperRecords() {
  return walkFiles(wrapperRoot)
    .filter((path) => path.endsWith(`${sep}route.ts`))
    .map((path) => {
      const relativePath = relative(wrapperRoot, path).split(sep).join('/')
      const wrapper = readFileSync(path, 'utf8')
      if (/export\s+\*/.test(wrapper)) {
        fail(`EXPORT_STAR:${relativePath}`)
        return null
      }

      const statements = Array.from(
        wrapper.matchAll(/^export\s*\{\s*([^}]+?)\s*\}\s*from\s*['"]([^'"]+)['"]\s*;?\s*$/gm),
      )
      if (statements.length !== 1) {
        fail(`INVALID_WRAPPER:${relativePath}`)
        return null
      }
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
      if (residue) {
        fail(`INVALID_WRAPPER_BODY:${relativePath}`)
        return null
      }

      return {
        path: relativePath,
        exports: [
          ...statement[1]
            .split(',')
            .map((name) => name.trim())
            .filter(Boolean),
          ...exportedNames(wrapper),
        ].sort(),
        sourcePath: statement[2],
      }
    })
    .filter(Boolean)
    .sort((left, right) => left.path.localeCompare(right.path, 'en'))
}

function hashRecords(records) {
  const canonicalStream = records
    .map((record) => `${record.path}\0${record.exports.join(',')}\n`)
    .join('')
  return createHash('sha256').update(canonicalStream).digest('hex')
}

// Preserve the exact historical93 stream AND independently require all three
// approved training execution transports. Unknown additions still fail below.
const executionTransports = new Map([
  ['training/execution/route.ts', ['GET', 'dynamic', 'runtime']],
  ['training/execution/[sessionId]/route.ts', ['GET', 'dynamic', 'runtime']],
  ['training/execution/commands/route.ts', ['POST', 'dynamic', 'runtime']],
])
// C5 (09/12/2026): the Flow's daily opening, one additive GET.
const dailyOpeningRoute = 'conversation/daily-opening/route.ts'
function withoutFlowDailyOpening(records, label) {
  const route = records.find((record) => record.path === dailyOpeningRoute)
  if (JSON.stringify(route?.exports) !== JSON.stringify(['GET', 'dynamic', 'runtime']))
    fail(`${label}_FLOW_DAILY_OPENING_EXPORTS`)
  if (
    label === 'WRAPPER' &&
    route?.sourcePath !== `@/app/api/mobile/v1/${dailyOpeningRoute.slice(0, -3)}`
  )
    fail(`${label}_FLOW_DAILY_OPENING_SOURCE`)
  return records.filter((record) => record.path !== dailyOpeningRoute)
}
const mealReminderRoute = 'conversation/meal-reminders/[noticeId]/route.ts'
function withoutFlowMealReminder(records, label) {
  const route = records.find((record) => record.path === mealReminderRoute)
  if (JSON.stringify(route?.exports) !== JSON.stringify(['GET', 'POST', 'runtime']))
    fail(`${label}_FLOW_MEAL_REMINDER_EXPORTS`)
  if (
    label === 'WRAPPER' &&
    route?.sourcePath !== `@/app/api/mobile/v1/${mealReminderRoute.slice(0, -3)}`
  )
    fail(`${label}_FLOW_MEAL_REMINDER_SOURCE`)
  return records.filter((record) => record.path !== mealReminderRoute)
}
const completeSources = withoutJourneySocialRecords(
    withoutFlowMealReminder(withoutFlowDailyOpening(sourceRecords(), 'SOURCE'), 'SOURCE'),
    'SOURCE',
    fail,
  ),
  completeWrappers = withoutJourneySocialRecords(
    withoutFlowMealReminder(withoutFlowDailyOpening(wrapperRecords(), 'WRAPPER'), 'WRAPPER'),
    'WRAPPER',
    fail,
  )
for (const [label, records] of [
  ['SOURCE', completeSources],
  ['WRAPPER', completeWrappers],
]) {
  console.info(`${label}_COMPLETION_CURRENT_ROUTE_EXPORT_COUNT=${records.length}`)
  if (
    records.length !== 101 ||
    hashRecords(records) !== 'f8c426ceead69e48c7adf898363126003b7f30d6542198b2e2d9f820cf0a4aae'
  )
    fail(`${label}_COMPLETION_CURRENT_STREAM`)
  for (const [path, methods] of completionTransports) {
    const record = records.find((r) => r.path === path)
    if (JSON.stringify(record?.exports) !== JSON.stringify(methods))
      fail(`${label}_COMPLETION_EXPORTS:${path}`)
    if (
      label === 'WRAPPER' &&
      record?.sourcePath !== `@/app/api/mobile/v1/${path.replace(/\.ts$/, '')}`
    )
      fail(`${label}_COMPLETION_SOURCE:${path}`)
  }
}
const currentSources = completeSources.filter((r) => !completionTransports.has(r.path)),
  currentWrappers = completeWrappers.filter((r) => !completionTransports.has(r.path))
for (const [label, records] of [
  ['SOURCE', currentSources],
  ['WRAPPER', currentWrappers],
]) {
  console.info(`${label}_CURRENT_ROUTE_EXPORT_COUNT=${records.length}`)
  if (
    records.length !== 96 ||
    hashRecords(records) !== '41164ab1c4d8cf5f04f7a7d4e12cb8ee8ceffd6f448121c1b6503c3fa465d195'
  )
    fail(`${label}_EXECUTION_CURRENT_STREAM`)
  for (const [path, methods] of executionTransports) {
    const value = records.find((r) => r.path === path)
    if (JSON.stringify(value?.exports) !== JSON.stringify(methods))
      fail(`${label}_EXECUTION_EXPORTS:${path}`)
    if (
      label === 'WRAPPER' &&
      value?.sourcePath !== `@/app/api/mobile/v1/${path.replace(/\.ts$/, '')}`
    )
      fail(`${label}_EXECUTION_SOURCE:${path}`)
  }
}
const sources = currentSources.filter((r) => !executionTransports.has(r.path))
const wrappers = currentWrappers.filter((r) => !executionTransports.has(r.path))
const sourceHash = hashRecords(sources)
const wrapperHash = hashRecords(wrappers)
const invalidSourceExports = sources.flatMap((record) =>
  record.exports.filter((name) => !allowedRouteExports.has(name)),
)
const sourceByPath = new Map(sources.map((record) => [record.path, record]))
const wrapperByPath = new Map(wrappers.map((record) => [record.path, record]))
const extras = wrappers.filter((record) => !sourceByPath.has(record.path))
const omissions = sources.filter((record) => !wrapperByPath.has(record.path))
const exportMismatches = wrappers.filter((wrapper) => {
  const source = sourceByPath.get(wrapper.path)
  return source && JSON.stringify(source.exports) !== JSON.stringify(wrapper.exports)
})
const sourcePathMismatches = wrappers.filter((wrapper) => {
  const expectedSourcePath = `@/app/api/mobile/v1/${wrapper.path.replace(/\.ts$/, '')}`
  return wrapper.sourcePath !== expectedSourcePath
})

console.info(`SOURCE_ROUTE_EXPORT_COUNT=${sources.length}`)
console.info(`SOURCE_ROUTE_INVALID_EXPORT_COUNT=${invalidSourceExports.length}`)
console.info(`SOURCE_ROUTE_EXPORT_STREAM_SHA256=${sourceHash}`)
console.info(`WRAPPER_ROUTE_EXPORT_COUNT=${wrappers.length}`)
console.info(`WRAPPER_ROUTE_EXPORT_STREAM_SHA256=${wrapperHash}`)
console.info(`WRAPPER_ROUTE_EXTRA_COUNT=${extras.length}`)
console.info(`WRAPPER_ROUTE_OMITTED_COUNT=${omissions.length}`)
console.info(`WRAPPER_ROUTE_EXPORT_MISMATCH_COUNT=${exportMismatches.length}`)
console.info(`WRAPPER_ROUTE_SOURCE_PATH_MISMATCH_COUNT=${sourcePathMismatches.length}`)

if (sources.length !== expectedCount) fail(`SOURCE_COUNT:${sources.length}`)
if (wrappers.length !== expectedCount) fail(`WRAPPER_COUNT:${wrappers.length}`)
if (invalidSourceExports.length !== 0) fail(`INVALID_SOURCE_EXPORTS:${invalidSourceExports.length}`)
if (sourceHash !== expectedHash) fail(`SOURCE_HASH:${sourceHash}`)
if (wrapperHash !== expectedHash) fail(`WRAPPER_HASH:${wrapperHash}`)
if (extras.length !== 0) fail(`EXTRA_WRAPPERS:${extras.length}`)
if (omissions.length !== 0) fail(`OMITTED_WRAPPERS:${omissions.length}`)
if (exportMismatches.length !== 0) fail(`EXPORT_MISMATCHES:${exportMismatches.length}`)
if (sourcePathMismatches.length !== 0) fail(`SOURCE_PATH_MISMATCHES:${sourcePathMismatches.length}`)

for (const [surface, currentRecords] of [
  ['SOURCE', sources],
  ['WRAPPER', wrappers],
]) {
  const training = currentRecords.find((record) => record.path === trainingWindowRoute)
  if (JSON.stringify(training?.exports) !== JSON.stringify(['GET', 'dynamic', 'runtime']))
    fail(`${surface}_TRAINING_EXPORTS`)
  // Exact new endpoint only: every original92 path+export remains pinned.
  const records = currentRecords.filter((record) => record.path !== trainingWindowRoute)
  const beforeTrainingHash = hashRecords(records)
  console.info(`${surface}_PRIOR92_ROUTE_EXPORT_COUNT=${records.length}`)
  console.info(`${surface}_PRIOR92_ROUTE_EXPORT_STREAM_SHA256=${beforeTrainingHash}`)
  if (
    records.length !== 92 ||
    beforeTrainingHash !== 'd59c9ee8bdb67a450c40c45bdc4f287233a2fe21aaa531c7ae08c19b23342152'
  )
    fail(`${surface}_PRE_TRAINING_CHANGED`)
  // T48 adds only the cold-origin GET beside the original intake POST.
  // Freeze the full T47 stream before applying any older historical boundary.
  const beforeLinked = records.filter((record) => record.path !== linkedOriginRoute)
  if (
    beforeLinked.length !== 91 ||
    hashRecords(beforeLinked) !== '161783e0c88223e0df8271ed658399734242dcb588e16128a3febd70527379a7'
  )
    fail(`${surface}_PRE_LINKED_ORIGIN_CHANGED`)
  const linkedOrigin = records.find((record) => record.path === linkedOriginRoute)
  if (JSON.stringify(linkedOrigin?.exports) !== JSON.stringify(['GET', 'maxDuration', 'runtime']))
    fail(`${surface}_LINKED_ORIGIN_EXPORTS`)
  const beforeOrigins = beforeLinked.map((record) =>
    record.path === originsRoute
      ? { ...record, exports: record.exports.filter((name) => name !== 'GET') }
      : record,
  )
  const beforeOriginsHash = hashRecords(beforeOrigins)
  console.info(`${surface}_PRE_T48_ROUTE_EXPORT_COUNT=${beforeOrigins.length}`)
  console.info(`${surface}_PRE_T48_ROUTE_EXPORT_STREAM_SHA256=${beforeOriginsHash}`)
  if (beforeOrigins.length !== 91) fail(`${surface}_PRE_T48_COUNT:${beforeOrigins.length}`)
  if (beforeOriginsHash !== '1aee269695cf61901f5ecb802e8509ae9004481024926043353d1f7cf32db9f7')
    fail(`${surface}_PRE_T48_HASH:${beforeOriginsHash}`)
  const question = records.find((record) => record.path === mealQuestionRoute)
  if (
    JSON.stringify(question?.exports) !== JSON.stringify(['GET', 'POST', 'maxDuration', 'runtime'])
  )
    fail(`${surface}_MEAL_QUESTION_EXPORTS:${JSON.stringify(question?.exports)}`)
  // T47 adds exactly GET to one existing path. Every prior method/configuration
  // remains frozen, including all 91 routes before this one additive method.
  const prior91 = beforeOrigins.map((record) =>
    record.path === mealQuestionRoute
      ? { ...record, exports: record.exports.filter((name) => name !== 'GET') }
      : record,
  )
  const prior91Hash = hashRecords(prior91)
  console.info(`${surface}_PRIOR91_ROUTE_EXPORT_COUNT=${prior91.length}`)
  console.info(`${surface}_PRIOR91_ROUTE_EXPORT_STREAM_SHA256=${prior91Hash}`)
  if (prior91.length !== 91) fail(`${surface}_PRIOR91_COUNT:${prior91.length}`)
  if (prior91Hash !== '93200635df44342607fb57b71a1b623e1dbd1ff442f6fdbe5997a9f7fe81dd67')
    fail(`${surface}_PRIOR91_HASH:${prior91Hash}`)
  for (const [path, exports] of intakeTransports) {
    const record = records.find((record) => record.path === path)
    if (JSON.stringify(record?.exports) !== JSON.stringify(exports))
      fail(`${surface}_INTAKE_EXPORTS:${path}:${JSON.stringify(record?.exports)}`)
  }
  const prior88 = prior91.filter((record) => !intakeTransports.has(record.path))
  const prior88Hash = hashRecords(prior88)
  console.info(`${surface}_PRIOR88_ROUTE_EXPORT_COUNT=${prior88.length}`)
  console.info(`${surface}_PRIOR88_ROUTE_EXPORT_STREAM_SHA256=${prior88Hash}`)
  if (prior88.length !== 88) fail(`${surface}_PRIOR88_COUNT:${prior88.length}`)
  if (prior88Hash !== '99623e7e5caf5d3b3df20eeb6bf840e6fb416f5e489498232a0c984a0a6e53b4')
    fail(`${surface}_PRIOR88_HASH:${prior88Hash}`)
  for (const [path, method] of workoutTransports) {
    const record = records.find((record) => record.path === path)
    if (JSON.stringify(record?.exports) !== JSON.stringify([method, 'maxDuration', 'runtime']))
      fail(`${surface}_WORKOUT_EXPORTS:${path}:${JSON.stringify(record?.exports)}`)
  }
  const prior85 = prior88.filter((record) => !workoutTransports.has(record.path))
  const prior85Hash = hashRecords(prior85)
  console.info(`${surface}_PRIOR85_ROUTE_EXPORT_COUNT=${prior85.length}`)
  console.info(`${surface}_PRIOR85_ROUTE_EXPORT_STREAM_SHA256=${prior85Hash}`)
  if (prior85.length !== 85) fail(`${surface}_PRIOR85_COUNT:${prior85.length}`)
  if (prior85Hash !== 'afb3a6182ad8e1335a24edeb3f2394f411ee6935f9994c1ecfb0c164079c3d12')
    fail(`${surface}_PRIOR85_HASH:${prior85Hash}`)
  const nutrition = records.find((record) => record.path === nutritionWindowRoute)
  if (JSON.stringify(nutrition?.exports) !== JSON.stringify(['GET', 'dynamic', 'runtime']))
    fail(`${surface}_NUTRITION_EXPORTS:${JSON.stringify(nutrition?.exports)}`)
  const prior84 = prior85.filter((record) => record.path !== nutritionWindowRoute)
  const prior84Hash = hashRecords(prior84)
  console.info(`${surface}_PRIOR84_ROUTE_EXPORT_COUNT=${prior84.length}`)
  console.info(`${surface}_PRIOR84_ROUTE_EXPORT_STREAM_SHA256=${prior84Hash}`)
  if (prior84.length !== 84) fail(`${surface}_PRIOR84_COUNT:${prior84.length}`)
  if (prior84Hash !== '092bd3ded789b200042cf29119e279e22d6900f8cdc86889108f28d2764673f3')
    fail(`${surface}_PRIOR84_HASH:${prior84Hash}`)
  const prior82 = prior84.filter((record) => !addedReplyRoutes.has(record.path))
  const prior82Hash = hashRecords(prior82)
  console.info(`${surface}_PRIOR82_ROUTE_EXPORT_COUNT=${prior82.length}`)
  console.info(`${surface}_PRIOR82_ROUTE_EXPORT_STREAM_SHA256=${prior82Hash}`)
  if (prior82.length !== 82) fail(`${surface}_PRIOR82_COUNT:${prior82.length}`)
  if (prior82Hash !== '1edcfecc752f7657306d9a4f852c9ff3b37f2770270441a3bb37972366957c98')
    fail(`${surface}_PRIOR82_HASH:${prior82Hash}`)
  const previous = prior82.filter((record) => !addedReadEditRoutes.has(record.path))
  const hash = hashRecords(previous)
  console.info(`${surface}_PRIOR_ROUTE_EXPORT_COUNT=${previous.length}`)
  console.info(`${surface}_PRIOR_ROUTE_EXPORT_STREAM_SHA256=${hash}`)
  if (previous.length !== previousCount) fail(`${surface}_PRIOR_COUNT:${previous.length}`)
  if (hash !== previousHash) fail(`${surface}_PRIOR_HASH:${hash}`)
}

if (!process.exitCode) console.info('ROUTE_MIRROR_STATUS=VERIFIED')
