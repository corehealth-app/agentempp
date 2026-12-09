import { afterEach, describe, expect, it, vi } from 'vitest'
import { profilePhotoIntake, profilePhotoIntakeFetch } from './conversation-intake-profile'

const wait = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

function logged(spy: ReturnType<typeof vi.spyOn>) {
  const call = spy.mock.calls.find(([label]) => label === '[mobile-api] flow_intake_profile')
  if (!call) throw new Error('profile line missing')
  return { raw: call[1] as string, value: JSON.parse(call[1] as string) }
}

describe('flow intake profile', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('returns the handler untouched when disabled', () => {
    const handler = async () => new Response(null, { status: 204 })
    expect(profilePhotoIntake(false, handler)).toBe(handler)
  })

  it('logs per-operation timeline, idle gaps and technical ids only', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => {
        await wait(5)
        return new Response('{"patient_text":"comi uma maçã"}')
      }),
    )
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    const route = profilePhotoIntake(true, async (_request: Request, extra: string) => {
      await profilePhotoIntakeFetch('https://db.example/auth/v1/user')
      await profilePhotoIntakeFetch('https://db.example/rest/v1/rpc/admit_conversation_intake_v1', {
        method: 'POST',
        body: JSON.stringify({ text: 'comi uma maçã' }),
      })
      // Stands in for a model call: no database request is in flight.
      await wait(230)
      await Promise.all([
        profilePhotoIntakeFetch('https://db.example/rest/v1/users?select=id'),
        profilePhotoIntakeFetch('https://db.example/rest/v1/rpc/seal_conversation_intake_v1'),
      ])
      return new Response(extra, { status: 202 })
    })

    const response = await route(
      new Request(
        'https://bff.example/api/mobile/v1/conversation/intakes/3f0c7a52-0d6e-4c39-9d0a-0b9f6a1d2e77?x=comi',
        { headers: { 'x-request-id': 'send-01.post' } },
      ),
      'context',
    )
    expect(response.status).toBe(202)
    expect(await response.text()).toBe('context')

    const { raw, value } = logged(info)
    expect(value.method).toBe('GET')
    expect(value.route).toBe('/api/mobile/v1/conversation/intakes/:id')
    expect(value.status).toBe(202)
    expect(value.request_id).toBe('send-01.post')
    expect(value.db_count).toBe(4)
    expect(value.calls.map((call: { op: string }) => call.op)).toEqual([
      'auth',
      'admit_conversation_intake_v1',
      'users',
      'seal_conversation_intake_v1',
    ])
    const admit = value.calls[1]
    expect(admit.count).toBe(1)
    expect(admit.first_ms).toBeGreaterThanOrEqual(value.calls[0].last_ms - 1)
    expect(admit.last_ms).toBeGreaterThanOrEqual(admit.first_ms)
    expect(value.gaps).toHaveLength(1)
    expect(value.gaps[0].after).toBe('admit_conversation_intake_v1')
    expect(['users', 'seal_conversation_intake_v1']).toContain(value.gaps[0].before)
    expect(value.gaps[0].ms).toBeGreaterThanOrEqual(200)
    expect(value.total_ms).toBeGreaterThanOrEqual(value.gaps[0].ms)
    expect(typeof value.cold).toBe('boolean')
    // Numbers, operation names and technical ids only.
    expect(raw).not.toContain('maçã')
    expect(raw).not.toContain('comi')
    expect(raw).not.toContain('3f0c7a52')
  })

  it('drops a correlation id that is not a plain technical token', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => new Response('{}')),
    )
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    const route = profilePhotoIntake(true, async () => new Response(null, { status: 200 }))
    await route(
      new Request('https://bff.example/api/mobile/v1/conversation/intakes', {
        method: 'POST',
        headers: { 'x-request-id': 'almoço: arroz e feijão' },
      }),
    )
    const { raw, value } = logged(info)
    expect(value.request_id).toBeNull()
    expect(value.tail_ms).toBeNull()
    expect(value.calls).toEqual([])
    expect(raw).not.toContain('arroz')
  })

  it('still logs and rethrows when the handler fails', async () => {
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    const route = profilePhotoIntake(true, async () => {
      throw new Error('boom')
    })
    await expect(
      route(new Request('https://bff.example/api/mobile/v1/conversation/intakes')),
    ).rejects.toThrow('boom')
    expect(logged(info).value.status).toBeNull()
  })

  it('passes a fetch outside a profiled request straight through', async () => {
    const fetcher = vi.fn(async () => new Response('{}'))
    vi.stubGlobal('fetch', fetcher)
    const info = vi.spyOn(console, 'info').mockImplementation(() => {})
    await profilePhotoIntakeFetch('https://db.example/rest/v1/rpc/anything')
    expect(fetcher).toHaveBeenCalledTimes(1)
    expect(info).not.toHaveBeenCalled()
  })
})
