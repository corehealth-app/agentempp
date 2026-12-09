/**
 * Golden — correção digitada no chat do app não vira refeição nova.
 *
 * OS RELATOS (grupo do projeto, frases exatas dos prints e textos colados):
 *   - 16/07/2026 11:05, Roberto, encaminhando a conversa com o agente:
 *       "Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi
 *        q estava escrito pepperoni"
 *       "Digo, salame por calabresa"
 *     Eduardo, 12:40: "o agente removeu corretamente o salame, mas registrou
 *     novamente os outros quatro itens do jantar" (P10-001/002).
 *   - 07/05/2026 10:29, Roberto, print 00003582: "Não é achocolatado quente, é
 *     leite com whey" — a correção somou ao dia (P06-093).
 *   - 25/06/2026 20:24, sócia do Roberto (P09-038) e 10/07/2026 14:53, Roberto
 *     (P09-076): "não, um pão francês" respondendo à pergunta do agente, e
 *     "escrevi que tinha sido grelhado". No app essas respostas curtas também
 *     respondem às perguntas de foto do próprio roteador ("Qual prato era o
 *     seu?"), então NÃO são tratadas como correção (revisão adversarial
 *     09/12/2026, H4): continuam indo ao modelo.
 *
 * NO APP: o roteador das mensagens da conversa (Haiku, conversation-intake-
 * router.ts) só conhecia relato de refeição, relato de treino, pergunta e
 * saudação. Uma frase como a do dia 16/07 podia ser roteada como relato e
 * gravar "calabresa" como alimento novo, em cima do jantar — o mesmo efeito
 * de soma do WhatsApp. O conserto: o roteador devolve `not_reported` com
 * motivo `correction_request` e o Flow responde com o caminho do lápis, sem
 * somar nada. O lápis do item já recalcula a refeição e o dia (edição ligada).
 *
 * O detector é estreito de propósito: um falso positivo deixa de registrar
 * uma refeição nova. Os relatos reais do grupo que NÃO podem ser barrados
 * estão travados no fim (acréscimo do 23/06 e 06/07, e frases de relato).
 *
 * > RC P09-038 — cenário "não, um pão francês" (resposta à pergunta do
 * > agente) NÃO coberto nesta PR: no app vira relato pelo modelo; a correção
 * > pelo chat aplicada ao item é o W5 do plano (pendência da audit 2026-12-09).
 * > RC P09-076 — cenário "escrevi que tinha sido grelhado" variante frase
 * > exata digitada NÃO coberta nesta PR (só existe o áudio; pendência da audit
 * > 2026-12-09).
 */
import { describe, expect, it } from 'vitest'
import { CHAT_RECORD_CORRECTION_REPLY, detectChatRecordCorrection } from '../chat-record-correction'

describe('audit 12-09 — correção pelo chat do app', () => {
  it('16/07/2026 11:05 (P10-001): "Subistitua o pepperoni por calabresa…" é correção', () => {
    expect(
      detectChatRecordCorrection(
        'Subistitua o pepperoni por calabresa no jantar, por favor. Não percebi q estava escrito pepperoni',
      ),
    ).toBe(true)
  })

  it('16/07/2026 11:05 (P10-001): "Digo, salame por calabresa" é correção', () => {
    expect(detectChatRecordCorrection('Digo, salame por calabresa')).toBe(true)
  })

  it('07/05/2026 10:29 (P06-093): "Não é achocolatado quente, é leite com whey" é correção', () => {
    expect(detectChatRecordCorrection('Não é achocolatado quente, é leite com whey')).toBe(true)
  })

  it('outros pedidos de mudar o que já foi registrado', () => {
    for (const text of [
      'apaga o lanche da tarde',
      'Exclui o café de hoje',
      'corrige o almoço, foi só 1 ovo',
      'registrei errado, foi frango grelhado',
      'não era frito, era grelhado',
      'troca o arroz por batata no almoço',
      'Troca o salame pela calabresa',
      'Subistitui pepperoni por calabresa',
      'nao eh pepperoni eh calabresa',
      'quis dizer calabresa',
      'Escrevi errado, é calabresa',
      'cancela o lanche',
      'desfaz o último registro',
    ])
      expect(detectChatRecordCorrection(text), text).toBe(true)
  })

  it('relatos reais e respostas curtas continuam indo ao modelo como relato', () => {
    for (const text of [
      // 23/06/2026 08:37, Roberto (P09-030): acréscimo à refeição.
      'Tem um ovo cozido tb',
      // 06/07/2026 20:52, Roberto (P09-065): "comi mais um pedaço".
      'Comi mais um pedaço de torta',
      // 08/05/2026 21:40 (P06-107): o relato que o agente dobrou.
      '1 sanduíche de pão bola com frango empanado grelhado na air fryer com milho e tomate',
      // 25/06/2026 (P09-038) e respostas às perguntas de foto do roteador (H4).
      'não, um pão francês',
      'Era o de frango com arroz, uns 200 g',
      'Não, só metade do prato',
      'Tinha sido grelhado',
      // Frases da revisão adversarial (H2, H3, M1, M2, M3).
      'Errei a dieta hoje, comi uma coxinha e um refrigerante',
      'Errei feio: 3 fatias de pizza',
      'Comi 2 pães, digo, 3 pães',
      'é... comi um pão com ovo, digo, dois ovos',
      'Não era pra comer mas comi um brigadeiro',
      'Não era muito, uma colher de arroz e um bife',
      'Corri 5 km, na verdade foram 6',
      'Treino de perna, fiz leg press no lugar do agachamento',
      'Lanche: banana com aveia, excluí o açúcar',
      'Pedi pra trocar a batata por salada no restaurante: filé com salada',
      'Não é dia do lixo, é só um pedaço de bolo',
      'Não é muito: 1 colher de arroz, é pouco',
      'acabei de comer pão com ovo, apaga isso de ontem',
      // Relatos do dia a dia que usam palavras próximas.
      'Comi 1 pão, na verdade foram 2',
      'Troquei o arroz por batata doce e comi 150 g',
      'Jantei frango sem a pele e salada',
      'Almocei arroz, feijão, carne desfiada',
      'Leite com whey',
      'Comi pizza de calabresa',
      'Tomei um café sem açúcar',
      'Não comi nada no lanche, só no jantar: arroz e frango',
    ])
      expect(detectChatRecordCorrection(text), text).toBe(false)
  })

  it('a resposta do Flow fala com a pessoa, aponta o lápis e diz que nada foi somado', () => {
    expect(CHAT_RECORD_CORRECTION_REPLY).toMatch(/não somei nada/u)
    expect(CHAT_RECORD_CORRECTION_REPLY).toMatch(/lápis/u)
    expect(CHAT_RECORD_CORRECTION_REPLY).not.toMatch(/paciente|MPP|Roberto/u)
  })
})
