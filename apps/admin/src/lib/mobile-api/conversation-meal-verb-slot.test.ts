/** A same-day report opened by a meal verb names its meal (10/12/2026). */
import { describe, expect, it } from 'vitest'
import { conversationSameDayMealSlotByVerb } from './conversation-meal-interpretation-contracts'

describe('conversationSameDayMealSlotByVerb', () => {
  it.each([
    ['almocei 150 g de arroz', 13, 'almoco'],
    ['Almocei arroz', 10, 'almoco'],
    ['Jantei 2 ovos', 20, 'jantar'],
    ['jantei 2 ovos', 17, 'jantar'],
    ['hoje jantei 1 sopa', 21, 'jantar'],
    ['Hoje, eu lanchei 1 banana', 16, 'lanche'],
    ['eu lanchei 1 iogurte', 9, 'lanche'],
    ['acabei de almoçar 1 bife', 12, 'almoco'],
    ['Acabei de jantar uma sopa', 19, 'jantar'],
    ['acabei de lanchar um pão', 15, 'lanche'],
    ['ceei 1 maçã', 22, 'ceia'],
    ['  almocei 2 ovos', 14, 'almoco'],
    ['jantei isso\nfoto do prato', 20, 'jantar'],
    ['almocei 2 ovos', 23, 'almoco'],
  ] as const)('%s at %sh → %s', (text, hour, slot) => {
    expect(conversationSameDayMealSlotByVerb(text, hour)).toBe(slot)
  })
  it.each([
    ['comi 2 ovos', 13],
    ['não jantei 2 ovos', 20],
    ['comi 2 ovos e jantei 1 sopa', 20],
    ['no almoço comi arroz', 13],
    ['almoçamos 2 pizzas', 13],
    ['almocinho de 2 ovos', 13],
    ['jantares 2', 20],
    ['vou jantar 2 ovos', 20],
    ['', 13],
    // Found by the independent review (10/12/2026).
    ['jantei 2 ovos', 8],
    ['jantei 2 ovos', 0],
    ['jantei 2 ovos', 16],
    ['almocei 2 ovos', 9],
    ['lanchei 1 banana', 8],
    ['ceei 1 maçã', 18],
    ['Jantei ontem 2 ovos', 20],
    ['almocei 2 ovos anteontem', 13],
    ['Café: pão\njantei arroz', 20],
    ['comi pão às 8h\njantei arroz', 20],
    ['Jantei não, comi 2 ovos', 20],
    ['jantei nem 1 ovo', 20],
    ['jantei 2 ovos', 24],
    ['jantei 2 ovos', Number.NaN],
  ] as const)('no slot: %s at %sh', (text, hour) => {
    expect(conversationSameDayMealSlotByVerb(text, hour)).toBeUndefined()
  })
})
