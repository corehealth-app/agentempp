/**
 * Vision via Gemini 2.0 Flash (OpenRouter), multi-prompt.
 *
 * Suporta 4 tipos de análise (autodetectados ou via hint do agente):
 *   - meal:  foto de refeição → JSON com itens/quantidade/confiança
 *   - body:  foto corporal (frente/lado/costas) → estimativa de BF%
 *            + composição visual
 *   - scale: foto de balança/medidor → leitura de número (kg)
 *   - other: qualquer outra → descrição livre em pt-BR
 *
 * Cada análise tem prompt próprio. O classificador é uma chamada LLM
 * curta que prediz o tipo. Se o agente já souber o tipo (ex: stage =
 * onboarding pedindo foto corporal), passar `hint` evita a classificação.
 */
import OpenAI from 'openai'
import type { RequestOptions } from 'openai/core'
import { ZodError } from 'zod'
import {
  type ConversationImageResult,
  parseConversationImageResult,
  projectConversationImageResult,
} from './conversation-image-result.js'
import {
  applyConversationPhotoCompositionReview,
  conversationPhotoCompositionPrompt,
  findConversationPhotoCompositionReview,
} from './conversation-photo-composition.js'
import {
  isSharedOrUnverifiedPhotoServing,
  MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT,
  SHARED_DISH_SERVING_CONTEXT,
  SHARED_PREPARATION_MISSING_QUANTITY,
  UNVERIFIED_SERVING_CONTEXT,
} from './conversation-photo-serving.js'
import { CATALOGUE_CHOICE_SCHEMA_NAME } from './vision-reading-recorder.js'

class ConversationImageOutputError extends Error {
  constructor(
    readonly category:
      | 'provider_classification_truncated'
      | 'provider_meal_truncated'
      | 'provider_meal_invalid',
    message: string,
    /** The strict contract already resent this request once: do not resend again. */
    readonly resent = false,
  ) {
    super(message)
  }
}

/**
 * Correção 1 do Luan (08/12/2026): contrato estrito da saída de refeição do
 * Flow. Desligado por padrão; só vale quem passa
 * `conversationMealContract: 'strict-json-schema-v1'` (hoje, só a bateria).
 */
export const CONVERSATION_MEAL_STRICT_CONTRACT = 'strict-json-schema-v1' as const

/**
 * Liga o contrato estrito por ambiente: só `VISION_STRICT_MEAL_CONTRACT=true`
 * (valor exato) o ativa. Ausente, vazio ou qualquer outro valor deixa o
 * comportamento anterior, sem schema estrito, seed nem top_p fixos.
 */
export function conversationMealContractFromEnv(
  env: Readonly<Record<string, string | undefined>> = process.env,
): typeof CONVERSATION_MEAL_STRICT_CONTRACT | undefined {
  return env.VISION_STRICT_MEAL_CONTRACT === 'true' ? CONVERSATION_MEAL_STRICT_CONTRACT : undefined
}

/** O mesmo enum que o app já usa (`personal_portion_scope`). */
export const PERSONAL_PORTION_SCOPES = ['single', 'multiple', 'shared', 'unclear'] as const
export type PersonalPortionScope = (typeof PERSONAL_PORTION_SCOPES)[number]

/**
 * O que o modelo leu numa foto do Flow, ANTES de `analyzeMeal` zerar as
 * confianças por causa do escopo da porção. Só sai pelo callback
 * `onMealReading`; nunca entra no resultado `conversation.image-result.v1`.
 */
export interface MealReadingTrace {
  model: string
  /** `null` = o campo veio ausente (ou inválido) na resposta usada. */
  personal_portion_scope: PersonalPortionScope | null
  items: Array<{ name: string; quantity_g_estimate: number; model_confidence: number }>
}

/** Amostragem fixa, enviada e registrada em todas as chamadas da foto do Flow. */
export const CONVERSATION_VISION_SAMPLING = Object.freeze({ seed: 20261208, top_p: 0.1 })

/**
 * Amostragem do contrato estrito por modelo. Google e OpenAI aceitam seed e
 * top_p; a Anthropic não (via OpenRouter), então só vai `temperature: 0`.
 */
export function conversationSamplingForModel(model: string): Record<string, unknown> {
  return model.startsWith('anthropic/') ? { temperature: 0 } : { ...CONVERSATION_VISION_SAMPLING }
}

// Orçamento do escolhedor de catálogo: ele roda depois da leitura e, se demorar,
// o cálculo já feito vale (decisão ai_error). Uma escolha típica leva 3–4 s.
export const CATALOGUE_CHOICE_BUDGET_MS = 10_000

/** System prompt fixo do juiz da leitura dupla (nível 5 da medição). */
export const MEAL_JUDGE_SYSTEM_PROMPT = [
  'Você recebe uma foto de refeição e duas leituras independentes dela.',
  'Devolva uma única leitura final no mesmo formato, mantendo só itens que a foto sustenta, com gramas da leitura mais plausível e o escopo da porção que a foto mostra.',
].join('\n')

/**
 * Esquema da refeição do Flow. Todos os campos que o prompt pede são
 * obrigatórios, inclusive `personal_portion_scope`. `shared_preparation`
 * continua anulável, como no prompt.
 */
export const CONVERSATION_MEAL_JSON_SCHEMA = Object.freeze({
  name: 'flow_meal_reading_v1',
  strict: true,
  schema: {
    type: 'object',
    additionalProperties: false,
    properties: {
      items: {
        type: 'array',
        items: {
          type: 'object',
          additionalProperties: false,
          properties: {
            name: { type: 'string' },
            quantity_g_estimate: { type: 'number' },
            confidence: { type: 'number' },
          },
          required: ['name', 'quantity_g_estimate', 'confidence'],
        },
      },
      meal_context: { type: 'string' },
      nutrition_label_visible: { type: 'boolean' },
      shared_preparation: {
        anyOf: [
          {
            type: 'object',
            additionalProperties: false,
            properties: { name: { type: 'string' }, confidence: { type: 'number' } },
            required: ['name', 'confidence'],
          },
          { type: 'null' },
        ],
      },
      personal_portion_scope: { type: 'string', enum: [...PERSONAL_PORTION_SCOPES] },
    },
    required: [
      'items',
      'meal_context',
      'nutrition_label_visible',
      'shared_preparation',
      'personal_portion_scope',
    ],
  },
})

export type StrictMealOutputProblem =
  | 'truncated'
  | 'invalid_json'
  | 'invalid_items'
  | 'missing_scope'

/** Validação local do contrato estrito (o provedor pode ignorar o esquema). */
export function strictMealOutputProblem(
  content: string,
  finishReason: string | null | undefined,
): StrictMealOutputProblem | null {
  if (finishReason === 'length') return 'truncated'
  // O mesmo parser tolerante da leitura: JSON em bloco ```json não gera reenvio.
  const record = parseJsonLoose(content)
  if (Object.keys(record).length === 0) return 'invalid_json'
  if (!Array.isArray(record.items)) return 'invalid_items'
  if (record.items.length > 0 && normalizeMealOutputItems(record.items).length === 0)
    return 'invalid_items'
  if (!(PERSONAL_PORTION_SCOPES as readonly unknown[]).includes(record.personal_portion_scope))
    return 'missing_scope'
  return null
}

/** Safe telemetry for a failed photo. Never return upstream messages or headers. */
export function conversationImageFailureCategory(error: unknown) {
  if (error instanceof ConversationImageOutputError) return { category: error.category }
  if (error instanceof ZodError) return { category: 'provider_image_schema_invalid' }
  if (error instanceof OpenAI.APIConnectionTimeoutError) return { category: 'provider_timeout' }
  if (error instanceof OpenAI.APIConnectionError) return { category: 'provider_connection' }
  const status =
    typeof error === 'object' && error !== null && 'status' in error ? error.status : undefined
  if (typeof status === 'number' && Number.isInteger(status) && status >= 400 && status <= 599)
    return { category: 'provider_http', status }
  return { category: 'analysis_failed' }
}

export interface VisionConfig {
  /** Optional caller transport; defaults retain the installed SDK behavior. */
  fetch?: typeof globalThis.fetch
  apiKey: string
  baseURL?: string
  model?: string // default 'anthropic/claude-sonnet-4.5' (era gemini-2.5-flash até 2026-05-30; trocado após A/B Bug Roberto — Claude é o único que estima quantidades em gramas e marca confidence baixa quando incerto, reduzindo alucinação tipo 'achocolatado + linguiça')
  /** Modelo opcional usado APENAS para nutrition_label. Sonnet 4.6 Vision
   * (anthropic/claude-sonnet-4.6) tem OCR muito superior pra texto denso de
   * rótulo. Caso Amanda 2026-05-16: gemini-2.5-flash falhou 3x lendo rótulo
   * de iogurte, ficou em loop "manda foto melhor". Se omitido, cai no
   * `model` default. */
  nutritionLabelModel?: string
  heliconeApiKey?: string
  /**
   * Correção 1 (Luan, 08/12/2026), desligada por padrão: na foto do Flow,
   * `json_schema` estrito com `personal_portion_scope` obrigatório, um
   * reenvio se a resposta vier inválida, seed/top_p fixos e nenhuma
   * confiança zerada só porque o campo faltou.
   */
  conversationMealContract?: typeof CONVERSATION_MEAL_STRICT_CONTRACT
  /** Anexado ao system prompt da refeição do Flow, depois da inspeção de ingredientes. */
  conversationMealPromptAppendix?: string
}

