-- W10 / duas atividades numa mensagem (P08-052, P08-067, P09-017), parte 1.
-- Só a gramática: funções puras que separam e provam VÁRIAS atividades
-- realizadas num texto. Nada aqui é chamado por preparo, commit ou entrada da
-- conversa; a ligação (parte 2) está descrita em
-- docs/mobile/conversation-workout-multiple-activities.md e precisa de
-- decisão. As preparações existentes (report_version 1 e 2) não mudam.
BEGIN;

SET LOCAL lock_timeout='5s';
DO $preflight$
BEGIN
 IF current_user<>'postgres'
 OR to_regprocedure('private.conversation_workout_normalize_v2(text)') IS NULL
 OR to_regprocedure('private.conversation_workout_clause_v2(text)') IS NULL
 OR to_regprocedure('private.conversation_workout_units_v2(jsonb)') IS NULL
 OR to_regprocedure('private.conversation_workout_question_v2(jsonb,text,text)') IS NULL
 OR to_regprocedure('private.conversation_workout_activities_v3(text,jsonb)') IS NOT NULL
 OR to_regprocedure('private.conversation_workout_report_v3(jsonb,text)') IS NOT NULL THEN
  RAISE EXCEPTION 'workout_activities_v3_unknown_substrate';END IF;
END $preflight$;

