-- Treino da conversa sem intensidade conta como "moderada" no gasto.
-- Decisão do Eduardo em 10/12/2026: paridade com o agente do WhatsApp
-- (packages/agent/src/workout-registration-preparation.ts, `?? 'moderada'`).
-- Regra em docs/CALCULO-MPP.md §2d.
-- * Só o cálculo muda: calc_workout_kcal recebe coalesce(intensidade,'moderada').
-- * A atividade preparada e workout_logs.intensity continuam com a intensidade
--   que a pessoa disse (nula quando não disse). O commit confere a atividade
--   preparada contra o relato; por isso a intensidade não é preenchida.
-- * Peso ausente continua sem gasto (sem 70 kg de reserva).
-- * Vale para tudo que passa por prepare_conversation_workout: conversa,
--   várias atividades (W10) e conclusão de treino do plano. Treinos já
--   gravados não mudam.
BEGIN;

SET LOCAL lock_timeout='5s';
DO $preflight$
BEGIN
 IF current_user<>'postgres'
 OR to_regprocedure('public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)') IS NULL
 OR to_regprocedure('public.calc_workout_kcal(text,integer,text,numeric)') IS NULL THEN
  RAISE EXCEPTION 'workout_default_moderate_unknown_substrate';END IF;
END $preflight$;

DO $patch_prepare$
DECLARE body text;old text;acl aclitem[];
BEGIN
 SELECT proacl INTO acl FROM pg_proc WHERE oid='public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)'::regprocedure;
 body:=pg_get_functiondef('public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)'::regprocedure);
 old:=$o$IF weight IS NOT NULL AND report#>>'{activity,intensity}' IS NOT NULL AND selected.kcal_per_min IS NOT NULL THEN$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_default_moderate_guard_hook';END IF;
 body:=replace(body,old,$n$IF weight IS NOT NULL AND selected.kcal_per_min IS NOT NULL THEN$n$);
 old:=$o$kcal:=public.calc_workout_kcal(selected.slug,(report#>>'{activity,duration_min}')::integer,report#>>'{activity,intensity}',weight);$o$;
 IF (length(body)-length(replace(body,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'workout_default_moderate_calc_hook';END IF;
 body:=replace(body,old,$n$kcal:=public.calc_workout_kcal(selected.slug,(report#>>'{activity,duration_min}')::integer,coalesce(report#>>'{activity,intensity}','moderada'),weight);$n$);
 EXECUTE body;
 IF (SELECT proacl FROM pg_proc WHERE oid='public.prepare_conversation_workout(uuid,uuid,text,text,uuid,jsonb)'::regprocedure) IS DISTINCT FROM acl THEN
  RAISE EXCEPTION 'workout_default_moderate_acl_changed';END IF;
END $patch_prepare$;

COMMIT;