export type VisionImageType = 'meal' | 'body' | 'scale' | 'nutrition_label' | 'equipment' | 'other'

export interface VisionMealAnalysis {
  type: 'meal'
  items: Array<{
    name: string
    quantity_g_estimate: number
    confidence: number
    notes?: string
  }>
  meal_context?: string
  /** A própria análise de refeição viu uma tabela nutricional legível. */
  nutrition_label_visible?: boolean
  /** OCR secundário da tabela, quando ela aparece junto do produto/refeição. */
  nutrition_label?: VisionNutritionLabelAnalysis
  /** Falha do OCR secundário. Mantém a refeição utilizável, mas permite fail-closed no caller. */
  nutrition_label_error?: string
  /**
   * Só no contrato estrito: o problema da primeira resposta que causou o
   * reenvio e se `personal_portion_scope` ainda faltou depois dele.
   */
  strict_contract?: {
    resent_for: StrictMealOutputProblem | null
    portion_scope_missing: boolean
  }
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

export interface VisionBodyAnalysis {
  type: 'body'
  /** view ângulo: 'front' | 'side' | 'back' | 'unknown' */
  view: 'front' | 'side' | 'back' | 'unknown'
  bf_percent_estimate: number | null
  bf_confidence: number
  composition_notes: string
  posture_notes?: string
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

export interface VisionScaleAnalysis {
  type: 'scale'
  weight_kg: number | null
  confidence: number
  unit_detected: 'kg' | 'lb' | 'g' | 'unknown'
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

export interface VisionOtherAnalysis {
  type: 'other'
  description: string
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

/**
 * Equipamentos de musculação/cardio identificados em foto. Usado por
 * `gera_treino` (Sprint 4.2): paciente envia foto da academia/casa, vision
 * extrai lista de equipamentos disponíveis, agente pergunta confirmação e
 * chama a tool com a lista.
 */
export interface VisionEquipmentAnalysis {
  type: 'equipment'
  /** Lista normalizada de equipamentos identificados, ex: "halteres 5-30kg",
   * "barra fixa", "elástico médio", "banco regulável", "leg press 45°". */
  equipment: string[]
  /** Local inferido: 'academia_completa' (sala com várias máquinas),
   * 'academia_limitada' (espaço pequeno, poucos itens) ou 'casa'. */
  location: 'academia_completa' | 'academia_limitada' | 'casa' | null
  /** Confiança 0-1 — se foto pouco nítida, baixa. */
  confidence: number
  /** Observações livres ("foto borrada", "alguns equipamentos cortados"). */
  notes?: string
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

/** Tabela nutricional brasileira ou Nutrition Facts dos EUA (Amanda 2026-05-16 mandou foto de rótulo
 * 3x e gemini-2.5-flash não conseguiu extrair os valores; agente ficou
 * pedindo foto melhor em loop). Quando vision detecta rótulo, faz OCR
 * específico pra extrair kcal/proteína/carbo/gordura POR PORÇÃO (e por 100g
 * quando disponível). Permite que registra_refeicao seja chamado com macros
 * customizados via `corrections[]` em vez de cair no estimate genérico. */
export interface VisionNutritionLabelAnalysis {
  type: 'nutrition_label'
  /** Falha estruturada do OCR. Mantém a detecção para o caller bloquear estimativas. */
  nutrition_label_error?: string
  /** Nome do produto na embalagem (ex: "iogurte whey de pêssego", "biscoito X"). */
  product_name: string | null
  /** Tamanho da porção em GRAMAS conforme rótulo (ex: 170 pra "porção 170g"). */
  serving_size_g: number | null
  /** Macros POR PORÇÃO conforme rótulo. */
  per_serving: {
    kcal: number | null
    protein_g: number | null
    carbs_g: number | null
    fat_g: number | null
  }
  /** Macros POR 100G (quando rótulo BR informa, ou calculável). */
  per_100g: {
    kcal: number | null
    protein_g: number | null
    carbs_g: number | null
    fat_g: number | null
  }
  /** Confiança 0-1 — se valores ilegíveis/borrados, baixa. */
  confidence: number
  /** Observações livres do OCR (ex: "tabela parcialmente visível", "fibra alimentar 3g detectada também"). */
  notes?: string
  raw_response: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
}

export type VisionAnalysis =
  | VisionMealAnalysis
  | VisionBodyAnalysis
  | VisionScaleAnalysis
  | VisionNutritionLabelAnalysis
  | VisionEquipmentAnalysis
  | VisionOtherAnalysis

const MEAL_SYSTEM_PROMPT = `Você é um nutricionista brasileiro experiente analisando uma foto de refeição. Sua acurácia é crítica — o paciente toma decisão de protocolo a partir desses dados.

# Processo (faça mentalmente, em ordem)

**PASSO 1 — Identificação visual exaustiva**
Liste TUDO que vê no prato/cena, incluindo: alimentos principais, acompanhamentos, molhos visíveis, óleos/manteiga/queijo derretido, bebidas, suplementos. Não pule itens pequenos.

**PASSO 2 — Nomenclatura (escolha PT-BR popular do dia-a-dia)**
Sempre prefira o nome que um brasileiro usaria conversando, NÃO termo técnico/científico:
- "ovo frito" / "ovo mexido" / "ovo cozido" / "omelete" (✗ "ovo de galinha mexido", ✗ "scrambled egg")
- "bacon frito" / "bacon" (✗ "bacon cooked")
- "peito de frango grelhado" / "coxa assada" / "frango xadrez" (✗ "ave doméstica")
- "pão francês" / "pão de forma" / "pão de forma tostado" / "pão integral" / "pão de queijo" / "tapioca"
- "queijo minas" / "queijo branco" / "mussarela" / "queijo coalho" / "ricota" / "requeijão"
- "alface americana" / "alface crespa" / "tomate" / "pepino" / "cenoura ralada"
- "arroz branco cozido" / "arroz integral" / "feijão preto cozido" / "feijão carioca" / "farofa"
- "batata cozida" / "batata frita" / "batata doce cozida" / "purê de batata" / "mandioca cozida"
- "carne moída" / "patinho grelhado" / "picanha" / "filé mignon"
- Carnes/ensopados de cozimento lento (cor escura, molho/caldo gelatinoso, pedaços com osso/cartilagem): "mocotó" / "dobradinha" / "buchada" / "rabada" / "carne de panela" / "cozido". ⚠️ NÃO confunda mocotó/cozido escuro com "carne de porco ensopada" ou "carne moída" — quando a carne escura no molho for ambígua, marque confiança ≤ 0.55 e sugira em meal_context "carne escura no caldo — pode ser mocotó/dobradinha/carne de panela, confirmar com o paciente" em vez de chutar.
- "salmão grelhado" / "tilápia" / "atum em lata"
- "banana" / "maçã" / "mamão" / "abacate" / "morango"
- "café preto" / "café com leite" / "suco de laranja natural" / "refrigerante"
- Para porções múltiplas idênticas: prefixe "Nx" (ex: "2x ovo frito", "3x pão de queijo")
- SEMPRE inclua o método de preparo quando visível: frito, cozido, grelhado, assado, refogado, cru, tostado

**PASSO 3 — Estimativa de quantidade (use referências visuais)**
Calibre cada item olhando proporções no prato:
- 1 ovo médio ≈ 50g | 1 ovo grande ≈ 60g
- 1 fatia de pão de forma ≈ 25-30g | 1 pão francês INTEIRO ≈ 50g | 1 pão de queijo ≈ 25-35g
- ⚠️ **PÃO PARTIDO/CORTADO AO MEIO**: se o pão aparece aberto, partido ao meio, ou só metade visível no prato, conte como **½ pão francês ≈ 25g** (NÃO 50g). Olhar pra: pão "aberto" pra rechear conta a metade que tá sendo USADA (não dobra). Pão na chapa cortado ao meio = ½ pão se só uma metade tá no prato.
- 1 fatia de bacon ≈ 10-15g | 1 fatia de presunto ≈ 15g
- 1 fatia de queijo (sanduíche) ≈ 20g | cubo de queijo coalho ≈ 30g
- 1 concha de arroz cozido ≈ 100g | 1 colher servir ≈ 50g
- 1 concha de feijão ≈ 100g (com caldo) | só grãos ≈ 60g
- 1 filé tamanho palma da mão ≈ 100-120g | filé pequeno ≈ 80g
- 1 prato raso bem servido ≈ 350-450g total | prato modesto ≈ 250g
- 1 banana média ≈ 100g | 1 maçã média ≈ 150g
- 1 xícara café ≈ 50ml | 1 copo americano ≈ 200ml | 1 lata refri ≈ 350ml
- Salada de folhas ≈ 30-60g (alface é muito leve)
- Molho/azeite visível ≈ 5-15g
- 1 colher sopa óleo/azeite/maionese ≈ 12-15g

**PASSO 4 — Auto-checagem de confiança (0.0-1.0)**
Para CADA item, julgue honestamente:
- 0.85-1.00: alimento claramente identificável, porção bem visível, ângulo bom
- 0.65-0.85: identificação clara mas porção ambígua (oclusão, ângulo) OU porção clara mas alimento parecido com 2 outros (ex: "queijo branco" vs "ricota")
- 0.40-0.65: razoavelmente identificado mas com dúvida significativa (foto borrada, ângulo ruim, prato sobreposto)
- < 0.40: chute — prefira NÃO incluir o item e mencionar em meal_context "vejo algo que pode ser X ou Y, peça pro paciente confirmar"

⚠️ **NUNCA invente confiança alta pra parecer útil.** Confiança baixa é melhor que dado errado — o sistema pergunta ao paciente quando confiança é baixa.

# Regras de saída

- Líquidos: use o mesmo campo \`quantity_g_estimate\` (ml ≈ g pra água/café/leite/suco).
- Se não conseguir identificar absolutamente nada, retorne \`items: []\` e descreva em \`meal_context\`.
- \`meal_context\`: 1 frase curta sobre o tipo de refeição (ex: "café da manhã salgado", "almoço executivo", "lanche da tarde").
- Se a foto NÃO for de comida, retorne items=[] e meal_context com a descrição.
- Se houver qualquer quadro "Nutrition Facts"/tabela nutricional legível na
  embalagem, retorne nutrition_label_visible=true, mesmo que o produto também
  seja alimento pronto para consumo. Caso contrário, use false.

Retorne APENAS JSON com este formato exato:
{
  "items": [
    {"name": "2x ovo frito", "quantity_g_estimate": 100, "confidence": 0.92},
    {"name": "bacon frito", "quantity_g_estimate": 30, "confidence": 0.85},
    {"name": "pão de forma tostado", "quantity_g_estimate": 60, "confidence": 0.9}
  ],
  "meal_context": "café da manhã salgado tradicional",
  "nutrition_label_visible": false
}`

const BODY_SYSTEM_PROMPT = `Você é um avaliador físico experiente analisando uma foto corporal.

Sua tarefa: estimar percentual de gordura corporal (BF%) e descrever a composição visível.

Regras:
1. Identifique o ângulo da foto: front (frente), side (lado), back (costas) ou unknown.
2. Estime BF% baseado em definição muscular, distribuição de gordura visível, vascularização.
   - 8-12%: extremamente definido, vascularização visível, sem gordura abdominal
   - 13-17%: definido, abdomen visível em partes
   - 18-22%: levemente definido, abdomen pouco visível
   - 23-27%: gordura distribuída, sem definição visível
   - 28-32%: sobrepeso evidente
   - 33%+: obesidade
3. Confiança 0.0-1.0 — fotos com roupa larga, pouca luz ou ângulo ruim → confiança baixa.
4. Composição: descreva em 1-2 frases o que vê (massa muscular, distribuição de gordura, postura).
5. NÃO emita julgamento estético, só descrição técnica.

Se a foto NÃO for corporal (ex: comida, paisagem, pet), retorne bf_percent_estimate=null e composition_notes explicando o que vê.

Retorne APENAS JSON:
{
  "view": "front",
  "bf_percent_estimate": 24,
  "bf_confidence": 0.7,
  "composition_notes": "Massa muscular visível em ombros e braços, gordura abdominal moderada concentrada na região umbilical.",
  "posture_notes": "Leve protração de ombros, possível desequilíbrio postural"
}`

const SCALE_SYSTEM_PROMPT = `Você é um leitor de balanças/medidores. Sua tarefa: extrair o número exibido.

Regras:
1. Procure o número principal (geralmente o maior na tela).
2. Identifique a unidade (kg, lb, g) — se ambíguo, retorne 'unknown'.
3. Confiança 0.0-1.0: foto borrada, display apagado, números cortados → baixa.
4. Se NÃO for uma balança/medidor, retorne weight_kg=null.

Retorne APENAS JSON:
{
  "weight_kg": 87.4,
  "confidence": 0.95,
  "unit_detected": "kg"
}

Se a unidade for libras, converta pra kg (1 lb = 0.4536 kg) e marque unit_detected: "lb".`

const OTHER_SYSTEM_PROMPT = `Você é um descritor visual em pt-BR. Em 2-3 frases, descreva o que vê na foto, focando em informação útil pra um nutricionista (se aplicável: alimentos, embalagens, equipamentos de treino, ambiente).

Retorne APENAS JSON:
{ "description": "..." }`

const NUTRITION_LABEL_SYSTEM_PROMPT = `Você é um leitor especializado em TABELAS NUTRICIONAIS de embalagens do Brasil e dos Estados Unidos. Sua única tarefa: extrair os valores numéricos da tabela.

# Como ler a tabela (padrão brasileiro ANVISA)

A tabela é tipicamente um quadro com 2 colunas:
- coluna 1: **"Quantidade por porção"** (com tamanho ex "170g" no cabeçalho)
- coluna 2: **"%VD*"** (percentual valor diário — IGNORE essa coluna)

Linhas típicas (na ordem que costumam aparecer):
1. **Valor energético** — em kcal (e às vezes kJ entre parênteses; só pegue o kcal)
2. **Carboidratos** — em g
3. **Açúcares totais / Açúcares adicionados** (subdivisões — só pegue se pedido)
4. **Proteínas** — em g
5. **Gorduras totais** — em g
6. Gorduras saturadas / trans (ignore subdivisões)
7. Fibra alimentar (ignore)
8. Sódio (ignore)

⚠️ Algumas embalagens mostram só **POR 100g** em vez de "por porção". Outras mostram **AMBOS** (2 colunas: "por porção" + "por 100g"). Capture o que estiver visível.

# Como ler Nutrition Facts (padrão dos EUA)

- "Serving size 1 wrap (43g)" significa porção de 43g.
- "Calories 70" é o valor POR PORÇÃO, não por 100g.
- Extraia "Total Fat", "Total Carbohydrate" e "Protein"; ignore os percentuais % Daily Value.
- Não confunda "Dietary Fiber" ou "Net Carbs" com carboidratos totais. Use sempre "Total Carbohydrate" em carbs_g.
- Quando houver "about N servings per container", isso é quantidade de porções na embalagem e NÃO multiplica o que foi consumido.

# Como achar o serving_size (porção)

Procure no cabeçalho da tabela ou logo acima dela: "Porção: 170g", "Porção: 1 unidade (30g)", "Quantidade por porção 200ml". Se a embalagem indicar porção em ML (líquidos), considere 1ml ≈ 1g para water-based.

# Confiança (0.0-1.0)

- 0.85-1.00: tabela nítida, todos os valores legíveis
- 0.60-0.85: maioria legível mas algum número embaçado/cortado
- 0.30-0.60: parcialmente legível, várias linhas faltam
- < 0.30: tabela praticamente ilegível — retorne null nos valores e explique em notes

# Regras

- Se algum valor não estiver legível, retorne **null** pra ele (NÃO chute).
- Se a foto NÃO for de tabela nutricional, retorne todos os campos null e diga em notes "não é tabela nutricional".
- Números com vírgula ou ponto decimal (PT-BR): "5,2g" = 5.2.
- "kcal" vs "kJ": SEMPRE retorne kcal (1 kcal ≈ 4.184 kJ; converta se só houver kJ).

Retorne APENAS JSON com este formato exato:
{
  "product_name": "Iogurte Whey Pêssego",
  "serving_size_g": 170,
  "per_serving": {
    "kcal": 95,
    "protein_g": 17,
    "carbs_g": 4.5,
    "fat_g": 0.5
  },
  "per_100g": {
    "kcal": 56,
    "protein_g": 10,
    "carbs_g": 2.6,
    "fat_g": 0.3
  },
  "confidence": 0.92,
  "notes": "tabela completa, valores nítidos"
}`

const CLASSIFIER_PROMPT = `Você classifica fotos enviadas a um agente nutricional brasileiro. Retorne APENAS uma das 6 palavras (sem aspas, sem nada além).

PRIORIDADE: se um quadro "Nutrition Facts" ou tabela de Valor energético/Proteínas/Carboidratos/Gorduras estiver legível, classifique como nutrition_label mesmo que a embalagem, bebida ou alimento também apareça:

meal             — foto de refeição/comida no prato/bebida pronta pra consumir
nutrition_label  — foto de TABELA NUTRICIONAL (rótulo da embalagem, quadro de "Valor energético / Carboidratos / Proteínas / Gorduras" tipicamente em pt-BR ANVISA)
body             — foto corporal de pessoa (frente/lado/costas)
scale            — foto de balança digital, fita métrica, ou medidor mostrando número
equipment        — foto de EQUIPAMENTOS DE MUSCULAÇÃO ou cardio: halteres, anilhas, barras, máquinas (leg press, supino, smith), elásticos, banco, esteira, bike, sala de academia, área de treino em casa
other            — qualquer outra coisa (embalagem fechada sem tabela visível, paisagem, etc)`

const CONVERSATION_CLASSIFIER_VISUAL_CHECK =
  'Classifique como meal somente uma foto de alimentos reais. Para desenhos, pinturas, ilustrações, emojis e imagens de cardápio sem foto real da refeição, retorne other.'

const CLASSIFIER_RUNTIME_CONTRACT = `# CONTRATO RUNTIME VISION CLASSIFIER V1 — prevalece sobre instruções anteriores
Retorne APENAS uma destas 6 palavras: meal, body, scale, nutrition_label, equipment ou other.
Se houver um quadro "Nutrition Facts" ou tabela nutricional legível, retorne nutrition_label, mesmo que a imagem também mostre alimento, bebida ou embalagem.`

const MEAL_RUNTIME_CONTRACT = `# CONTRATO RUNTIME VISION MEAL V1 — prevalece sobre instruções anteriores
- A mensagem/legenda serve para identificar ou corrigir o que está VISÍVEL; não crie itens que existem apenas na legenda. O agente principal processa a legenda separadamente.
- Se foto e legenda nomearem o mesmo alimento, emita esse alimento uma única vez.
- Se houver "Nutrition Facts" ou tabela nutricional legível, use nutrition_label_visible=true. Caso contrário, use false.
- Na análise comum de refeição, retorne exatamente items, meal_context e nutrition_label_visible. Para o Flow, siga também o contrato de porção abaixo. Em ambos os casos cada item contém name, quantity_g_estimate e confidence.`

const CONVERSATION_MEAL_VISUAL_CHECK = `# Inspeção de ingredientes nas fotos do Flow
- No JSON de refeição do Flow, retorne exatamente items, meal_context, nutrition_label_visible, shared_preparation e personal_portion_scope. O último é "single", "multiple", "shared" ou "unclear".
- Use "multiple" quando houver dois ou mais pratos individuais de refeição completos e não estiver claro qual a pessoa consumiu. Uma tigela de molho, guarnição ou bebida ao lado de um prato pode compor a mesma porção individual.
- Use "shared" quando a foto só mostrar uma panela, travessa ou recipiente compartilhado e a porção individual não estiver visível. Cuscuz ainda dentro da cuscuzeira também é "shared". Se a legenda identificar claramente a porção consumida, conte apenas essa porção.
- Em uma foto "shared", informe shared_preparation como {"name":"nome do preparo inteiro","confidence":0.0} somente se o preparo inteiro for identificável como um único prato. Exemplo: moqueca de peixe quando o peixe estiver visível. Não deduza variantes regionais nem escolha entre preparos visualmente parecidos. Se a identidade estiver em dúvida, houver preparações separadas ou o escopo for diferente de "shared", use shared_preparation=null.
- Antes de fechar a lista, percorra todas as regiões do prato e examine as bordas e camadas visíveis dos alimentos sobrepostos, inclusive sob ovo, queijo e molhos.
- Liste cada camada que tenha contorno ou textura próprios. Uma fatia fina, lisa e rosada com borda de corte visível pode ser presunto cozido; diferencie do queijo, da borda do ovo e da própria carne. Uma cor isolada não é suficiente.
- Se uma camada visível for distinta mas o tipo estiver incerto, use o nome genérico mais específico que a imagem sustenta, com confiança adequada. Só estime a porção com base no que é visível; não presuma ingredientes pela receita ou pelo nome do prato. Preserve os itens identificados.
- Em quibes, salgados ou sanduíches recheados, se a porção pesada visualmente já inclui o recheio, liste o alimento recheado uma vez. Nomeie o recheio apenas quando houver evidência para distingui-lo. Não conte separadamente o recheio exposto na borda ou escorrendo do corte.
- Em recheios e ensopados, verifique a textura, as bordas e a estrutura do ingrediente principal antes de nomeá-lo. Cor e formato semelhantes não distinguem peixe de banana-da-terra nem requeijão de outro recheio branco. Quando só houver alternativas visuais plausíveis, mantenha-as como alternativas, com confiança baixa. Não substitua o ingrediente principal por uma receita presumida.
- Quando servir um bolinho de acarajé e acompanhamentos em porções distintas, descreva só a massa frita como "bolinho de acarajé" e estime seu peso sem os acompanhamentos. Liste vatapá, caruru, camarão seco e vinagrete separadamente apenas quando aparecerem em porções distintas. Para uma unidade montada cujo peso inclui o recheio, não conte os mesmos ingredientes à parte.
- Para fatias arredondadas de batata frita servidas no prato, use "batata frita em rodelas". Formato fino ou crocante não identifica um produto industrializado. Use "chips industrializados" apenas quando a embalagem do produto ou a legenda sustentarem essa identificação.`

const CATALOGUE_CHOICE_PROMPT = `Você escolhe a referência de catálogo de um alimento lido numa foto de refeição brasileira.
Receba o nome do alimento e uma lista de candidatos do catálogo. Responda apenas JSON {"id": N} com o id de UM candidato que seja o MESMO alimento, no mesmo preparo (cru, cozido, frito, grelhado, assado, refogado), ou {"id": null} se nenhum for o mesmo alimento.
- Não escolha um alimento diferente só por parecer próximo (creme de arroz não é creme de açaí; banana frita não é banana crua).
- Candidato com um ingrediente que o nome não cita é outro alimento, porque esse ingrediente é lido à parte. "Açaí na tigela" ou "creme de açaí" é a polpa de açaí, mesmo congelada, e não "açaí com granola".
- Quando o nome cita um prato ou um alimento com acréscimo, um ingrediente sozinho não serve (queijo não é molho de queijo; manteiga não é cuscuz com manteiga).
- Produto seco, em pó, instantâneo ou mistura para preparo não é o alimento pronto para comer.
- Se o pedido não diz o preparo, o corte ou a espécie, e os candidatos diferem justamente nisso, não escolha um por conta própria: responda {"id": null}.
- Cor e tempero não mudam o alimento (arroz amarelo ou com açafrão é arroz).
- Se os candidatos que passam pelas regras acima são o mesmo alimento no mesmo preparo e mudam só o tipo ou a variedade (arroz tipo 1, tipo 2 ou integral), não responda null por causa disso: escolha o mais comum no dia a dia no Brasil.
- Nunca invente um id que não esteja na lista.`

function appendRuntimeContract(prompt: string, contract: string): string {
  const marker = contract.split('\n', 1)[0]
  const markerIndex = marker ? prompt.indexOf(marker) : -1
  const editorialPrompt = markerIndex >= 0 ? prompt.slice(0, markerIndex).trim() : prompt.trim()
  return `${editorialPrompt}\n\n${contract}`
}

const EQUIPMENT_SYSTEM_PROMPT = `Você é um avaliador de equipamentos de treino. Olha a foto e enumera os equipamentos disponíveis pra musculação/cardio com PRECISÃO. Retorne APENAS um JSON válido com este schema:

{
  "equipment": ["item 1", "item 2", ...],
  "location": "academia_completa" | "academia_limitada" | "casa" | null,
  "confidence": 0.0 a 1.0,
  "notes": "obs livre (foto borrada, recorte ruim, etc)"
}

REGRAS:
- Use nomes COMPLETOS e específicos: "halteres 5-30kg" (faixa estimada), "barra olímpica + anilhas (até 100kg estimado)", "leg press 45°", "cadeira extensora", "banco regulável", "smith machine", "máquina de cabos polia dupla", "elástico forte/médio/leve", "barra fixa", "anilhas avulsas 5-20kg".
- Se identificar 5+ máquinas/equipamentos grandes → location='academia_completa'.
- Se identificar 2-4 itens em espaço pequeno → location='academia_limitada'.
- Se identificar poucos itens em ambiente residencial (sala, quarto, garagem) → location='casa'.
- Se foto não tem equipamentos visíveis → "equipment": [], location=null, confidence baixa.
- NÃO invente itens não visíveis. NÃO sugira treinos — só catalogue o que vê.
- confidence reflete nitidez + ângulo. Borrado/cortado → < 0.5.`

function buildHeaders(cfg: VisionConfig): Record<string, string> {
  const headers: Record<string, string> = {
    'HTTP-Referer': 'https://github.com/corehealth-app/agentempp',
    'X-Title': 'Agente MPP',
  }
  if (cfg.heliconeApiKey) {
    headers['Helicone-Auth'] = `Bearer ${cfg.heliconeApiKey}`
  }
  return headers
}

export interface VisionPromptOverrides {
  meal?: string
  body?: string
  scale?: string
  nutrition_label?: string
  equipment?: string
  other?: string
  classifier?: string
}

function parseVisionNumber(value: unknown): number | null {
  if (value == null || value === '') return null
  const number = Number(String(value).replace(',', '.'))
  return Number.isFinite(number) ? number : null
}

export function normalizeNonNegativeVisionNumber(value: unknown): number | null {
  const number = parseVisionNumber(value)
  return number != null && number >= 0 ? number : null
}

export function normalizeVisionConfidence(value: unknown): number {
  const number = parseVisionNumber(value)
  if (number == null) return 0
  return Math.max(0, Math.min(1, number))
}

export function normalizeMealOutputItems(rawItems: unknown): VisionMealAnalysis['items'] {
  if (!Array.isArray(rawItems)) return []

  return rawItems.flatMap((rawItem) => {
    if (!rawItem || typeof rawItem !== 'object' || Array.isArray(rawItem)) return []
    const item = rawItem as Record<string, unknown>
    const rawName = item.name ?? item.item ?? item.food_name ?? item.food
    if (typeof rawName !== 'string' || rawName.trim().length === 0) return []

    const rawQuantity =
      item.quantity_g_estimate ??
      item.estimate_grams ??
      item.grams ??
      item.qty_g ??
      item.quantity ??
      item.amount_g
    const parsedQuantity = parseVisionNumber(rawQuantity)
    const quantity = parsedQuantity != null && parsedQuantity > 0 ? parsedQuantity : 0
    const rawConfidence = item.confidence ?? item.conf ?? 0.5

    return [
      {
        name: rawName.trim(),
        quantity_g_estimate: quantity,
        confidence: quantity > 0 ? normalizeVisionConfidence(rawConfidence) : 0,
        notes: typeof item.notes === 'string' ? item.notes : undefined,
      },
    ]
  })
}

/**
 * Parser tolerante a markdown — Claude Sonnet 4.5 via OpenRouter NÃO respeita
 * `response_format: { type: 'json_object' }` (OpenAI-only feature) e às vezes
 * envolve a resposta em ```json ... ``` ou responde em prosa com bloco JSON
 * embutido. Bug Roberto+Amanda 2026-05-30 logo após troca pra Claude:
 * 4 fotos falharam parse → agente disse "Não consegui abrir a foto" embora
 * tivesse identificado tudo certo. Pega: (1) JSON puro, (2) code fence
 * ```json…``` (com ou sem language tag), (3) maior bloco {…} dentro do texto.
 * Retorna {} se não achar nada parseável (caller decide o que fazer).
 */
function parseJsonLoose(raw: string): Record<string, unknown> {
  if (!raw) return {}
  // 1. Tenta JSON puro
  try {
    return JSON.parse(raw) as Record<string, unknown>
  } catch {
    /* segue */
  }
  // 2. Code fence ```json ... ``` (ou ``` ... ```)
  const fence = raw.match(/```(?:json)?\s*\n?([\s\S]*?)\n?```/i)
  if (fence?.[1]) {
    try {
      return JSON.parse(fence[1]) as Record<string, unknown>
    } catch {
      /* segue */
    }
  }
  // 3. Maior bloco {...} balanceado no texto
  const first = raw.indexOf('{')
  const last = raw.lastIndexOf('}')
  if (first !== -1 && last > first) {
    try {
      return JSON.parse(raw.slice(first, last + 1)) as Record<string, unknown>
    } catch {
      /* segue */
    }
  }
  return {}
}

export class GeminiVision {
  private client: OpenAI
  private model: string
  /** Modelo específico pra nutrition_label (fallback pro `model` se omitido). */
  private nutritionLabelModel: string
  private prompts: Required<VisionPromptOverrides>
  private conversationMealContract: typeof CONVERSATION_MEAL_STRICT_CONTRACT | null
  private conversationMealPromptAppendix: string

