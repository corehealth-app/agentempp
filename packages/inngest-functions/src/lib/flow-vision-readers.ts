import {
  canonicalNamesPromptAppendix,
  type MealInterpretationFlags,
} from '@mpp/agent/vision-interpretation'
import { type CONVERSATION_MEAL_STRICT_CONTRACT, GeminiVision } from '@mpp/providers'
import type { VisionRuntimeConfig } from './runtime-config.js'

/** The retired Gemini 2.5 route has no endpoints. Only the photo reader needs
 * the replacement; every other configured model is kept as is. */
export function effectivePrimaryVisionModel(configModel: string): string {
  return configModel === 'google/gemini-2.5-flash' ? 'google/gemini-3.8-flash' : configModel
}

/** Builds the primary and (only with `flags.dualRead`) secondary Flow readers.
 * Shared by the media worker (flags from env) and the preview battery route
 * (flags from the level). The secondary model is used literally. */
export function createFlowVisionReaders(input: {
  apiKey: string
  heliconeApiKey?: string
  config: VisionRuntimeConfig
  flags: MealInterpretationFlags
  strictContract: typeof CONVERSATION_MEAL_STRICT_CONTRACT | undefined
  fetch?: typeof globalThis.fetch
}): { primary: GeminiVision; secondary: GeminiVision | null } {
  const { config, flags } = input
  const visionOptions = {
    ...(input.fetch ? { fetch: input.fetch } : {}),
    apiKey: input.apiKey,
    heliconeApiKey: input.heliconeApiKey,
    nutritionLabelModel: config.nutrition_label_model,
    prompts: config.prompts,
    ...(input.strictContract ? { conversationMealContract: input.strictContract } : {}),
    ...(flags.canonicalNames
      ? { conversationMealPromptAppendix: canonicalNamesPromptAppendix() }
      : {}),
  }
  return {
    primary: new GeminiVision({
      ...visionOptions,
      model: effectivePrimaryVisionModel(config.model),
    }),
    secondary: flags.dualRead
      ? new GeminiVision({ ...visionOptions, model: flags.dualRead.secondModel })
      : null,
  }
}
