-- Real owned local PG only. All synthetic rows roll back.
-- C3: a food that comes back by undo keeps its display unit on the panel.
BEGIN;
SET LOCAL request.jwt.claims='{"role":"service_role"}';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO,YMD';
\ir fixtures/conversation_meal_edit_fixture.sql
ALTER FUNCTION pg_temp.writer_resolved(jsonb) RENAME TO removal_base_resolved;
CREATE FUNCTION pg_temp.writer_resolved(source jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_set(jsonb_set(pg_temp.removal_base_resolved(source),'{items}',jsonb_build_array(
    jsonb_build_object('name','leite sintetico','food_db_id',NULL,'nutrition_source','user_kcal','quantity_g',206,
      'kcal',120,'protein_g',10,'carbs_g',10,'fat_g',2,'confidence',NULL,'input_indexes','[0]'::jsonb,
      'quantity_basis','portion_reference','display_qty',200,'display_unit','mL'),
    jsonb_build_object('name','whey sintetico','food_db_id',NULL,'nutrition_source','user_kcal','quantity_g',30,
      'kcal',120,'protein_g',10,'carbs_g',10,'fat_g',2,'confidence',NULL,'input_indexes','[0]'::jsonb,
      'quantity_basis','portion_reference','display_qty',1,'display_unit','scoop'))),
    '{totals}','{"kcal":240,"protein_g":20,"carbs_g":20,"fat_g":4}');
$$;
CREATE FUNCTION pg_temp.removal_units(u uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(x#>>'{meal,food_name}',x->'display_quantity')
  FROM jsonb_array_elements(public.read_nutrition_window_units(u,
    (SELECT array_agg(id ORDER BY id) FROM public.meal_logs WHERE user_id=u))->'items') x;
$$;

DO $test$
DECLARE
  u uuid:='c3ed0000-0000-4000-8000-000000000071';
  a uuid:='c3ed0000-0000-4000-8000-000000000072';
  c uuid:='c3ed0000-0000-4000-8000-000000000073';
  op uuid:='c3ed0000-0000-4000-8000-000000000074';
  state jsonb;
  removed jsonb;
  undone jsonb;
  whey uuid;
BEGIN
  PERFORM pg_temp.edit_seed(u,a,c);
  PERFORM pg_temp.writer_ok(pg_temp.removal_units(u)->'whey sintetico'
    @> '{"provenance":"sealed_original","value":1,"unit":"scoop"}'
    AND pg_temp.removal_units(u)->'leite sintetico' @> '{"value":200,"unit":"mL"}',
    'the registered meal shows 200 mL and 1 scoop');
  SELECT id INTO whey FROM public.meal_logs WHERE user_id=u AND food_name='whey sintetico';
  state:=public.read_conversation_meal_edit_state(u,c);
  removed:=public.apply_conversation_meal_item_removal(u,c,op,jsonb_build_object('schema','conversation.meal-edit.v1',
    'kind','remove','expected_revision',0,'expected_version','v1:'||repeat('a',64),'record_id',whey),
    state->'current_state','units-remove');
  PERFORM pg_temp.writer_ok(removed->>'action'='committed' AND removed#>>'{receipt,revision}'='1',
    'a meal registered with two foods allows removal at the first revision');
  PERFORM pg_temp.writer_ok(NOT pg_temp.removal_units(u) ? 'whey sintetico'
    AND pg_temp.removal_units(u)->'leite sintetico' @> '{"value":200,"unit":"mL"}',
    'the remaining food keeps its unit');
  state:=public.read_conversation_meal_edit_state(u,c);
  undone:=public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),jsonb_build_object('schema','conversation.meal-edit.v1',
    'kind','undo_remove','expected_revision',1,'expected_version','v1:'||repeat('a',64),'target_operation_id',op),
    state->'current_state','units-undo');
  PERFORM pg_temp.writer_ok(undone->>'action'='committed','the removal is undone');
  PERFORM pg_temp.writer_ok(pg_temp.removal_units(u)->'whey sintetico'
    @> '{"provenance":"audited_restore","value":1,"unit":"scoop","estimated":false}',
    'the food that came back keeps 1 scoop through the audited restore');
  PERFORM pg_temp.writer_ok(public.read_nutrition_window_units(u,ARRAY[(undone#>>'{receipt,new_item_ids,0}')::uuid])
    #>'{items,0,binding,revision}'='2'::jsonb,'the panel binds the restored food to the current revision');
END $test$;

SET CONSTRAINTS ALL IMMEDIATE;
SELECT count(*) AS meal_item_removal_unit_assertions FROM meal_writer_assertions;
ROLLBACK;