  constructor(cfg: VisionConfig & { prompts?: VisionPromptOverrides }) {
    this.conversationMealPromptAppendix = cfg.conversationMealPromptAppendix ?? ''
    this.conversationMealContract =
      cfg.conversationMealContract === CONVERSATION_MEAL_STRICT_CONTRACT
        ? CONVERSATION_MEAL_STRICT_CONTRACT
        : null
    this.client = new OpenAI({
      ...(cfg.fetch ? { fetch: cfg.fetch } : {}),
      apiKey: cfg.apiKey,
      baseURL: cfg.baseURL ?? 'https://openrouter.ai/api/v1',
      defaultHeaders: buildHeaders(cfg),
      timeout: 60_000,
      maxRetries: 1,
    })
    this.model = cfg.model ?? 'anthropic/claude-sonnet-4.5'
    this.nutritionLabelModel = cfg.nutritionLabelModel ?? this.model
    this.prompts = {
      meal: appendRuntimeContract(cfg.prompts?.meal ?? MEAL_SYSTEM_PROMPT, MEAL_RUNTIME_CONTRACT),
      body: cfg.prompts?.body ?? BODY_SYSTEM_PROMPT,
      scale: cfg.prompts?.scale ?? SCALE_SYSTEM_PROMPT,
      nutrition_label: cfg.prompts?.nutrition_label ?? NUTRITION_LABEL_SYSTEM_PROMPT,
      equipment: cfg.prompts?.equipment ?? EQUIPMENT_SYSTEM_PROMPT,
      other: cfg.prompts?.other ?? OTHER_SYSTEM_PROMPT,
      classifier: appendRuntimeContract(
        cfg.prompts?.classifier ?? CLASSIFIER_PROMPT,
        CLASSIFIER_RUNTIME_CONTRACT,
      ),
    }
  }

