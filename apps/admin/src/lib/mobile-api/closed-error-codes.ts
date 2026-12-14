/** What a server log may say about a refused operation, besides the class of
 * the error: the closed API code and the SQLSTATE kept in `cause`. Never a
 * message, a detail or any other text that came from the database. */
import { MobileApiError } from './http'

const SQLSTATE = /^[0-9A-Z]{5}$/

/** `cause` is never part of a response (see mobileErrorResponse). */
export function keepSqlstate<T extends MobileApiError>(error: T, sqlstate: unknown): T {
  if (typeof sqlstate === 'string' && SQLSTATE.test(sqlstate))
    Object.defineProperty(error, 'cause', { value: Object.freeze({ sqlstate }) })
  return error
}
export function sqlstateOf(error: unknown): string | null {
  const cause = error instanceof MobileApiError ? error.cause : null
  const value = cause && typeof cause === 'object' && 'sqlstate' in cause ? cause.sqlstate : null
  return typeof value === 'string' && SQLSTATE.test(value) ? value : null
}
export function closedErrorCodes(error: unknown) {
  const code = error instanceof MobileApiError ? error.code : null
  const sqlstate = sqlstateOf(error)
  return {
    ...(code !== null && /^[a-z0-9_]{1,80}$/.test(code) ? { error_code: code } : {}),
    ...(sqlstate !== null ? { sqlstate } : {}),
  }
}
