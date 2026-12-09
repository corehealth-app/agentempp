/**
 * Avisos do cálculo de refeição falados COM a pessoa, não SOBRE ela.
 *
 * O motor compartilhado (`calcMealMacros`, meal-pipeline.ts) escreve alguns
 * avisos para o agente do WhatsApp repassar: "Peça pro paciente descrever…".
 * No app esses mesmos textos chegavam direto à tela da pessoa (print do
 * Roberto, 23/10/2026 14:34, imagem 00006085 do grupo). O texto do motor não
 * muda (o legado e o `applyMobilePreparedDishEstimate` comparam a frase
 * exata); o app recebe a versão em segunda pessoa por esta projeção.
 *
 * Só reescreve frases conhecidas. Um aviso que não casa volta igual, e um
 * aviso que ainda fale de "paciente" depois da projeção é sinal de frase nova
 * do motor que precisa entrar aqui (o golden trava as três de hoje).
 */

const REWRITES: ReadonlyArray<readonly [RegExp, string]> = [
  [
    /Peça pro paciente descrever cada item separado com a quantidade/gu,
    'Descreva cada item separado, com a quantidade',
  ],
  [
    /o valor calórico encontrado parece alto demais pro que o paciente descreveu\. Peça pra ele confirmar ou detalhar melhor o alimento\./gu,
    'o valor calórico encontrado parece alto demais para o que você descreveu. Confirme ou detalhe melhor o alimento.',
  ],
  [/Peça pro paciente confirmar ou detalhar\./gu, 'Confirme ou detalhe o alimento.'],
]

export function patientFacingMealWarning(warning: string): string {
  let text = warning
  for (const [pattern, replacement] of REWRITES) text = text.replace(pattern, replacement)
  return text
}

/** Verdadeiro quando o aviso ainda fala da pessoa na terceira pessoa. */
export function speaksAboutThePatient(text: string): boolean {
  return /\bpaciente\b|\bpe[çc]a pra ele\b/iu.test(text)
}