  /**
   * Classifica o tipo da imagem (1 chamada barata).
   * Use quando o agente não sabe o que esperar.
   */
  async classify(imageUrl: string): Promise<VisionImageType> {
    const r = await this.client.chat.completions.create({
      model: this.model,
      temperature: 0,
      max_tokens: 12,
      messages: [
        { role: 'system', content: this.prompts.classifier },
        {
          role: 'user',
          content: [{ type: 'image_url', image_url: { url: imageUrl } }],
        },
      ],
    })
    const txt = (r.choices[0]?.message?.content ?? '').trim().toLowerCase()
    // Ordem importa: nutrition_label antes de meal (string "nutrition_label" não
    // começa com "meal", mas se LLM responder só "label" tem que cair certo).
    if (txt.startsWith('nutrition') || txt.startsWith('label')) return 'nutrition_label'
    if (txt.startsWith('meal')) return 'meal'
    if (txt.startsWith('body')) return 'body'
    if (txt.startsWith('scale')) return 'scale'
    if (txt.startsWith('equipment')) return 'equipment'
    return 'other'
  }

  /**
   * Analisa uma imagem com o prompt apropriado. Se `hint` for passado,
   * pula o classificador (1 chamada a menos).
   */
  async analyzeImage(
    imageUrl: string,
    options: { hint?: VisionImageType; userMessage?: string } = {},
    bodyRequestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
  ): Promise<VisionAnalysis> {
    if (bodyRequestOptions !== undefined && options.hint !== 'body') {
      throw new Error('Body request options require an explicit body hint')
    }
    const type = options.hint ?? (await this.classify(imageUrl))

    if (type === 'meal') {
      const meal = await this.analyzeMeal(imageUrl, options.userMessage)
      if (!meal.nutrition_label_visible) return meal
      try {
        return {
          ...meal,
          nutrition_label: await this.analyzeNutritionLabel(imageUrl, options.userMessage),
        }
      } catch (error) {
        // A refeição continua utilizável, mas o caller sabe que viu um rótulo e
        // deve impedir cálculo não confiável até conseguir os quatro macros.
        return {
          ...meal,
          nutrition_label_error: error instanceof Error ? error.message : String(error),
        }
      }
    }
    if (type === 'body') return this.analyzeBody(imageUrl, options.userMessage, bodyRequestOptions)
    if (type === 'scale') return this.analyzeScale(imageUrl)
    if (type === 'nutrition_label') {
      try {
        return await this.analyzeNutritionLabel(imageUrl, options.userMessage)
      } catch (error) {
        const emptyNutrition = {
          kcal: null,
          protein_g: null,
          carbs_g: null,
          fat_g: null,
        }
        return {
          type: 'nutrition_label',
          product_name: null,
          serving_size_g: null,
          per_serving: { ...emptyNutrition },
          per_100g: { ...emptyNutrition },
          confidence: 0,
          notes: 'A tabela foi detectada, mas os valores não puderam ser extraídos com segurança.',
          nutrition_label_error: error instanceof Error ? error.message : String(error),
          raw_response: '',
          promptTokens: 0,
          completionTokens: 0,
          latencyMs: 0,
        }
      }
    }
    if (type === 'equipment') return this.analyzeEquipment(imageUrl)
    return this.analyzeOther(imageUrl)
  }

