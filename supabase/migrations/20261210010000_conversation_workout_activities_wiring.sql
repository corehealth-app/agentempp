-- W10 / várias atividades numa mensagem, parte 2: a ligação.
-- Desenho: docs/mobile/conversation-workout-multiple-activities.md.
-- * A admissão nova (admit_conversation_intake_activities) marca a entrada de
--   texto cujo app pediu várias atividades. Sem a marca, nada muda.
-- * O selo de uma entrada marcada, decidida como treino, com 2 a 4 atividades
--   provadas, admite UM comando de treino por atividade na mesma transação.
--   O primeiro é o filho já reservado; os outros têm ids derivados.
--   A seleção vira conversation.intake-selection.v3 com commands[].
-- * Cada comando leva activity {index,count}; o preparo dele é report_version
--   3, que prova só aquela atividade, no MESMO formato da v2. Commit, recibo,
--   edição, desfazer e reconciliação não mudam.
-- Depende de 20261210000000_conversation_workout_activities_v3.sql.
BEGIN;

SET LOCAL lock_timeout='5s';
DO $preflight$
BEGIN
 IF current_user<>'postgres'
 OR to_regprocedure('private.conversation_workout_activities_v3(text,jsonb)') IS NULL
 OR to_regprocedure('private.conversation_workout_report_v3(jsonb,text)') IS NULL
 OR to_regprocedure('public.admit_conversation_intake(uuid,uuid,jsonb)') IS NULL
 OR to_regprocedure('public.seal_conversation_intake_routing(uuid,uuid,text,uuid,text,uuid,jsonb)') IS NULL
 OR to_regprocedure('public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)') IS NULL
 OR to_regclass('private.conversation_intake_workout_activities') IS NOT NULL
 OR to_regprocedure('private.conversation_workout_report_part_v3(jsonb,text)') IS NOT NULL
 OR (SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname='conversation_workout_report_version')
    IS DISTINCT FROM 'CHECK ((report_version = ANY (ARRAY[1, 2])))' THEN
  RAISE EXCEPTION 'workout_activities_wiring_unknown_substrate';END IF;
END $preflight$;

-- 1. A marca: só existe para entrada de texto admitida pela admissão nova.
CREATE TABLE private.conversation_intake_workout_activities(
 user_id uuid NOT NULL,intake_id uuid NOT NULL,marked_at timestamptz NOT NULL CHECK(isfinite(marked_at)),
 PRIMARY KEY(user_id,intake_id),
 FOREIGN KEY(user_id,intake_id) REFERENCES private.conversation_intake_ids ON DELETE CASCADE
);
ALTER TABLE private.conversation_intake_workout_activities ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.conversation_intake_workout_activities FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.conversation_intake_workout_activities_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN RAISE EXCEPTION 'conversation_intake_workout_activities_immutable' USING ERRCODE='55000';END $$;
CREATE TRIGGER conversation_intake_workout_activities_immutable BEFORE UPDATE ON private.conversation_intake_workout_activities
 FOR EACH ROW EXECUTE FUNCTION private.conversation_intake_workout_activities_immutable();

