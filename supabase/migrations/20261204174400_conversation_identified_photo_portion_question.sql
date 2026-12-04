-- An identified preparation can await a consumed quantity even when vision
-- could not decide the serving scope. Keep the existing source and zero-weight
-- proof before allowing a linked quantity question.
BEGIN;

CREATE OR REPLACE FUNCTION private.conversation_shared_photo_missing_quantity(source jsonb, food jsonb)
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
   AND source#>>'{media,processing_result,analysis,meal_context}' IN (
     'Porção individual não visível no recipiente',
     'Porção individual a confirmar'
   )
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

COMMIT;