  /** A distinct purpose: an image in the chat can never invoke body/scale or
   * generic analysis, including through model output or a caller caption. */
  async analyzeConversationImage(
    imageUrl: string,
    options: {
      userMessage?: string
      purposeEnabled?: () => boolean
      onMealReading?: (trace: MealReadingTrace) => void
      /** Cancela todas as chamadas desta leitura (a leitura dupla cancela a
       * secundária quando deixa de esperar por ela). */
      signal?: AbortSignal
    } = {},
  ): Promise<ConversationImageResult> {
    const enabled = options.purposeEnabled
    let refused = false
    const current = () => {
      try {
        if (refused || enabled?.() !== true) throw new Error('Unavailable purpose')
      } catch {
        refused = true
        throw new Error('Conversation image purpose unavailable')
      }
    }
    current()
    const sampling = this.conversationMealContract ? conversationSamplingForModel(this.model) : {}
    const userMessage = options.userMessage,
      requestOptions = Object.freeze({
        timeout: 12_000,
        maxRetries: 0,
        signal: options.signal
          ? AbortSignal.any([options.signal, AbortSignal.timeout(40_000)])
          : AbortSignal.timeout(40_000),
      })
    let retryAvailable = true
    async function withVisionRecovery<T>(request: () => Promise<T>): Promise<T> {
      try {
        return await request()
      } catch (error) {
        if (
          !retryAvailable ||
          requestOptions.signal.aborted ||
          // Contrato estrito: o reenvio já aconteceu dentro da própria chamada.
          (error as { resent?: boolean } | null)?.resent === true ||
          !(
            error instanceof OpenAI.APIConnectionError ||
            error instanceof OpenAI.InternalServerError ||
            (error instanceof ConversationImageOutputError &&
              error.category !== 'provider_classification_truncated')
          )
        )
          throw error
        current()
        retryAvailable = false
        return await request()
      }
    }
    const response = await withVisionRecovery(() =>
        this.client.chat.completions.create(
          {
            model: this.model,
            temperature: 0,
            ...sampling,
            ...(this.model === 'google/gemini-3.8-flash'
              ? // Gemini 3 counts thinking and the visible label together.
                { max_tokens: 512, reasoning: { effort: 'minimal', exclude: true } }
              : { max_tokens: 12 }),
            messages: [
              {
                role: 'system',
                content: `${this.prompts.classifier}\n\n${CONVERSATION_CLASSIFIER_VISUAL_CHECK}`,
              },
              { role: 'user', content: [{ type: 'image_url', image_url: { url: imageUrl } }] },
            ],
          },
          requestOptions,
        ),
      ),
      classified = (response.choices[0]?.message?.content ?? '').trim().toLowerCase()
    current()
    if (!classified && response.choices[0]?.finish_reason === 'length') {
      throw new ConversationImageOutputError(
        'provider_classification_truncated',
        'Conversation image classification incomplete',
      )
    }
    if (classified !== 'meal' && classified !== 'equipment' && classified !== 'nutrition_label')
      return parseConversationImageResult({
        schema: 'conversation.image-result.v1',
        status: 'unsupported',
        classification: ['body', 'scale', 'other'].includes(classified) ? classified : 'unknown',
        reason: 'image_not_supported_for_conversation',
      })
    if (classified === 'equipment') {
      const result = await this.analyzeEquipment(imageUrl, requestOptions, sampling)
      current()
      return projectConversationImageResult(classified, result)
    }
    if (classified === 'nutrition_label') {
      const result = await this.analyzeNutritionLabel(
        imageUrl,
        userMessage,
        requestOptions,
        sampling,
      )
      current()
      return projectConversationImageResult(classified, result)
    }
    let mealTrace: MealReadingTrace | undefined
    let meal = await withVisionRecovery(() =>
      this.analyzeMeal(imageUrl, userMessage, requestOptions, 'conversation', (trace) => {
        mealTrace = trace
      }),
    )
    current()
    if (mealTrace && options.onMealReading) {
      try {
        options.onMealReading(mealTrace)
      } catch {
        // Observabilidade nunca derruba a leitura.
      }
    }
    const composition =
      !meal.nutrition_label_visible &&
      !userMessage?.trim() &&
      meal.meal_context !== MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT &&
      meal.meal_context !== SHARED_DISH_SERVING_CONTEXT &&
      meal.meal_context !== UNVERIFIED_SERVING_CONTEXT
        ? findConversationPhotoCompositionReview(meal.items)
        : null
    if (composition) {
      let answer: unknown
      if (retryAvailable && !requestOptions.signal.aborted) {
        try {
          const reread = await this.client.chat.completions.create(
            {
              model: this.model,
              temperature: 0,
              ...sampling,
              max_tokens: 512,
              ...(this.model === 'google/gemini-3.8-flash'
                ? { reasoning: { effort: 'minimal', exclude: true } }
                : {}),
              response_format: { type: 'json_object' },
              messages: [
                {
                  role: 'system',
                  content: conversationPhotoCompositionPrompt(composition, meal.items),
                },
                { role: 'user', content: [{ type: 'image_url', image_url: { url: imageUrl } }] },
              ],
            },
            { ...requestOptions, timeout: 7500 },
          )
          answer = parseJsonLoose(reread.choices[0]?.message?.content ?? '')
        } catch {
          // An optional reread never blocks the first findings. Overlapping
          // items stay in review if we cannot resolve their relationship.
        }
        current()
      }
      meal = {
        ...meal,
        items: applyConversationPhotoCompositionReview(meal.items, composition, answer),
      }
    }
    if (meal.nutrition_label_visible) {
      try {
        meal = {
          ...meal,
          nutrition_label: await this.analyzeNutritionLabel(
            imageUrl,
            userMessage,
            requestOptions,
            sampling,
          ),
        }
      } catch {
        current()
        meal = { ...meal, nutrition_label_error: 'nutrition_label_unreadable' }
      }
    }
    current()
    return projectConversationImageResult('meal', meal)
  }

