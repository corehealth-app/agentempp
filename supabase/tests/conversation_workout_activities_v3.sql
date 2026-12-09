-- Golden da gramática de várias atividades (parte 1), com as frases exatas
-- do grupo: P08-067 (04/06) "fiz 40 min de musculação e 18 min de bike",
-- P08-052 (02/06) "45 min de musculação e 19 minutos andando de bicicleta",
-- P09-017 (16/06) "42 minutos de musculação e 20 min de bicicleta".
-- Roda num Postgres descartável com as migrations; não grava nada.
BEGIN;
CREATE TEMP TABLE results(n serial, label text, ok boolean);

-- O catálogo ativo que as migrations gravam (o mesmo que o preparo lê).
CREATE FUNCTION pg_temp.cat() RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_agg(jsonb_build_object('slug',slug,'display_name',display_name) ORDER BY slug) FROM public.workout_types WHERE is_active
$$;
CREATE FUNCTION pg_temp.acts(t text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT private.conversation_workout_activities_v3(private.conversation_workout_normalize_v2(t),pg_temp.cat())
$$;
CREATE FUNCTION pg_temp.list(t text) RETURNS text LANGUAGE sql AS $$
 SELECT string_agg((a->>'workout_type')||':'||(a->>'duration_min'),' ' ORDER BY o)
 FROM jsonb_array_elements(pg_temp.acts(t)->'activities') WITH ORDINALITY x(a,o)
$$;
CREATE FUNCTION pg_temp.ctx(src jsonb,media jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('schema','conversation.workout-source.v1',
  'owner_id','11111111-1111-4111-8111-111111111111','command_id','22222222-2222-4222-8222-222222222222',
  'input_hash',repeat('a',64),'epoch','33333333-3333-4333-8333-333333333333',
  'source_input',jsonb_build_object('source',src),'catalogue',pg_temp.cat())
  ||CASE WHEN media IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('media',media) END
$$;
CREATE FUNCTION pg_temp.check(label text,ok boolean) RETURNS void LANGUAGE sql AS $$
 INSERT INTO results(label,ok) VALUES(label,coalesce(ok,false))
$$;

-- As três frases do grupo: duas atividades, nenhuma some.
SELECT pg_temp.check('P08-067 exata',pg_temp.list('fiz 40 min de musculação e 18 min de bike')='musculacao:40 bicicleta:18');
SELECT pg_temp.check('P08-052 exata (gerúndio)',pg_temp.list('45 min de musculação e 19 minutos andando de bicicleta')='musculacao:45 bicicleta:19');
SELECT pg_temp.check('P09-017 exata (sem verbo)',pg_temp.list('42 minutos de musculação e 20 min de bicicleta')='musculacao:42 bicicleta:20');

-- Nomes e durações com "e" dentro continuam inteiros.
SELECT pg_temp.check('bíceps e tríceps é um nome',pg_temp.list('fiz bíceps e tríceps 40 min')='biceps_triceps:40');
SELECT pg_temp.check('peito e tríceps + esteira',pg_temp.list('fiz 40 min de peito e tríceps e 20 min de esteira')='peito_triceps:40 esteira:20');
SELECT pg_temp.check('1h e 30 min é uma duração',pg_temp.list('fiz 1h e 30 min de musculação')='musculacao:90');
SELECT pg_temp.check('1 hora e 20 minutos + bike',pg_temp.list('fiz 1 hora e 20 minutos de musculação e 20 min de bike')='musculacao:80 bicicleta:20');
SELECT pg_temp.check('duração depois do nome',pg_temp.list('fiz musculação 1h e 15 min e bike 20 min')='musculacao:75 bicicleta:20');

-- Verbos de movimento, vírgulas e até 4 atividades.
SELECT pg_temp.check('dois verbos',pg_temp.list('corri 20 min e pedalei 18 min')='corrida:20 bicicleta:18');
SELECT pg_temp.check('vírgulas, três',pg_temp.list('fiz musculação 40 min, bike 18 min e 10 min de alongamento')='musculacao:40 bicicleta:18 alongamento:10');
SELECT pg_temp.check('quatro',pg_temp.list('fiz 30 min de esteira, 20 min de bike, 10 min de alongamento e 5 min de yoga')='esteira:30 bicicleta:20 alongamento:10 yoga:5');
SELECT pg_temp.check('uma atividade sem verbo pergunta, como v2',pg_temp.acts('40 min de musculação hoje')->>'status'='question');
SELECT pg_temp.check('vírgula decimal',pg_temp.list('fiz 1,5 h de musculação')='musculacao:90');
SELECT pg_temp.check('musculação e esteira valem',pg_temp.list('fiz 40 min de musculação e 20 min de esteira')='musculacao:40 esteira:20');
SELECT pg_temp.check('uma atividade como hoje',pg_temp.list('caminhei 30 min')='caminhada:30');
SELECT pg_temp.check('caminhando',pg_temp.list('40 min de musculação e 30 min caminhando')='musculacao:40 caminhada:30');

-- A mensagem inteira pergunta quando um pedaço não prova.
SELECT pg_temp.check('cinco atividades',pg_temp.acts('fiz 30 min de esteira, 20 min de bike, 10 min de alongamento, 5 min de abdominal e 5 min de yoga')->>'field'='activity');
SELECT pg_temp.check('segunda sem duração',pg_temp.acts('fiz 40 min de musculação e bike')->>'status'='question');
SELECT pg_temp.check('mesma atividade duas vezes',pg_temp.acts('fiz 40 min de musculação e 20 min de musculação')->>'field'='activity');
SELECT pg_temp.check('sem duração nenhuma',pg_temp.acts('musculação e bike')->>'status'='question');
SELECT pg_temp.check('sem verbo e sem "de"',pg_temp.acts('musculação 40 min')->>'status'='question');
SELECT pg_temp.check('"outro" não vale',pg_temp.acts('fiz 20 min de outro e 10 min de yoga')->>'status'='question');
SELECT pg_temp.check('nome fora do catálogo',pg_temp.acts('fiz 40 min de musculação e 20 min de patinete')->>'status'='question');
SELECT pg_temp.check('til no texto',pg_temp.acts('fiz 40 min de musculação ~ e 20 min de yoga')->>'status'='question');
SELECT pg_temp.check('revisão: apelidos da mesma atividade',pg_temp.acts('fiz 20 min de abdômen e 20 min de abdominal')->>'field'='activity');
SELECT pg_temp.check('revisão: uma contida na outra (força)',pg_temp.acts('fiz 40 min de musculação e 20 min de peito')->>'field'='activity');
SELECT pg_temp.check('revisão: esteira e corrida',pg_temp.acts('fiz 40 min de esteira e 20 min de corrida')->>'field'='activity');
SELECT pg_temp.check('revisão: spinning e bike',pg_temp.acts('fiz 30 min de spinning e 20 min de bike')->>'field'='activity');
SELECT pg_temp.check('revisão: pilates e pilates solo',pg_temp.acts('fiz 30 min de pilates e 20 min de pilates solo')->>'field'='activity');
SELECT pg_temp.check('revisão: cardio genérico com outra',pg_temp.acts('fiz 40 min de cardio e 20 min de yoga')->>'field'='activity');
SELECT pg_temp.check('revisão: soma acima de 1.440',pg_temp.acts('fiz 12h de musculação e 12h de bike e 5h de yoga')->>'field'='duration_min');
SELECT pg_temp.check('duração fora do limite',pg_temp.acts('fiz 40 min de musculação e 2000 min de yoga')->>'field'='duration_min');

-- O relatório v3: mesmo filtro de "não realizado" e mesmas unidades da v2.
SELECT pg_temp.check('relatório pronto com duas',
 private.conversation_workout_report_v3(pg_temp.ctx('{"channel":"text","text":"fiz 40 min de musculação e 18 min de bike"}'),repeat('b',64))->'activities'
 = '[{"workout_type":"musculacao","duration_min":40,"intensity":null},{"workout_type":"bicicleta","duration_min":18,"intensity":null}]'::jsonb);
SELECT pg_temp.check('relatório guarda a evidência',
 private.conversation_workout_report_v3(pg_temp.ctx('{"channel":"text","text":"fiz 40 min de musculação e 18 min de bike"}'),repeat('b',64))->'evidence'
 = '[{"unit":"command_text","text":"fiz 40 min de musculação e 18 min de bike"}]'::jsonb);
SELECT pg_temp.check('futuro não é relato',
 private.conversation_workout_report_v3(pg_temp.ctx('{"channel":"text","text":"amanhã vou fazer 40 min de musculação e 18 min de bike"}'),repeat('b',64))->>'status'='not_reported');
SELECT pg_temp.check('terceiro não é relato',
 private.conversation_workout_report_v3(pg_temp.ctx('{"channel":"text","text":"ela fez 40 min de musculação e 18 min de bike"}'),repeat('b',64))->>'status'='not_reported');
SELECT pg_temp.check('pergunta sem prova',
 private.conversation_workout_report_v3(pg_temp.ctx('{"channel":"text","text":"fiz 40 min de musculação e bike"}'),repeat('b',64))#>>'{question,field}'='activity');
SELECT pg_temp.check('áudio com a mesma lista na legenda',
 private.conversation_workout_report_v3(pg_temp.ctx(
  '{"channel":"media","media_asset_id":"44444444-4444-4444-8444-444444444444","user_action":"register_performed_workout","caption":"fiz 40 min de musculação e 18 min de bike"}',
  '{"kind":"audio_note","processing_result":{"text":"Fiz 40 min de musculação e 18 min de bike."}}'),repeat('b',64))->>'status'='ready');
SELECT pg_temp.check('áudio que discorda da legenda pergunta',
 private.conversation_workout_report_v3(pg_temp.ctx(
  '{"channel":"media","media_asset_id":"44444444-4444-4444-8444-444444444444","user_action":"register_performed_workout","caption":"fiz 40 min de musculação e 18 min de bike"}',
  '{"kind":"audio_note","processing_result":{"text":"fiz 40 min de musculação"}}'),repeat('b',64))->>'status'='needs_reply');

-- Ninguém além do dono do banco chama as funções.
SELECT pg_temp.check('service_role não executa',
 NOT has_function_privilege('service_role','private.conversation_workout_report_v3(jsonb,text)','EXECUTE'));
SELECT pg_temp.check('authenticated não executa',
 NOT has_function_privilege('authenticated','private.conversation_workout_activities_v3(text,jsonb)','EXECUTE'));

DO $$
DECLARE bad text;total integer;
BEGIN
 SELECT count(*) INTO total FROM results;
 SELECT string_agg(label,'; ') INTO bad FROM results WHERE NOT ok;
 IF bad IS NOT NULL THEN RAISE EXCEPTION 'falhou: %',bad;END IF;
 RAISE NOTICE 'conversation_workout_activities_v3: % verificações passaram',total;
END $$;
ROLLBACK;
