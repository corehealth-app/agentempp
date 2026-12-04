-- A shared preparation can carry an identified food and no consumed quantity.
-- This witness only opens the existing linked question. It grants no write
-- authority and does not use the amount visible in the container.
BEGIN;

CREATE FUNCTION private.conversation_shared_photo_missing_quantity(source jsonb, food jsonb)
RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $function$
 SELECT coalesce(
   source->>'schema' = 'conversation.meal-source.v2'
   AND source->'source_units' = '["vision_items"]'::jsonb
   AND source#>>'{media,kind}' = 'conversation_photo'
   AND source#>>'{media,status}' = 'processed'
   AND source#>'{media,catalog_version}' = '2'::jsonb
   AND source#>>'{media,processing_result,schema}' = 'conversation.image-result.v1'
   AND source#>>'{media,processing_result,status}' = 'ready'
   AND source#>>'{media,processing_result,classification}' = 'meal'
   AND source#>>'{media,processing_result,analysis,type}' = 'meal'
   AND source#>>'{media,processing_result,analysis,meal_context}' = 'Porção individual não visível no recipiente'
   AND source#>'{media,processing_result,analysis,nutrition_label_visible}' IS DISTINCT FROM 'true'::jsonb
   AND jsonb_typeof(source#>'{media,processing_result,analysis,items}') = 'array'
   AND source#>'{media,processing_result,analysis,items,1}' IS NULL
   AND food->'name' = 'null'::jsonb
   AND food->'visual_index' = '0'::jsonb
   AND source#>>'{media,processing_result,analysis,items,0,notes}' = 'Porção consumida ainda não informada'
   AND source#>'{media,processing_result,analysis,items,0,quantity_g_estimate}' = '0'::jsonb
   AND CASE
     WHEN jsonb_typeof(source#>'{media,processing_result,analysis,items,0,confidence}') = 'number'
     THEN (source#>>'{media,processing_result,analysis,items,0,confidence}')::numeric BETWEEN 0.8 AND 1
     ELSE false
   END,
   false
 );
$function$;

REVOKE ALL ON FUNCTION private.conversation_shared_photo_missing_quantity(jsonb,jsonb)
FROM PUBLIC, anon, authenticated, service_role;

DO $patch$
DECLARE
 body text := pg_get_functiondef('private.conversation_continuation_question(jsonb,integer,jsonb,text,integer)'::regprocedure);
 before_guard constant text := $before$IF food IS NULL OR food->'name'='null'::jsonb OR food->'quantity'<>'null'::jsonb OR food->'unit'<>'null'::jsonb
   OR food->'visual_index'<>'null'::jsonb OR EXISTS($before$;
 after_guard constant text := $after$IF food IS NULL OR food->'quantity'<>'null'::jsonb OR food->'unit'<>'null'::jsonb
   OR (CASE WHEN food->'visual_index'='null'::jsonb THEN food->'name'='null'::jsonb
      ELSE NOT private.conversation_shared_photo_missing_quantity(parent#>'{source,context}',food) END)
   OR EXISTS($after$;
BEGIN
 IF encode(sha256(convert_to(body,'UTF8')),'hex') <> '51ad6d524fcf2bf74d35b0d246d0ee7320edf37d58d52b89a7d69c2325b2238f'
  OR cardinality(string_to_array(body,before_guard)) <> 2 THEN
  RAISE EXCEPTION 'conversation_shared_photo_portion_question_source_changed';
 END IF;
 EXECUTE replace(body,before_guard,after_guard);
END;
$patch$;

COMMIT;