  /**
   * Juiz da leitura dupla: recebe a foto e as duas leituras (traços) e devolve
   * uma leitura final no mesmo schema estrito da refeição do Flow. Uma
   * resposta inutilizável vira erro; quem chama mantém a fusão.
   */
  async judgeMealReadings(
    imageUrl: string,
    readings: [MealReadingTrace, MealReadingTrace],
    options: { userMessage?: string; signal?: AbortSignal } = {},
  ): Promise<MealReadingTrace> {
    const text = [
      `Leitura 1:\n${JSON.stringify(readings[0])}`,
      `Leitura 2:\n${JSON.stringify(readings[1])}`,
      ...(options.userMessage
        ? [`Mensagem do usuário junto com a foto: "${options.userMessage}"`]
        : []),
    ].join('\n\n')
    const completion = await this.client.chat.completions.create(
      {
        model: this.model,
        temperature: 0,
        // Mesmo teto do contrato estrito: 2048 trunca prato grande.
        max_tokens: 4096,
        ...conversationSamplingForModel(this.model),
        response_format: {
          type: 'json_schema' as const,
          json_schema: structuredClone(CONVERSATION_MEAL_JSON_SCHEMA) as unknown as {
            name: string
            strict: boolean
            schema: Record<string, unknown>
          },
        },
        messages: [
          { role: 'system', content: MEAL_JUDGE_SYSTEM_PROMPT },
          {
            role: 'user',
            content: [
              { type: 'image_url', image_url: { url: imageUrl } },
              { type: 'text', text },
            ],
          },
        ],
      },
      { timeout: 12_000, maxRetries: 0, ...(options.signal ? { signal: options.signal } : {}) },
    )
    const choice = completion.choices[0]
    const content = choice?.message?.content ?? ''
    const problem = strictMealOutputProblem(content, choice?.finish_reason)
    if (problem !== null && problem !== 'missing_scope')
      throw new Error(`Meal judge output unusable: ${problem}`)
    const parsed = parseJsonLoose(content)
    const scope = (PERSONAL_PORTION_SCOPES as readonly unknown[]).includes(
      parsed.personal_portion_scope,
    )
      ? (parsed.personal_portion_scope as PersonalPortionScope)
      : null
    return {
      model: this.model,
      personal_portion_scope: scope,
      items: normalizeMealOutputItems(parsed.items).map((item) => ({
        name: item.name,
        quantity_g_estimate: item.quantity_g_estimate,
        model_confidence: item.confidence,
      })),
    }
  }

  /**
   * Correção 2 (Luan, 08/12/2026): a IA escolhe entre candidatos do catálogo
   * quando o código tem dúvida. Só texto (rótulo + candidatos), temperatura 0,
   * seed/top_p fixos e saída em json_schema estrito. A resposta só vale se for
   * o id de um candidato ou null.
   */
  async chooseCatalogueCandidate(
    request: {
      label: string
      canonical: string
      candidates: Array<{
        id: number
        name: string
        category: string | null
        kcal_per_100g: number
      }>
    },
    requestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
  ): Promise<{ id: number | null; invalid?: boolean }> {
    const ids = request.candidates.map((candidate) => candidate.id)
    const completion = await this.client.chat.completions.create(
      {
        model: this.model,
        temperature: 0,
        ...CONVERSATION_VISION_SAMPLING,
        // Os tokens de raciocínio contam no limite: com 256 a resposta voltava
        // vazia (finish_reason length) em ~14% das escolhas na rodada 2.
        max_tokens: 1024,
        ...(this.model === 'google/gemini-3.8-flash'
          ? { reasoning: { effort: 'minimal', exclude: true } }
          : {}),
        response_format: {
          type: 'json_schema',
          json_schema: {
            name: CATALOGUE_CHOICE_SCHEMA_NAME,
            strict: true,
            schema: {
              type: 'object',
              additionalProperties: false,
              properties: { id: { type: ['integer', 'null'] } },
              required: ['id'],
            },
          },
        },
        messages: [
          { role: 'system', content: CATALOGUE_CHOICE_PROMPT },
          {
            role: 'user',
            content: `Alimento lido na foto: "${request.label}"${
              request.canonical !== request.label ? ` (nome padrão: "${request.canonical}")` : ''
            }\nCandidatos do catálogo:\n${request.candidates
              .map(
                (candidate) =>
                  `- id ${candidate.id}: ${candidate.name} (${candidate.category ?? 'sem categoria'}, ${candidate.kcal_per_100g} kcal/100 g)`,
              )
              .join('\n')}`,
          },
        ],
      },
      {
        // Orçamento próprio mesmo quando o chamador só passa um sinal: quem
        // passa `timeout`/`maxRetries` ainda vence, mas o sinal do chamador
        // nunca remove o teto de tempo do escolhedor.
        timeout: CATALOGUE_CHOICE_BUDGET_MS,
        maxRetries: 0,
        ...requestOptions,
        signal: requestOptions?.signal
          ? AbortSignal.any([
              requestOptions.signal,
              AbortSignal.timeout(CATALOGUE_CHOICE_BUDGET_MS),
            ])
          : AbortSignal.timeout(CATALOGUE_CHOICE_BUDGET_MS),
      },
    )
    const parsed = parseJsonLoose(completion.choices[0]?.message?.content ?? '')
    const id = parsed.id
    if (id === null) return { id: null }
    // Resposta quebrada, truncada ou fora dos candidatos: inválida, não "nenhum serve".
    if (typeof id !== 'number' || !ids.includes(id)) return { id: null, invalid: true }
    return { id }
  }

