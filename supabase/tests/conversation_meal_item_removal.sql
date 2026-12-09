-- Real owned local PG only. All synthetic rows roll back.
-- C3: one food leaves a conversation meal, with a five-minute undo.
BEGIN;
SET LOCAL request.jwt.claims='{"role":"service_role"}';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO,YMD';
DO $$ BEGIN
  IF to_regprocedure('public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)') IS NULL THEN
    RAISE EXCEPTION 'MEAL_EDIT_RED:missing_item_removal';
  END IF;
END $$;
\ir fixtures/conversation_meal_edit_fixture.sql
CREATE FUNCTION pg_temp.removal_input(kind text,revision integer,anchor uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('schema','conversation.meal-edit.v1','kind',kind,'expected_revision',revision,
    'expected_version','v1:'||repeat('a',64))
  ||CASE kind WHEN 'remove' THEN jsonb_build_object('record_id',anchor)
    ELSE jsonb_build_object('target_operation_id',anchor) END;
$$;
CREATE FUNCTION pg_temp.removal_expired_fixture(u uuid,c uuid,synthetic uuid,source uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE prior private.conversation_meal_edit_operations%ROWTYPE;head private.conversation_meal_edit_heads%ROWTYPE;
  g jsonb;input jsonb;h text;epoch uuid;receipt jsonb;at timestamptz:=clock_timestamp()-interval '6 minutes';
BEGIN
  SELECT * INTO STRICT prior FROM private.conversation_meal_edit_operations WHERE user_id=u AND operation_id=source;
  SELECT * INTO STRICT head FROM private.conversation_meal_edit_heads WHERE user_id=u AND command_id=c;
  g:=private.conversation_meal_edit_group(u,c);
  input:=pg_temp.removal_input('remove',head.revision,(prior.before_items->0->>'id')::uuid);
  h:=encode(sha256(convert_to(private.conversation_command_canonical(input),'UTF8')),'hex');
  SELECT i.epoch INTO STRICT epoch FROM private.conversation_meal_edit_ids i WHERE user_id=u AND operation_id=source;
  receipt:=jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(prior.receipt,'{operation_id}',to_jsonb(synthetic)),
    '{input_hash}',to_jsonb(h)),'{revision}',to_jsonb(head.revision+1)),'{applied_at}',to_jsonb(at)),
    '{undo_expires_at}',to_jsonb(at+interval '5 minutes'));
  INSERT INTO private.conversation_meal_edit_ids VALUES(u,c,synthetic,epoch,h,'remove',at);
  INSERT INTO private.conversation_meal_edit_operations VALUES(u,c,synthetic,receipt,prior.before_items,'[]',g,g,at);
  UPDATE private.conversation_meal_edit_heads SET revision=head.revision+1,last_operation_id=synthetic,after_group=g
    WHERE user_id=u AND command_id=c;
END $$;

DO $test$
DECLARE
  u uuid:='c3ed0000-0000-4000-8000-000000000061';
  a uuid:='c3ed0000-0000-4000-8000-000000000062';
  c uuid:='c3ed0000-0000-4000-8000-000000000063';
  op uuid:='c3ed0000-0000-4000-8000-000000000064';
  first_op constant uuid:='c3ed0000-0000-4000-8000-000000000064';
  undo_id uuid:='c3ed0000-0000-4000-8000-000000000065';
  fx jsonb;
  state jsonb;
  saved jsonb;
  removed jsonb;
  undone jsonb;
  input jsonb;
  before_remove jsonb;
  after_remove jsonb;
  after_undo jsonb;
  two_items jsonb;
  bean_id uuid;
  rice_id uuid;
  refused boolean;
