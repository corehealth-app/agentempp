# Flow mais rápido — Entrega 4: navegação e telas fora da conversa

Vale para a navegação de quatro abas (`AppNavigationLayout.conversationalPreview`):
Flow · Alimentação · Treino · Jornada. A navegação antiga, de cinco abas, não mudou.

## O menu "Mais" saiu: onde foi parar cada item

| Item do antigo "Mais" | Onde está agora | Identificador |
|---|---|---|
| Resumo do dia (`legacyRoot(.today)`) | Botão na barra superior do Flow; abre a rota `AppRoute.daySummary` | `navigation.day-summary` |
| Registrar (`legacyRoot(.register)`) | Dividido em quatro: refeição e água dentro do Resumo do dia; treino na aba Treino; peso na Jornada. Só aparecem quando o registro está disponível | `day-summary.register-meal`, `day-summary.register-water`, `training.register`, `journey.register-weight` |
| Todos os planos (`legacyRoot(.plan)`) | Perfil → "Meus planos" | `profile.plans` |
| Biblioteca (`content(.library)`) | Perfil → "Biblioteca" | `profile.library` |
| Conversas anteriores (`flowChat`) | Jornada → "Histórico" | `journey.earlier-conversations` |
| Histórico (`mainHistory`) | Jornada → "Histórico" | `journey.history` |
| Perfil | Barra superior de todas as abas | `navigation.profile` |

A lista mora em `App/ConversationalDestinations.swift`. As telas desenham as
entradas dessa lista, e `ConversationalDestinationsTests` confere que nenhum
item ficou sem lugar.

## Rota do Resumo do dia (para quem liga a faixa "Hoje")

- Rota: `AppRoute.daySummary`. Ela pertence à aba do Flow (`tab == .today`).
- De dentro da pilha do Flow: `NavigationLink(value: AppRoute.daySummary)`,
  ou `router.navigate(to: .daySummary, in: .today)`.
- Para a tela abrir com zoom a partir do anel da faixa: ponha
  `.bodyFlowZoomSource(.daySummary)` no anel e acrescente `.daySummary` a
  `AppShellView.zoomRoutes` (hoje fora, porque o botão da barra não é origem
  de zoom; o teste `zoomRoute` trava isso e precisa mudar junto).
- A tela é a `TodayRootView` com `style: .daySummary(entries:)`. Ela usa o
  mesmo `TodayViewModel` da shell e não faz leitura nova.
- Quando a faixa estiver ligada, o botão da barra do Flow pode sair: é só
  remover a entrada `daySummary` da superfície `.flowToolbar`.

## O que as telas mostram

Tudo vem do servidor; o app não faz conta nova.

- **Alimentação:** barras da semana com a linha da meta de calorias que o dia
  guardou; anéis de calorias e proteína contra as metas do dia; carboidrato e
  gordura só em gramas, sem meta (decisão do Eduardo, 08/12); refeições com
  ícone e horário. Os dias aparecem como "Hoje", "Ontem", "seg., 7 dez"; nunca
  fuso nem data ISO. A tela não tem editar nem apagar por refeição, então o
  lápis e a lixeira não foram colocados.
- **Treino:** faixa da semana com os dias que têm registro, "Registrar treino",
  cartões de atividade com duração e gasto estimado.
- **Jornada:** peso em destaque com a linha do peso, sequência atual e maior,
  reavaliação ("em N dias", contados entre o dia local do servidor, vindo do
  `/today`, e a data que o servidor manda; sem o dia do servidor, só a data),
  Bloco 7.700, histórico e conversas anteriores. Cada número aparece uma vez
  só: o conteúdo antigo do Progresso, abaixo da visão nova, deixa de fora o
  que ela já mostra (`ProgressContentOmission`): peso (o cartão "Peso" das
  Tendências inclusive), sequências, blocos concluídos e próxima
  reavaliação. Continuam embaixo, uma vez, o que só existia lá: gordura
  corporal, XP e nível, déficit, conquistas, as datas de última atividade e
  de atualização e os gráficos de comida, bloco e dias com registro. Do
  cartão "Peso" das Tendências, o ponto de partida da linha passou para a
  visão nova ("Início: 22 de jun. · 80,0 kg"). Quando a leitura do peso
  falha, o aviso e o "Tentar de novo" ficam dentro do cartão do peso.
- **Perfil:** cabeçalho com objetivo, meta (`goal_type` e `goal_value` do
  `/profile`), peso, altura (`height_cm`) e metas do dia; objetivo e meta
  seguem a política clínica. Depois vêm "Meus planos", "Biblioteca" e a
  aparência.
- **Aparência:** quem nunca escolheu segue o iPhone (`system`). A escolha
  salva, inclusive a de dia e noite, continua valendo.
