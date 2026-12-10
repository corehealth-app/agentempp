/**
 * Audit 2026-12-10 — C2: comentários recusados como `phantom_food` no staging.
 *
 * Na conta QA, 4 de 28 comentários caíram no texto fixo por "alimento que
 * não foi registrado", com estes itens exatos:
 *   - lanche "pera" (19:49 UTC);
 *   - almoço "bebida achocolatada" (17:50 UTC);
 *   - café "arroz branco cozido, frango grelhado" (12:52 e 13:35 UTC).
 * E 4 como `unsolicited_suggestion`, entre eles o café "maçã, castanha de caju".
 *
 * > RC 12-10 — o texto recusado não fica gravado (a tabela guarda só o motivo),
 * > então os comentários abaixo são os prováveis, não os exatos. O café com
 * > arroz e frango e as quatro recusas `unsolicited_suggestion` NÃO foram
 * > reproduzidos nesta mudança (pendência da audit 2026-12-10).
 */
import { describe, expect, it } from 'vitest'
import {
  type FlowEducationInput,
  type FlowEducationItem,
  flowEducationRefusal,
} from '../flow-registration-education.js'

const item = (
  food_name: string,
  quantity_g: number,
  kcal: number,
  protein_g: number,
  carbs_g: number,
  fat_g: number,
): FlowEducationItem => ({ food_name, quantity_g, kcal, protein_g, carbs_g, fat_g })

const meal = (
  meal_type: 'cafe' | 'almoco' | 'lanche',
  items: FlowEducationItem[],
): FlowEducationInput => ({
  kind: 'meal',
  meal_type,
  items,
  locale: 'pt-BR',
  guidance: 'active',
  recent: [],
})

describe('C2 — a word the listed food implies is not a phantom food', () => {
  it('pera: calling it a fruit is allowed', () => {
    const input = meal('lanche', [item('pera', 130, 74, 0.5, 19.8, 0.2)])
    expect(
      flowEducationRefusal(
        'A pera é uma fruta com fibras que ajudam na saciedade, uma escolha leve para o lanche.',
        input,
      ),
    ).toBeNull()
  })

  it('maçã com castanha de caju: "fruta" is allowed', () => {
    const input = meal('cafe', [
      item('maçã', 130, 73, 0.4, 19.5, 0.3),
      item('castanha de caju', 20, 114, 3.7, 5.8, 9.2),
    ])
    expect(
      flowEducationRefusal(
        'A castanha de caju (3,7 g de proteína) com a maçã junta gordura boa e fruta: um café da manhã que sustenta.',
        input,
      ),
    ).toBeNull()
  })

  it('bebida achocolatada: chocolate, leite e açúcar are what the drink is', () => {
    const input = meal('almoco', [item('bebida achocolatada', 200, 166, 5.2, 28.4, 3.6)])
    expect(
      flowEducationRefusal(
        'A bebida achocolatada junta leite e chocolate e traz 28,4 g de carboidrato, boa parte de açúcar. Como algo ocasional, tudo bem.',
        input,
      ),
    ).toBeNull()
  })

  it('still refuses those words when nothing listed implies them', () => {
    const lunch = meal('almoco', [
      item('arroz branco cozido', 150, 192, 3.8, 42, 0.3),
      item('frango grelhado', 120, 191, 38, 0, 3.8),
    ])
    expect(
      flowEducationRefusal(
        'O frango grelhado (38 g de proteína) sustenta bem; uma fruta completaria o arroz.',
        lunch,
      ),
    ).toBe('phantom_food')
    const pear = meal('lanche', [item('pera', 130, 74, 0.5, 19.8, 0.2)])
    expect(
      flowEducationRefusal('A pera é leve; melhor que um chocolate nesse momento.', pear),
    ).toBe('phantom_food')
    expect(flowEducationRefusal('A pera vai bem com um pouco de leite.', pear)).toBe('phantom_food')
  })
})
