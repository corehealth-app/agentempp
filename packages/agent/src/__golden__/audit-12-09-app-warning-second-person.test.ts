/**
 * Golden — aviso do cálculo falado com a pessoa (paridade com o WhatsApp).
 *
 * O RELATO (grupo do projeto, 23/10/2026 14:34, Roberto, imagem 00006085):
 * tela "Proposta de refeição" do app, item "carne desfiada com molho e milho",
 * 180 g, "Ainda não calculado: falta uma informação." e, logo abaixo, o texto:
 *   Não consegui identificar "carne desfiada com molho e milho" porque veio com
 *   vários alimentos juntos. Peça pro paciente descrever cada item separado com
 *   a quantidade (ex: "leite 250ml" e "whey 30g"). Não foi possível calcular as
 *   calorias desse item ainda.
 * O texto é do motor compartilhado (meal-pipeline.ts), escrito para o agente do
 * WhatsApp repassar. No app ele chegava cru à pessoa, falando dela na terceira
 * pessoa. Roberto (03/11/2026 08:34): o chat deve ser "como se a pessoa
 * estivesse mesmo conversando com uma pessoa, um treinador/nutricionista".
 *
 * O CONSERTO: a leitura da proposta pelo app (`read-model.ts`, campo
 * `warnings`) passa cada aviso por `patientFacingMealWarning`. O texto do motor
 * não muda: o legado e o `applyMobilePreparedDishEstimate` comparam a frase
 * exata (ver audit-10-04-app-leite-whey.test.ts, que continua com o texto
 * antigo).
 *
 * AS TRÊS FRASES do motor que falam "do paciente" hoje estão travadas abaixo,
 * com o nome do alimento do print e os dois do leite com whey (22/10/2026).
 */
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { patientFacingMealWarning, speaksAboutThePatient } from '../patient-facing-warning'

const PRINT_00006085 =
  'Não consegui identificar "carne desfiada com molho e milho" porque veio com vários alimentos juntos. Peça pro paciente descrever cada item separado com a quantidade (ex: "leite 250ml" e "whey 30g"). Não foi possível calcular as calorias desse item ainda.'

describe('audit 12-09 — aviso do cálculo em segunda pessoa no app', () => {
  it('print 00006085 (23/10/2026 14:34): fala com a pessoa, sem "paciente"', () => {
    const text = patientFacingMealWarning(PRINT_00006085)
    expect(text).toBe(
      'Não consegui identificar "carne desfiada com molho e milho" porque veio com vários alimentos juntos. Descreva cada item separado, com a quantidade (ex: "leite 250ml" e "whey 30g"). Não foi possível calcular as calorias desse item ainda.',
    )
    expect(speaksAboutThePatient(text)).toBe(false)
  })

  it('leite com whey (22/10/2026): o aviso do whey também fala com a pessoa', () => {
    const whey =
      'Não tenho certeza sobre "whey" — esperava um alimento rico em proteína mas o valor encontrado não bate. Peça pro paciente confirmar ou detalhar. Não calculei as calorias desse item ainda.'
    expect(patientFacingMealWarning(whey)).toBe(
      'Não tenho certeza sobre "whey" — esperava um alimento rico em proteína mas o valor encontrado não bate. Confirme ou detalhe o alimento. Não calculei as calorias desse item ainda.',
    )
  })

  it('valor calórico alto demais: "Peça pra ele" vira pedido direto', () => {
    const high =
      'Não tenho certeza sobre "granola" — o valor calórico encontrado parece alto demais pro que o paciente descreveu. Peça pra ele confirmar ou detalhar melhor o alimento. Não calculei as calorias desse item ainda.'
    const text = patientFacingMealWarning(high)
    expect(text).toBe(
      'Não tenho certeza sobre "granola" — o valor calórico encontrado parece alto demais para o que você descreveu. Confirme ou detalhe melhor o alimento. Não calculei as calorias desse item ainda.',
    )
    expect(speaksAboutThePatient(text)).toBe(false)
  })

  it('aviso sem frase conhecida volta igual', () => {
    const other = '"arroz" sem referência verificada.'
    expect(patientFacingMealWarning(other)).toBe(other)
  })

  it('toda frase do motor que fala "do paciente" em user_warnings está coberta', () => {
    // Trava a lista: se o motor ganhar outra frase "Peça pro paciente…", este
    // teste falha até a projeção do app aprender a reescrevê-la.
    const source = readFileSync(join(__dirname, '..', 'meal-pipeline.ts'), 'utf8')
    const userFacing = [...source.matchAll(/`([^`]*Pe[çc]a pr[oa] (?:paciente|ele)[^`]*)`/gu)].map(
      (m) => m[1]!.replace(/\$\{[^}]+\}/gu, 'X'),
    )
    expect(userFacing.length).toBe(3)
    for (const text of userFacing) expect(speaksAboutThePatient(patientFacingMealWarning(text))).toBe(false)
  })
})