BEGIN
  fx:=pg_temp.edit_seed(u,a,c);
  -- A conversation meal with two foods, written by the audited Save.
  state:=public.read_conversation_meal_edit_state(u,c);
  saved:=public.commit_conversation_meal_item_edit(u,c,gen_random_uuid(),
    pg_temp.edit_input('save',0,(fx#>>'{log_ids,0}')::uuid)||jsonb_build_object('items',jsonb_build_array(
      jsonb_build_object('food_name','arroz sintetico','quantity_g',100),
      jsonb_build_object('food_name','feijao sintetico','quantity_g',80))),
    state->'current_state',
    '[{"food_name":"arroz sintetico","quantity_g":100,"kcal":130.04,"protein_g":2.31,"carbs_g":28.21,"fat_g":0.21,"source":"user_kcal","food_db_id":null,"confidence":null},
      {"food_name":"feijao sintetico","quantity_g":80,"kcal":61.6,"protein_g":3.84,"carbs_g":10.88,"fat_g":0.4,"source":"user_kcal","food_db_id":null,"confidence":null}]'::jsonb,
    'recalculated',NULL,'removal-two-items');
  PERFORM pg_temp.writer_ok(saved->>'action'='committed','two foods are saved through the audited edit');
  SELECT id INTO bean_id FROM public.meal_logs WHERE user_id=u AND food_name='feijao sintetico';
  SELECT id INTO rice_id FROM public.meal_logs WHERE user_id=u AND food_name='arroz sintetico';
  state:=public.read_conversation_meal_edit_state(u,c);
  input:=pg_temp.removal_input('remove',1,bean_id);
  before_remove:=pg_temp.edit_fingerprint(u);

  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('remove',0,bean_id),state->'current_state','stale-revision')->>'action'='version_conflict',
    'a stale revision removes nothing');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('remove',1,gen_random_uuid()),state->'current_state','foreign-record')->>'action'='version_conflict',
    'a record outside the meal removes nothing');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    input,jsonb_set(state->'current_state','{snapshot,calories_consumed}','9999'),'stale-state')->>'action'='version_conflict',
    'a stale screen state removes nothing');
  PERFORM pg_temp.writer_ok(pg_temp.edit_fingerprint(u)=before_remove,'refusals have no effect');

  removed:=public.apply_conversation_meal_item_removal(u,c,op,input,state->'current_state','synthetic-remove');
  PERFORM pg_temp.writer_ok(removed->>'action'='committed' AND removed#>>'{receipt,kind}'='item_removed'
    AND removed#>>'{receipt,revision}'='2' AND removed#>'{receipt,removed_item_ids}'=jsonb_build_array(bean_id)
    AND removed#>'{receipt,new_item_ids}'='[]'::jsonb AND removed#>'{receipt,next_record_id}'='null'::jsonb
    AND (removed#>>'{receipt,undo_expires_at}')::timestamptz=(removed#>>'{receipt,applied_at}')::timestamptz+interval '5 minutes',
    'removal returns a durable receipt with its own five-minute undo');
  PERFORM pg_temp.writer_ok(NOT EXISTS(SELECT 1 FROM public.meal_logs WHERE id=bean_id)
    AND EXISTS(SELECT 1 FROM public.meal_logs WHERE id=rice_id),'only the chosen food leaves');
  PERFORM pg_temp.writer_ok((SELECT calories_consumed=130 AND protein_g=2.31 AND carbs_g=28.21 AND fat_g=0.21
      AND calories_target=1900 AND protein_target=120 AND exercise_calories=300
    FROM public.daily_snapshots WHERE user_id=u),'the day sums again; goals and exercise stay');
  PERFORM pg_temp.writer_ok((removed#>>'{receipt,snapshot,calories_consumed}')::integer=130,'receipt carries the new day total');
  after_remove:=pg_temp.edit_fingerprint(u);
  PERFORM pg_temp.writer_ok(after_remove->'effects'=before_remove->'effects'
    AND after_remove->'progress'=before_remove->'progress' AND after_remove->'workouts'=before_remove->'workouts',
    'original receipt, progress and workouts stay unchanged');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,op,input,NULL,'lost-response')
    =jsonb_set(removed,'{action}','"replay"') AND pg_temp.edit_fingerprint(u)=after_remove,
    'a lost response replays without a second removal');
  PERFORM pg_temp.writer_ok(public.read_conversation_meal_edit_operation(u,c,op,input)->'receipt'=removed->'receipt',
    'operation reconciliation reads the immutable receipt');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,op,
    pg_temp.removal_input('remove',1,rice_id),NULL,'changed-intent')->>'action'='input_conflict',
    'the same operation cannot change its food');
  state:=public.read_conversation_meal_edit_state(u,c);
  PERFORM pg_temp.writer_ok(state->>'revision'='2' AND (state->>'lineage_compatible')::boolean
    AND jsonb_array_length(state#>'{current_state,items}')=1,'reopen shows the remaining food on the same lineage');
  PERFORM pg_temp.writer_ok(NOT EXISTS(SELECT 1 FROM private.conversation_thread_events_v2(
    u,(state#>>'{command,epoch}')::uuid) e WHERE e.operation_id=op),'older journal versions skip the new kind');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('remove',2,rice_id),state->'current_state','last-item')->>'action'='last_item',
    'the last food never leaves through removal');
  PERFORM pg_temp.writer_ok(public.undo_conversation_meal_item_edit(u,c,gen_random_uuid(),
    pg_temp.edit_input('undo_save',2,NULL,op),state->'current_state','wrong-undo')->>'action'='version_conflict',
    'undo of a save cannot undo a removal');

  undone:=public.apply_conversation_meal_item_removal(u,c,undo_id,
    pg_temp.removal_input('undo_remove',2,op),state->'current_state','synthetic-undo-remove');
  PERFORM pg_temp.writer_ok(undone->>'action'='committed' AND undone#>>'{receipt,kind}'='item_remove_undone'
    AND undone#>>'{receipt,revision}'='3' AND undone#>>'{receipt,target_operation_id}'=op::text
    AND undone#>'{receipt,undo_expires_at}'='null'::jsonb AND undone#>'{receipt,removed_item_ids}'='[]'::jsonb
    AND jsonb_array_length(undone#>'{receipt,new_item_ids}')=1,'undo returns the food under a new identity');
  after_undo:=pg_temp.edit_fingerprint(u);
  PERFORM pg_temp.writer_ok(
    (SELECT jsonb_agg(to_jsonb(m)-ARRAY['id','created_at'] ORDER BY food_name) FROM public.meal_logs m WHERE user_id=u)
    =(SELECT jsonb_agg(x-ARRAY['id','created_at'] ORDER BY x->>'food_name') FROM jsonb_array_elements(before_remove->'logs') x),
    'undo restores every column of the removed food');
  PERFORM pg_temp.writer_ok(
    (SELECT jsonb_agg(x-ARRAY['updated_at']) FROM jsonb_array_elements(after_undo->'snapshots') x)
    =(SELECT jsonb_agg(x-ARRAY['updated_at']) FROM jsonb_array_elements(before_remove->'snapshots') x),
    'undo restores the day totals exactly');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,undo_id,
    pg_temp.removal_input('undo_remove',2,op),NULL,'lost-undo')=jsonb_set(undone,'{action}','"replay"')
    AND pg_temp.edit_fingerprint(u)=after_undo,'a lost undo response replays');
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('undo_remove',3,op),NULL,'no-redo')->>'action'='version_conflict','no second undo');

  -- Expired window: a removal whose undo deadline already passed.
  state:=public.read_conversation_meal_edit_state(u,c);
  SELECT id INTO bean_id FROM public.meal_logs WHERE user_id=u AND food_name='feijao sintetico';
  op:=gen_random_uuid();
  removed:=public.apply_conversation_meal_item_removal(u,c,op,pg_temp.removal_input('remove',3,bean_id),
    state->'current_state','second-remove');
  PERFORM pg_temp.writer_ok(removed->>'action'='committed','a restored food can be removed again');
  -- The audit is immutable: a synthetic removal at the next revision carries
  -- a deadline that already passed (same technique as edit_deadline_fixture).
  undo_id:=gen_random_uuid();
  PERFORM pg_temp.removal_expired_fixture(u,c,undo_id,op);
  state:=public.read_conversation_meal_edit_state(u,c);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('undo_remove',5,undo_id),state->'current_state','late-undo')->>'action'='undo_expired',
    'undo after five minutes is refused');
  undo_id:='c3ed0000-0000-4000-8000-000000000065';

  -- A closed day refuses removal.
  UPDATE public.daily_snapshots SET day_closed=true WHERE user_id=u;
  state:=public.read_conversation_meal_edit_state(u,c);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('remove',5,rice_id),state->'current_state','closed-day')->>'action'='day_closed',
    'a closed day changes nothing');
  UPDATE public.daily_snapshots SET day_closed=false WHERE user_id=u;

  BEGIN
    PERFORM public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
      pg_temp.removal_input('remove',5,rice_id)||'{"items":[]}',state->'current_state','extra-key');
    refused:=false;
  EXCEPTION WHEN invalid_parameter_value THEN refused:=true;
  END;
  PERFORM pg_temp.writer_ok(refused,'unknown input keys are refused');
  BEGIN
    PERFORM public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
      pg_temp.edit_input('save',5,rice_id),state->'current_state','other-kind');
    refused:=false;
  EXCEPTION WHEN invalid_parameter_value THEN refused:=true;
  END;
  PERFORM pg_temp.writer_ok(refused,'other edit kinds cannot enter through removal');

  PERFORM pg_temp.writer_ok(NOT has_function_privilege('authenticated',
    'public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)','EXECUTE')
    AND NOT has_function_privilege('anon',
    'public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)','EXECUTE')
    AND has_function_privilege('service_role',
    'public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)','EXECUTE'),
    'only the backend can call the removal writer');

  -- The exact completed undo (first removal) still replays before reset.
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,undo_id,
    pg_temp.removal_input('undo_remove',2,first_op),NULL,'before-reset')->>'action'='replay',
    'the completed undo replays before reset');
  PERFORM public.reset_user_conversation_atomic(u,true);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,undo_id,
    pg_temp.removal_input('undo_remove',2,first_op),NULL,'after-reset')='{"action":"stale_epoch"}'::jsonb,
    'reset wins over a completed undo replay');
  DELETE FROM public.users WHERE id=u; DELETE FROM auth.users WHERE id=a;
  PERFORM pg_temp.writer_ok(NOT EXISTS(SELECT 1 FROM private.conversation_meal_edit_ids WHERE user_id=u),
    'owner delete cascades removal identities');
