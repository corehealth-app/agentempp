-- C4 "Adiciono ou corrijo?" (10/12/2026): "Era correção" tira o registro
-- anterior mesmo depois dos 5 minutos do "Desfazer registro". Real owned
-- local PG only; all synthetic rows roll back.
BEGIN;
SET LOCAL request.jwt.claims='{"role":"service_role"}'; SET LOCAL timezone='UTC'; SET LOCAL datestyle='ISO,YMD';
\ir fixtures/conversation_meal_edit_fixture.sql

DO $late$
DECLARE u uuid:='c4ac0000-0000-4000-8000-000000000001';a uuid:='c4ac0000-0000-4000-8000-000000000002';c uuid:='c4ac0000-0000-4000-8000-000000000003';
 op uuid:='c4ac0000-0000-4000-8000-000000000004';state jsonb;before_state jsonb;input jsonb;v jsonb;after jsonb;zone text;refused boolean;
BEGIN
 zone:=CASE WHEN extract(hour FROM clock_timestamp() AT TIME ZONE 'UTC') BETWEEN 2 AND 22 THEN 'UTC' ELSE 'Etc/GMT+12' END;
 PERFORM pg_temp.edit_seed(u,a,c,clock_timestamp()-interval '90 minutes',zone);
 state:=public.read_conversation_meal_edit_state(u,c);before_state:=pg_temp.edit_fingerprint(u);
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',0),state->'current_state','plain-late')->>'action'='undo_expired'
  AND pg_temp.edit_fingerprint(u)=before_state,'plain undo keeps its five minutes');
 BEGIN
  PERFORM public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',0)||'{"reason":"other"}',state->'current_state','bad-reason');
  refused:=false;
 EXCEPTION WHEN sqlstate '22023' THEN refused:=true; END;
 PERFORM pg_temp.writer_ok(refused AND pg_temp.edit_fingerprint(u)=before_state,'only add_or_correct is a reason');
 BEGIN
  PERFORM public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',0)||'{"reason":"add_or_correct","extra":1}',state->'current_state','extra-key');
  refused:=false;
 EXCEPTION WHEN sqlstate '22023' THEN refused:=true; END;
 PERFORM pg_temp.writer_ok(refused,'reason does not open other keys');
 input:=pg_temp.edit_input('undo_registration',0)||'{"reason":"add_or_correct"}';
 v:=public.undo_conversation_meal_registration(u,c,op,input,state->'current_state','add-or-correct');
 PERFORM pg_temp.writer_ok(v->>'action'='committed' AND v#>>'{receipt,kind}'='registration_undone' AND v#>>'{receipt,revision}'='1'
  AND v#>'{receipt,new_item_ids}'='[]'::jsonb AND v#>'{receipt,undo_expires_at}'='null'::jsonb,'late correction removes with the same receipt');
 PERFORM pg_temp.writer_ok(NOT EXISTS(SELECT 1 FROM public.meal_logs WHERE user_id=u)
  AND (SELECT calories_consumed=0 AND protein_g=0 AND carbs_g=0 AND fat_g=0 AND calories_target=1900 AND protein_target=120 AND exercise_calories=300 FROM public.daily_snapshots WHERE user_id=u),'whole meal leaves; targets and exercise stay');
 after:=pg_temp.edit_fingerprint(u);
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,op,input,NULL,'lost-response')=jsonb_set(v,'{action}','"replay"')
  AND pg_temp.edit_fingerprint(u)=after,'lost response replays');
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,op,pg_temp.edit_input('undo_registration',0),NULL,'same-op-plain')->>'action'='input_conflict','same operation without reason conflicts');
 PERFORM pg_temp.writer_ok((SELECT kind='undo_registration' FROM private.conversation_meal_edit_ids WHERE user_id=u AND operation_id=op),'audit keeps the undo kind');
END $late$;

DO $guards$
DECLARE u uuid:='c4ac0000-0000-4000-8000-000000000011';a uuid:='c4ac0000-0000-4000-8000-000000000012';c uuid:='c4ac0000-0000-4000-8000-000000000013';
 op uuid:='c4ac0000-0000-4000-8000-000000000014';state jsonb;before_state jsonb;reason jsonb:='{"reason":"add_or_correct"}';anchor uuid;effect jsonb;v jsonb;
BEGIN
 effect:=pg_temp.edit_seed(u,a,c);anchor:=(effect#>>'{log_ids,0}')::uuid;
 state:=public.read_conversation_meal_edit_state(u,c);
 v:=public.commit_conversation_meal_item_edit(u,c,op,pg_temp.edit_input('save',0,anchor),state->'current_state',pg_temp.edit_quantity(),'quantity_only','{"quantity_g":200}','guard-save');
 PERFORM pg_temp.writer_ok(v->>'action'='committed','fixture save');
 state:=public.read_conversation_meal_edit_state(u,c);before_state:=pg_temp.edit_fingerprint(u);
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',1)||reason,state->'current_state','edited')->>'action'='version_conflict'
  AND pg_temp.edit_fingerprint(u)=before_state,'an edited registration is never removed by the correction');
 PERFORM public.undo_conversation_meal_item_edit(u,c,gen_random_uuid(),pg_temp.edit_input('undo_save',1,NULL,op),state->'current_state','guard-undo-save');
 UPDATE public.daily_snapshots SET day_closed=true WHERE user_id=u;
 state:=public.read_conversation_meal_edit_state(u,c);before_state:=pg_temp.edit_fingerprint(u);
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',2)||reason,state->'current_state','closed')->>'action' IN('version_conflict','day_closed')
  AND pg_temp.edit_fingerprint(u)=before_state,'closed day still refuses');
END $guards$;

DO $closed$
DECLARE u uuid:='c4ac0000-0000-4000-8000-000000000021';a uuid:='c4ac0000-0000-4000-8000-000000000022';c uuid:='c4ac0000-0000-4000-8000-000000000023';
 state jsonb;before_state jsonb;
BEGIN
 PERFORM pg_temp.edit_seed(u,a,c);
 UPDATE public.daily_snapshots SET day_closed=true WHERE user_id=u;
 state:=public.read_conversation_meal_edit_state(u,c);before_state:=pg_temp.edit_fingerprint(u);
 PERFORM pg_temp.writer_ok(public.undo_conversation_meal_registration(u,c,gen_random_uuid(),pg_temp.edit_input('undo_registration',0)||'{"reason":"add_or_correct"}',state->'current_state','closed-initial')->>'action'='day_closed'
  AND pg_temp.edit_fingerprint(u)=before_state,'closed day refuses the correction');
END $closed$;
SET CONSTRAINTS ALL IMMEDIATE;
SELECT count(*) AS add_or_correct_undo_assertions FROM meal_writer_assertions;
ROLLBACK;