-- Uma unidade de texto já normalizada (normalize_v2) -> lista de atividades
-- {workout_type, duration_min, intensity}, ou {"status":...} quando não prova.
-- Regras (todas travadas em supabase/tests/conversation_workout_activities_v3.sql):
-- * separa em ", " ou " e " só onde o pedaço seguinte começa por duração ou
--   verbo de movimento, ou o anterior termina em duração: "bíceps e tríceps"
--   e "peito e tríceps" continuam um nome só, e "1h e 30 min" uma duração só;
-- * cada pedaço passa pelo mesmo clause_v2 de hoje; sem verbo, só vale a forma
--   "<duração> de <atividade>" numa lista de duas ou mais (o verbo "fiz" do
--   começo vale para todos); uma atividade sozinha sem verbo pergunta, como v2;
-- * duas da mesma família (apelidos, ou uma contida na outra) ou o genérico
--   "cardio" com outra perguntam; a soma passa de 1.440 min, pergunta;
-- * gerúndios do grupo: "andando de bicicleta/bike", "pedalando" -> bicicleta,
--   "caminhando"/"andando" -> caminhada, "correndo" -> corrida, "nadando" ->
--   natação; "bike" -> bicicleta;
-- * toda atividade precisa de UM item do catálogo (nunca "outro") e de
--   duração de 1 a 1.440 min; a mesma atividade duas vezes, mais de 4
--   atividades ou um pedaço sem prova fazem a mensagem inteira perguntar.
CREATE FUNCTION private.conversation_workout_activities_v3(v text,catalogue jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE
 dur text:='(?:[0-9]{1,4} *(?:minutos?|min)|[0-9]{1,2}(?:[.,][0-9]{1,2})? *(?:horas?|h)(?: *(?:e +)?[0-9]{1,2} *(?:minutos?|min)?)?|meia hora)';
 verb text:='(?:caminhei|corri|pedalei|nadei|fiz|realizei|pratiquei|treinei)';
 body text;verbed boolean;pieces text[]:='{}';cur text:='';tok text;toks text[];i integer;
 piece text;clause jsonb;n text;rows jsonb;selected jsonb;minutes integer;out jsonb:='[]';seen text[]:='{}';fam text;total integer:=0;
BEGIN
 body:=btrim(regexp_replace(v,'[.!]$',''));
 IF left(body,5)='hoje ' THEN body:=substr(body,6);END IF;
 IF right(body,5)=' hoje' THEN body:=left(body,length(body)-5);END IF;
 body:=regexp_replace(body,'^eu ','');
 -- Gerúndios e apelidos do grupo, sempre depois de uma duração.
 body:=regexp_replace(body,'('||dur||') +(?:andando|passeando) +de +(?:bicicleta|bike)\M','\1 de bicicleta','g');
 body:=regexp_replace(body,'('||dur||') +pedalando\M','\1 de bicicleta','g');
 body:=regexp_replace(body,'('||dur||') +(?:caminhando|andando)\M','\1 de caminhada','g');
 body:=regexp_replace(body,'('||dur||') +correndo\M','\1 de corrida','g');
 body:=regexp_replace(body,'('||dur||') +nadando\M','\1 de natacao','g');
 body:=regexp_replace(body,'\mbike\M','bicicleta','g');
 -- "1h e 30 min" é uma duração só: o "e" dela não separa atividades.
 IF strpos(body,'~')>0 THEN RETURN '{"status":"question","field":"activity"}';END IF;
 body:=regexp_replace(body,'([0-9]{1,2}(?:[.,][0-9]{1,2})? *(?:horas?|h)) e ([0-9]{1,2} *(?:minutos?|min))','\1 ~ \2','g');
 verbed:=body ~ ('^'||verb||'(?: |$)');
 -- Separa pelos conectivos que começam ou terminam uma atividade.
 toks:=regexp_split_to_array(body,'(?=, )|(?=,(?![ 0-9]))|(?= e )');
 FOR i IN 1..coalesce(array_length(toks,1),0) LOOP
  tok:=toks[i];
  IF cur<>'' AND (
    (tok ~ '^, ' AND substr(tok,3) ~ ('^(?:e +)?(?:'||dur||'|'||verb||')(?: |$)'))
    OR (tok ~ '^,(?! )' AND substr(tok,2) ~ ('^(?:'||dur||'|'||verb||')(?: |$)'))
    OR (tok ~ '^ e ' AND (substr(tok,4) ~ ('^(?:'||dur||'|'||verb||')(?: |$)') OR cur ~ (dur||'$')))
    OR (tok ~ '^, ' AND cur ~ (dur||'$'))) THEN
   pieces:=pieces||btrim(cur);cur:=regexp_replace(tok,'^(?:, *(?:e +)?|,| e +)','');
  ELSE cur:=cur||tok;END IF;
 END LOOP;
 pieces:=pieces||btrim(cur);
 IF array_length(pieces,1)>4 THEN RETURN '{"status":"question","field":"activity"}';END IF;
 FOR i IN 1..array_length(pieces,1) LOOP
  piece:=replace(pieces[i],' ~ ',' e ');
  IF piece='' THEN RETURN '{"status":"question","field":"activity"}';END IF;
  IF i>1 AND verbed AND piece !~ ('^'||verb||'(?: |$)') THEN piece:='fiz '||piece;
  ELSIF i=1 AND NOT verbed THEN
   -- Sem verbo, só a lista "<duração> de <atividade> e ...": uma atividade
   -- sozinha sem verbo continua como na v2 (pergunta).
   IF piece !~ ('^'||dur||' de ') OR array_length(pieces,1)<2 THEN RETURN '{"status":"question","field":"activity"}';END IF;
   piece:='fiz '||piece;
  ELSIF i>1 AND NOT verbed THEN
   IF piece !~ ('^'||dur||' de ') AND piece !~ ('^'||verb||'(?: |$)') THEN RETURN '{"status":"question","field":"activity"}';END IF;
   IF piece !~ ('^'||verb||'(?: |$)') THEN piece:='fiz '||piece;END IF;
  END IF;
  clause:=private.conversation_workout_clause_v2(piece);
  IF clause IS NULL THEN RETURN '{"status":"question","field":"activity"}';END IF;
  n:=clause->>'name';
  SELECT coalesce(jsonb_agg(x),'[]') INTO rows FROM jsonb_array_elements(catalogue) x
   WHERE private.conversation_workout_normalize_v2(replace(x->>'slug','_',' '))=n OR private.conversation_workout_normalize_v2(x->>'display_name')=n;
  IF clause->>'intensity_label' IS NOT NULL AND EXISTS(SELECT 1 FROM jsonb_array_elements(catalogue) x WHERE
   private.conversation_workout_normalize_v2(replace(x->>'slug','_',' ')) IN(n||' '||(clause->>'intensity_label'),n||' '||(clause->>'intensity'))
   OR private.conversation_workout_normalize_v2(x->>'display_name') IN(n||' '||(clause->>'intensity_label'),n||' '||(clause->>'intensity'))) THEN
   RETURN '{"status":"question","field":"activity"}';END IF;
  selected:=rows->0;
  IF jsonb_array_length(rows)<>1 OR selected->>'slug'='outro' THEN RETURN '{"status":"question","field":"activity"}';END IF;
  -- Mesma família (apelidos ou uma contida na outra): pergunta, para não
  -- contar o mesmo esforço duas vezes ("musculação e peito", "esteira e
  -- corrida", "pilates e pilates solo"). Genérico com qualquer outra também.
  fam:=CASE
   WHEN selected->>'slug' IN('cardio','aerobico') THEN 'generico'
   WHEN selected->>'slug' IN('musculacao','peito','peito_triceps','biceps_triceps','costas','costas_biceps','ombros','ombro_trapezio',
    'pernas','perna_completa','gluteos','abdomen','abdominal','full_body','treino_a','treino_b','treino_c','calistenia',
    'funcional','crossfit','crossfit_wod','hiit','handstand') THEN 'forca'
   WHEN selected->>'slug' IN('bicicleta','spinning') THEN 'bicicleta'
   WHEN selected->>'slug' IN('caminhada','caminhada_rapida','corrida','corrida_leve','corrida_intensa','esteira') THEN 'a_pe'
   WHEN selected->>'slug' IN('luta','boxe','bjj','jiu_jitsu','muay_thai') THEN 'luta'
   WHEN selected->>'slug' IN('pilates','pilates_solo') THEN 'pilates'
   WHEN selected->>'slug' IN('alongamento','flex','mobility') THEN 'alongamento'
   ELSE selected->>'slug' END;
  IF fam=ANY(seen) OR (fam='generico' AND array_length(pieces,1)>1) THEN RETURN '{"status":"question","field":"activity"}';END IF;
  seen:=seen||fam;
  minutes:=(clause->>'duration')::integer;
  IF minutes IS NULL THEN RETURN '{"status":"question","field":"duration_min"}';END IF;
  total:=total+minutes;
  IF minutes<1 OR minutes>1440 OR total>1440 THEN RETURN '{"status":"question","field":"duration_min"}';END IF;
  out:=out||jsonb_build_array(jsonb_build_object('workout_type',selected->'slug','duration_min',minutes,'intensity',clause->'intensity'));
 END LOOP;
 RETURN jsonb_build_object('status','ready','activities',out);
END $$;

-- O relatório v3: as mesmas unidades e o mesmo filtro de "não realizado" da
-- v2; todas as unidades (legenda, contexto, transcrição) precisam dar a
-- MESMA lista. Devolve 'activities' (1 a 4) no lugar de 'activity'.
CREATE FUNCTION private.conversation_workout_report_v3(c jsonb,h text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE units jsonb:=private.conversation_workout_units_v2(c);unit jsonb;v text;got jsonb;list jsonb;evidence jsonb:='[]';
BEGIN
 IF jsonb_array_length(units)=0 THEN RETURN private.conversation_workout_question_v2(c,h,'activity');END IF;
 FOR unit IN SELECT value FROM jsonb_array_elements(units) LOOP
  v:=private.conversation_workout_normalize_v2(unit->>'text');
  IF v ~ '\?' OR v ~ '\m(nao|nunca|amanha|ontem|sempre|costumo|faco|fazia|farei|faria|vou|iria|se|sonh[a-z0-9_]*|pai|mae|ele|ela|voce|voces|todos|toda|todo|semanalmente|diariamente)\M' THEN
   RETURN jsonb_build_object('owner_id',c->'owner_id','command_id',c->'command_id','input_hash',c->'input_hash','source_hash',h,'epoch',c->'epoch','status','not_reported','reason','non_performed_or_conflicting_source');END IF;
  got:=private.conversation_workout_activities_v3(v,c->'catalogue');
  IF got->>'status'<>'ready' THEN RETURN private.conversation_workout_question_v2(c,h,got->>'field');END IF;
  IF list IS NOT NULL AND list IS DISTINCT FROM got->'activities' THEN RETURN private.conversation_workout_question_v2(c,h,'activity');END IF;
  list:=got->'activities';evidence:=evidence||jsonb_build_array(unit);
 END LOOP;
 RETURN jsonb_build_object('owner_id',c->'owner_id','command_id',c->'command_id','input_hash',c->'input_hash','source_hash',h,'epoch',c->'epoch','status','ready','activities',list,'evidence',evidence);
END $$;

REVOKE ALL ON FUNCTION private.conversation_workout_activities_v3(text,jsonb),private.conversation_workout_report_v3(jsonb,text)
 FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