CREATE FUNCTION public.admit_conversation_intake_activities(p_user_id uuid,p_expected_epoch uuid,p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog SET timezone='UTC' SET datestyle='ISO,YMD' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 r:=public.admit_conversation_intake(p_user_id,p_expected_epoch,p_input);
 -- Só a primeira admissão decide; o replay não marca nem desmarca.
 IF r->>'action'='admitted' AND p_input#>>'{source,channel}'='text' THEN
  INSERT INTO private.conversation_intake_workout_activities VALUES(p_user_id,(p_input->>'intake_id')::uuid,clock_timestamp());
 END IF;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.admit_conversation_intake_activities(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admit_conversation_intake_activities(uuid,uuid,jsonb) TO service_role;

-- 2. Texto -> atividades, com o mesmo filtro de "não realizado" da v2/v3.
CREATE FUNCTION private.conversation_workout_text_activities_v3(t text,catalogue jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE v text:=private.conversation_workout_normalize_v2(t);
BEGIN
 IF v IS NULL OR v ~ '\?' OR v ~ '\m(nao|nunca|amanha|ontem|sempre|costumo|faco|fazia|farei|faria|vou|iria|se|sonh[a-z0-9_]*|pai|mae|ele|ela|voce|voces|todos|toda|todo|semanalmente|diariamente)\M' THEN
  RETURN '{"status":"not_reported"}';END IF;
 RETURN private.conversation_workout_activities_v3(v,catalogue);
END $$;

-- Id derivado do filho k (k >= 1): determinístico por dono, entrada e filho
-- reservado, com versão 4 e variante RFC 4122.
CREATE FUNCTION private.conversation_intake_activity_child_id(u uuid,i uuid,r uuid,k integer) RETURNS uuid
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
 SELECT (substr(d,1,8)||'-'||substr(d,9,4)||'-4'||substr(d,14,3)||'-'||
  substr('89ab',(get_byte(decode(substr(d,17,2),'hex'),0)%4)+1,1)||substr(d,18,3)||'-'||substr(d,21,12))::uuid
 FROM (SELECT encode(sha256(convert_to('conversation.intake-activity.v1|'||u::text||'|'||i::text||'|'||r::text||'|'||k::text,'UTF8')),'hex') d) x
$$;

-- 3. O comando de treino aceita activity {index,count}, só no texto.
DO $patch_input$
DECLARE body text;old text;
BEGIN
 body:=pg_get_functiondef('private.assert_conversation_workout_input(jsonb)'::regprocedure);
 old:=$o$  OR v-ARRAY['command_protocol','command_id','kind','source']<>'{}'::jsonb$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_input_keys_hook';END IF;
 body:=replace(body,old,$n$  OR v-ARRAY['command_protocol','command_id','kind','source','activity']<>'{}'::jsonb
  OR (v ? 'activity' AND (v#>>'{source,channel}' IS DISTINCT FROM 'text' OR jsonb_typeof(v->'activity') IS DISTINCT FROM 'object'
   OR NOT(v->'activity' ?& ARRAY['index','count']) OR (v->'activity')-ARRAY['index','count']<>'{}'::jsonb
   OR jsonb_typeof(v#>'{activity,index}') IS DISTINCT FROM 'number' OR jsonb_typeof(v#>'{activity,count}') IS DISTINCT FROM 'number'
   OR NOT coalesce((v#>>'{activity,count}') ~ '^[2-4]$',false) OR NOT coalesce((v#>>'{activity,index}') ~ '^[0-3]$',false)
   OR (v#>>'{activity,index}')::integer>=(v#>>'{activity,count}')::integer))$n$);
 EXECUTE body;
END $patch_input$;

-- 4. A prova de UMA atividade da mensagem, no formato da v2.
CREATE FUNCTION private.conversation_workout_report_part_v3(c jsonb,h text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE part jsonb:=c#>'{source_input,activity}';r jsonb;
BEGIN
 IF part IS NULL THEN RAISE EXCEPTION 'workout_report_part_required' USING ERRCODE='22023';END IF;
 r:=private.conversation_workout_report_v3(c,h);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 IF jsonb_array_length(r->'activities')<>(part->>'count')::integer THEN
  RETURN private.conversation_workout_question_v2(c,h,'activity');END IF;
 RETURN (r-'activities')||jsonb_build_object('activity',r->'activities'->((part->>'index')::integer));
END $$;

ALTER TABLE private.conversation_workout_preparations DROP CONSTRAINT conversation_workout_report_version;
ALTER TABLE private.conversation_workout_preparations ADD CONSTRAINT conversation_workout_report_version CHECK(report_version IN(1,2,3));

CREATE OR REPLACE FUNCTION private.conversation_workout_report_version(c jsonb,h text,version smallint) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 IF version=1 THEN RETURN private.conversation_workout_report(c,h);END IF;
 IF version=2 THEN RETURN private.conversation_workout_report_v2(c,h);END IF;
 IF version=3 THEN RETURN private.conversation_workout_report_part_v3(c,h);END IF;
 RAISE EXCEPTION 'workout_report_version_unproved' USING ERRCODE='22023';
END $$;

-- 5. O preparo escolhe a versão 3 só para o comando com activity.
DO $patch_prepare$
DECLARE body text;old text;
BEGIN
 body:=pg_get_functiondef('public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)'::regprocedure);
 old:='CASE WHEN p.command_id IS NULL THEN 2::smallint ELSE p.report_version END';
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_prepare_hook';END IF;
 body:=replace(body,old,$n$CASE WHEN p.command_id IS NULL THEN (CASE WHEN s.context->'source_input' ? 'activity' THEN 3 ELSE 2 END)::smallint ELSE p.report_version END$n$);
 old:='prepared_at,report_version) VALUES(p_user_id,p_command_id,h,prepared,clock_timestamp(),2);';
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_prepare_insert_hook';END IF;
 body:=replace(body,old,$n$prepared_at,report_version) VALUES(p_user_id,p_command_id,h,prepared,clock_timestamp(),CASE WHEN s.context->'source_input' ? 'activity' THEN 3 ELSE 2 END);$n$);
 EXECUTE body;
END $patch_prepare$;

-- 6. O selo: N comandos para uma entrada marcada com 2 a 4 atividades.
DO $patch_seal$
DECLARE body text;old text;
BEGIN
 body:=pg_get_functiondef('public.seal_conversation_intake_routing(uuid,uuid,text,uuid,text,uuid,jsonb)'::regprocedure);
 old:='child jsonb:=NULL;selection jsonb;selected_at timestamptz;';
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_seal_declare_hook';END IF;
 body:=replace(body,old,old||'acts jsonb:=NULL;extra jsonb:=''[]'';k integer;kid uuid;kraw jsonb;ktyped jsonb;');

 old:=$o$   IF p_decision->>'kind'='meal.report' AND s.context#>'{source_input,meal_type_hint}' IS NOT NULL THEN raw:=raw||jsonb_build_object('meal_type',s.context#>'{source_input,meal_type_hint}');END IF;$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_seal_raw_hook';END IF;
 body:=replace(body,old,old||$n$
   IF p_decision->>'kind'='workout.report' AND s.context#>>'{source_input,source,channel}'='text'
    AND EXISTS(SELECT 1 FROM private.conversation_intake_workout_activities WHERE user_id=p_user_id AND intake_id=p_intake_id) THEN
    acts:=private.conversation_workout_text_activities_v3(s.context#>>'{source_input,source,text}',
     (SELECT coalesce(jsonb_agg(jsonb_build_object('slug',w.slug,'display_name',w.display_name) ORDER BY w.slug),'[]'::jsonb) FROM public.workout_types w WHERE w.is_active));
    IF acts->>'status'='ready' AND jsonb_array_length(acts->'activities') BETWEEN 2 AND 4 THEN
     raw:=raw||jsonb_build_object('activity',jsonb_build_object('index',0,'count',jsonb_array_length(acts->'activities')));
    ELSE acts:=NULL;END IF;
   END IF;$n$);

 old:=$o$   IF (child->>'admitted_at')::timestamptz<c.admitted_at OR child->>'input_hash' IS DISTINCT FROM encode(sha256(convert_to(private.conversation_command_canonical(raw),'UTF8')),'hex') THEN RAISE EXCEPTION USING ERRCODE='PI001',MESSAGE='input_conflict';END IF;$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_seal_child_hook';END IF;
 body:=replace(body,old,old||$n$
   IF acts IS NOT NULL THEN
    FOR k IN 1..jsonb_array_length(acts->'activities')-1 LOOP
     kid:=private.conversation_intake_activity_child_id(p_user_id,p_intake_id,c.reserved_child_id,k);
     IF EXISTS(SELECT 1 FROM private.conversation_meal_command_ids WHERE user_id=p_user_id AND command_id=kid)
     OR EXISTS(SELECT 1 FROM private.conversation_workout_command_ids WHERE user_id=p_user_id AND command_id=kid)
     OR EXISTS(SELECT 1 FROM private.conversation_intake_ids WHERE user_id=p_user_id AND (intake_id=kid OR reserved_child_id=kid)) THEN
      RAISE EXCEPTION USING ERRCODE='PI001',MESSAGE='input_conflict';END IF;
     kraw:=jsonb_build_object('command_protocol','conversation.command.v1','command_id',kid,'kind','workout.report','source',s.context#>'{source_input,source}',
      'activity',jsonb_build_object('index',k,'count',jsonb_array_length(acts->'activities')));
     ktyped:=public.admit_conversation_workout_command(p_user_id,p_expected_epoch,kraw);
     IF ktyped->>'action' IS DISTINCT FROM 'admitted' THEN
      gate:=CASE WHEN ktyped->>'action' IN('rate_limited','stale_epoch','input_conflict') THEN ktyped->>'action' ELSE 'input_conflict' END;
      RAISE EXCEPTION USING ERRCODE='PI001',MESSAGE=gate;
     END IF;
     IF (ktyped#>>'{command,admitted_at}')::timestamptz<c.admitted_at
      OR ktyped#>>'{command,input_hash}' IS DISTINCT FROM encode(sha256(convert_to(private.conversation_command_canonical(kraw),'UTF8')),'hex') THEN
      RAISE EXCEPTION USING ERRCODE='PI001',MESSAGE='input_conflict';END IF;
     extra:=extra||jsonb_build_array(jsonb_build_object('kind','workout.report','owner_id',p_user_id,'command_id',kid,
      'input_hash',ktyped#>>'{command,input_hash}','epoch',p_expected_epoch,'admitted_at',ktyped#>>'{command,admitted_at}','input',kraw));
    END LOOP;
   END IF;$n$);

 old:=$o$  IF child IS NOT NULL AND raw ? 'intake_origin' THEN selection:=selection||jsonb_build_object('schema','conversation.intake-selection.v2','media_projection',typed->'media_projection');END IF;$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_activities_seal_selection_hook';END IF;
 body:=replace(body,old,old||$n$
  IF acts IS NOT NULL THEN
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(extra) x WHERE selected_at<(x->>'admitted_at')::timestamptz) THEN
    RAISE EXCEPTION USING ERRCODE='PI001',MESSAGE='day_changed';END IF;
   selection:=selection||jsonb_build_object('schema','conversation.intake-selection.v3','commands',jsonb_build_array(child)||extra);
  END IF;$n$);
 EXECUTE body;
END $patch_seal$;

-- 7. O diário: as páginas v3 e v4 aceitam a seleção v3. Cada comando extra
-- confere com o que o selo admitiu (id derivado, hash, entrada, parte). Os
-- extras já aparecem no diário como treinos próprios (eventos 'workout').
CREATE FUNCTION private.conversation_journal_activities_v3(u uuid,e uuid,i uuid,r uuid,s jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE n integer;k integer;x jsonb;w private.conversation_workout_command_ids%ROWTYPE;raw jsonb;
BEGIN
 IF jsonb_typeof(s->'commands') IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 n:=jsonb_array_length(s->'commands');
 IF n NOT BETWEEN 2 AND 4 OR s->'commands'->0 IS DISTINCT FROM s->'command' OR s#>>'{command,kind}' IS DISTINCT FROM 'workout.report' THEN RETURN false;END IF;
 FOR k IN 0..n-1 LOOP
  x:=s->'commands'->k;
  IF x#>'{input,activity}' IS DISTINCT FROM jsonb_build_object('index',k,'count',n) OR x->>'kind' IS DISTINCT FROM 'workout.report'
   OR x#>>'{input,source,channel}' IS DISTINCT FROM 'text' OR x#>'{input,source}' IS DISTINCT FROM s#>'{command,input,source}'
   OR x->>'owner_id' IS DISTINCT FROM u::text OR x->>'epoch' IS DISTINCT FROM e::text
   OR x->>'command_id' IS DISTINCT FROM (CASE WHEN k=0 THEN r ELSE private.conversation_intake_activity_child_id(u,i,r,k) END)::text THEN RETURN false;END IF;
  IF k>0 THEN
   SELECT * INTO w FROM private.conversation_workout_command_ids WHERE user_id=u AND command_id=(x->>'command_id')::uuid;
   SELECT source_input INTO raw FROM private.conversation_workout_inputs WHERE user_id=u AND command_id=(x->>'command_id')::uuid;
   IF w.command_id IS NULL OR w.invalidated_at IS NOT NULL OR w.epoch IS DISTINCT FROM e OR w.input_hash IS DISTINCT FROM x->>'input_hash'
    OR w.admitted_at IS DISTINCT FROM (x->>'admitted_at')::timestamptz OR raw IS DISTINCT FROM x->'input'
    OR (x->>'admitted_at')::timestamptz>(s->>'selected_at')::timestamptz THEN RETURN false;END IF;
  END IF;
 END LOOP;
 RETURN true;
END $$;

DO $patch_journal$
DECLARE f text;body text;a text;b text;old text;n integer;
BEGIN
 FOREACH f IN ARRAY ARRAY['public.read_conversation_journal_page_v3(uuid,uuid,integer,jsonb)','public.read_conversation_journal_page_v4(uuid,uuid,integer,jsonb)'] LOOP
  body:=pg_get_functiondef(f::regprocedure);
  FOR a,b IN VALUES
   ($o$IF selection->>'schema' IS DISTINCT FROM 'conversation.intake-selection.v1' AND selection->>'schema' IS DISTINCT FROM 'conversation.intake-selection.v2' THEN$o$,
    $o$IF selection->>'schema' IS DISTINCT FROM 'conversation.intake-selection.v1' AND selection->>'schema' IS DISTINCT FROM 'conversation.intake-selection.v2' AND selection->>'schema' IS DISTINCT FROM 'conversation.intake-selection.v3' THEN$o$),
   ($o$CASE WHEN selection->>'schema'='conversation.intake-selection.v2' THEN ARRAY['media_projection'] ELSE ARRAY[]::text[] END);$o$,
    $o$CASE WHEN selection->>'schema'='conversation.intake-selection.v2' THEN ARRAY['media_projection'] WHEN selection->>'schema'='conversation.intake-selection.v3' THEN ARRAY['commands'] ELSE ARRAY[]::text[] END);$o$),
   ($o$typed:=selection->'command';$o$,
    $o$typed:=selection->'command';
   IF selection->>'schema'='conversation.intake-selection.v3' AND NOT private.conversation_journal_activities_v3(p_user_id,v_epoch,c.intake_id,c.reserved_child_id,selection) THEN RETURN '{"action":"event_conflict"}';END IF;$o$)
  LOOP
   n:=(length(body)-length(replace(body,a,'')))/length(a);
   IF n<>1 THEN RAISE EXCEPTION 'workout_activities_journal_hook:%:%',f,left(a,40);END IF;
   body:=replace(body,a,b);
  END LOOP;
  EXECUTE body;
 END LOOP;
END $patch_journal$;

REVOKE ALL ON FUNCTION private.conversation_workout_text_activities_v3(text,jsonb),private.conversation_intake_activity_child_id(uuid,uuid,uuid,integer),
 private.conversation_workout_report_part_v3(jsonb,text),private.conversation_intake_workout_activities_immutable(),
 private.conversation_journal_activities_v3(uuid,uuid,uuid,uuid,jsonb)
 FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
