-- Use the real private functions and synthetic source bytes. No meal rows are inserted.
BEGIN;
CREATE TEMP TABLE fixture(parent jsonb);
INSERT INTO fixture VALUES ($fixture$
{
  "binding": {
    "owner_id": "10000000-0000-4000-8000-000000000001",
    "command_id": "10000000-0000-4000-8000-000000000002",
    "input_hash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "epoch": "10000000-0000-4000-8000-000000000003"
  },
  "decision": {
    "decision_hash": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    "reason": "missing_quantity",
    "food_indexes": [
      0
    ]
  },
  "source": {
    "source_hash": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
    "context": {
      "schema": "conversation.meal-source.v2",
      "media": {
        "kind": "conversation_photo",
        "catalog_version": 2,
        "status": "processed",
        "processing_result": {
          "schema": "conversation.image-result.v1",
          "status": "ready",
          "classification": "meal",
          "analysis": {
            "type": "meal",
            "meal_context": "Porção individual não visível no recipiente",
            "items": [
              {
                "name": "moqueca de peixe",
                "quantity_g_estimate": 0,
                "confidence": 0.92,
                "notes": "Porção consumida ainda não informada"
              }
            ]
          }
        }
      },
      "source_units": [
        "vision_items"
      ]
    }
  },
  "semantic": {
    "result_hash": "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    "result": {
      "foods": [
        {
          "index": 0,
          "name": null,
          "quantity": null,
          "unit": null,
          "visual_index": 0
        }
      ]
    }
  }
}
$fixture$::jsonb);
DO $case$
DECLARE p jsonb; q jsonb; changed jsonb; cuscuz jsonb;
BEGIN
 SELECT parent INTO p FROM fixture;
 q:=private.conversation_continuation_question(p,0,'[]'::jsonb,'quantity',0);
 IF q IS NULL OR q->>'food_name' <> 'moqueca de peixe' OR q->'allowed_units' <> '["g","kg"]'::jsonb
   OR private.conversation_continuation_grams('{"kind":"quantity","food_index":0,"amount":220,"unit":"g"}'::jsonb,q) IS DISTINCT FROM 220::numeric
 THEN RAISE EXCEPTION 'shared_quantity_link_failed';END IF;
 changed:=jsonb_set(p,'{source,context,media,processing_result,analysis,items,0,quantity_g_estimate}','1050'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'shared_pan_mass_used';END IF;
 changed:=jsonb_set(p,'{source,context,media,processing_result,analysis,items,0,notes}','"Outra observação"'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'shared_unbound_photo_admitted';END IF;
 changed:=jsonb_set(p,'{source,context,media,processing_result,analysis,nutrition_label_visible}','true'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'label_guards_changed';END IF;
 changed:=jsonb_set(p,'{binding,command_id}','"10000000-0000-4000-8000-000000000009"'::jsonb);
 IF q->>'question_key' IS NOT DISTINCT FROM (private.conversation_continuation_question(changed,0,'[]','quantity',0)->>'question_key')
 THEN RAISE EXCEPTION 'original_binding_not_used';END IF;
 IF private.conversation_continuation_question(p,1,'[{"answer":{"kind":"quantity","food_index":0}}]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'quantity_question_repeated';END IF;
 cuscuz:=jsonb_set(p,'{source,context,media,processing_result,analysis,meal_context}','"Porção individual a confirmar"'::jsonb);
 cuscuz:=jsonb_set(cuscuz,'{source,context,media,processing_result,analysis,items,0,name}','"cuscuz de milho cozido"'::jsonb);
 q:=private.conversation_continuation_question(cuscuz,0,'[]','quantity',0);
 IF q IS NULL OR q->>'food_name' IS DISTINCT FROM 'cuscuz de milho cozido' OR q->'allowed_units' <> '["g","kg"]'::jsonb
   OR private.conversation_continuation_grams('{"kind":"quantity","food_index":0,"amount":120,"unit":"g"}'::jsonb,q) IS DISTINCT FROM 120::numeric
 THEN RAISE EXCEPTION 'unverified_cuscuz_quantity_link_failed';END IF;
 changed:=jsonb_set(cuscuz,'{source,context,media,processing_result,analysis,items,0,quantity_g_estimate}','250'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'unverified_container_mass_used';END IF;
 changed:=jsonb_set(cuscuz,'{source,context,media,processing_result,analysis,items,1}',
   '{"name":"granola","quantity_g_estimate":30,"confidence":0.9}'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'unverified_multiple_items_admitted';END IF;
 changed:=jsonb_set(cuscuz,'{source,context,media,processing_result,analysis,items,0,notes}','"Outra observação"'::jsonb);
 IF private.conversation_continuation_question(changed,0,'[]','quantity',0) IS NOT NULL
 THEN RAISE EXCEPTION 'unverified_unbound_photo_admitted';END IF;
 changed:=jsonb_set(p,'{source,context}', '{"schema":"conversation.meal-source.v1","source_units":["command_text"],"source_input":{"source":{"channel":"text","text":"arroz"}}}'::jsonb);
 changed:=jsonb_set(changed,'{semantic,result,foods}', '[{"index":0,"name":{"unit":"command_text","start":0,"end":5},"quantity":null,"unit":null,"visual_index":null}]'::jsonb);
 IF (private.conversation_continuation_question(changed,0,'[]','quantity',0)->>'food_name') IS DISTINCT FROM 'arroz'
 THEN RAISE EXCEPTION 'legacy_text_question_changed';END IF;
 IF EXISTS (
   SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) AS role_name
   WHERE has_function_privilege(role_name,'private.conversation_shared_photo_missing_quantity(jsonb,jsonb)','EXECUTE')
 )
 THEN RAISE EXCEPTION 'unexpected_private_helper_grant';END IF;
 RAISE NOTICE 'PASS linked shared and unverified photo questions use the stated quantity and reject container mass';
END;
$case$;
ROLLBACK;
