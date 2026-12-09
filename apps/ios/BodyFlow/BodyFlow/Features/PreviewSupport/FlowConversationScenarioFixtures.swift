#if DEBUG
import Foundation

/// Synthetic payloads for the DEBUG conversation scenarios, copied unchanged
/// from the repository's own test fixtures:
/// `ConversationFeedbackPresentationV2PrimaryFixtures.json`
/// (root-primary-compatible-unit-pt-BR), `ConversationFeedbackPresentationV2Fixtures.json`
/// (pure-unit-meal-pt-BR day/block/education) and
/// `ConversationJournalV3PublicFixtures.json` (pages 3 and 5).
/// No patient content. Debug builds only; nothing of it exists in Release.
enum FlowConversationScenarioFixtures {
  static let mealReceipt = #"""
{
 "command_id": "b3b01000-0000-4000-8000-000000006703",
 "consumed_at": "2026-11-04T08:38:29.164555Z",
 "effect_version": "cmeal1:22eafbd56e192d4cce9fbb9ed27f067b4ac4d95d6f6eee5b7bd2884b963a9252",
 "input_hash": "c7f501894c6384d077b54b7e5a3b52fbb5b1feffab8baf356b6397a9a331eb66",
 "local_date": "2026-11-04",
 "log_ids": [
  "3513c30c-628d-408d-96f2-f4e87ad3993b",
  "fbfe36ca-6497-4cd7-953a-356f9985f83c"
 ],
 "meal_type": "cafe",
 "owner_id": "b3b01000-0000-4000-8000-000000006380",
 "provider_key": "conversation.meal/b3b01000-0000-4000-8000-000000006380/b3b01000-0000-4000-8000-000000006703",
 "registration_id": "51c2aac6-9761-47f2-a34f-927082cd01b1",
 "schema": "conversation.meal-effect.v1",
 "timezone": "UTC"
}
"""#
  static let mealWrapper = #"""
{
 "assistant": "Flow AI",
 "current_policy": {
  "assessment": "complete",
  "hide": {
   "balance": false,
   "block": false,
   "budget": false,
   "calories": false,
   "objective": false,
   "protein": false
  },
  "observed_at": "2026-11-04T08:38:29.452121Z",
  "pause_weight_loss_guidance": false,
  "phase_selection_pending": false,
  "professional_assessment_recommended": false,
  "recording_allowed": true,
  "target_source": "assigned_phase",
  "version": 1
 },
 "format": "sections",
 "mode": "historical",
 "original": {
  "kind": "meal",
  "local_date": "2026-11-04",
  "registration_id": "51c2aac6-9761-47f2-a34f-927082cd01b1",
  "schema": "registration.feedback.v3"
 },
 "provenance": {
  "command_id": "b3b01000-0000-4000-8000-000000006703",
  "epoch": "c9ceee93-6d6b-4207-8bf9-de9b50ea93d4",
  "observed_at": "2026-11-04T08:38:29.452121Z"
 },
 "recorded": {
  "items": [
   {
    "carbs_g": 9.89,
    "fat_g": 6.7,
    "food_name": "leite integral",
    "kcal": 125.7,
    "log_id": "3513c30c-628d-408d-96f2-f4e87ad3993b",
    "nutrition_source": "canonical_fuzzy",
    "protein_g": 6.49,
    "quantity": {
     "estimated": true,
     "reference_id": "fao-infoods-v2-whole-milk-tb",
     "unit": "mL",
     "value": 200
    },
    "quantity_g": 206
   },
   {
    "carbs_g": 1.88,
    "fat_g": 0.47,
    "food_name": "whey protein em pó",
    "kcal": 105.6,
    "log_id": "fbfe36ca-6497-4cd7-953a-356f9985f83c",
    "nutrition_source": "canonical_fuzzy",
    "protein_g": 23.44,
    "quantity": {
     "estimated": true,
     "reference_id": "app-household-whey-scoop-v1",
     "unit": "scoop",
     "value": 1
    },
    "quantity_g": 30
   }
  ],
  "kind": "meal",
  "meal_kind": "cafe",
  "totals": {
   "carbs_g": 11.8,
   "fat_g": 7.2,
   "kcal": 231.3,
   "protein_g": 29.9
  }
 },
 "schema": "conversation.feedback-presentation.v2",
 "sections": [
  {
   "key": "saved",
   "text": "Café da manhã registrado."
  },
  {
   "key": "items",
   "text": "leite integral · 200 mL (estimado, editável)\n125,7 kcal | Proteína: 6,49 g | Carboidratos: 9,89 g | Gorduras: 6,7 g\n\nwhey protein em pó · 1 medida (estimado, editável)\n105,6 kcal | Proteína: 23,44 g | Carboidratos: 1,88 g | Gorduras: 0,47 g"
  },
  {
   "key": "summary",
   "text": "Total aproximado da refeição: 231,3 kcal | Proteína: 29,9 g | Carboidratos: 11,8 g | Gorduras: 7,2 g"
  },
  {
   "key": "day",
   "text": "No momento deste registro (2026-11-04):\nO resumo oficial deste dia está indisponível; seu registro foi salvo."
  },
  {
   "key": "block",
   "text": "Progresso consolidado no momento do registro:\nOs dados consolidados do bloco estão indisponíveis."
  },
  {
   "key": "education",
   "text": "O comentário educativo está indisponível; seu registro continua salvo."
  }
 ],
 "status": "available"
}
"""#
  static let mealGroup = #"""
{
 "actions": {
  "save": {
   "allowed": true
  },
  "undo_registration": {
   "allowed": false,
   "reason": "version_changed"
  },
  "undo_save": {
   "allowed": true
  }
 },
 "admitted_at": "2026-11-04T08:38:28.660327Z",
 "command_id": "b3b01000-0000-4000-8000-000000006703",
 "current": {
  "day_closed": false,
  "expected_version": "v1:da2faf6b37127d5fc3a897d0e0bf59f7f406603fa7ac27fc945284dad7cbd1a1",
  "items": [
   {
    "carbs_g": 9.89,
    "consumed_at": "2026-11-04T08:38:29.164555Z",
    "fat_g": 6.7,
    "food_name": "leite integral",
    "id": "3513c30c-628d-408d-96f2-f4e87ad3993b",
    "kcal": 125.7,
    "meal_type": "cafe",
    "protein_g": 6.49,
    "quantity_display": {
     "estimated": true,
     "grams_per_unit": 1.03,
     "reference_id": "fao-infoods-v2-whole-milk-tb",
     "unit": "mL"
    },
    "quantity_g": 206,
    "source": "canonical_fuzzy"
   },
   {
    "carbs_g": 1.88,
    "consumed_at": "2026-11-04T08:38:29.164555Z",
    "fat_g": 0.47,
    "food_name": "whey protein em pó",
    "id": "fbfe36ca-6497-4cd7-953a-356f9985f83c",
    "kcal": 105.6,
    "meal_type": "cafe",
    "protein_g": 23.44,
    "quantity_display": {
     "estimated": true,
     "grams_per_unit": 30,
     "reference_id": "app-household-whey-scoop-v1",
     "unit": "scoop"
    },
    "quantity_g": 30,
    "source": "canonical_fuzzy"
   }
  ],
  "local_date": "2026-11-04",
  "timezone": "UTC"
 },
 "epoch": "c9ceee93-6d6b-4207-8bf9-de9b50ea93d4",
 "input_hash": "c7f501894c6384d077b54b7e5a3b52fbb5b1feffab8baf356b6397a9a331eb66",
 "last_operation": null,
 "lineage_compatible": true,
 "observed_at": "2026-11-04T08:38:30.205869+00:00",
 "original_receipt": {
  "command_id": "b3b01000-0000-4000-8000-000000006703",
  "consumed_at": "2026-11-04T08:38:29.164555Z",
  "effect_version": "cmeal1:22eafbd56e192d4cce9fbb9ed27f067b4ac4d95d6f6eee5b7bd2884b963a9252",
  "input_hash": "c7f501894c6384d077b54b7e5a3b52fbb5b1feffab8baf356b6397a9a331eb66",
  "local_date": "2026-11-04",
  "log_ids": [
   "3513c30c-628d-408d-96f2-f4e87ad3993b",
   "fbfe36ca-6497-4cd7-953a-356f9985f83c"
  ],
  "meal_type": "cafe",
  "owner_id": "b3b01000-0000-4000-8000-000000006380",
  "provider_key": "conversation.meal/b3b01000-0000-4000-8000-000000006380/b3b01000-0000-4000-8000-000000006703",
  "registration_id": "51c2aac6-9761-47f2-a34f-927082cd01b1",
  "schema": "conversation.meal-effect.v1",
  "timezone": "UTC"
 },
 "owner_id": "b3b01000-0000-4000-8000-000000006380",
 "registration_undo_expires_at": "2026-11-04T08:43:29.164555+00:00",
 "revision": 0,
 "schema": "conversation.meal-group.v1"
}
"""#
  static let mealSections = #"""
{
 "block": "Progresso consolidado no momento do registro:\nBloco 7.700: 3.120 / 7.700 kcal (41%).\nSaldo total já consolidado: 18.520 kcal · Blocos concluídos: 2.\nReferência teórica; este registro não cria crédito imediato nem garante uma mudança física de peso.",
 "day": "No momento deste registro (2026-11-05):\nDia: 2026-11-05\nConsumido: 1.785 / 2.400 kcal (74,4%).\nProteína: 126 / 150 g (84%).\nRestam para comida: 615 kcal.\nGasto de exercício indisponível. Exercício não aumenta a comida disponível.",
 "education": "Comentário educativo no momento do registro:\nEntre os itens registrados, leite integral tem a maior contribuição de energia e leite integral a maior contribuição de proteína. Mudar uma porção afeta a energia e os nutrientes; compare os itens antes de decidir o que ajustar. Seu bloco de longo prazo usa dias consolidados, sem crédito imediato por este registro. Quer me contar o que você prefere para conversarmos sobre um ajuste adequado?"
}
"""#
  static let workoutPage = #"""
{
 "auth_user_id": "10000000-0000-4000-8000-000000000002",
 "epoch": "18574851-8f1c-4a58-a6ae-cd69564204f7",
 "has_more": false,
 "items": [
  {
   "at": "2026-11-05T05:12:16.825949Z",
   "event_id": "intake/c1450000-0000-4000-8000-000000000015",
   "input": {
    "channel": "text",
    "text": "Fiz 30 minutos de caminhada moderada."
   },
   "kind": "intake",
   "lineage": {
    "command_id": "139f0000-0000-4000-8000-000000000034",
    "intake_id": "c1450000-0000-4000-8000-000000000015",
    "kind": "intake",
    "origin_epoch": "18574851-8f1c-4a58-a6ae-cd69564204f7",
    "parent_command_id": null
   },
   "outcome": {
    "feedback": {
     "assistant": "Flow AI",
     "current_policy": {
      "assessment": "incomplete",
      "hide": {
       "balance": true,
       "block": true,
       "budget": true,
       "calories": true,
       "objective": true,
       "protein": true
      },
      "observed_at": "2026-11-05T05:12:19.874000Z",
      "pause_weight_loss_guidance": false,
      "phase_selection_pending": false,
      "professional_assessment_recommended": false,
      "recording_allowed": true,
      "target_source": "unavailable",
      "version": 1
     },
     "format": "sections",
     "mode": "historical",
     "original": {
      "kind": "workout",
      "local_date": "2026-11-05",
      "registration_id": "139f0000-0000-4000-8000-000000000034",
      "schema": "registration.feedback.v3"
     },
     "provenance": {
      "command_id": "139f0000-0000-4000-8000-000000000034",
      "epoch": "18574851-8f1c-4a58-a6ae-cd69564204f7",
      "observed_at": "2026-11-05T05:12:19.874000Z"
     },
     "recorded": {
      "duration_min": 30,
      "estimated_kcal": 154,
      "intensity": "moderada",
      "kind": "workout",
      "log_id": "f9bcad42-4ee4-45ba-a721-bcf1b867d01f",
      "workout_type": "caminhada"
     },
     "schema": "conversation.feedback-presentation.v2",
     "sections": [
      {
       "key": "saved",
       "text": "Atividade registrada."
      },
      {
       "key": "items",
       "text": "caminhada · 30 min · moderada"
      },
      {
       "key": "summary",
       "text": "Gasto estimado: 154 kcal."
      },
      {
       "key": "day",
       "text": "No momento deste registro (2026-11-05):\nO resumo oficial deste dia está indisponível; seu registro foi salvo."
      },
      {
       "key": "block",
       "text": "Progresso histórico sob as orientações atuais:\nAs orientações de longo prazo estão pausadas."
      },
      {
       "key": "education",
       "text": "O comentário educativo está indisponível; seu registro continua salvo."
      }
     ],
     "status": "available"
    },
    "record": {
     "activity": {
      "duration_min": 30,
      "estimated_kcal": 154,
      "intensity": "moderada",
      "kind": "workout",
      "log_id": "f9bcad42-4ee4-45ba-a721-bcf1b867d01f",
      "workout_type": "caminhada"
     },
     "kind": "workout",
     "registration": {
      "committed_at": "2026-11-05T05:12:16.874709Z",
      "effect_version": 1,
      "local_date": "2026-11-05",
      "performed_at": "2026-11-05T05:12:16.825949Z",
      "provenance": "conversation.workout.v1",
      "registration_id": "139f0000-0000-4000-8000-000000000034",
      "time_zone": "UTC",
      "workout_id": "f9bcad42-4ee4-45ba-a721-bcf1b867d01f"
     }
    },
    "status": "registered"
   },
   "thread_id": "c1450000-0000-4000-8000-000000000015"
  }
 ],
 "mode": "historical",
 "next_cursor": null,
 "observed_at": "2026-11-05T05:12:19.874000Z",
 "owner_id": "139f0000-0000-4000-8000-000000000033",
 "schema": "conversation.journal-page.v3"
}
"""#
  static let questionPage = #"""
{
 "auth_user_id": "10000000-0000-4000-8000-000000000002",
 "epoch": "10000000-0000-4000-8000-000000000003",
 "has_more": false,
 "items": [
  {
   "at": "2026-11-04T12:00:04.123456Z",
   "event_id": "edit/10000000-0000-4000-8000-000000000041/10000000-0000-4000-8000-000000000080",
   "input": null,
   "kind": "edit",
   "lineage": {
    "command_id": "10000000-0000-4000-8000-000000000041",
    "intake_id": null,
    "kind": "meal.edit",
    "origin_epoch": "10000000-0000-4000-8000-000000000003",
    "parent_command_id": "10000000-0000-4000-8000-000000000002"
   },
   "outcome": {
    "feedback": null,
    "record": {
     "applied_at": "2026-11-04T12:00:04.123456+00:00",
     "change": "saved",
     "kind": "meal_edit",
     "new_item_ids": [
      "10000000-0000-4000-8000-000000000081"
     ],
     "next_record_id": "10000000-0000-4000-8000-000000000081",
     "operation_id": "10000000-0000-4000-8000-000000000080",
     "removed_item_ids": [
      "10000000-0000-4000-8000-000000000005"
     ],
     "revision": 1,
     "target_operation_id": null
    },
    "status": "registered"
   },
   "thread_id": "10000000-0000-4000-8000-000000000002"
  },
  {
   "at": "2026-11-04T12:00:03.000001Z",
   "event_id": "fulfillment/10000000-0000-4000-8000-000000000002/10000000-0000-4000-8000-000000000041",
   "input": null,
   "kind": "fulfillment",
   "lineage": {
    "command_id": "10000000-0000-4000-8000-000000000041",
    "intake_id": null,
    "kind": "meal.clarify",
    "origin_epoch": "10000000-0000-4000-8000-000000000003",
    "parent_command_id": "10000000-0000-4000-8000-000000000002"
   },
   "outcome": {
    "feedback": null,
    "record": {
     "effect_version": "cmeal1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
     "kind": "meal",
     "local_date": "2026-11-04",
     "log_ids": [
      "10000000-0000-4000-8000-000000000005"
     ],
     "meal_type": "almoco",
     "registration_id": "10000000-0000-4000-8000-000000000041"
    },
    "status": "registered"
   },
   "thread_id": "10000000-0000-4000-8000-000000000002"
  },
  {
   "at": "2026-11-04T12:00:02.000001Z",
   "event_id": "reply-result/10000000-0000-4000-8000-000000000002/10000000-0000-4000-8000-000000000041",
   "input": null,
   "kind": "reply_result",
   "lineage": {
    "command_id": "10000000-0000-4000-8000-000000000041",
    "intake_id": null,
    "kind": "meal.clarify",
    "origin_epoch": "10000000-0000-4000-8000-000000000003",
    "parent_command_id": "10000000-0000-4000-8000-000000000002"
   },
   "outcome": {
    "feedback": null,
    "observed_question": null,
    "reason": "preparation_observed",
    "status": "pending"
   },
   "thread_id": "10000000-0000-4000-8000-000000000002"
  },
  {
   "at": "2026-11-04T12:00:01.000001Z",
   "event_id": "reply/10000000-0000-4000-8000-000000000002/10000000-0000-4000-8000-000000000041",
   "input": {
    "answer": {
     "amount": 200,
     "food_index": 0,
     "kind": "quantity",
     "unit": "mL"
    },
    "channel": "structured"
   },
   "kind": "reply",
   "lineage": {
    "command_id": "10000000-0000-4000-8000-000000000041",
    "intake_id": null,
    "kind": "meal.clarify",
    "origin_epoch": "10000000-0000-4000-8000-000000000003",
    "parent_command_id": "10000000-0000-4000-8000-000000000002"
   },
   "outcome": {
    "feedback": null,
    "observed_question": {
     "allowed_units": [
      "g",
      "kg",
      "mL",
      "L",
      "caneca"
     ],
     "food_index": 0,
     "food_name": "leite",
     "kind": "quantity",
     "quantity_reference": {
      "estimated": true,
      "grams_per_unit": 1.03,
      "reference_id": "fao-infoods-v2-whole-milk-tb",
      "unit": "mL"
     }
    },
    "reason": "reply_observed",
    "status": "pending"
   },
   "thread_id": "10000000-0000-4000-8000-000000000002"
  },
  {
   "at": "2026-11-04T12:00:00.000001Z",
   "event_id": "command/10000000-0000-4000-8000-000000000002",
   "input": {
    "channel": "text",
    "text": "Comi leite"
   },
   "kind": "report",
   "lineage": {
    "command_id": "10000000-0000-4000-8000-000000000002",
    "intake_id": null,
    "kind": "meal.report",
    "origin_epoch": "10000000-0000-4000-8000-000000000003",
    "parent_command_id": null
   },
   "outcome": {
    "feedback": null,
    "reason": "missing_quantity",
    "status": "not_recorded"
   },
   "thread_id": "10000000-0000-4000-8000-000000000002"
  }
 ],
 "mode": "historical",
 "next_cursor": null,
 "observed_at": "2026-11-04T12:03:00.000001Z",
 "owner_id": "10000000-0000-4000-8000-000000000001",
 "schema": "conversation.journal-page.v3"
}
"""#
}
#endif
