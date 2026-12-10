-- Owned synthetic PostgreSQL only. Every row is rolled back.
-- docs/CALCULO-MPP.md §2d: a conversation workout without intensity is
-- estimated as 'moderada' (decision 2026-12-10, WhatsApp parity). The stored
-- intensity stays what the person said; weight is still required.
BEGIN;
\ir fixtures/conversation_meal_thread_page_v2_fixture.sql
CREATE TEMP TABLE moderate_assertions(label text);
CREATE FUNCTION pg_temp.moderate_ok(v boolean,label text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'MODERATE_ASSERT: %',label;END IF;INSERT INTO moderate_assertions VALUES(label);END $$;
CREATE FUNCTION pg_temp.moderate_seed(u uuid,c uuid,t text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE e uuid;x jsonb;BEGIN
 SELECT epoch INTO e FROM private.workout_strength_authority_epochs WHERE user_id=u;
 x:=public.admit_conversation_workout_command(u,e,jsonb_build_object('command_protocol','conversation.command.v1','command_id',c,'kind','workout.report','source',jsonb_build_object('channel','text','text',t)));
 PERFORM pg_temp.moderate_ok(x->>'action'='admitted','admitted '||t);
 RETURN public.capture_conversation_workout_source(u,c,x#>>'{command,input_hash}',e);
END $$;
CREATE FUNCTION pg_temp.moderate_prepare(s jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.prepare_conversation_workout((s#>>'{context,owner_id}')::uuid,(s#>>'{context,command_id}')::uuid,s#>>'{context,input_hash}',s->>'source_hash',(s#>>'{context,epoch}')::uuid,private.conversation_workout_report_v2(s->'context',s->>'source_hash'));
$$;
CREATE FUNCTION pg_temp.moderate_commit(s jsonb,p jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.commit_conversation_workout((s#>>'{context,owner_id}')::uuid,(s#>>'{context,command_id}')::uuid,s#>>'{context,input_hash}',s->>'source_hash',(s#>>'{context,epoch}')::uuid,p->>'prepared_hash',p->'prepared');
$$;
DO $missing_intensity$
DECLARE u uuid:='139c0000-0000-4000-8000-0000000000d1';e uuid:=gen_random_uuid();row record;s jsonb;p jsonb;x jsonb;k integer;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 INSERT INTO public.users(id,email,status,timezone,country,country_confirmed) VALUES(u,'workout-default-moderate@example.invalid','active','UTC','BR',true);
 INSERT INTO private.workout_strength_authority_epochs(user_id,epoch,changed_at) VALUES(u,e,clock_timestamp());
 INSERT INTO public.user_profiles(user_id,weight_kg) VALUES(u,80);
 FOR row IN SELECT * FROM (VALUES
  ('Fiz 30 minutos de caminhada.','caminhada',30,NULL,'moderada'),
  ('Eu treinei musculação por 45 min','musculacao',45,NULL,'moderada'),
  ('Pedalei meia hora.','bicicleta',30,NULL,'moderada'),
  ('Caminhei por 30 minutos leve.','caminhada',30,'leve','leve'),
  ('Hoje corri 1 hora e 15 minutos em ritmo alto!','corrida',75,'alta','alta')
 ) v(t,slug,minutes,said,used) LOOP
  s:=pg_temp.moderate_seed(u,gen_random_uuid(),row.t);p:=pg_temp.moderate_prepare(s);
  k:=public.calc_workout_kcal(row.slug,row.minutes,row.used,80);
  PERFORM pg_temp.moderate_ok(p->>'action'='prepared' AND p#>>'{prepared,status}'='ready','prepared '||row.t);
  PERFORM pg_temp.moderate_ok(p#>>'{prepared,activity,intensity}' IS NOT DISTINCT FROM row.said,'prepared intensity is what was said '||row.t);
  PERFORM pg_temp.moderate_ok((p#>>'{prepared,activity,estimated_kcal}')::integer=k AND k>0 AND p#>>'{prepared,energy,status}'='available','kcal uses '||row.used||' '||row.t);
  x:=pg_temp.moderate_commit(s,p);
  PERFORM pg_temp.moderate_ok(x->>'action'='committed','committed '||row.t);
  PERFORM pg_temp.moderate_ok((SELECT intensity IS NOT DISTINCT FROM row.said AND estimated_kcal=k FROM public.workout_logs WHERE user_id=u AND id=(x#>>'{receipt,workout_id}')::uuid),'stored intensity unchanged and kcal kept '||row.t);
 END LOOP;
 PERFORM pg_temp.moderate_ok((SELECT exercise_energy_complete AND exercise_calories=(SELECT sum(estimated_kcal) FROM public.workout_logs WHERE user_id=u) FROM public.daily_snapshots WHERE user_id=u),'day energy complete with the default');
END $missing_intensity$;
DO $missing_weight$
DECLARE u uuid:='139c0000-0000-4000-8000-0000000000d2';e uuid:=gen_random_uuid();s jsonb;p jsonb;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 INSERT INTO public.users(id,email,status,timezone,country,country_confirmed) VALUES(u,'workout-default-moderate-noweight@example.invalid','active','UTC','BR',true);
 INSERT INTO private.workout_strength_authority_epochs(user_id,epoch,changed_at) VALUES(u,e,clock_timestamp());
 s:=pg_temp.moderate_seed(u,gen_random_uuid(),'Fiz 30 minutos de caminhada.');p:=pg_temp.moderate_prepare(s);
 PERFORM pg_temp.moderate_ok(p#>'{prepared,activity,estimated_kcal}'='null'::jsonb AND p#>>'{prepared,energy,status}'='unavailable','no weight still has no energy, no 70 kg fallback');
END $missing_weight$;
DO $simulator_w10$
-- Golden do simulador, 10/12/2026: a frase exata enviada pela conta QA, que
-- gravou os dois treinos sem gasto. Caminho de várias atividades (report v3).
DECLARE u uuid:='139c0000-0000-4000-8000-0000000000d3';a uuid:='139c0000-0000-4000-8000-0000000000d4';pp uuid:='139c0000-0000-4000-8000-0000000000d5';
 i uuid:='139c0000-0000-4000-8000-0000000000d6';seed jsonb;e uuid;raw jsonb;x jsonb;s jsonb;c jsonb;cmd jsonb;r jsonb;p jsonb;w jsonb;k integer;n integer:=0;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 seed:=pg_temp.continuation_seed(u,a,pp,false);e:=(seed#>>'{terminal,epoch}')::uuid;
 INSERT INTO public.user_profiles(user_id,weight_kg) VALUES(u,80) ON CONFLICT(user_id) DO UPDATE SET weight_kg=80;
 raw:=jsonb_build_object('intake_protocol','conversation.intake.v1','intake_id',i,'source',jsonb_build_object('channel','text','text','fiz 40 min de musculacao e 18 min de bike'));
 x:=public.admit_conversation_intake_activities(u,e,raw);
 s:=public.capture_conversation_intake_source(u,i,x#>>'{intake,input_hash}',e);
 c:=public.claim_conversation_intake_routing(u,i,x#>>'{intake,input_hash}',e,s->>'source_hash');
 x:=public.seal_conversation_intake_routing(u,i,x#>>'{intake,input_hash}',e,s->>'source_hash',(c->>'claim_id')::uuid,
  jsonb_build_object('schema','conversation.intake-routing.v1','kind','workout.report','reason','performed_activity'));
 PERFORM pg_temp.moderate_ok(jsonb_array_length(x#>'{selection,commands}')=2,'simulador: dois comandos');
 FOR cmd IN SELECT value FROM jsonb_array_elements(x#>'{selection,commands}') LOOP
  r:=public.capture_conversation_workout_source(u,(cmd->>'command_id')::uuid,cmd->>'input_hash',e);
  p:=public.prepare_conversation_workout(u,(cmd->>'command_id')::uuid,cmd->>'input_hash',r->>'source_hash',e,
   private.conversation_workout_report_version(r->'context',r->>'source_hash',3::smallint));
  k:=public.calc_workout_kcal(p#>>'{prepared,activity,workout_type}',(p#>>'{prepared,activity,duration_min}')::integer,'moderada',80);
  PERFORM pg_temp.moderate_ok(p#>>'{prepared,activity,intensity}' IS NULL AND (p#>>'{prepared,activity,estimated_kcal}')::integer=k AND k>0,'simulador: '||(p#>>'{prepared,activity,workout_type}')||' com gasto moderado');
  w:=public.commit_conversation_workout(u,(cmd->>'command_id')::uuid,cmd->>'input_hash',r->>'source_hash',e,p->>'prepared_hash',p->'prepared');
  PERFORM pg_temp.moderate_ok(w->>'action'='committed','simulador: gravado '||(p#>>'{prepared,activity,workout_type}'));
  n:=n+1;
 END LOOP;
 PERFORM pg_temp.moderate_ok(n=2 AND (SELECT count(*)=2 AND bool_and(estimated_kcal>0 AND intensity IS NULL) FROM public.workout_logs WHERE user_id=u AND workout_type IN('musculacao','bicicleta')),'simulador: musculação 40 e bicicleta 18 com gasto');
END $simulator_w10$;
SELECT count(*)||' moderate assertions passed' FROM moderate_assertions;
ROLLBACK;
