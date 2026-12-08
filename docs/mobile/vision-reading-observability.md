# Observabilidade da leitura de foto (`vision_reading.v1`)

Objetivo: descobrir por que a mesma comida sai com calorias diferentes. Esta
fase **só mede**; nenhum comportamento do app muda. Plano de origem:
`performe-observabilidade-leitura-foto.md` (Luan, 07/12/2026).

## O que foi instrumentado

| Ponto | Onde | O que grava |
|---|---|---|
| Chamada ao modelo | `packages/providers/src/vision/vision-reading-recorder.ts`, ligado em `private-conversation-media-dependencies.ts` | Cada chamada física ao OpenRouter (classificação, refeição, releitura, rótulo): parâmetros, modelo e provedor efetivos, `id` da geração, tokens, custo, latência, status e resposta bruta. Imagem e legenda só como hash. |
| Resolução no catálogo | `packages/agent/src/catalogue-observation.ts` (observador em `matchFood`) + `apps/admin/src/lib/mobile-api/conversation-meal-vision-observation.ts` | Por item: rótulo, gramas, top 5 candidatos com score, referência escolhida, kcal/100 g, kcal calculada, regra aplicada; status do registro e se houve pergunta de porção. |
| Depois (correções) | já existe em `private.conversation_meal_edit_operations` | Lido na exportação pela função `public.vision_observability_meal_effects`. |

Garantias:

- O gravador repassa a mesma requisição e lê uma **cópia** da resposta; os
  testes provam que a leitura sai idêntica com e sem gravação.
- A gravação é agendada em segundo plano. No worker, só é aguardada (até 3 s)
  **depois** de a mídia estar concluída; no BFF, via `after()` do Next, depois
  da resposta. Falha de gravação só gera log.
- Tudo desligado por padrão: sem `VISION_OBSERVABILITY_ENABLED=true`, o código
  segue exatamente o caminho anterior.

## Banco (migração `20261208120000_vision_reading_observability.sql`)

- `public.vision_readings`: uma linha por leitura, append-only, índices em
  `image_sha256`, `created_at`, `model_effective`, `attachment_id`.
- `public.vision_reading_outcomes`: eventos `resolution`/`closing`, append-only.
- Retenção: `vision_raw_json` e o corpo bruto das chamadas são limpos após 30
  dias (cron diário `performe-vision-reading-raw-retention`); o resto fica.
- Acesso só por `service_role` (RLS ligado, sem políticas; anon/authenticated revogados).

## Ligar em homologação (worker e BFF)

Variáveis de ambiente:

```text
VISION_OBSERVABILITY_ENABLED=true
VISION_OBSERVABILITY_USER_SALT=<segredo aleatório; nunca reutilizar em produção>
VISION_OBSERVABILITY_FREEZE_LABEL=<rótulo da coleta, ex. bateria-2026-12-08>
VISION_OBSERVABILITY_CATALOG_VERSION=<revisão do catálogo congelada>
```

Ordem: aplicar a migração → publicar worker e BFF desta branch com as variáveis
→ congelar modelo/prompt/catálogo (não mexer em `global_config` `vision.%`
nem no catálogo durante a coleta).

## Bateria (seção 5)

Roda daqui contra a homologação, sem deploy, pelo mesmo `GeminiVision` e a
mesma config do banco. O cálculo usa cliente só de leitura (não grava diário).
Diferença conhecida: não passa pelo intérprete do BFF (perguntas de porção).

```bash
set -a; . ./apps/admin/.env.local; set +a
export SUPABASE_URL="$NEXT_PUBLIC_SUPABASE_URL" OPENROUTER_API_KEY=<chave dedicada>
pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
  scripts/vision-observability/battery.ts --photos <pasta> --repeats 10 \
  --label bateria-2026-12-08 --out <saida> --max-cost 3 [--write-db]
```

`manifest.json` opcional na pasta de fotos:
`[{ "file": "maca.jpg", "caption": "uma maçã", "type": "item_unico" }]`.

Saída: `vision_readings.jsonl` (uma linha por leitura), `summary.json`
(métricas da seção 6 por foto e diagnóstico rótulo/gramas/catálogo/infra),
`prompts/<sha256>.txt` (texto exato dos prompts) e `versions.json`.

A resolução segue o mapeamento do app (`draftFromVisionItems`: tira o "Nx",
mantém as gramas da visão) e marca `portion_question_expected` quando o app
pediria a porção (quantidade 0 ou confiança abaixo de
`vision.meal.confidence_threshold`). Para refazer só essa etapa sobre leituras
já pagas, sem chamar o modelo:

```bash
pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
  scripts/vision-observability/reresolve.ts --dir <saida>
```

## Exportação (seção 7)

```bash
pnpm --filter @mpp/inngest-functions exec ../../scripts/node_modules/.bin/tsx \
  scripts/vision-observability/export.ts --from 2026-12-08T00:00:00Z \
  --out <saida> [--channel app|qa] [--backfill-generations]
```

`--backfill-generations` consulta `GET /api/v1/generation` do OpenRouter para
confirmar provedor e custo de cada `id` de geração.

## Fora do escopo

Passos 2 e 3 do plano (endpoint interno e webhook) não foram feitos: para o
diagnóstico, banco + exportação bastam.
