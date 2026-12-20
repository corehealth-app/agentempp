/**
 * Resolução no catálogo de uma leitura da bateria, seguindo o mapeamento do
 * app (`draftFromVisionItems`, o mesmo do BFF): o prefixo "Nx" sai do nome e
 * as gramas continuam as totais da visão; quantidade 0 vira `missing_quantity`
 * e confiança abaixo do limiar (`vision.meal.confidence_threshold`) vira
 * `low_confidence`. Nos dois casos o app não grava direto: o item vai para
 * revisão/pergunta. A bateria ainda calcula as kcal desses itens (quando há
 * gramas) para medir o catálogo, mas marca `portion_question_expected`.
 *
 * Diferença conhecida: o intérprete do BFF pode ainda pedir confirmação por
 * outros motivos (nome sem qualificação, grupo ambíguo); isso não é simulado.
 */
export { loadConfidenceThreshold, resolveReading } from '../../src/lib/vision-battery.js'