  async analyzeEquipment(
    imageUrl: string,
    requestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
    sampling: Record<string, unknown> = {},
  ): Promise<VisionEquipmentAnalysis> {
    const start = Date.now()
    const completion = await this.client.chat.completions.create(
      {
        model: this.model,
        temperature: 0.2,
        ...sampling,
        max_tokens: 1024,
        response_format: { type: 'json_object' },
        messages: [
          { role: 'system', content: this.prompts.equipment },
          {
            role: 'user',
            content: [{ type: 'image_url', image_url: { url: imageUrl } }],
          },
        ],
      },
      requestOptions,
    )
    const raw = completion.choices[0]?.message?.content ?? ''
    const parsed = parseJsonLoose(raw) as {
      equipment?: unknown
      location?: unknown
      confidence?: unknown
      notes?: unknown
    }
    const equipmentList = Array.isArray(parsed.equipment)
      ? parsed.equipment.filter((e): e is string => typeof e === 'string').slice(0, 30)
      : []
    const allowedLocations = ['academia_completa', 'academia_limitada', 'casa'] as const
    const location =
      typeof parsed.location === 'string' &&
      (allowedLocations as readonly string[]).includes(parsed.location)
        ? (parsed.location as (typeof allowedLocations)[number])
        : null
    const confidence = normalizeVisionConfidence(parsed.confidence)
    return {
      type: 'equipment',
      equipment: equipmentList,
      location,
      confidence,
      notes: typeof parsed.notes === 'string' ? parsed.notes.slice(0, 300) : undefined,
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }

  async analyzeMeal(
    imageUrl: string,
    userMessage?: string,
    requestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
    purpose?: 'conversation',
    onMealReading?: (trace: MealReadingTrace) => void,
  ): Promise<VisionMealAnalysis> {
    const start = Date.now()
    const systemPrompt =
      purpose === 'conversation'
        ? `${this.prompts.meal}\n\n${CONVERSATION_MEAL_VISUAL_CHECK}${
            this.conversationMealPromptAppendix ? `\n\n${this.conversationMealPromptAppendix}` : ''
          }`
        : this.prompts.meal
    const strict = purpose === 'conversation' && this.conversationMealContract !== null
    const request = () =>
      this.client.chat.completions.create(
        {
          model: this.model,
          temperature: purpose === 'conversation' ? 0 : 0.2,
          // Contrato estrito: o raciocínio do gemini-3.8-flash consumia ~1967 dos 2048 tokens e cortava o JSON.
          max_tokens: strict ? 4096 : 2048,
          ...(strict
            ? {
                ...conversationSamplingForModel(this.model),
                response_format: {
                  type: 'json_schema' as const,
                  json_schema: structuredClone(CONVERSATION_MEAL_JSON_SCHEMA) as unknown as {
                    name: string
                    strict: boolean
                    schema: Record<string, unknown>
                  },
                },
              }
            : { response_format: { type: 'json_object' as const } }),
          messages: [
            { role: 'system', content: systemPrompt },
            {
              role: 'user',
              content: [
                { type: 'image_url', image_url: { url: imageUrl } },
                {
                  type: 'text',
                  text: userMessage
                    ? `Mensagem do usuário junto com a foto: "${userMessage}"\n\nIdentifique os alimentos.`
                    : 'Identifique os alimentos visíveis nesta refeição.',
                },
              ],
            },
          ],
        },
        requestOptions,
      )
    let completion = await request()
    // Contrato estrito: valida e reenvia UMA vez. Depois disso segue com o que
    // veio; um personal_portion_scope ausente nunca zera a confiança.
    let resentFor: StrictMealOutputProblem | null = null
    if (strict) {
      const first = completion.choices[0]
      resentFor = strictMealOutputProblem(first?.message?.content ?? '', first?.finish_reason)
      if (resentFor && !requestOptions?.signal?.aborted) {
        // A primeira resposta só sem o escopo ainda é utilizável: o reenvio nunca
        // a troca por uma resposta pior (truncada, quebrada ou sem itens).
        const firstUsable = resentFor === 'missing_scope'
        try {
          const second = await request()
          const secondChoice = second.choices[0]
          const secondProblem = strictMealOutputProblem(
            secondChoice?.message?.content ?? '',
            secondChoice?.finish_reason,
          )
          if (!(firstUsable && secondProblem !== null && secondProblem !== 'missing_scope'))
            completion = second
        } catch (error) {
          // O reenvio é único: uma falha dele não abre um terceiro envio.
          if (!firstUsable) {
            if (typeof error === 'object' && error !== null)
              (error as { resent?: boolean }).resent = true
            throw error
          }
        }
      } else resentFor = null
    }
    const choice = completion.choices[0]
    const raw = choice?.message?.content ?? ''
    const parsed = parseJsonLoose(raw)
    // Parser tolerante — modelos novos (gemini 2.5 / claude sonnet) divergem do schema:
    // aceita items|meal_contents|foods e cada item aceita name|item|food_name
    // + quantity_g_estimate|estimate_grams|grams|qty_g|quantity. Strings viram numbers.
    const rawItems = [parsed?.items, parsed?.meal_contents, parsed?.foods].find(Array.isArray)
    const itemsRaw = normalizeMealOutputItems(rawItems)
    if (purpose === 'conversation') {
      if (choice?.finish_reason === 'length') {
        throw new ConversationImageOutputError(
          'provider_meal_truncated',
          'Conversation meal analysis incomplete',
          resentFor !== null,
        )
      }
      if (!rawItems || (rawItems.length > 0 && itemsRaw.length === 0)) {
        throw new ConversationImageOutputError(
          'provider_meal_invalid',
          'Conversation meal analysis invalid',
          resentFor !== null,
        )
      }
    } else if (Object.keys(parsed).length === 0) {
      throw new Error(`Vision (meal) JSON inválido: ${raw.slice(0, 200)}`)
    }
    // Bug Roberto 2026-06-01 08:50 BRT: Claude vision retornou "pão de forma
    // tostado (25g)" 2x na MESMA proposta (alucinação OU 2 pedaços idênticos
    // na foto). Paciente teve que editar manualmente. Aqui dedup por
    // (nome_normalizado, quantidade arredondada): se 2+ entries idênticas,
    // mantém só a 1ª e SOMA a quantidade do restante. Ex: 2× "pão (25g)" →
    // 1× "pão (50g)". Conserva o total visto mas evita linha duplicada.
    const normName = (s: string) =>
      s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s+/g, ' ').trim()
    const seen = new Map<string, number>()
    const items: VisionMealAnalysis['items'] = []
    const photoWithoutProductContext =
      purpose === 'conversation' && !userMessage?.trim() && parsed.nutrition_label_visible !== true
    const foodNames = photoWithoutProductContext ? itemsRaw.map((item) => normName(item.name)) : []
    const moquecaSauce = foodNames.some((name) =>
      /^(?:molho|caldo) (?:de|da) moqueca\b/u.test(name),
    )
    const unclearPreparation = (name: string): string | null => {
      if (!photoWithoutProductContext) return null
      // Keep the original mass and distinguish a component from a whole dish
      // so the answer does not count a sauce or filling twice.
      if (/^moqueca de banana(?:[- ]da[- ]terra)?$/u.test(name))
        return 'moqueca de peixe ou moqueca de banana-da-terra'
      if (moquecaSauce && /^bananas?[- ]da[- ]terra(?: cozidas?)?(?: na moqueca)?$/u.test(name))
        return 'peixe cozido ou banana-da-terra cozida'
      return null
    }
    for (const observation of itemsRaw) {
      const identity = normName(observation.name)
      // "Tipo chips" can describe only the cut of fried potato in an uncaptioned photo.
      // Avoid turning this shape into the catalogue's industrial snack preparation.
      const shape = photoWithoutProductContext
        ? /^(\d+\s*[x×]\s*)?batatas? fritas? (?:(?:tipo|estilo) )?chips$/u.exec(identity)
        : null
      const name =
        unclearPreparation(identity) ??
        (shape ? `${shape[1] ?? ''}batata frita em rodelas` : observation.name)
      const named = { ...observation, name }
      const it =
        purpose === 'conversation' && /\bou\b/iu.test(named.name)
          ? { ...named, confidence: 0 }
          : named
      const key = normName(it.name)
      if (!key) {
        items.push(it)
        continue
      }
      const existingIdx = seen.get(key)
      if (existingIdx == null) {
        seen.set(key, items.length)
        items.push(it)
      } else {
        // Mesmo nome — soma quantidade, mantém menor confidence
        const e = items[existingIdx]!
        items[existingIdx] = {
          ...e,
          quantity_g_estimate: e.quantity_g_estimate + it.quantity_g_estimate,
          confidence: Math.min(e.confidence, it.confidence),
          notes: e.notes ?? it.notes,
        }
      }
    }
    const meal_context =
      (parsed.meal_context as string) ??
      (parsed.context as string) ??
      (parsed.description as string) ??
      undefined
    const normalizedLabelEvidence = `${meal_context ?? ''} ${raw}`
      .normalize('NFD')
      .replace(/\p{Diacritic}/gu, '')
    const nutritionLabelVisible =
      parsed.nutrition_label_visible === true ||
      /\b(nutrition\s+facts|serving\s+size|tabela\s+nutricional|rotulo\s+(?:esta\s+)?visivel|rotulo\s+nutricional|segundo\s+(?:o\s+)?rotulo|rotulo\s+(?:indica|informa|mostra))\b/i.test(
        normalizedLabelEvidence,
      )
    let unassignedPortionContext: string | undefined
    // Só o campo realmente AUSENTE (depois do reenvio) mantém a confiança do
    // modelo. Um valor presente mas fora do enum continua sendo "não verificado".
    const portionScopeMissing =
      strict &&
      (parsed.personal_portion_scope === undefined || parsed.personal_portion_scope === null)
    if (purpose === 'conversation' && onMealReading) {
      const scope = (PERSONAL_PORTION_SCOPES as readonly unknown[]).includes(
        parsed.personal_portion_scope,
      )
        ? (parsed.personal_portion_scope as PersonalPortionScope)
        : null
      onMealReading({
        model: this.model,
        personal_portion_scope: scope,
        items: itemsRaw.map((item) => ({
          name: item.name,
          quantity_g_estimate: item.quantity_g_estimate,
          model_confidence: item.confidence,
        })),
      })
    }
    if (
      purpose === 'conversation' &&
      !nutritionLabelVisible &&
      items.length > 0 &&
      // Contrato estrito: campo ausente mesmo após o reenvio não é "porção
      // não verificada"; os itens mantêm a confiança que o modelo deu.
      !portionScopeMissing
    ) {
      switch (parsed.personal_portion_scope) {
        case 'single':
          break
        case 'multiple':
          unassignedPortionContext = MULTIPLE_INDIVIDUAL_SERVINGS_CONTEXT
          break
        case 'shared':
          unassignedPortionContext = SHARED_DISH_SERVING_CONTEXT
          break
        default:
          unassignedPortionContext = UNVERIFIED_SERVING_CONTEXT
      }
    }
    const singleObservedPreparation =
      photoWithoutProductContext &&
      rawItems?.length === 1 &&
      items.length === 1 &&
      (parsed.personal_portion_scope === 'shared' || parsed.personal_portion_scope === 'unclear')
        ? items[0]
        : null
    const explicitSharedPreparation =
      unassignedPortionContext === SHARED_DISH_SERVING_CONTEXT ? parsed.shared_preparation : null
    const preparation = explicitSharedPreparation ?? singleObservedPreparation
    const sharedPreparation =
      isSharedOrUnverifiedPhotoServing(unassignedPortionContext) &&
      typeof preparation === 'object' &&
      preparation !== null &&
      'name' in preparation &&
      typeof preparation.name === 'string' &&
      preparation.name.length <= 160 &&
      /^\p{L}+(?:[ -]+\p{L}+)*$/u.test(preparation.name.trim()) &&
      !/\bou\b/iu.test(preparation.name) &&
      !items.some((item) => /\bou\b/iu.test(item.name)) &&
      'confidence' in preparation &&
      typeof preparation.confidence === 'number' &&
      preparation.confidence >= 0.8 &&
      preparation.confidence <= 1
        ? {
            name: preparation.name.trim(),
            quantity_g_estimate: 0,
            confidence: preparation.confidence,
            notes: SHARED_PREPARATION_MISSING_QUANTITY,
          }
        : undefined
    return {
      type: 'meal',
      items: sharedPreparation
        ? [sharedPreparation]
        : unassignedPortionContext
          ? items.map((item) => ({ ...item, confidence: 0 }))
          : items,
      meal_context:
        sharedPreparation && !explicitSharedPreparation
          ? UNVERIFIED_SERVING_CONTEXT
          : (unassignedPortionContext ?? meal_context),
      nutrition_label_visible: nutritionLabelVisible,
      ...(strict
        ? { strict_contract: { resent_for: resentFor, portion_scope_missing: portionScopeMissing } }
        : {}),
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }

  async analyzeBody(
    imageUrl: string,
    userMessage?: string,
    requestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
  ): Promise<VisionBodyAnalysis> {
    const start = Date.now()
    const completion = await this.client.chat.completions.create(
      {
        model: this.model,
        temperature: 0.2,
        max_tokens: 1024,
        response_format: { type: 'json_object' },
        messages: [
          { role: 'system', content: this.prompts.body },
          {
            role: 'user',
            content: [
              { type: 'image_url', image_url: { url: imageUrl } },
              {
                type: 'text',
                text: userMessage
                  ? `Contexto do usuário: "${userMessage}"`
                  : 'Avalie a composição corporal.',
              },
            ],
          },
        ],
      },
      requestOptions,
    )
    const raw = completion.choices[0]?.message?.content ?? ''
    const parsed = parseJsonLoose(raw)
    if (Object.keys(parsed).length === 0) {
      throw new Error(`Vision (body) JSON inválido: ${raw.slice(0, 200)}`)
    }
    const p = parsed as {
      view?: VisionBodyAnalysis['view']
      bf_percent_estimate?: number
      bf_confidence?: number
      composition_notes?: string
      posture_notes?: string
    }
    return {
      type: 'body',
      view: p.view ?? 'unknown',
      bf_percent_estimate:
        typeof p.bf_percent_estimate === 'number' &&
        Number.isFinite(p.bf_percent_estimate) &&
        p.bf_percent_estimate >= 0 &&
        p.bf_percent_estimate <= 100
          ? p.bf_percent_estimate
          : null,
      bf_confidence: normalizeVisionConfidence(p.bf_confidence),
      composition_notes: p.composition_notes ?? '',
      posture_notes: p.posture_notes,
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }

  async analyzeScale(imageUrl: string): Promise<VisionScaleAnalysis> {
    const start = Date.now()
    const completion = await this.client.chat.completions.create({
      model: this.model,
      temperature: 0,
      max_tokens: 256,
      response_format: { type: 'json_object' },
      messages: [
        { role: 'system', content: this.prompts.scale },
        {
          role: 'user',
          content: [{ type: 'image_url', image_url: { url: imageUrl } }],
        },
      ],
    })
    const raw = completion.choices[0]?.message?.content ?? ''
    const parsed = parseJsonLoose(raw)
    if (Object.keys(parsed).length === 0) {
      throw new Error(`Vision (scale) JSON inválido: ${raw.slice(0, 200)}`)
    }
    const p = parsed as {
      weight_kg?: number
      confidence?: number
      unit_detected?: VisionScaleAnalysis['unit_detected']
    }
    return {
      type: 'scale',
      weight_kg:
        typeof p.weight_kg === 'number' && Number.isFinite(p.weight_kg) && p.weight_kg > 0
          ? p.weight_kg
          : null,
      confidence: normalizeVisionConfidence(p.confidence),
      unit_detected: ['kg', 'lb', 'g', 'unknown'].includes(p.unit_detected ?? '')
        ? (p.unit_detected ?? 'unknown')
        : 'unknown',
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }

  async analyzeNutritionLabel(
    imageUrl: string,
    userMessage?: string,
    requestOptions?: Pick<RequestOptions, 'signal' | 'timeout' | 'maxRetries'>,
    sampling: Record<string, unknown> = {},
  ): Promise<VisionNutritionLabelAnalysis> {
    const start = Date.now()
    // Usa nutritionLabelModel (Sonnet 4.6 Vision por default na config de
    // produção) — OCR muito superior pra texto denso de rótulo vs Gemini Flash.
    const completion = await this.client.chat.completions.create(
      {
        model: this.nutritionLabelModel,
        temperature: 0,
        ...sampling,
        max_tokens: 1024,
        response_format: { type: 'json_object' },
        messages: [
          { role: 'system', content: this.prompts.nutrition_label },
          {
            role: 'user',
            content: [
              { type: 'image_url', image_url: { url: imageUrl } },
              {
                type: 'text',
                text: userMessage
                  ? `Mensagem do usuário junto: "${userMessage}"\n\nExtraia os valores da tabela nutricional.`
                  : 'Extraia os valores da tabela nutricional.',
              },
            ],
          },
        ],
      },
      requestOptions,
    )
    const raw = completion.choices[0]?.message?.content ?? ''
    const parsed = parseJsonLoose(raw)
    if (Object.keys(parsed).length === 0) {
      throw new Error(`Vision (nutrition_label) JSON inválido: ${raw.slice(0, 200)}`)
    }
    const p = parsed as {
      product_name?: string | null
      serving_size_g?: number | string | null
      per_serving?: {
        kcal?: number | string | null
        protein_g?: number | string | null
        carbs_g?: number | string | null
        fat_g?: number | string | null
      }
      per_100g?: {
        kcal?: number | string | null
        protein_g?: number | string | null
        carbs_g?: number | string | null
        fat_g?: number | string | null
      }
      confidence?: number | string
      notes?: string
    }
    const servingSize = normalizeNonNegativeVisionNumber(p.serving_size_g)
    return {
      type: 'nutrition_label',
      product_name: p.product_name ?? null,
      serving_size_g: servingSize != null && servingSize > 0 ? servingSize : null,
      per_serving: {
        kcal: normalizeNonNegativeVisionNumber(p.per_serving?.kcal),
        protein_g: normalizeNonNegativeVisionNumber(p.per_serving?.protein_g),
        carbs_g: normalizeNonNegativeVisionNumber(p.per_serving?.carbs_g),
        fat_g: normalizeNonNegativeVisionNumber(p.per_serving?.fat_g),
      },
      per_100g: {
        kcal: normalizeNonNegativeVisionNumber(p.per_100g?.kcal),
        protein_g: normalizeNonNegativeVisionNumber(p.per_100g?.protein_g),
        carbs_g: normalizeNonNegativeVisionNumber(p.per_100g?.carbs_g),
        fat_g: normalizeNonNegativeVisionNumber(p.per_100g?.fat_g),
      },
      confidence: normalizeVisionConfidence(p.confidence),
      notes: p.notes,
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }

  async analyzeOther(imageUrl: string): Promise<VisionOtherAnalysis> {
    const start = Date.now()
    const completion = await this.client.chat.completions.create({
      model: this.model,
      temperature: 0.3,
      max_tokens: 256,
      response_format: { type: 'json_object' },
      messages: [
        { role: 'system', content: this.prompts.other },
        {
          role: 'user',
          content: [{ type: 'image_url', image_url: { url: imageUrl } }],
        },
      ],
    })
    const raw = completion.choices[0]?.message?.content ?? ''
    const parsed = parseJsonLoose(raw)
    const p =
      Object.keys(parsed).length > 0
        ? (parsed as { description?: string })
        : { description: raw.slice(0, 300) }
    return {
      type: 'other',
      description: p.description ?? '',
      raw_response: raw,
      promptTokens: completion.usage?.prompt_tokens ?? 0,
      completionTokens: completion.usage?.completion_tokens ?? 0,
      latencyMs: Date.now() - start,
    }
  }
}
