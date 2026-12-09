# Flow mais rápido e mais simples — Entrega 0 (ver e medir)

Origem: avaliação do Roberto ("muito lento quando a gente vai enviar as
mensagens, um layout ruim e a usabilidade também"), 08/12/2026. Esta entrega
não muda nada para o usuário: mede e prepara.

## Linha de base (staging, caminho da conversa nova, só leitura)

| Trecho | p50 | p90 |
|---|---:|---:|
| Admissão → decisão do roteador gravada | 3,6 s | 6,4 s |
| Admissão → interpretação de `meal.report` concluída | 11,8 s | 17,8 s |
| Foto: upload → processada | 7–13 s | 10–18 s |
| Chamada do modelo de visão (bateria de 08/12) | 5,9 s | 13,1 s (p95) |

Totais estimados hoje: refeição por texto 20–28 s, conversa 7–9 s, foto
25–35 s. O trecho depois da interpretação (catálogo, gravação, retorno) nunca
foi medido; é o que a medição abaixo fecha.

## Medição por etapa no servidor

`apps/admin/src/lib/mobile-api/conversation-intake-profile.ts`, ligada só com
`VERCEL_ENV=preview` e `MOBILE_FLOW_INTAKE_PROFILE=1`. Cobre `POST /intakes`,
`GET /intakes/{id}` e `GET /intakes/session`. Uma linha
`[mobile-api] flow_intake_profile` por requisição, só com números, nomes de
operação e ids técnicos:

- `total_ms`, `method`, `route` (ids trocados por `:id`), `status`;
- `request_id`: o `x-request-id` do app, só se tiver o formato técnico que
  `route.ts` já aceita (`[A-Za-z0-9._:-]{8,128}`);
- `region`, `deployment`, `cold` (primeira requisição da instância);
- `db_count`, `db_ms`, `tail_ms` (do fim da última ida ao banco à resposta);
- `calls`: por operação (RPC ou tabela), quantas idas, ms somados e quando a
  primeira começou e a última terminou;
- `gaps`: os maiores intervalos sem ida ao banco em andamento (≥ 200 ms). É
  onde ficam as chamadas de modelo.

As rotas de mídia (`/media`, `/complete`, `/process`) **não** foram envolvidas:
o BFF certifica os bytes compilados delas (`apps/mobile-bff/src/source-surface.test.ts`).
O tempo da foto fica medido pelo app (toque → foto lida) e pela latência de
cada leitura em `vision_readings`.

## Dados que as telas novas pedem

| Elemento | Existe? | De onde |
|---|---|---|
| Calorias que restam (sem exercício) | sim | `/today` → `remaining_food_kcal` |
| Proteína que falta | sim | `/today` → `protein_status.remaining_g` |
| "Meta de proteína batida" | sim | `/today` → `protein_status.status == "target_reached"` |
| Água | sim | `/today` → `hydration` |
| Bloco 7.700 | sim | `/today` → `block_7700` |
| Sequência de dias | sim | `/progress` → `current_streak`, `longest_streak` |
| Barras da semana | sim | `/trends?days=7` → `calories_consumed`, `calories_target` por dia |
| Dias até a reavaliação | sim | `/progress` → `next_reevaluation` (data; o app só conta os dias) |
| Peso atual e linha de peso | sim | `/progress.current_weight`, `/trends.weights` |
| Altura no Perfil | o servidor manda, o app não lê | `/profile` → `height_cm`; o app decodifica só o peso (`ProfileWeightSnapshot`). Basta ler o campo |
| Objetivo no Perfil | o servidor manda, o app não lê | `/profile` → `goal_type`, `goal_value`; idem |
| **Meta de carboidrato e de gordura** | **não** | `/today.targets` só tem calorias e proteína. **Decisão do Eduardo (08/12/2026): carboidrato e gordura aparecem só com o consumido do dia, em gramas, sem meta e sem "falta X g".** Nenhuma regra de cálculo nova |

## Build pelo cabo

Ver `docs/mobile/qa-build-cabo.md` e `scripts/mobile/qa-cable-build.py`.
