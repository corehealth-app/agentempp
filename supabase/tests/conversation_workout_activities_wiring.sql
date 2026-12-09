-- Várias atividades numa mensagem, parte 2, de ponta a ponta com as RPCs
-- reais e rollback no fim. Frase exata do P08-067 (04/06): "fiz 40 min de
-- musculação e 18 min de bike" vira DOIS treinos, musculação 40 e bicicleta
-- 18; nenhum some. Sem modelo, rede ou provedor.
BEGIN;
SET LOCAL request.jwt.claims='{"role":"service_role"}';SET LOCAL timezone='UTC';SET LOCAL datestyle='ISO,YMD';
\ir fixtures/conversation_meal_thread_page_v2_fixture.sql
CREATE TEMP TABLE wiring_results(n serial,label text,ok boolean) ON COMMIT DROP;
CREATE FUNCTION pg_temp.ok(v boolean,label text) RETURNS void LANGUAGE sql AS $$ INSERT INTO wiring_results(label,ok) VALUES(label,coalesce(v,false)) $$;
CREATE FUNCTION pg_temp.route(u uuid,e uuid,i uuid,t text,activities boolean,kind text DEFAULT 'workout.report') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE a jsonb;s jsonb;c jsonb;raw jsonb;
BEGIN
 raw:=jsonb_build_object('intake_protocol','conversation.intake.v1','intake_id',i,'source',jsonb_build_object('channel','text','text',t));
 a:=CASE WHEN activities THEN public.admit_conversation_intake_activities(u,e,raw) ELSE public.admit_conversation_intake(u,e,raw) END;
 IF a->>'action'<>'admitted' THEN RETURN jsonb_build_object('admit',a);END IF;
 s:=public.capture_conversation_intake_source(u,i,a#>>'{intake,input_hash}',e);
 c:=public.claim_conversation_intake_routing(u,i,a#>>'{intake,input_hash}',e,s->>'source_hash');
 RETURN public.seal_conversation_intake_routing(u,i,a#>>'{intake,input_hash}',e,s->>'source_hash',(c->>'claim_id')::uuid,
  jsonb_build_object('schema','conversation.intake-routing.v1','kind',kind,'reason','performed_activity'));
END $$;
CREATE FUNCTION pg_temp.write(u uuid,e uuid,cmd jsonb,version smallint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;p jsonb;child uuid:=(cmd->>'command_id')::uuid;
BEGIN
 r:=public.capture_conversation_workout_source(u,child,cmd->>'input_hash',e);
 p:=public.prepare_conversation_workout(u,child,cmd->>'input_hash',r->>'source_hash',e,
  private.conversation_workout_report_version(r->'context',r->>'source_hash',version));
 IF p#>>'{prepared,status}' IS DISTINCT FROM 'ready' THEN RETURN jsonb_build_object('prepared',p);END IF;
 RETURN public.commit_conversation_workout(u,child,cmd->>'input_hash',r->>'source_hash',e,p->>'prepared_hash',p->'prepared')||jsonb_build_object('prepared',p->'prepared');
END $$;

DO $wiring$
DECLARE u uuid:='d1050000-0000-4000-8000-000000000001';a uuid:='d1050000-0000-4000-8000-000000000002';p uuid:='d1050000-0000-4000-8000-000000000003';
 seed jsonb;e uuid;x jsonb;y jsonb;c0 jsonb;c1 jsonb;w0 jsonb;w1 jsonb;version smallint;n integer;t text;iid uuid;m1 integer;m2 integer;u2 uuid;e2 uuid;
BEGIN
 seed:=pg_temp.continuation_seed(u,a,p,false);e:=(seed#>>'{terminal,epoch}')::uuid;

 -- P08-067 exata, com a marca: dois comandos.
 x:=pg_temp.route(u,e,'d1050000-0000-4000-8000-000000000010','fiz 40 min de musculação e 18 min de bike',true);
 PERFORM pg_temp.ok(x->>'action'='sealed' AND x#>>'{selection,schema}'='conversation.intake-selection.v3','P08-067: seleção v3');
 PERFORM pg_temp.ok(jsonb_array_length(x#>'{selection,commands}')=2,'P08-067: dois comandos');
 c0:=x#>'{selection,commands,0}';c1:=x#>'{selection,commands,1}';
 PERFORM pg_temp.ok(c0=x#>'{selection,command}','o primeiro comando é o command de sempre');
 PERFORM pg_temp.ok(c0#>'{input,activity}'='{"index":0,"count":2}'::jsonb AND c1#>'{input,activity}'='{"index":1,"count":2}'::jsonb,'cada comando leva a sua parte');
 PERFORM pg_temp.ok(c1->>'command_id'=private.conversation_intake_activity_child_id(u,'d1050000-0000-4000-8000-000000000010',(c0->>'command_id')::uuid,1)::text,'id do segundo é o derivado');
 PERFORM pg_temp.ok(c0->>'input_hash'<>c1->>'input_hash','hashes diferentes');

 -- Cada comando grava UM treino, pelo commit de sempre.
 w0:=pg_temp.write(u,e,c0,3::smallint);w1:=pg_temp.write(u,e,c1,3::smallint);
 PERFORM pg_temp.ok(w0->>'action'='committed' AND w0#>>'{prepared,activity,workout_type}'='musculacao' AND w0#>>'{prepared,activity,duration_min}'='40','musculação 40 gravada');
 PERFORM pg_temp.ok(w1->>'action'='committed' AND w1#>>'{prepared,activity,workout_type}'='bicicleta' AND w1#>>'{prepared,activity,duration_min}'='18','bicicleta 18 gravada (não some)');
 SELECT report_version INTO version FROM private.conversation_workout_preparations WHERE user_id=u AND command_id=(c1->>'command_id')::uuid;
 PERFORM pg_temp.ok(version=3,'preparo do filho é versão 3');
 SELECT count(*) INTO n FROM public.workout_logs WHERE user_id=u AND workout_type IN('musculacao','bicicleta');
 PERFORM pg_temp.ok(n=2,'dois treinos no dia');
 PERFORM pg_temp.ok(w0#>'{prepared,evidence}'=w1#>'{prepared,evidence}','a mesma evidência nos dois');
 -- O diário lê a seleção v3: a mensagem com o primeiro treino, e o segundo
 -- como treino próprio. Uma seleção adulterada derruba a página, como hoje.
 FOREACH version IN ARRAY ARRAY[3,4]::smallint[] LOOP
  y:=CASE WHEN version=3 THEN public.read_conversation_journal_page_v3(u,e,25,NULL) ELSE public.read_conversation_journal_page_v4(u,e,25,NULL) END;
  PERFORM pg_temp.ok(y->>'action'='available','diário v'||version||' disponível');
  PERFORM pg_temp.ok(EXISTS(SELECT 1 FROM jsonb_array_elements(y->'items') i WHERE i->>'kind'='intake' AND i->>'intake_id'='d1050000-0000-4000-8000-000000000010')
   AND EXISTS(SELECT 1 FROM jsonb_array_elements(y->'items') i WHERE i->>'kind'='workout' AND i->>'command_id'=c1->>'command_id')
   AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(y->'items') i WHERE i->>'command_id'=c0->>'command_id'),'diário v'||version||': mensagem e segundo treino');
 END LOOP;
 ALTER TABLE private.conversation_intake_selections DISABLE TRIGGER USER;
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,input,activity,index}','0') WHERE user_id=u AND intake_id='d1050000-0000-4000-8000-000000000010';
 y:=public.read_conversation_journal_page_v4(u,e,25,NULL);
 PERFORM pg_temp.ok(y->>'action'='event_conflict','seleção adulterada não passa no diário');
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,input,activity,index}','1') WHERE user_id=u AND intake_id='d1050000-0000-4000-8000-000000000010';
 ALTER TABLE private.conversation_intake_selections ENABLE TRIGGER USER;

 -- Replay: reselar devolve a mesma seleção; regravar não duplica.
 y:=public.seal_conversation_intake_routing(u,'d1050000-0000-4000-8000-000000000010',x#>>'{selection,intake,input_hash}',e,x#>>'{selection,source_hash}',
  (SELECT claim_id FROM private.conversation_intake_claims WHERE user_id=u AND intake_id='d1050000-0000-4000-8000-000000000010'),x#>'{selection,decision}');
 PERFORM pg_temp.ok(y->>'action'='replay' AND y->'selection'=x->'selection','replay do selo');
 w1:=pg_temp.write(u,e,c1,3::smallint);
 SELECT count(*) INTO n FROM public.workout_logs WHERE user_id=u AND workout_type IN('musculacao','bicicleta');
 PERFORM pg_temp.ok(n=2,'regravar não duplica');

 -- P08-052 (02/06) e P09-017 (16/06), frases exatas: dois treinos cada, e
 -- nenhuma pergunta de "mandou duas vezes?". Outro paciente sintético, para
 -- não esgotar o limite de 10 admissões por minuto do primeiro.
 seed:=pg_temp.continuation_seed('d1050000-0000-4000-8000-000000000031','d1050000-0000-4000-8000-000000000032','d1050000-0000-4000-8000-000000000033',false);
 u2:='d1050000-0000-4000-8000-000000000031';e2:=(seed#>>'{terminal,epoch}')::uuid;
 FOR t, iid, m1, m2 IN VALUES
  ('45 min de musculação e 19 minutos andando de bicicleta','d1050000-0000-4000-8000-000000000020'::uuid,45,19),
  ('42 minutos de musculação e 20 min de bicicleta','d1050000-0000-4000-8000-000000000021'::uuid,42,20) LOOP
  x:=pg_temp.route(u2,e2,iid,t,true);
  PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v3' AND jsonb_array_length(x#>'{selection,commands}')=2,t||': dois comandos');
  w0:=pg_temp.write(u2,e2,x#>'{selection,commands,0}',3::smallint);w1:=pg_temp.write(u2,e2,x#>'{selection,commands,1}',3::smallint);
  PERFORM pg_temp.ok(w0->>'action'='committed' AND w0#>>'{prepared,activity,workout_type}'='musculacao' AND (w0#>>'{prepared,activity,duration_min}')::int=m1,t||': musculação '||m1);
  PERFORM pg_temp.ok(w1->>'action'='committed' AND w1#>>'{prepared,activity,workout_type}'='bicicleta' AND (w1#>>'{prepared,activity,duration_min}')::int=m2,t||': bicicleta '||m2);
 END LOOP;
 SELECT count(*) INTO n FROM public.workout_logs WHERE user_id=u2 AND workout_type IN('musculacao','bicicleta');
 PERFORM pg_temp.ok(n=4,'duas mensagens, quatro treinos');

 -- A mesma frase SEM a marca: tudo como hoje (um comando v1, a v2 pergunta).
 x:=pg_temp.route(u,e,'d1050000-0000-4000-8000-000000000011','fiz 40 min de musculação e 18 min de bike',false);
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v1' AND NOT((x->'selection') ? 'commands') AND NOT((x#>'{selection,command,input}') ? 'activity'),'sem a marca: seleção v1');
 w0:=pg_temp.write(u,e,x#>'{selection,command}',2::smallint);
 PERFORM pg_temp.ok(w0#>>'{prepared,prepared,status}'='needs_reply','sem a marca: pergunta como hoje');

 -- Com a marca e UMA atividade: comando comum, sem parte.
 x:=pg_temp.route(u,e,'d1050000-0000-4000-8000-000000000012','caminhei 30 min',true);
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v1' AND NOT((x#>'{selection,command,input}') ? 'activity'),'uma atividade: comando comum');

 -- Com a marca e sem prova: comando comum, que pergunta como hoje.
 x:=pg_temp.route(u,e,'d1050000-0000-4000-8000-000000000013','fiz 40 min de musculação e bike',true);
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v1','sem prova: seleção v1');

 -- Refeição com a marca: nada muda.
 x:=pg_temp.route(u,e,'d1050000-0000-4000-8000-000000000014','comi arroz e feijão',true,'meal.report');
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v1' AND x#>>'{selection,command,kind}'='meal.report','refeição: nada muda');

END $wiring$;

-- A parte não pode ser forjada: índice fora, contagem errada, mídia.
DO $forge$
DECLARE bad integer:=0;v jsonb;
BEGIN
 FOREACH v IN ARRAY ARRAY[
  '{"index":2,"count":2}','{"index":0,"count":1}','{"index":0,"count":5}','{"index":-1,"count":2}','{"index":"0","count":2}','{"index":0,"count":2,"x":1}','{"index":0}']::jsonb[] LOOP
  BEGIN
   PERFORM private.assert_conversation_workout_input(jsonb_build_object('command_protocol','conversation.command.v1','command_id','d1050000-0000-4000-8000-000000000099','kind','workout.report',
    'source',jsonb_build_object('channel','text','text','fiz 40 min de musculação'),'activity',v));
  EXCEPTION WHEN SQLSTATE '22023' THEN bad:=bad+1;END;
 END LOOP;
 PERFORM pg_temp.ok(bad=7,'parte inválida é recusada');
 BEGIN
  PERFORM private.assert_conversation_workout_input('{"command_protocol":"conversation.command.v1","command_id":"d1050000-0000-4000-8000-000000000099","kind":"workout.report","source":{"channel":"media","media_asset_id":"d1050000-0000-4000-8000-000000000098","user_action":"register_performed_workout"},"activity":{"index":0,"count":2}}');
  PERFORM pg_temp.ok(false,'parte em mídia é recusada');
 EXCEPTION WHEN SQLSTATE '22023' THEN PERFORM pg_temp.ok(true,'parte em mídia é recusada');END;
 PERFORM private.assert_conversation_workout_input('{"command_protocol":"conversation.command.v1","command_id":"d1050000-0000-4000-8000-000000000099","kind":"workout.report","source":{"channel":"text","text":"x"},"activity":{"index":1,"count":2}}');
 PERFORM pg_temp.ok(true,'parte válida passa');
 PERFORM pg_temp.ok(NOT has_function_privilege('authenticated','public.admit_conversation_intake_activities(uuid,uuid,jsonb)','EXECUTE')
  AND has_function_privilege('service_role','public.admit_conversation_intake_activities(uuid,uuid,jsonb)','EXECUTE'),'só o backend admite');
END $forge$;

DO $$
DECLARE bad text;total integer;
BEGIN
 SELECT count(*) INTO total FROM wiring_results;
 SELECT string_agg(label,'; ') INTO bad FROM wiring_results WHERE NOT ok;
 IF bad IS NOT NULL THEN RAISE EXCEPTION 'falhou: %',bad;END IF;
 RAISE NOTICE 'conversation_workout_activities_wiring: % verificações passaram',total;
END $$;
ROLLBACK;