END $test$;

-- Interactions the adversarial review asked for (09/12/2026).
CREATE FUNCTION pg_temp.removal_two_foods(u uuid,a uuid,c uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE fx jsonb;state jsonb;
BEGIN
  fx:=pg_temp.edit_seed(u,a,c);
  state:=public.read_conversation_meal_edit_state(u,c);
  IF public.commit_conversation_meal_item_edit(u,c,gen_random_uuid(),
    pg_temp.edit_input('save',0,(fx#>>'{log_ids,0}')::uuid)||jsonb_build_object('items',jsonb_build_array(
      jsonb_build_object('food_name','arroz sintetico','quantity_g',100),
      jsonb_build_object('food_name','feijao sintetico','quantity_g',80))),
    state->'current_state',
    '[{"food_name":"arroz sintetico","quantity_g":100,"kcal":130.04,"protein_g":2.31,"carbs_g":28.21,"fat_g":0.21,"source":"user_kcal","food_db_id":null,"confidence":null},
      {"food_name":"feijao sintetico","quantity_g":80,"kcal":61.6,"protein_g":3.84,"carbs_g":10.88,"fat_g":0.4,"source":"user_kcal","food_db_id":null,"confidence":null}]'::jsonb,
    'recalculated',NULL,'two-foods')->>'action'<>'committed' THEN
    RAISE EXCEPTION 'removal_two_foods_not_committed';
  END IF;
  RETURN jsonb_build_object(
    'rice',(SELECT id FROM public.meal_logs WHERE user_id=u AND food_name='arroz sintetico'),
    'bean',(SELECT id FROM public.meal_logs WHERE user_id=u AND food_name='feijao sintetico'));
