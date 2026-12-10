-- Várias atividades numa mensagem, parte 3: o diário diz de qual mensagem
-- vem cada treino. Frase exata do P08-067 (04/06): "fiz 40 min de musculação
-- e 18 min de bike" vira dois treinos; a leitura nova liga o segundo (extra)
-- à mensagem, com a posição 1 de 2. RPCs reais, rollback no fim. Sem modelo,
-- rede ou provedor. Com `-v capture=1`, imprime o envelope real usado pela
-- golden do servidor (apps/admin/.../testing/conversation-journal-activity-origins-pg-golden.json).
BEGIN;
SET LOCAL request.jwt.claims='{"role":"service_role"}';SET LOCAL timezone='UTC';SET LOCAL datestyle='ISO,YMD';
\ir fixtures/conversation_meal_thread_page_v2_fixture.sql
CREATE TEMP TABLE origin_results(n serial,label text,ok boolean) ON COMMIT DROP;
CREATE TEMP TABLE origin_capture(label text PRIMARY KEY,value jsonb) ON COMMIT DROP;
CREATE FUNCTION pg_temp.ok(v boolean,label text) RETURNS void LANGUAGE sql AS $$ INSERT INTO origin_results(label,ok) VALUES(label,coalesce(v,false)) $$;
CREATE FUNCTION pg_temp.route(u uuid,e uuid,i uuid,t text,activities boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE a jsonb;s jsonb;c jsonb;raw jsonb;
BEGIN
 raw:=jsonb_build_object('intake_protocol','conversation.intake.v1','intake_id',i,'source',jsonb_build_object('channel','text','text',t));
 a:=CASE WHEN activities THEN public.admit_conversation_intake_activities(u,e,raw) ELSE public.admit_conversation_intake(u,e,raw) END;
 IF a->>'action'<>'admitted' THEN RETURN jsonb_build_object('admit',a);END IF;
 s:=public.capture_conversation_intake_source(u,i,a#>>'{intake,input_hash}',e);
 c:=public.claim_conversation_intake_routing(u,i,a#>>'{intake,input_hash}',e,s->>'source_hash');
 RETURN public.seal_conversation_intake_routing(u,i,a#>>'{intake,input_hash}',e,s->>'source_hash',(c->>'claim_id')::uuid,
  jsonb_build_object('schema','conversation.intake-routing.v1','kind','workout.report','reason','performed_activity'));
END $$;
CREATE FUNCTION pg_temp.write(u uuid,e uuid,cmd jsonb,version smallint) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;p jsonb;child uuid:=(cmd->>'command_id')::uuid;
BEGIN
 r:=public.capture_conversation_workout_source(u,child,cmd->>'input_hash',e);
 p:=public.prepare_conversation_workout(u,child,cmd->>'input_hash',r->>'source_hash',e,
  private.conversation_workout_report_version(r->'context',r->>'source_hash',version));
 IF p#>>'{prepared,status}' IS DISTINCT FROM 'ready' THEN RETURN jsonb_build_object('prepared',p);END IF;
 RETURN public.commit_conversation_workout(u,child,cmd->>'input_hash',r->>'source_hash',e,p->>'prepared_hash',p->'prepared');
END $$;

DO $origins$
DECLARE u uuid:='d1060000-0000-4000-8000-000000000001';a uuid:='d1060000-0000-4000-8000-000000000002';p uuid:='d1060000-0000-4000-8000-000000000003';
 i uuid:='d1060000-0000-4000-8000-000000000010';single uuid:='d1060000-0000-4000-8000-000000000011';
 seed jsonb;e uuid;x jsonb;y jsonb;z jsonb;c0 jsonb;c1 jsonb;s0 jsonb;
BEGIN
 seed:=pg_temp.continuation_seed(u,a,p,false);e:=(seed#>>'{terminal,epoch}')::uuid;

 -- P08-067 exata, com a marca: dois comandos, dois treinos gravados.
 x:=pg_temp.route(u,e,i,'fiz 40 min de musculação e 18 min de bike',true);
 c0:=x#>'{selection,commands,0}';c1:=x#>'{selection,commands,1}';
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v3' AND jsonb_array_length(x#>'{selection,commands}')=2,'P08-067: seleção v3 com dois comandos');
 PERFORM pg_temp.ok(pg_temp.write(u,e,c0,3::smallint)->>'action'='committed' AND pg_temp.write(u,e,c1,3::smallint)->>'action'='committed','P08-067: dois treinos gravados');

 -- Uma mensagem comum de um treino (sem a marca), para a página ter os dois tipos.
 x:=pg_temp.route(u,e,single,'caminhei 30 min',false);s0:=x#>'{selection,command}';
 PERFORM pg_temp.ok(x#>>'{selection,schema}'='conversation.intake-selection.v1' AND pg_temp.write(u,e,s0,2::smallint)->>'action'='committed','treino comum gravado');

 -- O diário privado de hoje (v4) não muda: o extra vem como 'workout' sem dizer a mensagem.
 y:=public.read_conversation_journal_page_v4(u,e,25,NULL);
 PERFORM pg_temp.ok(y->>'action'='available','diário v4 disponível');
 PERFORM pg_temp.ok(EXISTS(SELECT 1 FROM jsonb_array_elements(y->'items') t WHERE t->>'kind'='workout' AND t->>'command_id'=c1->>'command_id'
  AND t-ARRAY['kind','event_id','at','command_id']='{}'::jsonb),'diário v4: o extra é um treino sem campo novo');
 -- Paginado de 1 em 1, o extra (selado depois) vem antes e SEM a mensagem na mesma página.
 z:=public.read_conversation_journal_page_v4(u,e,1,NULL);
 PERFORM pg_temp.ok(z#>>'{items,0,kind}'='intake' AND z#>>'{items,0,intake_id}'=single::text,'página 1: a mensagem comum');
 z:=public.read_conversation_journal_page_v4(u,e,1,jsonb_build_object('at',z#>'{items,0,at}','id',z#>'{items,0,event_id}'));
 PERFORM pg_temp.ok(z#>>'{items,0,kind}'='workout' AND z#>>'{items,0,command_id}'=c1->>'command_id' AND jsonb_array_length(z->'intakes')=0,
  'página 2: o extra sozinho, sem a mensagem dele');

 -- A leitura nova: o extra pertence à mensagem i, posição 1 de 2.
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z=jsonb_build_object('action','available','schema','conversation.journal-activity-origins.v1','owner_id',u,'epoch',e,
  'origins',jsonb_build_array(jsonb_build_object('command_id',c1->'command_id','intake_id',i,'primary_command_id',c0->'command_id','index',1,'count',2))),'extra: mensagem e posição 1 de 2');
 INSERT INTO origin_capture VALUES('origins',z);
 -- O principal também é achado, na posição 0 (o app não precisa pedir: vem na seleção).
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c0->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z#>'{origins,0}'=jsonb_build_object('command_id',c0->'command_id','intake_id',i,'primary_command_id',c0->'command_id','index',0,'count',2),'principal: posição 0 de 2');
 -- Ordem do pedido é a ordem da resposta.
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid,(c0->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z#>>'{origins,0,index}'='1' AND z#>>'{origins,1,index}'='0','ordem do pedido');

 -- Treino que não é atividade de uma mensagem: recusa a leitura inteira.
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(s0->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','treino comum: event_conflict');
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid,(s0->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','um comum no meio derruba a leitura');
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY['d1060000-0000-4000-8000-0000000000ff'::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','comando inexistente: event_conflict');

 -- Época errada e conta inativa, como o diário.
 z:=public.read_conversation_journal_activity_origins_v1(u,'d1060000-0000-4000-8000-0000000000ee',ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z='{"action":"stale_epoch"}'::jsonb,'época errada: stale_epoch');
 z:=public.read_conversation_journal_activity_origins_v1('d1060000-0000-4000-8000-0000000000dd',e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z='{"action":"absent"}'::jsonb,'conta inexistente: absent');

 -- Golden do servidor: o envelope real da página e das reconciliações.
 INSERT INTO origin_capture VALUES('page',y),
  ('reconcile_'||(c1->>'command_id'),public.reconcile_conversation_workout(u,(c1->>'command_id')::uuid,c1->>'input_hash',e)),
  ('reconcile_'||(s0->>'command_id'),public.reconcile_conversation_workout(u,(s0->>'command_id')::uuid,s0->>'input_hash',e)),
  ('reconcile_'||(c0->>'command_id'),public.reconcile_conversation_workout(u,(c0->>'command_id')::uuid,c0->>'input_hash',e)),
  ('ids',jsonb_build_object('owner_id',u,'epoch',e,'intake_id',i,'single_intake_id',single,'primary',c0->'command_id','extra',c1->'command_id','single',s0->'command_id'));

 -- Seleção adulterada: a parte do extra muda de posição. A leitura recusa.
 ALTER TABLE private.conversation_intake_selections DISABLE TRIGGER USER;
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,input,activity,index}','0') WHERE user_id=u AND intake_id=i;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','seleção adulterada: event_conflict');
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,input,activity,index}','1') WHERE user_id=u AND intake_id=i;
 ALTER TABLE private.conversation_intake_selections ENABLE TRIGGER USER;
 -- Entrada invalidada (troca de época/reset): não é mais achada.
 ALTER TABLE private.conversation_intake_ids DISABLE TRIGGER USER;
 UPDATE private.conversation_intake_ids SET invalidated_at=clock_timestamp() WHERE user_id=u AND intake_id=i;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','entrada invalidada: event_conflict');
 UPDATE private.conversation_intake_ids SET invalidated_at=NULL WHERE user_id=u AND intake_id=i;
 ALTER TABLE private.conversation_intake_ids ENABLE TRIGGER USER;
 -- Data corrompida na seleção (erro de dado): event_conflict, não exceção.
 ALTER TABLE private.conversation_intake_selections DISABLE TRIGGER USER;
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,admitted_at}','"não é data"') WHERE user_id=u AND intake_id=i;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','data corrompida: event_conflict');
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(selection,'{commands,1,admitted_at}',c1->'admitted_at') WHERE user_id=u AND intake_id=i;
 -- Campo faltando (NULL) na seleção selada: recusa, não passa por omissão.
 SELECT selection->'selected_at' INTO y FROM private.conversation_intake_selections WHERE user_id=u AND intake_id=i;
 UPDATE private.conversation_intake_selections SET selection=selection-'selected_at' WHERE user_id=u AND intake_id=i;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','selected_at faltando: event_conflict');
 UPDATE private.conversation_intake_selections SET selection=selection||jsonb_build_object('selected_at',y) WHERE user_id=u AND intake_id=i;
 -- O principal da seleção com outro hash (nas duas cópias): não confere com o comando gravado.
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(jsonb_set(selection,'{commands,0,input_hash}',to_jsonb(repeat('a',64))),'{command,input_hash}',to_jsonb(repeat('a',64))) WHERE user_id=u AND intake_id=i;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','principal com outro hash: event_conflict');
 UPDATE private.conversation_intake_selections SET selection=jsonb_set(jsonb_set(selection,'{commands,0,input_hash}',c0->'input_hash'),'{command,input_hash}',c0->'input_hash') WHERE user_id=u AND intake_id=i;
 ALTER TABLE private.conversation_intake_selections ENABLE TRIGGER USER;
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(c1->>'command_id')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='available','de volta ao normal');
END $origins$;

-- Outro paciente: o extra dele não é achado pela conta do primeiro, e vice-versa.
DO $other$
DECLARE u uuid:='d1060000-0000-4000-8000-000000000001';u2 uuid:='d1060000-0000-4000-8000-000000000041';
 i2 uuid:='d1060000-0000-4000-8000-000000000050';seed jsonb;e uuid;e2 uuid;x jsonb;z jsonb;mine uuid;
BEGIN
 SELECT epoch INTO e FROM private.workout_strength_authority_epochs WHERE user_id=u;
 seed:=pg_temp.continuation_seed(u2,'d1060000-0000-4000-8000-000000000042','d1060000-0000-4000-8000-000000000043',false);
 e2:=(seed#>>'{terminal,epoch}')::uuid;
 x:=pg_temp.route(u2,e2,i2,'fiz 40 min de musculação e 18 min de bike',true);
 PERFORM pg_temp.ok(jsonb_array_length(x#>'{selection,commands}')=2,'outro paciente: dois comandos');
 z:=public.read_conversation_journal_activity_origins_v1(u2,e2,ARRAY[(x#>>'{selection,commands,1,command_id}')::uuid]);
 PERFORM pg_temp.ok(z#>>'{origins,0,intake_id}'=i2::text AND z#>>'{origins,0,index}'='1','outro paciente: o dele é achado por ele');
 z:=public.read_conversation_journal_activity_origins_v1(u,e,ARRAY[(x#>>'{selection,commands,1,command_id}')::uuid]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','extra de outro paciente: event_conflict');
 SELECT (selection#>>'{commands,1,command_id}')::uuid INTO mine FROM private.conversation_intake_selections WHERE user_id=u AND intake_id='d1060000-0000-4000-8000-000000000010';
 z:=public.read_conversation_journal_activity_origins_v1(u2,e2,ARRAY[mine]);
 PERFORM pg_temp.ok(z->>'action'='event_conflict','extra do primeiro pedido pelo outro: event_conflict');
END $other$;

-- Argumentos inválidos são erro (22023), não resposta; só o backend lê.
DO $args$
DECLARE bad integer:=0;arg uuid[];u uuid:='d1060000-0000-4000-8000-000000000001';e uuid;
BEGIN
 SELECT epoch INTO e FROM private.workout_strength_authority_epochs WHERE user_id=u;
 FOR arg IN SELECT v FROM (VALUES(NULL::uuid[]),('{}'::uuid[]),(ARRAY[NULL::uuid]),
  (ARRAY['d1060000-0000-4000-8000-000000000020'::uuid,'d1060000-0000-4000-8000-000000000020'::uuid]),
  ((SELECT array_agg(('d1060000-0000-4000-8000-0000000001'||lpad(g::text,2,'0'))::uuid) FROM generate_series(1,26) g)),
  (ARRAY[['d1060000-0000-4000-8000-000000000020'::uuid]])) t(v) LOOP
  BEGIN
   PERFORM public.read_conversation_journal_activity_origins_v1(u,e,arg);
  EXCEPTION WHEN SQLSTATE '22023' THEN bad:=bad+1;END;
 END LOOP;
 PERFORM pg_temp.ok(bad=6,'argumentos inválidos: 22023');
 PERFORM pg_temp.ok(NOT has_function_privilege('authenticated','public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[])','EXECUTE')
  AND NOT has_function_privilege('anon','public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[])','EXECUTE')
  AND has_function_privilege('service_role','public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[])','EXECUTE'),'só o backend lê');
 PERFORM pg_temp.ok((SELECT provolatile='s' AND prosecdef FROM pg_proc WHERE oid='public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[])'::regprocedure),'leitura STABLE');
END $args$;

\if :{?capture}
\t on
\a on
SELECT jsonb_object_agg(label,value ORDER BY label) FROM origin_capture;
\t off
\a off
\endif

DO $$
DECLARE bad text;total integer;
BEGIN
 SELECT count(*) INTO total FROM origin_results;
 SELECT string_agg(label,'; ') INTO bad FROM origin_results WHERE NOT ok;
 IF bad IS NOT NULL THEN RAISE EXCEPTION 'falhou: %',bad;END IF;
 RAISE NOTICE 'conversation_journal_activity_origins: % verificações passaram',total;
END $$;
ROLLBACK;