END $$;

DO $interactions$
DECLARE
  u uuid; a uuid; c uuid; ids jsonb; state jsonb; v jsonb; op uuid; before jsonb; day date;
BEGIN
  -- 1. A meal moved to yesterday is not editable by removal.
  u:='c3ed0000-0000-4000-8000-000000000081';a:='c3ed0000-0000-4000-8000-000000000082';c:='c3ed0000-0000-4000-8000-000000000083';
  ids:=pg_temp.removal_two_foods(u,a,c);
  state:=public.read_conversation_meal_edit_state(u,c);
  day:=(state#>>'{current_state,snapshot,date}')::date-1;
  INSERT INTO public.daily_snapshots(user_id,date,calories_target,exercise_calories) VALUES(u,day,1700,0);
  v:=public.apply_conversation_meal_placement(u,c,gen_random_uuid(),
    pg_temp.edit_input('placement',1)||jsonb_build_object('local_date',day,'meal_type','jantar'),state->'current_state');
  PERFORM pg_temp.writer_ok(v->>'action'='committed','the meal moves to yesterday');
  state:=public.read_conversation_meal_edit_state(u,c);
  before:=pg_temp.edit_fingerprint(u);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('remove',2,(ids->>'bean')::uuid),state->'current_state','yesterday')->>'action'='day_closed'
    AND pg_temp.edit_fingerprint(u)=before,'a food of yesterday''s meal does not leave');

  -- 2. A meal type change today, then removal and undo, keep the corrected type.
  u:='c3ed0000-0000-4000-8000-000000000091';a:='c3ed0000-0000-4000-8000-000000000092';c:='c3ed0000-0000-4000-8000-000000000093';
  ids:=pg_temp.removal_two_foods(u,a,c);
  state:=public.read_conversation_meal_edit_state(u,c);
  v:=public.apply_conversation_meal_placement(u,c,gen_random_uuid(),
    pg_temp.edit_input('placement',1)||jsonb_build_object('local_date',state#>>'{current_state,snapshot,date}','meal_type','jantar'),
    state->'current_state');
  PERFORM pg_temp.writer_ok(v->>'action'='committed','the meal type changes to dinner');
  state:=public.read_conversation_meal_edit_state(u,c);
  op:=gen_random_uuid();
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,op,
    pg_temp.removal_input('remove',2,(ids->>'bean')::uuid),state->'current_state','after-placement')->>'action'='committed',
    'a food leaves after a meal type change');
  state:=public.read_conversation_meal_edit_state(u,c);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_placement(u,c,gen_random_uuid(),
    pg_temp.edit_input('undo_placement',3)||jsonb_build_object('target_operation_id',v#>>'{receipt,operation_id}'),
    state->'current_state')->>'action'='version_conflict','the earlier type change can no longer be undone');
  v:=public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('undo_remove',3,op),state->'current_state','undo-after-placement');
  PERFORM pg_temp.writer_ok(v->>'action'='committed' AND (SELECT bool_and(meal_type='jantar') AND count(*)=2
    FROM public.meal_logs WHERE user_id=u),'undo brings the food back as dinner, like the rest of the meal');

  -- 3. A quantity save after the removal closes its undo.
  u:='c3ed0000-0000-4000-8000-0000000000a1';a:='c3ed0000-0000-4000-8000-0000000000a2';c:='c3ed0000-0000-4000-8000-0000000000a3';
  ids:=pg_temp.removal_two_foods(u,a,c);
  state:=public.read_conversation_meal_edit_state(u,c);
  op:=gen_random_uuid();
  PERFORM public.apply_conversation_meal_item_removal(u,c,op,
    pg_temp.removal_input('remove',1,(ids->>'bean')::uuid),state->'current_state','remove-then-save');
  state:=public.read_conversation_meal_edit_state(u,c);
  v:=public.commit_conversation_meal_item_edit(u,c,gen_random_uuid(),pg_temp.edit_input('save',2,(ids->>'rice')::uuid),
    state->'current_state',pg_temp.edit_quantity(),'quantity_only','{"quantity_g":200}','save-after-remove');
  PERFORM pg_temp.writer_ok(v->>'action'='committed','the remaining food can be corrected after a removal');
  state:=public.read_conversation_meal_edit_state(u,c);
  before:=pg_temp.edit_fingerprint(u);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('undo_remove',3,op),state->'current_state','late-undo')->>'action'='version_conflict'
    AND pg_temp.edit_fingerprint(u)=before,'a later save closes the removal undo');

  -- 4. A change made outside the conversation (Alimentação screen) closes the undo.
  u:='c3ed0000-0000-4000-8000-0000000000b1';a:='c3ed0000-0000-4000-8000-0000000000b2';c:='c3ed0000-0000-4000-8000-0000000000b3';
  ids:=pg_temp.removal_two_foods(u,a,c);
  state:=public.read_conversation_meal_edit_state(u,c);
  op:=gen_random_uuid();
  PERFORM public.apply_conversation_meal_item_removal(u,c,op,
    pg_temp.removal_input('remove',1,(ids->>'bean')::uuid),state->'current_state','remove-then-outside');
  UPDATE public.meal_logs SET quantity_g=150 WHERE id=(ids->>'rice')::uuid;
  state:=public.read_conversation_meal_edit_state(u,c);
  PERFORM pg_temp.writer_ok(NOT (state->>'lineage_compatible')::boolean,'an outside change breaks the lineage');
  before:=pg_temp.edit_fingerprint(u);
  PERFORM pg_temp.writer_ok(public.apply_conversation_meal_item_removal(u,c,gen_random_uuid(),
    pg_temp.removal_input('undo_remove',2,op),state->'current_state','outside-undo')->>'action'='version_conflict'
    AND pg_temp.edit_fingerprint(u)=before,'undo never restores over an outside change');
END $interactions$;

SET CONSTRAINTS ALL IMMEDIATE;
SELECT count(*) AS meal_item_removal_assertions FROM meal_writer_assertions;
ROLLBACK;
