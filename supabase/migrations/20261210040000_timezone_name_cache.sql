-- "Flow mais rápido" (10/12/2026): checagem de fuso horário barata.
--
-- `EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=X)` lê a base inteira de
-- fusos do disco a cada chamada: ~50 ms medidos no staging. A leitura do estado
-- clínico atual faz isso três vezes (~146 ms ao todo) e uma refeição pelo Flow
-- chega a ~70 dessas leituras, fora as outras funções abaixo.
--
-- Troca SÓ essa forma (EXISTS ... WHERE name=X, com ou sem apelido) por
-- `private.timezone_name_exists(X)`, que dá a MESMA resposta:
--   * X nulo: falso, sem ler nada (antes: falso);
--   * X na lista guardada nesta mesma versão do servidor: verdadeiro;
--   * qualquer outro caso: a consulta original em pg_timezone_names.
-- A lista é copiada de pg_timezone_names aqui e vale só para o
-- server_version_num em que foi copiada; depois de uma atualização do
-- Postgres ela é ignorada (volta a ser lenta, nunca errada) até
-- `private.refresh_timezone_name_cache()` rodar de novo. Risco aceito: um
-- nome removido da base de fusos sem mudar a versão do servidor continuaria
-- aceito. A IANA não remove nomes (vira link em "backward").
--
-- As 28 funções são as definições vivas do staging, com só essa troca
-- (30 ocorrências). Formas com JOIN, COLLATE "C" ou lower(name) ficam como
-- estão. A guarda confere o md5 de cada corpo antes e depois.
-- Gerado por ~/Library/Caches/performe-qa/tz-fast/gen.py (fora do repositório).

DO $guard$
DECLARE expected jsonb; actual text;
BEGIN
  FOR expected IN SELECT value FROM jsonb_array_elements($pins$[{"signature":"private.admit_conversation_intake_legacy_v2(uuid,uuid,jsonb)","body_md5":"01153d583e05b148f49a0897d21f0ea0"},{"signature":"private.admit_mobile_clinical_legacy_generation_at(uuid,timestamp with time zone)","body_md5":"eda60267617efc8fde533aa8a47e4fad"},{"signature":"private.apply_conversation_meal_edit(uuid,uuid,uuid,jsonb,jsonb,jsonb,text,jsonb,text,text)","body_md5":"9246abb31008a8215f4ff7bb7a52c2b4"},{"signature":"private.capture_mobile_clinical_context_at(uuid,text,uuid,timestamp with time zone)","body_md5":"442cd7e695b3bef2511ed740a114d36c"},{"signature":"private.capture_mobile_clinical_day_close_at(uuid,date,date,text,timestamp with time zone)","body_md5":"5461655de16cc481393dd9e02137218a"},{"signature":"private.capture_mobile_current_clinical_state_at(uuid,text,jsonb,jsonb,timestamp with time zone)","body_md5":"916fb13c1759ee366f9dbf0e9a66cd2f"},{"signature":"private.capture_mobile_registration_feedback_v2(uuid,uuid)","body_md5":"1fdda204e27d313a9cc21df2d7fb3327"},{"signature":"private.capture_strength_week_source_at(uuid,uuid,text,text,smallint,uuid,timestamp with time zone,text,text,timestamp with time zone)","body_md5":"7d0ab5555bfc58712069384052ce35d1"},{"signature":"private.conversation_intake_context(uuid,uuid)","body_md5":"960b7bbaf9a1ca5216ed62ee44de0e1c"},{"signature":"private.freeze_mobile_strength_week_target_at(uuid,uuid,text,date,jsonb,jsonb,timestamp with time zone)","body_md5":"9009b684aefc574c5bb3b1ee59d283fe"},{"signature":"private.journey_social_timezone(uuid,uuid)","body_md5":"feadca013fdd33ba31974d443ac74a1a"},{"signature":"private.mobile_clinical_calendar_base_at(uuid,uuid,uuid,timestamp with time zone,text,timestamp with time zone)","body_md5":"2697f44110f0daffe85f058e3519d638"},{"signature":"private.mobile_clinical_strength_week_origin(uuid,uuid)","body_md5":"af5ba729bab5c084164786672f706046"},{"signature":"private.mobile_reevaluation_context_at(uuid,timestamp with time zone)","body_md5":"9bc2225475027c1dfd64cd2ba6cf502d"},{"signature":"private.mobile_signup_clinical_safety_at(uuid,jsonb,timestamp with time zone)","body_md5":"de32db71628ed0ba18c978694ef80714"},{"signature":"private.record_mobile_weight_at(uuid,numeric,text,timestamp with time zone,text,timestamp with time zone)","body_md5":"1fdb4e844f8d3eda0ebdd5836bb88bdf"},{"signature":"private.register_workout_strength_core(uuid,uuid,text,text,jsonb,jsonb)","body_md5":"1648640b8896ae5e3e26d5e446d70ea2"},{"signature":"private.routine_user_timezone(uuid)","body_md5":"dc4e84c7c4267c5aae167a4c60725500"},{"signature":"private.strength_week_context_snapshot(uuid,timestamp with time zone)","body_md5":"8dd33ead27c0f0d5c77533e960bee5a9"},{"signature":"private.strength_week_target_wire(private.strength_week_targets,private.strength_week_source_versions,private.strength_week_source_versions)","body_md5":"e96ca7c7fb954c6e0df8c3a3859c79ac"},{"signature":"private.training_execution_context_at(uuid,uuid,uuid,uuid,timestamp with time zone)","body_md5":"a7351a0f4238e19212892e959d22e0e2"},{"signature":"apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)","body_md5":"4a0dcfe21ddf51ea7a48f4b745bd7830"},{"signature":"apply_conversation_meal_placement(uuid,uuid,uuid,jsonb,jsonb)","body_md5":"ac270a31a1412ff44cd21508d69dfade"},{"signature":"claim_flow_meal_gap_notice(uuid,uuid,text,date,text,meal_type_enum)","body_md5":"78be6c27ff4e7d2750d1d08f01e2036d"},{"signature":"complete_mobile_onboarding_atomic(uuid,jsonb)","body_md5":"b28e45fdb24374d646ea3a2cf3536a94"},{"signature":"finalize_mobile_daily_close_atomic(uuid,uuid,text,integer,integer,integer,integer,integer,integer,text[],date,timestamp with time zone,text,jsonb,jsonb,jsonb)","body_md5":"d71db4f3fe8e6bde744914995fdf6422"},{"signature":"mutate_mobile_confirmed_meal(uuid,text,text,text,text,uuid,text,uuid[],jsonb,jsonb,text,jsonb,text)","body_md5":"f7ab2a3982ae6adff2b9636eb47432c6"},{"signature":"reset_mobile_inactive_streak_atomic(uuid,text,jsonb,date)","body_md5":"8ca927e1c8e995f2c6f980ee8dfa4804"}]$pins$::jsonb) LOOP
    SELECT md5(prosrc) INTO actual FROM pg_proc WHERE oid=to_regprocedure(expected->>'signature');
    IF actual IS DISTINCT FROM expected->>'body_md5' THEN
      RAISE EXCEPTION 'timezone_name_cache_source_changed: %', expected->>'signature' USING ERRCODE='55000';
    END IF;
  END LOOP;
  IF to_regclass('private.timezone_name_cache') IS NOT NULL
     OR to_regprocedure('private.timezone_name_exists(text)') IS NOT NULL THEN
    RAISE EXCEPTION 'timezone_name_cache_already_exists' USING ERRCODE='55000';
  END IF;
END
$guard$;

CREATE TABLE private.timezone_name_cache (
  name text PRIMARY KEY,
  server_version_num text NOT NULL
);
ALTER TABLE private.timezone_name_cache ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.timezone_name_cache FROM PUBLIC;
DO $revoke$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
      EXECUTE format('REVOKE ALL ON TABLE private.timezone_name_cache FROM %I', r);
    END IF;
  END LOOP;
END
$revoke$;

CREATE FUNCTION private.refresh_timezone_name_cache()
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE n bigint;
BEGIN
  DELETE FROM private.timezone_name_cache;
  INSERT INTO private.timezone_name_cache(name, server_version_num)
  SELECT DISTINCT z.name, current_setting('server_version_num') FROM pg_catalog.pg_timezone_names z;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END
$function$;
REVOKE ALL ON FUNCTION private.refresh_timezone_name_cache() FROM PUBLIC;

-- Same answer as EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=p_name).
CREATE FUNCTION private.timezone_name_exists(p_name text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
  SELECT p_name IS NOT NULL AND (
    EXISTS(SELECT 1 FROM private.timezone_name_cache c
           WHERE c.name=p_name AND c.server_version_num=current_setting('server_version_num'))
    OR EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name=p_name))
$function$;
REVOKE ALL ON FUNCTION private.timezone_name_exists(text) FROM PUBLIC;

SELECT private.refresh_timezone_name_cache();

CREATE OR REPLACE FUNCTION private.admit_conversation_intake_legacy_v2(p_user_id uuid, p_expected_epoch uuid, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE c private.conversation_intake_ids%ROWTYPE;actual uuid;i uuid;child uuid;h text;tz text;day date;at timestamptz;attempt integer;
BEGIN
 PERFORM private.assert_trusted_backend();PERFORM private.assert_conversation_intake_input(p_input);PERFORM private.lock_conversation_command_owner(p_user_id);
 SELECT epoch INTO actual FROM private.workout_strength_authority_epochs WHERE user_id=p_user_id FOR UPDATE;
 IF actual IS NULL OR actual IS DISTINCT FROM p_expected_epoch THEN RETURN '{"action":"stale_epoch"}';END IF;
 i:=(p_input->>'intake_id')::uuid;h:=encode(sha256(convert_to(private.conversation_command_canonical(p_input),'UTF8')),'hex');
 SELECT * INTO c FROM private.conversation_intake_ids WHERE user_id=p_user_id AND intake_id=i FOR UPDATE;
 IF FOUND THEN
  IF c.invalidated_at IS NOT NULL OR c.epoch IS DISTINCT FROM actual THEN RETURN '{"action":"stale_epoch"}';END IF;
  IF c.input_hash IS DISTINCT FROM h THEN RETURN '{"action":"input_conflict"}';END IF;
  RETURN jsonb_build_object('action','replay','intake',private.conversation_intake_binding(c));
 END IF;
 IF EXISTS(SELECT 1 FROM private.conversation_meal_command_ids WHERE user_id=p_user_id AND command_id=i)
 OR EXISTS(SELECT 1 FROM private.conversation_workout_command_ids WHERE user_id=p_user_id AND command_id=i)
 OR EXISTS(SELECT 1 FROM private.conversation_intake_ids WHERE user_id=p_user_id AND reserved_child_id=i) THEN RETURN '{"action":"input_conflict"}';END IF;
 at:=clock_timestamp();
 IF (SELECT count(*) FROM private.conversation_intake_ids WHERE user_id=p_user_id AND epoch=actual AND admitted_at>=at-interval '60 seconds')>=10 THEN RETURN '{"action":"rate_limited"}';END IF;
 FOR attempt IN 1..8 LOOP
  child:=gen_random_uuid();EXIT WHEN child<>i AND NOT EXISTS(SELECT 1 FROM private.conversation_meal_command_ids WHERE user_id=p_user_id AND command_id=child)
  AND NOT EXISTS(SELECT 1 FROM private.conversation_workout_command_ids WHERE user_id=p_user_id AND command_id=child)
  AND NOT EXISTS(SELECT 1 FROM private.conversation_intake_ids WHERE user_id=p_user_id AND (intake_id=child OR reserved_child_id=child));
  child:=NULL;
 END LOOP;
 IF child IS NULL THEN RAISE EXCEPTION 'intake_child_identity_unavailable' USING ERRCODE='40001';END IF;
 SELECT timezone INTO tz FROM public.users WHERE id=p_user_id;
 IF private.timezone_name_exists(tz) THEN day:=(at AT TIME ZONE tz)::date;END IF;
 INSERT INTO private.conversation_intake_ids VALUES(p_user_id,i,h,actual,at,child,NULL) RETURNING * INTO c;
 INSERT INTO private.conversation_intake_inputs VALUES(p_user_id,i,p_input,tz,day);
 RETURN jsonb_build_object('action','admitted','intake',private.conversation_intake_binding(c));
END $function$;

CREATE OR REPLACE FUNCTION private.admit_mobile_clinical_legacy_generation_at(p_user_id uuid, p_observed_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE p public.user_profiles%ROWTYPE;u public.users%ROWTYPE;
 e private.workout_strength_authority_epochs%ROWTYPE;
 a private.mobile_clinical_legacy_admissions%ROWTYPE;
 r private.mobile_signup_strength_completion_receipts%ROWTYPE;
 observed timestamptz; anchor jsonb; zone text; day date;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_user_id IS NULL THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_legacy_input' USING ERRCODE='22023'; END IF;
 PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
 BEGIN
  SELECT * INTO p FROM public.user_profiles WHERE user_id=p_user_id FOR UPDATE NOWAIT;
  IF NOT FOUND OR p.onboarding_completed IS DISTINCT FROM true THEN
   RETURN jsonb_build_object('version',1,'availability','unavailable','reason','onboarding_incomplete');
  END IF;
  SELECT * INTO e FROM private.workout_strength_authority_epochs WHERE user_id=p_user_id FOR UPDATE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'mobile_clinical_legacy_busy' USING ERRCODE='55P03';
 END;
 SELECT * INTO STRICT u FROM public.users WHERE id=p_user_id;
 observed:=coalesce(p_observed_at,clock_timestamp());zone:=u.timezone;
 IF NOT isfinite(observed) OR extract(year FROM observed AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
  OR (p.onboarding_completed_at IS NOT NULL AND NOT isfinite(p.onboarding_completed_at))
  OR NOT private.timezone_name_exists(zone) THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_legacy_input' USING ERRCODE='22023';
 END IF;
 day:=(observed AT TIME ZONE zone)::date;
 IF day NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-17' THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_legacy_input' USING ERRCODE='22023'; END IF;
 IF p.onboarding_completed_at>observed OR e.changed_at>observed THEN
  RAISE EXCEPTION 'mobile_clinical_legacy_clock_reversed' USING ERRCODE='40001'; END IF;

 -- A genuine proof stays genuine; a corrupt current proof must not be rescued
 -- by calling it legacy. The existing validator retains all its original gates.
 SELECT * INTO r FROM private.mobile_signup_strength_completion_receipts
  WHERE user_id=p_user_id AND epoch=e.epoch AND outcome='first_fresh';
 IF FOUND THEN
  IF r.completed_at IS DISTINCT FROM p.onboarding_completed_at THEN
   RAISE EXCEPTION 'mobile_clinical_legacy_signup_corrupt' USING ERRCODE='XX001'; END IF;
  anchor:=private.mobile_reevaluation_context_at(p_user_id,observed);
  IF (anchor->>'signup_generation')::uuid IS DISTINCT FROM r.admission_id
   OR (anchor->>'signup_epoch')::uuid IS DISTINCT FROM e.epoch THEN
   RAISE EXCEPTION 'mobile_clinical_legacy_signup_corrupt' USING ERRCODE='XX001'; END IF;
  RETURN jsonb_build_object('version',1,'availability','signup_proven',
   'generation',r.admission_id,'epoch',e.epoch);
 END IF;
 IF e.user_id IS NULL THEN
  INSERT INTO private.workout_strength_authority_epochs(user_id,epoch,changed_at)
   VALUES(p_user_id,gen_random_uuid(),observed) RETURNING * INTO e;
 END IF;
 SELECT * INTO a FROM private.mobile_clinical_legacy_admissions WHERE user_id=p_user_id AND epoch=e.epoch;
 IF FOUND THEN
  IF a.profile_completed_marker IS DISTINCT FROM p.onboarding_completed_at OR a.admitted_at>observed THEN
   RAISE EXCEPTION 'mobile_clinical_legacy_changed' USING ERRCODE='40001'; END IF;
 ELSE
  INSERT INTO private.mobile_clinical_legacy_admissions(user_id,epoch,admitted_at,admitted_date,
   timezone_at_admission,profile_completed_marker)
   VALUES(p_user_id,e.epoch,observed,day,zone,p.onboarding_completed_at) RETURNING * INTO a;
 END IF;
 RETURN jsonb_build_object('version',1,'availability','admitted',
  'authority',private.mobile_clinical_legacy_admission_wire(a));
END $function$;

CREATE OR REPLACE FUNCTION private.apply_conversation_meal_edit(p_user uuid, p_command uuid, p_operation uuid, p_input jsonb, p_expected_state jsonb, p_calculated jsonb, p_mode text, p_quantity jsonb, p_request_id text, p_kind text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE gate text;h text;command_row private.conversation_meal_command_ids%ROWTYPE;fx private.conversation_meal_effects%ROWTYPE;head private.conversation_meal_edit_heads%ROWTYPE;
 ident private.conversation_meal_edit_ids%ROWTYPE;target private.conversation_meal_edit_operations%ROWTYPE;u public.users%ROWTYPE;
 snap public.daily_snapshots%ROWTYPE;anchor public.meal_logs%ROWTYPE;state jsonb;g jsonb;before_snap jsonb;before_all jsonb;
 before_items jsonb;after_items jsonb;after_group jsonb;retained jsonb;expected_retained jsonb;restored jsonb;result jsonb;receipt jsonb;
 removed uuid[];new_ids uuid[]:='{}';all_ids uuid[];revision integer;day date;clock timestamptz;deadline timestamptz;n integer;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_operation IS NULL THEN RAISE EXCEPTION 'invalid_conversation_meal_edit' USING ERRCODE='22023';END IF;
 gate:=private.lock_conversation_meal(p_user,p_command);IF gate<>'current' THEN RETURN jsonb_build_object('action',gate);END IF;
 SELECT * INTO fx FROM private.conversation_meal_effects WHERE user_id=p_user AND command_id=p_command;
 IF NOT FOUND THEN RETURN '{"action":"absent"}';END IF;
 SELECT * INTO STRICT command_row FROM private.conversation_meal_command_ids WHERE user_id=p_user AND command_id=p_command;
 h:=encode(sha256(convert_to(private.conversation_command_canonical(p_input),'UTF8')),'hex');
 SELECT * INTO ident FROM private.conversation_meal_edit_ids WHERE user_id=p_user AND command_id=p_command AND operation_id=p_operation FOR UPDATE;
 IF FOUND THEN
  IF ident.input_hash IS DISTINCT FROM h OR ident.kind IS DISTINCT FROM p_kind THEN RETURN '{"action":"input_conflict"}';END IF;
  SELECT o.receipt INTO receipt FROM private.conversation_meal_edit_operations o WHERE user_id=p_user AND command_id=p_command AND operation_id=p_operation;
  IF receipt IS NULL THEN RETURN '{"action":"event_conflict"}';END IF;
  RETURN jsonb_build_object('action','replay','command',private.conversation_meal_command_binding(command_row),'receipt',receipt);
 END IF;
 PERFORM private.assert_conversation_meal_edit_input(p_input,p_kind);
 IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 128 THEN RAISE EXCEPTION 'invalid_conversation_meal_edit_request' USING ERRCODE='22023';END IF;
 SELECT * INTO head FROM private.conversation_meal_edit_heads WHERE user_id=p_user AND command_id=p_command FOR UPDATE;
 revision:=coalesce(head.revision,0);
 IF revision<>(p_input->>'expected_revision')::numeric::integer OR revision=2147483647 OR (p_kind='undo_registration' AND revision<>0) THEN RETURN '{"action":"version_conflict"}';END IF;
 IF p_kind='undo_save' THEN
  IF head.last_operation_id IS DISTINCT FROM (p_input->>'target_operation_id')::uuid THEN RETURN '{"action":"version_conflict"}';END IF;
  SELECT * INTO target FROM private.conversation_meal_edit_operations WHERE user_id=p_user AND command_id=p_command AND operation_id=head.last_operation_id;
  IF target.receipt->>'kind' IS DISTINCT FROM 'saved' THEN RETURN '{"action":"version_conflict"}';END IF;
  deadline:=(target.receipt->>'undo_expires_at')::timestamptz;
 ELSIF p_kind='undo_registration' THEN deadline:=fx.committed_at+interval '5 minutes';END IF;
 SELECT * INTO u FROM public.users WHERE id=p_user;
 IF u.auth_user_id IS NULL OR u.auth_user_id::text IS DISTINCT FROM p_expected_state#>>'{context,auth_user_id}' THEN RAISE EXCEPTION 'conversation_meal_edit_authenticated_context_changed' USING ERRCODE='40001';END IF;
 IF u.timezone IS NULL OR NOT private.timezone_name_exists(u.timezone) THEN RAISE EXCEPTION 'conversation_meal_edit_timezone_required' USING ERRCODE='22023';END IF;
 day:=coalesce((head.after_group#>>'{0,consumed_at}')::timestamptz AT TIME ZONE u.timezone,
        (fx.receipt->>'local_date')::date::timestamp)::date;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user::text||':'||day::text,0)) THEN RAISE EXCEPTION 'conversation_meal_edit_day_busy' USING ERRCODE='55P03';END IF;
 SELECT * INTO snap FROM public.daily_snapshots WHERE id=coalesce((head.after_group#>>'{0,snapshot_id}')::uuid,
        (fx.original_facts#>>'{snapshot,id}')::uuid) AND user_id=p_user AND date=day FOR UPDATE NOWAIT;
 IF NOT FOUND THEN RETURN '{"action":"version_conflict"}';END IF;
 PERFORM 1 FROM public.meal_logs WHERE snapshot_id=snap.id ORDER BY id FOR UPDATE NOWAIT;
 IF EXISTS(SELECT 1 FROM public.meal_logs WHERE snapshot_id=snap.id AND user_id<>p_user) THEN RAISE EXCEPTION 'conversation_meal_edit_foreign_snapshot' USING ERRCODE='40001';END IF;
 state:=private.conversation_meal_edit_state(p_user,p_command);g:=private.conversation_meal_edit_group(p_user,p_command);
 IF state IS NULL THEN RETURN '{"action":"version_conflict"}';END IF;
 IF p_kind='undo_registration' AND g IS DISTINCT FROM fx.original_facts->'logs' THEN RETURN '{"action":"version_conflict"}';END IF;
 IF p_kind='undo_save' AND g IS DISTINCT FROM head.after_group THEN RETURN '{"action":"version_conflict"}';END IF;
 IF NOT private.conversation_meal_edit_expected(state,p_expected_state) THEN RETURN '{"action":"version_conflict"}';END IF;
 clock:=clock_timestamp();
 IF snap.day_closed OR (clock AT TIME ZONE u.timezone)::date IS DISTINCT FROM day OR EXISTS(
  SELECT 1 FROM jsonb_array_elements(g) x WHERE ((x->>'consumed_at')::timestamptz AT TIME ZONE u.timezone)::date IS DISTINCT FROM day) THEN
  RETURN '{"action":"day_closed"}';END IF;
 IF deadline IS NOT NULL AND deadline<=clock THEN RETURN '{"action":"undo_expired"}';END IF;
 before_snap:=to_jsonb(snap);
 SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]'),coalesce(array_agg(id ORDER BY id),'{}') INTO before_all,all_ids FROM public.meal_logs m WHERE snapshot_id=snap.id;
 IF p_kind='save' THEN
  SELECT * INTO anchor FROM public.meal_logs WHERE id=(p_input->>'record_id')::uuid AND user_id=p_user AND raw_provider_message_id=fx.receipt->>'provider_key' AND snapshot_id=snap.id;
  IF NOT FOUND THEN RETURN '{"action":"version_conflict"}';END IF;
  
    IF p_input ? 'photo_review_index' THEN
      IF NOT EXISTS (
        SELECT 1 FROM private.conversation_meal_resolved r
        WHERE r.user_id = p_user AND r.command_id = p_command
          AND r.resolved->'photo_review' @> jsonb_build_array(p_input->'photo_review_index')
      ) OR (p_input->>'photo_review_index')::integer =
           ANY(private.conversation_answered_photo_indexes(p_user,p_command)) THEN
        RETURN '{"action":"version_conflict"}';
      END IF;
      -- Keep the C11 replacement and its compatible receipt. The first
      -- calculated row is a byte-for-byte copy of the selected anchor's facts.
      
    IF p_input#>>'{items,0,quantity_basis}' = 'visual_estimate'
       AND (p_input#>>'{items,0,quantity_g}')::numeric IS DISTINCT FROM
         private.conversation_photo_review_grams(p_user,p_command,(p_input->>'photo_review_index')::integer)
    THEN
      RAISE EXCEPTION 'conversation_photo_estimate_changed' USING ERRCODE='40001';
    END IF;
    IF p_mode IS DISTINCT FROM 'recalculated'
  
         OR jsonb_typeof(p_calculated) IS DISTINCT FROM 'array'
         OR jsonb_array_length(p_calculated) <> 2
         OR p_calculated->0 IS DISTINCT FROM jsonb_build_object(
           'food_name', anchor.food_name, 'quantity_g', anchor.quantity_g, 'kcal', anchor.kcal,
           'protein_g', anchor.protein_g, 'carbs_g', anchor.carbs_g, 'fat_g', anchor.fat_g,
           'food_db_id', anchor.food_db_id, 'source', anchor.source, 'confidence', anchor.confidence)
         OR p_calculated#>'{1,quantity_g}' IS DISTINCT FROM p_input#>'{items,0,quantity_g}' THEN
        RAISE EXCEPTION 'conversation_photo_answer_facts_changed' USING ERRCODE='40001';
      END IF;
    END IF;
    removed:=ARRAY[anchor.id];before_items:=jsonb_build_array(to_jsonb(anchor));
  
  result:=public.mutate_mobile_confirmed_meal(p_user,'cmeal-edit1:'||p_command::text||':'||p_operation::text||':save','PATCH',
   '/api/mobile/v1/meal-records/'||anchor.id::text,h,anchor.id,p_input->>'expected_version',removed,p_expected_state,p_calculated,p_mode,p_quantity,p_request_id);
  IF result->>'action'='in_progress' THEN RETURN result;END IF;
  IF result->>'action' IS DISTINCT FROM 'completed' THEN RAISE EXCEPTION 'conversation_meal_edit_unlinked_c11_receipt' USING ERRCODE='40001';END IF;
  SELECT coalesce(array_agg(x::uuid ORDER BY x::uuid),'{}') INTO new_ids FROM jsonb_array_elements_text(result#>'{response_body,data,new_item_ids}') x;
    IF p_input ? 'photo_review_index' AND NOT EXISTS (
      SELECT 1 FROM public.meal_logs m WHERE m.id = ANY(new_ids)
        AND (to_jsonb(m)-ARRAY['id','created_at']) =
            (to_jsonb(anchor)-ARRAY['id','created_at'])
    ) THEN
      RAISE EXCEPTION 'conversation_photo_answer_anchor_changed' USING ERRCODE='40001';
    END IF;
  
 ELSIF p_kind='undo_registration' THEN
  before_items:=g;SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'id')::uuid) INTO removed FROM jsonb_array_elements(g) x;
  DELETE FROM public.meal_logs WHERE id=ANY(removed) AND user_id=p_user AND snapshot_id=snap.id;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(removed) THEN RAISE EXCEPTION 'conversation_meal_edit_partial_delete' USING ERRCODE='40001';END IF;
 ELSE
  before_items:=target.after_items;
  SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'id')::uuid) INTO removed FROM jsonb_array_elements(target.after_items) x;
  IF jsonb_array_length(target.before_items)<>1 OR cardinality(removed) NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'conversation_meal_edit_invalid_audit' USING ERRCODE='40001';END IF;
  anchor:=jsonb_populate_record(NULL::public.meal_logs,target.before_items->0);
  restored:=jsonb_build_array(jsonb_build_object('food_name',anchor.food_name,'food_db_id',anchor.food_db_id,'source',anchor.source,
   'quantity_g',anchor.quantity_g,'kcal',anchor.kcal,'protein_g',anchor.protein_g,'carbs_g',anchor.carbs_g,'fat_g',anchor.fat_g,'confidence',anchor.confidence));
  result:=public.register_meal_atomic_scoped(p_user,day,anchor.meal_type,restored,true,NULL,anchor.consumed_at,anchor.raw_provider_message_id,snap.calories_target,snap.protein_target,removed);
  IF (result->>'replaced_count')::integer IS DISTINCT FROM cardinality(removed) OR (result->>'inserted_count')::integer IS DISTINCT FROM 1 OR (result->>'snapshot_id')::uuid IS DISTINCT FROM snap.id THEN
   RAISE EXCEPTION 'conversation_meal_edit_partial_restore' USING ERRCODE='40001';END IF;
  SELECT array_agg(id ORDER BY id) INTO new_ids FROM public.meal_logs WHERE snapshot_id=snap.id AND NOT(id=ANY(all_ids));
  IF cardinality(new_ids) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'conversation_meal_edit_restore_ids_changed' USING ERRCODE='40001';END IF;
  UPDATE public.meal_logs SET image_url=anchor.image_url,raw_message_id=anchor.raw_message_id,created_at=clock_timestamp() WHERE id=ANY(new_ids);
  IF (SELECT to_jsonb(m)-ARRAY['id','created_at'] FROM public.meal_logs m WHERE id=new_ids[1]) IS DISTINCT FROM (to_jsonb(anchor)-ARRAY['id','created_at']) THEN
   RAISE EXCEPTION 'conversation_meal_edit_restore_facts_changed' USING ERRCODE='40001';END IF;
 END IF;
 -- Same current sum and rounding as C11; never restore an old whole snapshot.
 UPDATE public.daily_snapshots s SET calories_consumed=t.kcal,protein_g=t.p,carbs_g=t.c,fat_g=t.f,updated_at=clock_timestamp()
 FROM(SELECT round(coalesce(sum(kcal),0))::integer kcal,round(coalesce(sum(protein_g),0),2) p,
  round(coalesce(sum(carbs_g),0),2) c,round(coalesce(sum(fat_g),0),2) f FROM public.meal_logs WHERE snapshot_id=snap.id) t WHERE s.id=snap.id;
 SELECT * INTO snap FROM public.daily_snapshots WHERE id=snap.id;
 IF (to_jsonb(snap)-ARRAY['calories_consumed','protein_g','carbs_g','fat_g','daily_balance','updated_at']) IS DISTINCT FROM
  (before_snap-ARRAY['calories_consumed','protein_g','carbs_g','fat_g','daily_balance','updated_at']) THEN RAISE EXCEPTION 'conversation_meal_edit_unrelated_snapshot_changed' USING ERRCODE='40001';END IF;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'id'),'[]') INTO expected_retained FROM jsonb_array_elements(before_all) x WHERE NOT((x->>'id')::uuid=ANY(removed));
 SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]') INTO retained FROM public.meal_logs m WHERE snapshot_id=snap.id AND id=ANY(all_ids) AND NOT(id=ANY(removed));
 IF retained IS DISTINCT FROM expected_retained OR EXISTS(SELECT 1 FROM public.meal_logs WHERE id=ANY(removed)) THEN RAISE EXCEPTION 'conversation_meal_edit_unrelated_rows_changed' USING ERRCODE='40001';END IF;
 after_group:=private.conversation_meal_edit_group(p_user,p_command);
 SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]') INTO after_items FROM public.meal_logs m WHERE id=ANY(new_ids);
 clock:=clock_timestamp();
 IF (clock AT TIME ZONE u.timezone)::date IS DISTINCT FROM day THEN RAISE EXCEPTION 'conversation_meal_edit_midnight' USING ERRCODE='40001';END IF;
 IF deadline IS NOT NULL AND deadline<=clock THEN RAISE EXCEPTION 'conversation_meal_edit_deadline_passed' USING ERRCODE='40001';END IF;
 receipt:=jsonb_build_object('schema','conversation.meal-edit-effect.v1','owner_id',p_user,'command_id',p_command,'operation_id',p_operation,
  'input_hash',h,'kind',CASE p_kind WHEN 'save' THEN 'saved' WHEN 'undo_save' THEN 'save_undone' ELSE 'registration_undone' END,
  'revision',revision+1,'applied_at',clock,'undo_expires_at',CASE WHEN p_kind='save' THEN clock+interval '5 minutes' ELSE NULL END,
  'target_operation_id',CASE WHEN p_kind='undo_save' THEN (p_input->>'target_operation_id')::uuid ELSE NULL END,
  'removed_item_ids',to_jsonb(removed),'new_item_ids',to_jsonb(new_ids),'next_record_id',new_ids[1],
  'snapshot',jsonb_build_object('id',snap.id,'date',snap.date,'calories_consumed',snap.calories_consumed,'protein_g',snap.protein_g,'carbs_g',snap.carbs_g,'fat_g',snap.fat_g,'daily_balance',snap.daily_balance));
 INSERT INTO private.conversation_meal_edit_ids VALUES(p_user,p_command,p_operation,command_row.epoch,h,p_kind,clock);
 INSERT INTO private.conversation_meal_edit_operations VALUES(p_user,p_command,p_operation,receipt,before_items,after_items,g,after_group,clock);
    IF p_kind = 'save' AND p_input ? 'photo_review_index' THEN
      
    INSERT INTO private.conversation_meal_photo_answers(user_id,command_id,operation_id,photo_index,estimated_quantity_g)
    VALUES (p_user,p_command,p_operation,(p_input->>'photo_review_index')::integer,
      CASE WHEN p_input#>>'{items,0,quantity_basis}' = 'visual_estimate'
        THEN (p_input#>>'{items,0,quantity_g}')::numeric END);
  
    END IF;
  
 INSERT INTO private.conversation_meal_edit_heads VALUES(p_user,p_command,revision+1,p_operation,after_group)
 ON CONFLICT(user_id,command_id) DO UPDATE SET revision=EXCLUDED.revision,last_operation_id=EXCLUDED.last_operation_id,after_group=EXCLUDED.after_group;
 -- A mandatory publication/constraint wait cannot move compensation past TTL
 -- or midnight after its factual writes. Any late completion rolls all back.
 clock:=clock_timestamp();
 IF (clock AT TIME ZONE u.timezone)::date IS DISTINCT FROM day THEN RAISE EXCEPTION 'conversation_meal_edit_midnight' USING ERRCODE='40001';END IF;
 IF deadline IS NOT NULL AND deadline<=clock THEN RAISE EXCEPTION 'conversation_meal_edit_deadline_passed' USING ERRCODE='40001';END IF;
 RETURN jsonb_build_object('action','committed','command',private.conversation_meal_command_binding(command_row),'receipt',receipt);
END $function$;

CREATE OR REPLACE FUNCTION private.capture_mobile_clinical_context_at(p_user_id uuid, p_kind text, p_cycle_id uuid, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE owner_row public.users%ROWTYPE; profile_row public.user_profiles%ROWTYPE;
 observed_at timestamptz; first_day date; today date; deadline timestamptz; next_boundary timestamptz;
 anchor jsonb; cycle_row private.mobile_reevaluation_cycles%ROWTYPE; generation_id uuid;
 scope_cycle_id uuid; photo_context jsonb; photo_availability jsonb; facts jsonb;
 profile_json jsonb; progress_json jsonb; day_json jsonb; history_json jsonb; calc_json jsonb;
 documents_json jsonb; policies_json jsonb; consents_json jsonb; sources_json jsonb;
 allocations_json jsonb; media_json jsonb; tickets_json jsonb; attempts_json jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_kind IS NULL OR p_kind NOT IN('REGULAR','EARLY_FULL','TRANSITION_FULL','ROUTINE_REVIEW','SAFETY','APPLICATION')
  OR ((p_kind IN('REGULAR','EARLY_FULL','TRANSITION_FULL'))<>(p_cycle_id IS NOT NULL)) THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_context' USING ERRCODE='22023';
 END IF;
 PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
 SELECT * INTO STRICT owner_row FROM public.users WHERE id=p_user_id;
 IF owner_row.timezone IS NULL OR NOT private.timezone_name_exists(owner_row.timezone) THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_timezone' USING ERRCODE='22023';
 END IF;
 observed_at:=coalesce(p_observed_at,clock_timestamp());
 IF NOT isfinite(observed_at) OR extract(year FROM observed_at) NOT BETWEEN 1 AND 9998 THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_clock' USING ERRCODE='22023';
 END IF;
 first_day:=(observed_at AT TIME ZONE owner_row.timezone)::date;
 -- Never wait for a legacy advisory/profile lock after holding users. Reset
 -- may own :workouts before users; that lock must not be acquired here.
 IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':weight',0))
  OR NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':'||first_day::text,0))
  OR NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':daily-close',0)) THEN
  RAISE EXCEPTION 'mobile_clinical_busy' USING ERRCODE='55P03';
 END IF;
 BEGIN
  PERFORM p.user_id FROM public.user_profiles p WHERE p.user_id=p_user_id FOR UPDATE NOWAIT;
  PERFORM d.id FROM public.daily_snapshots d WHERE d.user_id=p_user_id AND d.date=first_day
   ORDER BY d.id FOR UPDATE NOWAIT;
  PERFORM p.user_id FROM public.user_progress p WHERE p.user_id=p_user_id FOR UPDATE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'mobile_clinical_busy' USING ERRCODE='55P03';
 END;
 -- Protect publication, policy and the complete calc.* set, including inserts.
 LOCK TABLE public.legal_documents IN SHARE MODE;
 LOCK TABLE private.mobile_reevaluation_photo_policies IN SHARE MODE;
 LOCK TABLE public.global_config IN SHARE MODE;
 anchor:=private.mobile_reevaluation_context_at(p_user_id,p_observed_at);
 IF anchor->>'signup_generation' IS NULL THEN
  RAISE EXCEPTION 'mobile_clinical_anchor_unavailable' USING ERRCODE='40001';
 END IF;
 generation_id:=(anchor->>'signup_generation')::uuid;
 scope_cycle_id:=(anchor#>>'{cycle,id}')::uuid;
 IF p_kind IN('REGULAR','EARLY_FULL','TRANSITION_FULL') THEN
  IF scope_cycle_id IS DISTINCT FROM p_cycle_id THEN
   RAISE EXCEPTION 'mobile_clinical_cycle_changed' USING ERRCODE='40001';
  END IF;
  SELECT * INTO STRICT cycle_row FROM private.mobile_reevaluation_cycles WHERE cycle_id=scope_cycle_id;
  IF cycle_row.kind<>p_kind OR (p_kind='REGULAR' AND anchor->>'reason' IS NOT NULL) THEN
   RAISE EXCEPTION 'mobile_clinical_review_not_available' USING ERRCODE='40001';
  END IF;
 ELSIF p_kind='ROUTINE_REVIEW' AND (scope_cycle_id IS NOT NULL OR anchor->>'reason' IS DISTINCT FROM 'not_due') THEN
  RAISE EXCEPTION 'mobile_clinical_regular_required' USING ERRCODE='40001';
 END IF;
 BEGIN
  PERFORM c.cycle_id FROM private.mobile_reevaluation_cycles c WHERE c.user_id=p_user_id
   AND c.signup_generation=generation_id ORDER BY c.cycle_id FOR UPDATE NOWAIT;
  PERFORM c.acceptance_id FROM private.mobile_reevaluation_photo_consents c WHERE c.user_id=p_user_id
   AND c.cycle_id=scope_cycle_id ORDER BY c.acceptance_id FOR UPDATE NOWAIT;
  PERFORM s.pose FROM private.mobile_reevaluation_photo_sources s WHERE s.user_id=p_user_id
   AND s.cycle_id=scope_cycle_id ORDER BY s.consent_acceptance_id,s.pose FOR UPDATE NOWAIT;
  PERFORM l.asset_id FROM private.mobile_reevaluation_photo_assets l WHERE l.user_id=p_user_id
   AND l.cycle_id=scope_cycle_id ORDER BY l.asset_id FOR UPDATE NOWAIT;
  PERFORM m.id FROM public.media_assets m JOIN private.mobile_reevaluation_photo_assets l
   ON l.asset_id=m.id AND l.user_id=m.user_id WHERE l.user_id=p_user_id AND l.cycle_id=scope_cycle_id
   ORDER BY m.id FOR UPDATE OF m NOWAIT;
  PERFORM t.ticket_id FROM private.mobile_reevaluation_photo_upload_tickets t WHERE t.user_id=p_user_id
   AND t.cycle_id=scope_cycle_id ORDER BY t.asset_id,t.ticket_id FOR UPDATE NOWAIT;
  PERFORM t.request_id FROM private.mobile_reevaluation_photo_processing_attempts t WHERE t.user_id=p_user_id
   AND t.cycle_id=scope_cycle_id ORDER BY t.asset_id,t.request_id FOR UPDATE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'mobile_clinical_busy' USING ERRCODE='55P03';
 END;
 -- All authority locks are held. Time is sampled again after every possible
 -- blocking wait; crossing the day whose advisory was locked rejects the read.
 observed_at:=coalesce(p_observed_at,clock_timestamp());
 today:=(observed_at AT TIME ZONE owner_row.timezone)::date;
 IF today<>first_day THEN RAISE EXCEPTION 'mobile_clinical_day_changed' USING ERRCODE='40001'; END IF;
 anchor:=private.mobile_reevaluation_context_at(p_user_id,observed_at);
 IF anchor->>'signup_generation' IS DISTINCT FROM generation_id::text
  OR (anchor#>>'{cycle,id}')::uuid IS DISTINCT FROM scope_cycle_id
  OR (p_kind='REGULAR' AND anchor->>'reason' IS NOT NULL)
  OR (p_kind='ROUTINE_REVIEW' AND anchor->>'reason' IS DISTINCT FROM 'not_due') THEN
  RAISE EXCEPTION 'mobile_clinical_context_changed' USING ERRCODE='40001';
 END IF;
 -- The original calendar retains its source timezone. Clinical 14-day rules
 -- also use the owner's present civil date, which may still be the prior day
 -- after a westward timezone change. Never treat that as a full fortnight.
 IF p_kind='REGULAR' AND today<(anchor#>>'{clock,due_date}')::date THEN
  RAISE EXCEPTION 'mobile_clinical_review_not_available' USING ERRCODE='40001';
 END IF;
 IF p_kind='EARLY_FULL' AND today>=(anchor#>>'{clock,due_date}')::date
  AND (observed_at AT TIME ZONE (anchor#>>'{clock,timezone}'))::date>=(anchor#>>'{clock,due_date}')::date THEN
  RAISE EXCEPTION 'mobile_clinical_regular_required' USING ERRCODE='40001';
 END IF;
 SELECT * INTO STRICT profile_row FROM public.user_profiles WHERE user_id=p_user_id;
 profile_json:=private.mobile_clinical_canonical_row(to_jsonb(profile_row),
  ARRAY['created_at','updated_at','bf_estimated_at','cycle_start_at','body_fat_measured_at','onboarding_completed_at','weight_measured_at'],ARRAY[]::text[]);
 SELECT private.mobile_clinical_canonical_row(to_jsonb(p),ARRAY['updated_at'],ARRAY[]::text[])
  INTO progress_json FROM public.user_progress p WHERE p.user_id=p_user_id;
 SELECT private.mobile_clinical_canonical_row(to_jsonb(d),ARRAY['closed_at','created_at','updated_at'],ARRAY[]::text[])
  INTO day_json FROM public.daily_snapshots d WHERE d.user_id=p_user_id AND d.date=today;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(w),ARRAY['measured_at','received_at'],ARRAY[]::text[])
   ||jsonb_build_object('local_date',(w.measured_at AT TIME ZONE owner_row.timezone)::date)
   ORDER BY w.measured_at,w.id),'[]') INTO history_json
  FROM private.mobile_weight_measurements w WHERE w.user_id=p_user_id
   AND w.authority_epoch=(anchor->>'signup_epoch')::uuid
   AND (w.measured_at AT TIME ZONE owner_row.timezone)::date BETWEEN today-27 AND today;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(
   jsonb_build_object('key',c.key,'value',c.value,'updated_at',c.updated_at),ARRAY['updated_at'],ARRAY[]::text[])
   ORDER BY c.key),'[]') INTO calc_json FROM public.global_config c WHERE c.key LIKE 'calc.%';
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(d)-'body',ARRAY['required_from','created_at'],ARRAY[]::text[])
   ORDER BY d.required_from,d.created_at,d.id),'[]') INTO documents_json FROM public.legal_documents d
  WHERE d.document_key='body_photo_reevaluation_consent' AND d.locale=owner_row.locale;
 SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.document_id),'[]') INTO policies_json
  FROM private.mobile_reevaluation_photo_policies p WHERE p.document_id IN(
   SELECT d.id FROM public.legal_documents d WHERE d.document_key='body_photo_reevaluation_consent' AND d.locale=owner_row.locale);
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(c),
   ARRAY['accepted_at','last_activity_at','revoked_at'],ARRAY[]::text[]) ORDER BY c.acceptance_id),'[]') INTO consents_json
  FROM private.mobile_reevaluation_photo_consents c WHERE c.user_id=p_user_id AND c.cycle_id=scope_cycle_id;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(s),ARRAY['selected_at'],ARRAY['source_revision'])
   ORDER BY s.consent_acceptance_id,CASE s.pose WHEN 'front' THEN 1 WHEN 'side' THEN 2 ELSE 3 END),'[]') INTO sources_json
  FROM private.mobile_reevaluation_photo_sources s WHERE s.user_id=p_user_id AND s.cycle_id=scope_cycle_id;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(l),ARRAY['created_at','invalidated_at'],ARRAY['request_revision'])
   ORDER BY l.asset_id),'[]') INTO allocations_json FROM private.mobile_reevaluation_photo_assets l
  WHERE l.user_id=p_user_id AND l.cycle_id=scope_cycle_id;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(
   jsonb_build_object('id',m.id,'user_id',m.user_id,'reevaluation_origin_version',m.reevaluation_origin_version,
    'kind',m.kind,'mime_type',m.mime_type,'declared_size_bytes',m.declared_size_bytes,'actual_size_bytes',m.actual_size_bytes,
    'etag',m.etag,'status',m.status,'failure_stage',m.failure_stage,'failure_code',m.failure_code,
    'processing_request_id',m.processing_request_id,'retention_until',m.retention_until,
    'created_at',m.created_at,'uploaded_at',m.uploaded_at,'processed_at',m.processed_at,'deleted_at',m.deleted_at),
   ARRAY['retention_until','created_at','uploaded_at','processed_at','deleted_at'],ARRAY['declared_size_bytes','actual_size_bytes'])
   ORDER BY m.id),'[]') INTO media_json FROM public.media_assets m JOIN private.mobile_reevaluation_photo_assets l
  ON l.asset_id=m.id AND l.user_id=m.user_id WHERE l.user_id=p_user_id AND l.cycle_id=scope_cycle_id;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(t),
   ARRAY['prepared_at','provider_expires_at','registered_at'],ARRAY[]::text[]) ORDER BY t.asset_id,t.ticket_id),'[]') INTO tickets_json
  FROM private.mobile_reevaluation_photo_upload_tickets t WHERE t.user_id=p_user_id AND t.cycle_id=scope_cycle_id;
 SELECT coalesce(jsonb_agg(private.mobile_clinical_canonical_row(to_jsonb(t),
   ARRAY['claimed_at','lease_until','provider_started_at','provider_authorized_until','finished_at'],ARRAY['source_revision'])
   ORDER BY t.asset_id,t.request_id),'[]') INTO attempts_json FROM private.mobile_reevaluation_photo_processing_attempts t
  WHERE t.user_id=p_user_id AND t.cycle_id=scope_cycle_id;
 deadline:=((today+1)::timestamp AT TIME ZONE owner_row.timezone);
 SELECT min(d.required_from) INTO next_boundary FROM public.legal_documents d
  WHERE d.document_key='body_photo_reevaluation_consent' AND d.locale=owner_row.locale AND d.required_from>observed_at;
 deadline:=least(deadline,next_boundary);
 IF scope_cycle_id IS NOT NULL AND p_kind IN('REGULAR','TRANSITION_FULL') THEN
  photo_context:=private.mobile_reevaluation_photo_context(p_user_id,scope_cycle_id,observed_at);
  photo_availability:=private.mobile_reevaluation_photo_consent_wire(photo_context)-'document';
  IF photo_context#>>'{current_acceptance,revoked_at}' IS NULL THEN
   next_boundary:=(photo_context#>>'{current_acceptance,last_activity_at}')::timestamptz
    +make_interval(secs=>(photo_context#>>'{current_acceptance,idle_timeout_seconds}')::integer);
   deadline:=least(deadline,next_boundary);
  END IF;
 ELSIF p_kind IN('ROUTINE_REVIEW','EARLY_FULL') THEN
  next_boundary:=(anchor#>>'{clock,due_date}')::date::timestamp AT TIME ZONE (anchor#>>'{clock,timezone}');
  IF next_boundary>observed_at THEN deadline:=least(deadline,next_boundary); END IF;
 END IF;
 SELECT * INTO cycle_row FROM private.mobile_reevaluation_cycles WHERE cycle_id=scope_cycle_id;
 facts:=jsonb_build_object('owner',jsonb_build_object('id',owner_row.id,'status',owner_row.status,
   'locale',owner_row.locale,'timezone',owner_row.timezone,'updated_at',to_char(owner_row.updated_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')),
  'anchor',anchor-ARRAY['observed_at','cycle'],'calculation_date',today,
  'cycle',CASE WHEN cycle_row.cycle_id IS NULL THEN 'null'::jsonb ELSE
   private.mobile_clinical_canonical_row(to_jsonb(cycle_row),
    ARRAY['opened_at','completed_at','invalidated_at'],ARRAY['revision']) END,
  'profile',profile_json,'progress',coalesce(progress_json,'null'::jsonb),'day',coalesce(day_json,'null'::jsonb),
  'weight_history',history_json,'safety',private.mobile_health_state_wire(p_user_id),'calculation_config',calc_json,
  'protocol_authority',private.mobile_clinical_protocol_authority(p_user_id,generation_id,(anchor->>'signup_epoch')::uuid,scope_cycle_id,observed_at),
  'photo_authority',jsonb_build_object('documents',documents_json,'policies',policies_json,'consents',consents_json,
   'sources',sources_json,'allocations',allocations_json,'media',media_json,'tickets',tickets_json,'attempts',attempts_json,
   'consent_state',coalesce(photo_availability,'null'::jsonb)));
 RETURN jsonb_build_object('version',1,'user_id',p_user_id,'review_kind',p_kind,'cycle_id',p_cycle_id,
  'observed_at',to_char(observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  'valid_until',to_char(deadline AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  'facts',facts,'context_hash',encode(extensions.digest(
   jsonb_build_object('version',1,'rule_version','clinical-v1','review_kind',p_kind,'cycle_id',p_cycle_id,'facts',facts)::text,'sha256'),'hex'));
END $function$;

CREATE OR REPLACE FUNCTION private.capture_mobile_clinical_day_close_at(p_user_id uuid, p_from date, p_close_date date, p_expected_timezone text, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE u public.users%ROWTYPE;p jsonb;pr jsonb;s jsonb;c jsonb;stable jsonb;pa jsonb;facts jsonb;request jsonb;
 observed timestamptz;today date;latest date;frontier date;first_open date;start_at timestamptz;end_at timestamptz;
 before_end timestamptz;pattern_snaps jsonb;pattern_meals jsonb;meals jsonb;workouts jsonb;messages jsonb;historical_target jsonb;
 registered jsonb;skips jsonb;earlier jsonb;later jsonb;disposition text;late boolean;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_from IS NULL OR NOT isfinite(p_from) OR extract(year FROM p_from) NOT BETWEEN 1 AND 9999
  OR (p_close_date IS NOT NULL AND (NOT isfinite(p_close_date) OR extract(year FROM p_close_date) NOT BETWEEN 1 AND 9999
    OR p_close_date<p_from)) OR p_expected_timezone IS NULL OR p_expected_timezone='' THEN
  RAISE EXCEPTION 'invalid_clinical_day_close_scope' USING ERRCODE='22023'; END IF;
 PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
 SELECT * INTO STRICT u FROM public.users WHERE id=p_user_id;
 IF u.wpp IS NOT NULL OR u.timezone IS DISTINCT FROM p_expected_timezone
  OR NOT private.timezone_name_exists(u.timezone) THEN
  RAISE EXCEPTION 'clinical_day_close_context_changed' USING ERRCODE='40001'; END IF;
 IF (p_close_date IS NOT NULL AND NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':'||p_close_date::text,0)))
  OR NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':daily-close',0)) THEN
  RAISE EXCEPTION 'clinical_day_close_busy' USING ERRCODE='55P03'; END IF;
 -- Existing rows outside the read window may be moved INTO it. Protect all of
 -- this owner's rows, not just their current membership. Parent FK locks fence
 -- inserts; NOWAIT avoids deadlocks with the unchanged legacy writers.
 BEGIN
  PERFORM x.user_id FROM public.user_profiles x WHERE x.user_id=p_user_id FOR SHARE NOWAIT;
  IF NOT FOUND THEN RAISE EXCEPTION 'clinical_day_close_profile_unavailable' USING ERRCODE='55000'; END IF;
  PERFORM x.user_id FROM public.user_progress x WHERE x.user_id=p_user_id FOR UPDATE NOWAIT;
  PERFORM x.id FROM public.daily_snapshots x WHERE x.user_id=p_user_id ORDER BY x.id FOR UPDATE NOWAIT;
  PERFORM x.id FROM public.meal_logs x WHERE x.user_id=p_user_id OR x.snapshot_id IN
   (SELECT d.id FROM public.daily_snapshots d WHERE d.user_id=p_user_id) ORDER BY x.id FOR SHARE NOWAIT;
  PERFORM x.id FROM public.workout_logs x WHERE x.user_id=p_user_id OR x.snapshot_id IN
   (SELECT d.id FROM public.daily_snapshots d WHERE d.user_id=p_user_id) ORDER BY x.id FOR SHARE NOWAIT;
  PERFORM x.id FROM public.messages x WHERE x.user_id=p_user_id ORDER BY x.id FOR SHARE NOWAIT;
  PERFORM x.id FROM public.product_events x WHERE x.user_id=p_user_id ORDER BY x.id FOR SHARE NOWAIT;
  LOCK TABLE public.global_config IN SHARE MODE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'clinical_day_close_busy' USING ERRCODE='55P03';
 END;
 -- The historical gap helper joins through snapshot_id. Inconsistent owner
 -- associations are refused, never read into another patient's context.
 IF EXISTS(SELECT 1 FROM public.meal_logs x JOIN public.daily_snapshots d ON d.id=x.snapshot_id
   WHERE (x.user_id=p_user_id OR d.user_id=p_user_id) AND x.user_id<>d.user_id)
  OR EXISTS(SELECT 1 FROM public.workout_logs x JOIN public.daily_snapshots d ON d.id=x.snapshot_id
   WHERE (x.user_id=p_user_id OR d.user_id=p_user_id) AND x.user_id<>d.user_id) THEN
  RAISE EXCEPTION 'clinical_day_close_association_changed' USING ERRCODE='40001'; END IF;
 observed:=coalesce(p_observed_at,clock_timestamp());
 IF NOT isfinite(observed) OR extract(year FROM observed AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999 THEN
  RAISE EXCEPTION 'invalid_clinical_day_close_clock' USING ERRCODE='22023'; END IF;
 c:=private.capture_mobile_current_clinical_state_at(p_user_id,'profile',NULL,NULL,observed);
 today:=(c->>'date')::date;
 latest:=today-CASE WHEN observed-(today::timestamp AT TIME ZONE u.timezone)>=interval '30 minutes' THEN 1 ELSE 2 END;
 late:=CASE WHEN p_close_date IS NOT NULL THEN p_close_date<today-1
  OR (p_close_date=today-1 AND extract(hour FROM observed AT TIME ZONE u.timezone)>4) END;
 SELECT private.mobile_clinical_canonical_row(to_jsonb(x),
  ARRAY['created_at','updated_at','bf_estimated_at','cycle_start_at','body_fat_measured_at','onboarding_completed_at','weight_measured_at'],
  ARRAY[]::text[]) INTO p FROM public.user_profiles x WHERE x.user_id=p_user_id;
 SELECT to_jsonb(x) INTO pr FROM public.user_progress x WHERE x.user_id=p_user_id;
 SELECT to_jsonb(x) INTO s FROM public.daily_snapshots x WHERE x.user_id=p_user_id AND x.date=p_close_date;
 SELECT greatest((pr->>'last_active_date')::date,max(x.date)) INTO frontier
  FROM public.daily_snapshots x WHERE x.user_id=p_user_id AND x.day_closed;
 first_open:=greatest(p_from,frontier+1);
 start_at:=p_close_date::timestamp AT TIME ZONE u.timezone;
 end_at:=(p_close_date+1)::timestamp AT TIME ZONE u.timezone;
 before_end:=coalesce(p_close_date,latest+1)::timestamp AT TIME ZONE u.timezone;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'user_id',x.user_id,'snapshot_id',x.snapshot_id,
  'meal_type',x.meal_type,'kcal',x.kcal,'protein_g',x.protein_g,'carbs_g',x.carbs_g,'fat_g',x.fat_g,
  'consumed_at',x.consumed_at) ORDER BY x.id),'[]'::jsonb) INTO meals FROM public.meal_logs x
  WHERE x.user_id=p_user_id AND x.consumed_at>=start_at AND x.consumed_at<end_at;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'user_id',x.user_id,'estimated_kcal',x.estimated_kcal,
  'performed_at',x.performed_at) ORDER BY x.id),'[]'::jsonb) INTO workouts FROM public.workout_logs x
  WHERE x.user_id=p_user_id AND x.performed_at>=start_at AND x.performed_at<end_at;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'created_at',x.created_at) ORDER BY x.id),'[]'::jsonb)
  INTO messages FROM public.messages x WHERE x.user_id=p_user_id AND x.direction='in' AND x.created_at>=start_at AND x.created_at<end_at;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'date',x.date) ORDER BY x.id),'[]'::jsonb) INTO pattern_snaps
  FROM public.daily_snapshots x WHERE x.user_id=p_user_id AND x.date BETWEEN today-14 AND today-1;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'snapshot_id',x.snapshot_id,'meal_type',x.meal_type) ORDER BY x.id),'[]'::jsonb)
  INTO pattern_meals FROM public.meal_logs x WHERE x.snapshot_id IN
   (SELECT d.id FROM public.daily_snapshots d WHERE d.user_id=p_user_id AND d.date BETWEEN today-14 AND today-1)
   AND x.meal_type IS NOT NULL;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'meal_type',x.meal_type) ORDER BY x.id),'[]'::jsonb) INTO registered
  FROM public.meal_logs x WHERE x.snapshot_id=(s->>'id')::uuid AND x.meal_type IS NOT NULL;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'occurred_at',x.occurred_at,
  'properties',jsonb_build_object('local_date',x.properties->'local_date','meal_type',x.properties->'meal_type')) ORDER BY x.id),'[]'::jsonb)
  INTO skips FROM public.product_events x WHERE x.user_id=p_user_id AND x.event='meal.user_skipped' AND
   (x.properties->>'local_date'=p_close_date::text OR (x.occurred_at>=start_at AND x.occurred_at<end_at
    AND (jsonb_typeof(x.properties->'local_date') IS DISTINCT FROM 'string' OR x.properties->>'local_date'=p_close_date::text)));
 SELECT coalesce(jsonb_agg(z ORDER BY z->>'kind',z->>'id'),'[]'::jsonb) INTO earlier FROM (
  SELECT jsonb_build_object('kind','meal','id',x.id::text,'at',x.consumed_at) z FROM public.meal_logs x
   WHERE x.user_id=p_user_id AND x.consumed_at>=(first_open::timestamp AT TIME ZONE u.timezone) AND x.consumed_at<before_end
  UNION ALL SELECT jsonb_build_object('kind','workout','id',x.id::text,'at',x.performed_at) FROM public.workout_logs x
   WHERE x.user_id=p_user_id AND x.performed_at>=(first_open::timestamp AT TIME ZONE u.timezone) AND x.performed_at<before_end
  UNION ALL SELECT jsonb_build_object('kind','message','id',x.id::text,'at',x.created_at) FROM public.messages x
   WHERE x.user_id=p_user_id AND x.direction='in' AND x.created_at>=(first_open::timestamp AT TIME ZONE u.timezone) AND x.created_at<before_end
 ) activity;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'date',x.date) ORDER BY x.id),'[]'::jsonb) INTO later
  FROM public.daily_snapshots x WHERE x.user_id=p_user_id AND x.day_closed AND x.date>p_close_date;
 IF p_close_date IS NULL THEN
  disposition:=CASE WHEN jsonb_array_length(earlier)>0 THEN 'pending_activity'
   WHEN latest<p_from OR pr IS NULL OR coalesce((pr->>'current_streak')::integer,0)<=0
    OR pr->>'last_active_date' IS NULL OR latest-(pr->>'last_active_date')::date<2 THEN 'unchanged' ELSE 'ready' END;
 ELSE
  disposition:=CASE WHEN p_close_date>latest THEN 'not_closable_yet' WHEN coalesce((s->>'day_closed')::boolean,false) THEN 'already_closed'
   WHEN p_close_date<=frontier OR jsonb_array_length(later)>0 THEN 'behind_frontier'
   WHEN jsonb_array_length(earlier)>0 THEN 'earlier_date_changed'
   WHEN jsonb_array_length(meals)+jsonb_array_length(workouts)+jsonb_array_length(messages)=0 THEN 'inactive' ELSE 'ready' END;
 END IF;
 pa:=CASE WHEN c->>'signup_generation' IS NOT NULL AND c->>'epoch' IS NOT NULL THEN
  private.mobile_clinical_protocol_authority(p_user_id,(c->>'signup_generation')::uuid,(c->>'epoch')::uuid,NULL,observed) ELSE '{}'::jsonb END;
 historical_target:=CASE WHEN p_close_date IS NOT NULL AND c->>'signup_generation' IS NOT NULL AND c->>'epoch' IS NOT NULL THEN
  private.mobile_clinical_target_origin(p_user_id,(c->>'signup_generation')::uuid,(c->>'epoch')::uuid,p_close_date,
   least(observed,end_at-interval '1 microsecond')) END;
 request:=jsonb_build_object('kind',CASE WHEN p_close_date IS NULL THEN 'reset' ELSE 'close' END,
  'from',p_from,'date',p_close_date,'timezone',u.timezone);
 facts:=jsonb_build_object('owner',jsonb_build_object('id',u.id,'status',u.status,'wpp',u.wpp,'timezone',u.timezone,'locale',u.locale),
  'current',c,'profile',p,'progress',pr,'snapshot',s,'frontier',frontier,'later_closed',later,
  'calendar',jsonb_build_object('today',today,'latest_closable_date',latest,'date',p_close_date,'late',late,
    'day_start',start_at,'day_end',end_at,'pattern_from',today-14,'pattern_to',today-1,
    'current_day_end',to_char(((today+1)::timestamp AT TIME ZONE u.timezone) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')),
  'day_meals',meals,'day_workouts',workouts,'inbound_messages',messages,'pattern_snapshots',pattern_snaps,
  'pattern_meals',pattern_meals,'registered_meals',registered,'skip_events',skips,'earlier_activity',earlier,
  'target_authority',jsonb_build_object('phase_origin',c->'phase_origin','body_fat_origin',pa->'body_fat_origin',
   'signup_body_fat_origin',pa->'signup_body_fat_origin','body_fat_candidate',NULL,'applied_target',historical_target),'disposition',disposition);
 IF octet_length(facts::text)>2097152 THEN RAISE EXCEPTION 'clinical_day_close_context_too_large' USING ERRCODE='54000'; END IF;
 stable:=facts #- '{current,observed_at}' #- '{current,context_hash}' #- '{current,safety,observed_at}';
 RETURN jsonb_build_object('version',1,'user_id',p_user_id,'request',request,'facts',facts,
  'observed_at',to_char(observed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  'context_hash',encode(extensions.digest(jsonb_build_object('version',1,'request',request,'facts',stable)::text,'sha256'),'hex'));
END $function$;

CREATE OR REPLACE FUNCTION private.capture_mobile_current_clinical_state_at(p_user_id uuid, p_mode text, p_body jsonb, p_expected jsonb, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE p public.user_profiles%ROWTYPE;u public.users%ROWTYPE;present boolean;epoch uuid;
 body jsonb;expected_token jsonb;token jsonb;health jsonb;safety jsonb;config jsonb;origin jsonb;anchor jsonb;
 observed timestamptz;day date;zone text;receipt_count bigint;generation uuid;first_completion boolean;
 missing text[]:='{}';birth date;height numeric;weight numeric;fat numeric;wire jsonb;profile_hash text;generation_authority jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_mode IS NULL OR p_mode NOT IN('signup','profile')
  OR (p_mode='profile' AND p_body IS NOT NULL AND p_body<>'null'::jsonb)
  OR (p_expected IS NOT NULL AND (jsonb_typeof(p_expected)<>'object' OR p_expected-ARRAY['epoch','generation_token']<>'{}'::jsonb)) THEN
  RAISE EXCEPTION 'invalid_mobile_current_clinical_input' USING ERRCODE='22023';
 END IF;
 PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
 BEGIN
  SELECT * INTO p FROM public.user_profiles WHERE user_id=p_user_id FOR SHARE NOWAIT;
  present:=FOUND;
 EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'mobile_clinical_busy' USING ERRCODE='55P03'; END;
 SELECT * INTO STRICT u FROM public.users WHERE id=p_user_id;
 SELECT e.epoch INTO epoch FROM private.workout_strength_authority_epochs e WHERE e.user_id=p_user_id;
 SELECT count(*) INTO receipt_count FROM private.signup_body_photo_receipts WHERE user_id=p_user_id;
 IF receipt_count>9007199254740991 THEN RAISE EXCEPTION 'mobile_current_clinical_token_overflow' USING ERRCODE='22003'; END IF;
 token:=CASE WHEN present THEN jsonb_build_object('onboarding_completed',p.onboarding_completed,
  'onboarding_completed_at',CASE WHEN p.onboarding_completed_at IS NOT NULL THEN
   to_char(p.onboarding_completed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"') END,'receipt_count',receipt_count) END;
 IF p_expected ? 'epoch' THEN
  IF p_expected->'epoch'<>'null'::jsonb AND (jsonb_typeof(p_expected->'epoch')<>'string'
   OR p_expected->>'epoch' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
   RAISE EXCEPTION 'invalid_mobile_current_clinical_input' USING ERRCODE='22023'; END IF;
  IF (p_expected->>'epoch')::uuid IS DISTINCT FROM epoch THEN
   RAISE EXCEPTION 'mobile_current_clinical_changed' USING ERRCODE='40001'; END IF;
 END IF;
 IF p_expected ? 'generation_token' THEN
  expected_token:=p_expected->'generation_token';
  IF jsonb_typeof(expected_token) IS DISTINCT FROM 'object'
   OR NOT(expected_token ?& ARRAY['onboarding_completed','onboarding_completed_at','receipt_count'])
   OR expected_token-ARRAY['onboarding_completed','onboarding_completed_at','receipt_count']<>'{}'::jsonb
   OR jsonb_typeof(expected_token->'onboarding_completed') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(expected_token->'onboarding_completed_at') NOT IN('string','null')
   OR jsonb_typeof(expected_token->'receipt_count') IS DISTINCT FROM 'number'
   OR (expected_token->>'receipt_count')::numeric<>trunc((expected_token->>'receipt_count')::numeric)
   OR (expected_token->>'receipt_count')::numeric NOT BETWEEN 0 AND 9007199254740991 THEN
   RAISE EXCEPTION 'invalid_mobile_current_clinical_input' USING ERRCODE='22023'; END IF;
  IF NOT present OR (expected_token->>'onboarding_completed')::boolean IS DISTINCT FROM p.onboarding_completed
   OR (expected_token->>'onboarding_completed_at')::timestamptz IS DISTINCT FROM p.onboarding_completed_at
   OR (expected_token->>'receipt_count')::bigint IS DISTINCT FROM receipt_count THEN
   RAISE EXCEPTION 'mobile_current_clinical_changed' USING ERRCODE='40001'; END IF;
 END IF;
 LOCK TABLE public.global_config IN SHARE MODE;
 observed:=coalesce(p_observed_at,clock_timestamp());
 zone:=CASE WHEN p_mode='signup' THEN p_body->>'timezone' ELSE u.timezone END;
 IF NOT isfinite(observed) OR extract(year FROM observed AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
  OR NOT private.timezone_name_exists(zone) THEN
  RAISE EXCEPTION 'invalid_mobile_current_clinical_input' USING ERRCODE='22023'; END IF;
 day:=(observed AT TIME ZONE zone)::date;
 IF p_mode='signup' THEN
  IF jsonb_typeof(p_body) IS DISTINCT FROM 'object'
   OR NOT(p_body ?& ARRAY['locale','timezone','sex','birth_date','height_cm','weight_kg','body_fat_percent','training_frequency'])
   OR p_body-ARRAY['locale','timezone','sex','birth_date','height_cm','weight_kg','body_fat_percent','training_frequency']<>'{}'::jsonb
   OR jsonb_typeof(p_body->'birth_date') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_body->'locale') IS DISTINCT FROM 'string' OR p_body->>'locale' NOT IN('pt-BR','en-US')
   OR jsonb_typeof(p_body->'sex') IS DISTINCT FROM 'string' OR p_body->>'sex' NOT IN('masculino','feminino')
   OR jsonb_typeof(p_body->'height_cm') IS DISTINCT FROM 'number'
   OR jsonb_typeof(p_body->'weight_kg') IS DISTINCT FROM 'number'
   OR jsonb_typeof(p_body->'body_fat_percent') NOT IN('number','null')
   OR jsonb_typeof(p_body->'training_frequency') IS DISTINCT FROM 'number'
   OR (p_body->>'training_frequency')::numeric NOT BETWEEN 0 AND 7
   OR (p_body->>'training_frequency')::numeric<>trunc((p_body->>'training_frequency')::numeric) THEN
   RAISE EXCEPTION 'invalid_mobile_current_clinical_input' USING ERRCODE='22023'; END IF;
  body:=p_body||jsonb_build_object('height_cm',round((p_body->>'height_cm')::numeric,2),
   'weight_kg',round((p_body->>'weight_kg')::numeric,2),'body_fat_percent',round((p_body->>'body_fat_percent')::numeric,2));
  safety:=private.mobile_signup_clinical_safety_at(p_user_id,body,observed);
 ELSE
  -- Unsupported/missing legacy fields become explicit unknowns in this
  -- observation, never substitutions or writes to the persisted profile.
  birth:=p.birth_date;height:=p.height_cm;weight:=p.weight_kg;fat:=p.body_fat_percent;
  IF birth IS NULL OR NOT isfinite(birth) OR extract(year FROM birth) NOT BETWEEN 1 AND 9999 OR birth>day THEN
   missing:=array_append(missing,'birth_date');birth:=NULL; END IF;
  IF height IS NULL OR height NOT BETWEEN 100 AND 250 THEN missing:=array_append(missing,'height_cm');height:=NULL; END IF;
  IF weight IS NULL OR weight NOT BETWEEN 30 AND 300 THEN missing:=array_append(missing,'weight_kg');weight:=NULL; END IF;
  IF fat IS NOT NULL AND fat NOT BETWEEN 3 AND 60 THEN missing:=array_append(missing,'body_fat_percent');fat:=NULL; END IF;
  body:=jsonb_build_object('locale',u.locale,'timezone',zone,'sex',p.sex,'birth_date',birth,
   'height_cm',height,'weight_kg',weight,'body_fat_percent',fat,'training_frequency',p.training_frequency);
  IF cardinality(missing)=0 THEN safety:=private.mobile_signup_clinical_safety_at(p_user_id,body,observed); END IF;
 END IF;
 health:=private.mobile_health_state_wire(p_user_id);
 first_completion:=p.onboarding_completed_at IS NULL;
 IF present AND p.onboarding_completed THEN
  -- An observation only consumes an already admitted source. Never mint an
  -- epoch/admission or replace the unknown historical completion marker here.
  anchor:=private.mobile_reevaluation_context_at(p_user_id,observed);
  generation:=(anchor->>'signup_generation')::uuid;generation_authority:=anchor->'authority';
  IF generation_authority->>'kind'='legacy_transition' THEN first_completion:=false; END IF;
  IF p.onboarding_completed_at IS NOT NULL OR generation_authority->>'kind'='legacy_transition' THEN
   IF p.current_protocol IS NOT NULL THEN origin:=jsonb_build_object('kind','assigned','phase',p.current_protocol);
   ELSE
    origin:=private.mobile_clinical_signup_no_plan_origin(p_user_id,generation,epoch);
    origin:=coalesce(origin,jsonb_build_object('kind','legacy_unassigned'));
   END IF;
  ELSE origin:=jsonb_build_object('kind','not_completed'); END IF;
 ELSE origin:=jsonb_build_object('kind','not_completed'); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',c.key,'value',c.value,
  'updated_at',to_char(c.updated_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')) ORDER BY c.key),'[]'::jsonb)
 INTO config FROM public.global_config c WHERE c.key LIKE 'calc.%';
 profile_hash:=encode(extensions.digest(jsonb_build_object('present',present,'onboarding_completed',p.onboarding_completed,
  'onboarding_completed_at',p.onboarding_completed_at,'protocol',p.current_protocol,'deficit',p.deficit_level,
  'birth_date',p.birth_date,'height_cm',p.height_cm,'weight_kg',p.weight_kg,'body_fat_percent',p.body_fat_percent,
  'activity_level',p.activity_level,'hunger_level',p.hunger_level,
  'sex',p.sex,'training_frequency',p.training_frequency,'updated_at',p.updated_at)::text,'sha256'),'hex');
 wire:=jsonb_build_object('version',1,'user_id',p_user_id,'mode',p_mode,'profile_present',present,
  'epoch',epoch,'signup_generation',generation,'generation_token',token,'first_completion',first_completion,
  'observed_at',to_char(observed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),'date',day::text,
  'timezone',zone,'body',body,'assessment',CASE WHEN cardinality(missing)=0 THEN 'complete' ELSE 'incomplete' END,
  'missing',to_jsonb(missing),'health_state',health,'safety',safety,'phase_origin',origin,
  'calculation_config',config,'profile_hash',profile_hash);
 wire:=wire||CASE WHEN generation_authority IS NOT NULL THEN jsonb_build_object('generation_authority',generation_authority) ELSE '{}'::jsonb END;
 RETURN wire||jsonb_build_object('context_hash',encode(extensions.digest(wire::text,'sha256'),'hex'));
END $function$;

CREATE OR REPLACE FUNCTION private.capture_mobile_registration_feedback_v2(p_owner uuid, p_registration uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE p public.pending_registrations%ROWTYPE;m public.meal_logs%ROWTYPE;w public.workout_logs%ROWTYPE;s public.daily_snapshots%ROWTYPE;
 a private.mobile_workout_proposal_admissions%ROWTYPE;candidate private.mobile_workout_proposal_admissions%ROWTYPE;
 authority private.workout_strength_authority_epochs%ROWTYPE;l private.workout_strength_lifecycles%ROWTYPE;o private.workout_strength_operations%ROWTYPE;
 clinical jsonb;logs jsonb:='[]';progress jsonb;proof jsonb;item jsonb;matched jsonb;used text[]:='{}';
 source_time timestamptz;source_day date;zone text;provider text;v_operation_key text;resolved jsonb;gap jsonb;
 log_snapshot uuid;admissions integer:=0;kind text;protected boolean;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'feedback_v2_requires_read_committed' USING ERRCODE='22023'; END IF;
 IF p_owner IS NULL OR p_registration IS NULL THEN RETURN NULL; END IF;
 -- The current clinical reader takes the owner lane then this config lock.
 -- Pre-acquire it fail-fast, so it cannot wait on a config writer behind us.
 LOCK TABLE public.global_config IN SHARE MODE NOWAIT;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text||':workouts',0));
 PERFORM 1 FROM public.users WHERE id=p_owner AND status='active' FOR NO KEY UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT * INTO p FROM public.pending_registrations WHERE id=p_registration AND user_id=p_owner FOR SHARE NOWAIT;
 IF NOT FOUND OR p.status<>'confirmed' THEN RETURN NULL; END IF;
 kind:=p.proposal->>'kind';provider:=p.proposal->>'source_provider_message_id';zone:=p.proposal->>'source_timezone';
 IF kind IS NULL OR kind NOT IN('meal','workout') OR provider IS NULL OR btrim(provider)='' OR length(provider)>512
  OR zone IS NULL OR NOT private.timezone_name_exists(zone) THEN RETURN NULL; END IF;
 BEGIN
  source_time:=(p.proposal->>'source_timestamp')::timestamptz;source_day:=(p.proposal->>'source_local_date')::date;
  IF source_time IS NULL OR NOT isfinite(source_time) OR source_day IS NULL OR NOT isfinite(source_day)
   OR (source_time AT TIME ZONE zone)::date<>source_day THEN RETURN NULL; END IF;
 EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN NULL; END;
 IF kind='meal' THEN
  IF p.proposal->>'registration_origin' IS DISTINCT FROM 'mobile_app' OR jsonb_typeof(p.proposal->'items') IS DISTINCT FROM 'array'
   OR jsonb_array_length(p.proposal->'items') NOT BETWEEN 1 AND 30 THEN RETURN NULL; END IF;
  FOR m IN SELECT * FROM public.meal_logs WHERE user_id=p_owner AND raw_provider_message_id=provider ORDER BY id FOR SHARE NOWAIT LOOP
   IF m.consumed_at IS DISTINCT FROM source_time OR m.meal_type::text IS DISTINCT FROM p.proposal->>'mealType'
    OR (log_snapshot IS NOT NULL AND m.snapshot_id IS DISTINCT FROM log_snapshot) THEN RETURN NULL; END IF;
   log_snapshot:=m.snapshot_id;logs:=logs||jsonb_build_array(to_jsonb(m));
   IF jsonb_array_length(logs)>30 THEN RETURN NULL; END IF;
  END LOOP;
  IF jsonb_array_length(logs)<>jsonb_array_length(p.proposal->'items') OR log_snapshot IS NULL THEN RETURN NULL; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p.proposal->'items') LOOP
   IF item->>'nutrition_source' IS NULL OR item->>'nutrition_source' NOT IN('taco','canonical_exact','canonical_fuzzy','canonical_composite','canonical_composite_partial','rule_based','user_correction','history','user_kcal','product_label','pending_approved','llm_estimate') THEN RETURN NULL; END IF;
   SELECT value INTO matched FROM jsonb_array_elements(logs) WHERE NOT(value->>'id'=ANY(used))
    AND value->>'food_name'=item->>'name' AND value->>'source'=item->>'nutrition_source'
    AND value->'quantity_g'=to_jsonb(round((item->>'quantity_g')::numeric,2))
    AND value->'kcal'=to_jsonb(round((item->>'kcal')::numeric,2))
    AND value->'protein_g'=to_jsonb(round((item->>'protein_g')::numeric,2))
    AND value->'carbs_g'=to_jsonb(round((item->>'carbs_g')::numeric,2))
    AND value->'fat_g'=to_jsonb(round((item->>'fat_g')::numeric,2)) ORDER BY value->>'id' LIMIT 1;
   IF matched IS NULL THEN RETURN NULL; END IF;used:=array_append(used,matched->>'id');
  END LOOP;
 ELSE
  protected:=p.workout_ui_admission_id IS NOT NULL OR public.mobile_workout_registration_pending_is_protected(p_owner,p_registration);
  IF protected THEN
   SELECT * INTO authority FROM private.workout_strength_authority_epochs WHERE user_id=p_owner FOR SHARE NOWAIT;
   FOR candidate IN SELECT * FROM private.mobile_workout_proposal_admissions WHERE user_id=p_owner AND pending_id=p_registration ORDER BY admission_id FOR SHARE NOWAIT LOOP
    a:=candidate;admissions:=admissions+1;
   END LOOP;
   IF admissions<>1 OR a.content_revision IS NULL OR authority.user_id IS NULL OR a.epoch IS DISTINCT FROM authority.epoch
    OR p.workout_ui_admission_id IS DISTINCT FROM a.admission_id OR a.confirmed_lifecycle_key IS NULL THEN RETURN NULL; END IF;
   IF (a.content_revision=0 AND (provider COLLATE "C") IS DISTINCT FROM (a.request_key COLLATE "C"))
    OR (a.content_revision>0 AND NOT EXISTS(SELECT 1 FROM private.mobile_workout_registration_edit_receipts WHERE user_id=p_owner
     AND admission_id=a.admission_id AND request_key=(provider COLLATE "C") AND result_revision=a.content_revision)) THEN RETURN NULL; END IF;
   SELECT * INTO l FROM private.workout_strength_lifecycles WHERE user_id=p_owner AND lifecycle_key=a.confirmed_lifecycle_key FOR SHARE NOWAIT;
   IF NOT FOUND OR l.closed_at IS NOT NULL OR authority.current_lifecycle_key IS DISTINCT FROM l.lifecycle_key THEN RETURN NULL; END IF;
   v_operation_key:='ui:'||a.admission_id::text||':r:'||a.content_revision::text;
   SELECT op.* INTO o FROM private.workout_strength_operations op WHERE op.user_id=p_owner AND op.lifecycle_key=l.lifecycle_key
    AND op.operation_kind='capture' AND op.operation_key=(v_operation_key COLLATE "C")
    AND op.original_operation_type=(p.proposal->>'workoutType' COLLATE "C") FOR SHARE NOWAIT;
   IF NOT FOUND OR o.live_workout_log_id IS NULL THEN RETURN NULL; END IF;
   resolved:=public.resolve_confirmed_workout_strength_capture(p_owner,l.lifecycle_key,v_operation_key,p.proposal->>'workoutType');
   gap:=jsonb_build_object('status','unavailable','reason','legacy_provenance_gap','confirmedWorkoutLogID',o.live_workout_log_id::text);
   IF (o.capture_outcome='fact' AND resolved->>'status' IS DISTINCT FROM 'reuse_existing')
    OR (o.capture_outcome='legacy_provenance_gap' AND resolved IS DISTINCT FROM gap)
    OR o.capture_outcome NOT IN('fact','legacy_provenance_gap') THEN RETURN NULL; END IF;
   SELECT * INTO w FROM public.workout_logs WHERE id=o.live_workout_log_id AND user_id=p_owner FOR SHARE NOWAIT;
   IF NOT FOUND THEN RETURN NULL; END IF;
   proof:=jsonb_build_object('kind','ui-v1','epoch',authority.epoch,'admission_id',a.admission_id,'content_revision',a.content_revision,
    'lifecycle_key',l.lifecycle_key,'operation_key',v_operation_key,'workout_id',w.id,'resolver',resolved);
  ELSE
   -- Direct-key legacy capture is admitted only when it is uniquely proven.
   SELECT count(*) INTO admissions FROM public.workout_logs WHERE user_id=p_owner AND raw_provider_message_id=provider;
   IF admissions<>1 THEN RETURN NULL; END IF;
   SELECT * INTO w FROM public.workout_logs WHERE user_id=p_owner AND raw_provider_message_id=provider FOR SHARE NOWAIT;
   proof:=jsonb_build_object('kind','direct-key','operation_key',provider,'workout_id',w.id);
  END IF;
  IF w.workout_type IS DISTINCT FROM p.proposal->>'workoutType' OR w.performed_at IS DISTINCT FROM source_time OR w.snapshot_id IS NULL THEN RETURN NULL; END IF;
  log_snapshot:=w.snapshot_id;logs:=jsonb_build_array(to_jsonb(w));
 END IF;
 SELECT * INTO s FROM public.daily_snapshots WHERE id=log_snapshot AND user_id=p_owner FOR SHARE NOWAIT;
 IF NOT FOUND OR s.date IS DISTINCT FROM source_day THEN RETURN NULL; END IF;
 SELECT to_jsonb(x) INTO progress FROM public.user_progress x WHERE user_id=p_owner FOR SHARE NOWAIT;
 clinical:=private.capture_mobile_current_clinical_state_at(p_owner,'profile',NULL,NULL,NULL);
 RETURN jsonb_build_object('version',1,'user_id',p_owner,'registration_id',p_registration,
  'confirmed',jsonb_build_object('id',p.id,'user_id',p.user_id,'status',p.status,'proposal',p.proposal)||CASE WHEN kind='workout' AND protected THEN jsonb_build_object('workout_protocol','ui-v1','confirmedWorkoutId',w.id) ELSE '{}'::jsonb END,
  'logs',logs,'workout_proof',proof,'snapshot',to_jsonb(s),'progress',progress,'clinical',clinical);
END $function$;

CREATE OR REPLACE FUNCTION private.capture_strength_week_source_at(p_user_id uuid, p_expected_generation uuid, p_source_kind text, p_fact text, p_planned_days smallint, p_source_entity_id uuid, p_source_valid_until timestamp with time zone, p_operation_namespace text, p_operation_key text, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE s private.strength_week_scopes; v private.strength_week_source_versions;
  zone text; local_monday date; matches_source boolean;
BEGIN
  IF p_expected_generation IS NULL OR p_source_kind IS NULL OR p_fact IS NULL
    OR p_source_kind NOT IN ('accepted_plan','informed_frequency') OR p_fact NOT IN ('value','absent')
    OR p_operation_namespace IS NULL OR p_operation_key IS NULL
    OR p_operation_namespace COLLATE "C" !~ '^[a-z][a-z0-9_.:-]{0,63}$'
    OR p_operation_key COLLATE "C" !~ '^[A-Za-z0-9._:-]{8,128}$'
    OR p_observed_at IS NULL OR NOT pg_catalog.isfinite(p_observed_at)
    OR pg_catalog.date_part('year',p_observed_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
    OR (p_source_valid_until IS NOT NULL AND
      (NOT pg_catalog.isfinite(p_source_valid_until)
       OR pg_catalog.date_part('year',p_source_valid_until AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999))
  THEN RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023'; END IF;
  IF (p_fact='absent' AND (p_planned_days IS NOT NULL OR p_source_entity_id IS NOT NULL OR p_source_valid_until IS NOT NULL))
    OR (p_fact='value' AND (p_planned_days IS NULL
      OR (p_source_kind='accepted_plan' AND (p_planned_days NOT BETWEEN 1 AND 7 OR p_source_entity_id IS NULL))
      OR (p_source_kind='informed_frequency' AND
        (p_planned_days NOT BETWEEN 0 AND 7 OR p_source_entity_id IS NOT NULL OR p_source_valid_until IS NOT NULL))))
  THEN RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023'; END IF;
  zone:=private.strength_week_lock_owner(p_user_id);
  SELECT a.* INTO s FROM private.strength_week_scopes AS a
    WHERE a.user_id=p_user_id AND a.closed_at IS NULL FOR UPDATE;
  IF NOT FOUND OR s.generation IS DISTINCT FROM p_expected_generation THEN
    RAISE EXCEPTION 'strength_week_generation_changed' USING ERRCODE='40001';
  END IF;
  SELECT a.* INTO v FROM private.strength_week_source_versions AS a
    WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.source_kind=p_source_kind
      AND a.operation_namespace=p_operation_namespace AND a.operation_key=p_operation_key;
  IF FOUND THEN
    IF v.fact IS DISTINCT FROM p_fact OR v.planned_days IS DISTINCT FROM p_planned_days
      OR v.source_entity_id IS DISTINCT FROM p_source_entity_id
      OR v.source_valid_until IS DISTINCT FROM p_source_valid_until
    THEN RAISE EXCEPTION 'strength_week_operation_conflict' USING ERRCODE='40001'; END IF;
    RETURN private.strength_week_source_wire(v);
  END IF;
  IF p_observed_at < s.opened_at OR NOT private.timezone_name_exists(zone)
  THEN RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023'; END IF;
  IF p_source_kind='accepted_plan' THEN
    IF p_fact='value' THEN
      SELECT EXISTS(SELECT 1 FROM public.training_plans AS p
        WHERE p.id=p_source_entity_id AND p.user_id=p_user_id AND p.active
          AND p.days_per_week=p_planned_days AND p.valid_until IS NOT DISTINCT FROM p_source_valid_until)
      INTO matches_source;
    ELSE
      SELECT NOT EXISTS(SELECT 1 FROM public.training_plans AS p
        WHERE p.user_id=p_user_id AND p.active) INTO matches_source;
    END IF;
  ELSE
    SELECT EXISTS(SELECT 1 FROM public.user_profiles AS p
      WHERE p.user_id=p_user_id AND p.training_frequency IS NOT DISTINCT FROM p_planned_days)
    INTO matches_source;
  END IF;
  IF NOT matches_source THEN
    RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023';
  END IF;
  local_monday:=pg_catalog.date_trunc('week',p_observed_at AT TIME ZONE zone)::date+7;
  IF local_monday NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-31' THEN
    RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023';
  END IF;
  INSERT INTO private.strength_week_source_versions(user_id,generation,source_kind,fact,planned_days,
    source_entity_id,source_valid_until,operation_namespace,operation_key,
    observed_at,observed_timezone,effective_week_start)
  VALUES(p_user_id,p_expected_generation,p_source_kind,p_fact,p_planned_days,
    p_source_entity_id,p_source_valid_until,p_operation_namespace,p_operation_key,
    p_observed_at,zone,local_monday) RETURNING * INTO v;
  RETURN private.strength_week_source_wire(v);
END;
$function$;

CREATE OR REPLACE FUNCTION private.conversation_intake_context(u uuid, i uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE c private.conversation_intake_ids%ROWTYPE;r private.conversation_intake_inputs%ROWTYPE;m public.media_assets%ROWTYPE;
 tz text;at timestamptz:=clock_timestamp();media jsonb:=NULL;context jsonb;
BEGIN
 SELECT * INTO STRICT c FROM private.conversation_intake_ids WHERE user_id=u AND intake_id=i;
 SELECT * INTO STRICT r FROM private.conversation_intake_inputs WHERE user_id=u AND intake_id=i;
 SELECT timezone INTO tz FROM public.users WHERE id=u AND status='active';
 IF tz IS DISTINCT FROM r.admitted_time_zone OR r.admitted_local_date IS NULL OR NOT private.timezone_name_exists(tz) THEN RETURN '{"action":"day_changed"}';END IF;
 IF (at AT TIME ZONE tz)::date IS DISTINCT FROM r.admitted_local_date OR c.admitted_at>at THEN RETURN '{"action":"day_changed"}';END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(u::text||':'||r.admitted_local_date::text,0)) THEN RAISE EXCEPTION 'intake_day_busy' USING ERRCODE='55P03';END IF;
 PERFORM 1 FROM public.daily_snapshots WHERE user_id=u AND date=r.admitted_local_date AND day_closed FOR SHARE NOWAIT;
 IF FOUND THEN RETURN '{"action":"day_closed"}';END IF;
 IF r.source_input#>>'{source,channel}'='media' THEN
  SELECT * INTO m FROM private.read_conversation_media_record_v2(u,(r.source_input#>>'{source,media_asset_id}')::uuid,
   private.conversation_private_media_catalog_version_v2(u,i,(r.source_input#>>'{source,media_asset_id}')::uuid));
  IF NOT FOUND OR m.status<>'processed' OR m.kind NOT IN('meal_photo','audio_note','gym_photo','conversation_photo') OR m.deleted_at IS NOT NULL
  OR m.processed_at IS NULL OR NOT isfinite(m.processed_at) OR m.updated_at IS NULL OR NOT isfinite(m.updated_at)
  OR m.processed_at>at OR m.updated_at>at OR jsonb_typeof(m.processing_result) IS DISTINCT FROM 'object' OR octet_length(m.processing_result::text)>1048576 THEN RETURN '{"action":"media_unavailable"}';END IF;
  media:=jsonb_build_object('asset_id',m.id,'owner_id',m.user_id,'kind',m.kind,'status',m.status,'processed_at',private.conversation_intake_clock(m.processed_at),'updated_at',private.conversation_intake_clock(m.updated_at),'context_text',m.context_text,'processing_result',m.processing_result);
  IF private.conversation_private_media_catalog_version_v2(u,i,m.id)=2 THEN media:=media||jsonb_build_object('catalog_version',2);END IF;
 END IF;
 context:=jsonb_build_object('schema','conversation.intake-source.v1','owner_id',u,'intake_id',i,'input_hash',c.input_hash,'epoch',c.epoch,
 'source_input',r.source_input,'admitted_at',private.conversation_intake_clock(c.admitted_at),'captured_at',private.conversation_intake_clock(at),
 'time_zone',tz,'local_date',r.admitted_local_date::text,'media',media);
 IF octet_length(context::text)>2097152 THEN RETURN '{"action":"media_unavailable"}';END IF;
 RETURN context;
END $function$;

CREATE OR REPLACE FUNCTION private.freeze_mobile_strength_week_target_at(p_user_id uuid, p_expected_generation uuid, p_expected_timezone text, p_expected_week_start date, p_source_proof jsonb, p_proposal jsonb, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE s private.strength_week_scopes; zone text; monday date; context_result jsonb; context jsonb;
  t private.strength_week_targets; p private.strength_week_source_versions;
  f private.strength_week_source_versions; new_id uuid; final_wire jsonb; proof jsonb;
  proposal jsonb; plan_ref uuid; frequency_ref uuid;
BEGIN
  IF p_expected_generation IS NULL OR p_expected_timezone IS NULL
    OR pg_catalog.length(pg_catalog.btrim(p_expected_timezone))=0
    OR p_expected_week_start IS NULL OR NOT pg_catalog.isfinite(p_expected_week_start)
    OR p_expected_week_start NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-31'
    OR pg_catalog.date_part('isodow',p_expected_week_start::timestamp)<>1
    OR p_observed_at IS NULL OR NOT pg_catalog.isfinite(p_observed_at)
    OR pg_catalog.date_part('year',p_observed_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
    OR NOT private.strength_week_freeze_shape(p_source_proof,p_proposal)
  THEN RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE='22023'; END IF;
  zone:=private.strength_week_lock_owner(p_user_id);
  SELECT a.* INTO s FROM private.strength_week_scopes AS a
    WHERE a.user_id=p_user_id AND a.closed_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    IF EXISTS(SELECT 1 FROM private.strength_week_scopes AS a
      WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.closed_at IS NOT NULL)
    THEN RETURN pg_catalog.jsonb_build_object('status','conflict','reason','generation_changed'); END IF;
    RETURN pg_catalog.jsonb_build_object('status','unavailable','reason','missing_scope');
  END IF;
  IF s.generation<>p_expected_generation THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','reason','generation_changed');
  END IF;
  IF NOT private.timezone_name_exists(zone) THEN
    RETURN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported');
  END IF;
  monday:=pg_catalog.date_trunc('week',p_observed_at AT TIME ZONE zone)::date;
  IF monday NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-31' THEN
    RETURN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported');
  END IF;
  IF zone<>p_expected_timezone THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','reason','timezone_changed');
  END IF;
  IF monday<>p_expected_week_start THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','reason','week_changed');
  END IF;
  -- Existing durable fact wins before proof/proposal SEMANTICS or later sources.
  SELECT a.* INTO t FROM private.strength_week_targets AS a
    WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.week_start=monday;
  IF FOUND THEN
    SELECT a.* INTO p FROM private.strength_week_source_versions AS a
      WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.source_version_id=t.plan_source_version_id;
    SELECT a.* INTO f FROM private.strength_week_source_versions AS a
      WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.source_version_id=t.frequency_source_version_id;
    RETURN pg_catalog.jsonb_build_object('status','reused','target',private.strength_week_target_wire(t,p,f));
  END IF;
  context_result:=private.strength_week_context_snapshot(p_user_id,p_observed_at);
  IF context_result->>'status'='unavailable' THEN RETURN context_result; END IF;
  context:=context_result->'context';
  IF context->>'kind' IS DISTINCT FROM 'source_facts' THEN
    RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE='XX001';
  END IF;
  proof:=context->'source_proof';
  IF proof IS DISTINCT FROM p_source_proof THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','reason','source_proof_changed');
  END IF;
  plan_ref:=(proof#>>'{plan,source_version_id}')::uuid;
  frequency_ref:=(proof#>>'{frequency,source_version_id}')::uuid;
  IF context#>>'{plan,receipt,fact}'='value' AND
    (context#>>'{plan,receipt,source_valid_until}' IS NULL OR
     (context#>>'{plan,receipt,source_valid_until}')::timestamptz>=(context->>'week_start_at')::timestamptz) THEN
    proposal:=pg_catalog.jsonb_build_object('source','accepted_plan',
      'planned_days',context#>'{plan,receipt,planned_days}','source_key',plan_ref);
  ELSIF context#>>'{frequency,receipt,fact}'='value' THEN
    proposal:=pg_catalog.jsonb_build_object('source','informed_frequency',
      'planned_days',context#>'{frequency,receipt,planned_days}','source_key',frequency_ref);
  ELSE
    proposal:=pg_catalog.jsonb_build_object('source','absent','planned_days',NULL,'source_key',NULL);
  END IF;
  IF proposal IS DISTINCT FROM p_proposal THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','reason','proposal_mismatch');
  END IF;
  INSERT INTO private.strength_week_targets(user_id,generation,week_start,timezone_at_freeze,
    planned_days,source,plan_source_version_id,frequency_source_version_id,frozen_at)
  VALUES(p_user_id,p_expected_generation,monday,zone,(proposal->>'planned_days')::smallint,
    proposal->>'source',plan_ref,frequency_ref,p_observed_at)
  ON CONFLICT (user_id,generation,week_start) DO NOTHING RETURNING target_id INTO new_id;
  -- Fresh READ COMMITTED statement: read the stored winner, never echo proposal.
  SELECT private.strength_week_target_wire(a,pv,fv) INTO final_wire
    FROM private.strength_week_targets AS a
    LEFT JOIN private.strength_week_source_versions AS pv
      ON pv.user_id=a.user_id AND pv.generation=a.generation AND pv.source_version_id=a.plan_source_version_id
    LEFT JOIN private.strength_week_source_versions AS fv
      ON fv.user_id=a.user_id AND fv.generation=a.generation AND fv.source_version_id=a.frequency_source_version_id
    WHERE a.user_id=p_user_id AND a.generation=p_expected_generation AND a.week_start=monday;
  IF final_wire IS NULL THEN
    RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE='XX001';
  END IF;
  RETURN pg_catalog.jsonb_build_object('status',CASE WHEN new_id IS NULL THEN 'reused' ELSE 'frozen' END,
    'target',final_wire);
END;
$function$;

CREATE OR REPLACE FUNCTION private.journey_social_timezone(p_user_id uuid, p_auth_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE v_timezone text;
BEGIN
 PERFORM private.assert_trusted_backend();
 SELECT coalesce(nullif(u.timezone,''),'America/Sao_Paulo') INTO v_timezone
 FROM public.users u JOIN auth.users a ON a.id=u.auth_user_id
 WHERE u.id=p_user_id AND u.auth_user_id=p_auth_user_id AND u.status='active'
 AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=statement_timestamp());
 IF NOT FOUND OR p_user_id IS NULL OR p_auth_user_id IS NULL THEN
  RAISE EXCEPTION 'Journey original identity unavailable' USING ERRCODE='42501';
 END IF;
 IF EXISTS(SELECT 1 FROM private.journey_social_profiles p WHERE p.user_id=p_user_id AND p.auth_user_id<>p_auth_user_id) THEN
  RAISE EXCEPTION 'Journey original identity changed' USING ERRCODE='42501';
 END IF;
 IF NOT private.timezone_name_exists(v_timezone) THEN
  RAISE EXCEPTION 'Official timezone unavailable' USING ERRCODE='22023';
 END IF;
 RETURN v_timezone;
END $function$;

CREATE OR REPLACE FUNCTION private.mobile_clinical_calendar_base_at(p_user_id uuid, p_generation uuid, p_epoch uuid, p_signup_at timestamp with time zone, p_signup_zone text, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r private.mobile_clinical_full_receipts%ROWTYPE; c private.mobile_reevaluation_cycles%ROWTYPE;
 base_day date:=(p_signup_at AT TIME ZONE p_signup_zone)::date; zone text:=p_signup_zone;
 last_id uuid; last_at timestamptz:=p_signup_at; known_cycles integer:=0;
 initial private.mobile_clinical_legacy_admissions%ROWTYPE; legacy boolean;
BEGIN
 SELECT * INTO initial FROM private.mobile_clinical_legacy_admissions
  WHERE user_id=p_user_id AND generation=p_generation AND epoch=p_epoch;
 legacy:=FOUND;
 IF legacy AND (initial.admitted_at IS DISTINCT FROM p_signup_at
  OR initial.timezone_at_admission IS DISTINCT FROM p_signup_zone) THEN
  RAISE EXCEPTION 'mobile_reevaluation_completion_unproven' USING ERRCODE='XX001'; END IF;
 FOR r IN SELECT x.* FROM private.mobile_clinical_full_receipts x
  WHERE x.user_id=p_user_id AND x.signup_generation=p_generation AND x.signup_epoch=p_epoch
   AND x.kind<>'ROUTINE_REVIEW' ORDER BY x.review_no LOOP
  IF (r.kind='TRANSITION_FULL' AND (NOT legacy OR known_cycles<>0 OR last_id IS NOT NULL))
   OR (legacy AND known_cycles=0 AND r.kind<>'TRANSITION_FULL') THEN
   RAISE EXCEPTION 'mobile_reevaluation_completion_unproven' USING ERRCODE='XX001'; END IF;
  SELECT * INTO c FROM private.mobile_reevaluation_cycles WHERE user_id=p_user_id AND cycle_id=r.cycle_id;
  IF c.cycle_id IS NULL OR c.signup_generation<>p_generation OR c.signup_epoch<>p_epoch
   OR c.kind<>r.kind OR c.status<>'completed' OR c.completed_at<>r.completed_at
   OR c.revision<>r.final_cycle_revision OR c.base_date<>r.base_before
   OR c.due_date<>(r.base_before+(CASE WHEN r.kind='TRANSITION_FULL' THEN 0 ELSE 14 END))
   OR c.timezone_at_open<>zone OR r.previous_full_id IS DISTINCT FROM last_id OR r.base_before<>base_day
   OR r.completed_at<last_at OR r.completed_at>p_observed_at
   OR NOT private.timezone_name_exists(r.timezone_at_completion)
   OR r.base_after IS DISTINCT FROM (r.completed_at AT TIME ZONE r.timezone_at_completion)::date
   OR (r.kind='REGULAR' AND r.base_after<base_day+14) THEN
   RAISE EXCEPTION 'mobile_reevaluation_completion_unproven' USING ERRCODE='XX001';
  END IF;
  base_day:=r.base_after;zone:=r.timezone_at_completion;last_id:=r.review_id;last_at:=r.completed_at;
  known_cycles:=known_cycles+1;
 END LOOP;
 IF known_cycles<>(SELECT count(*) FROM private.mobile_reevaluation_cycles
  WHERE user_id=p_user_id AND signup_generation=p_generation AND status='completed')
  OR base_day NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-17' THEN
  RAISE EXCEPTION 'mobile_reevaluation_completion_unproven' USING ERRCODE='XX001';
 END IF;
 RETURN jsonb_build_object('base_date',base_day,'timezone',zone,'last_full_id',last_id,
  'first_transition_pending',legacy AND last_id IS NULL);
END $function$;

CREATE OR REPLACE FUNCTION private.mobile_clinical_strength_week_origin(p_user_id uuid, p_generation uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
 scope private.strength_week_scopes%ROWTYPE;
 origin private.mobile_clinical_strength_week_sources%ROWTYPE;
 receipt private.mobile_clinical_full_receipts%ROWTYPE;
 source private.strength_week_source_versions%ROWTYPE;
 clinical private.mobile_clinical_generation_sources%ROWTYPE;
 current_epoch uuid;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_user_id IS NULL OR p_generation IS NULL THEN
  RAISE EXCEPTION 'invalid_mobile_clinical_week_origin_input' USING ERRCODE='22023'; END IF;
 SELECT * INTO scope FROM private.strength_week_scopes
  WHERE user_id=p_user_id AND generation=p_generation AND closed_at IS NULL;
 IF NOT FOUND OR scope.open_operation_namespace<>'mobile_clinical_full_frequency_v1'
  OR scope.predecessor_generation IS NOT NULL THEN
  RETURN '{"status":"unavailable","reason":"binding_unproved"}'::jsonb; END IF;
 SELECT * INTO origin FROM private.mobile_clinical_strength_week_sources o
  WHERE o.user_id=p_user_id AND o.week_generation=p_generation AND o.review_id::text=scope.open_operation_key;
 IF NOT FOUND THEN RAISE EXCEPTION 'mobile_clinical_week_origin_invalid' USING ERRCODE='XX001'; END IF;
 SELECT epoch INTO current_epoch FROM private.workout_strength_authority_epochs WHERE user_id=p_user_id;
 IF current_epoch IS DISTINCT FROM origin.epoch THEN
  RETURN '{"status":"unavailable","reason":"binding_unproved"}'::jsonb; END IF;
 SELECT * INTO receipt FROM private.mobile_clinical_full_receipts
  WHERE user_id=p_user_id AND review_id=origin.review_id;
 SELECT * INTO clinical FROM private.mobile_clinical_generation_sources
  WHERE user_id=p_user_id AND generation=origin.clinical_generation;
 SELECT * INTO source FROM private.strength_week_source_versions
  WHERE user_id=p_user_id AND generation=p_generation AND source_version_id=origin.frequency_source_version_id;
 IF receipt.review_id IS NULL OR source.source_version_id IS NULL OR clinical.generation IS NULL
  OR receipt.kind NOT IN('REGULAR','EARLY_FULL','TRANSITION_FULL')
  OR receipt.signup_generation IS DISTINCT FROM origin.clinical_generation
  OR receipt.signup_epoch IS DISTINCT FROM origin.epoch OR clinical.epoch IS DISTINCT FROM origin.epoch
  OR clinical.kind NOT IN('signup_receipt','legacy_transition')
  OR source.source_kind<>'informed_frequency' OR source.fact<>'value'
  OR source.planned_days NOT BETWEEN 0 AND 7 OR source.source_entity_id IS NOT NULL OR source.source_valid_until IS NOT NULL
  OR source.operation_namespace<>'mobile_clinical_full_frequency_v1' OR source.operation_key<>origin.review_id::text
  OR source.observed_at IS DISTINCT FROM receipt.completed_at OR scope.opened_at IS DISTINCT FROM receipt.completed_at
  OR source.observed_timezone IS DISTINCT FROM receipt.timezone_at_completion
  OR (receipt.form#>>'{answers,strengthSessions}')::smallint IS DISTINCT FROM source.planned_days
  OR (receipt.proposal#>>'{profile,training_frequency}')::smallint IS DISTINCT FROM source.planned_days
  OR receipt.result->>'review_id' IS DISTINCT FROM receipt.review_id::text
  OR (receipt.result->>'completed_at')::timestamptz IS DISTINCT FROM receipt.completed_at
  OR origin.recorded_at<receipt.completed_at
  OR NOT private.timezone_name_exists(source.observed_timezone)
  OR source.effective_week_start IS DISTINCT FROM
   date_trunc('week',receipt.completed_at AT TIME ZONE source.observed_timezone)::date+7 THEN
  RAISE EXCEPTION 'mobile_clinical_week_origin_invalid' USING ERRCODE='XX001'; END IF;
 RETURN jsonb_build_object('status','ready','origin',jsonb_build_object(
  'user_id',p_user_id,'generation',p_generation,'review_id',origin.review_id,
  'clinical_generation',origin.clinical_generation,'epoch',origin.epoch,
  'frequency_source_version_id',origin.frequency_source_version_id,
  'completed_at',receipt.completed_at,'recorded_at',origin.recorded_at));
END $function$;

CREATE OR REPLACE FUNCTION private.mobile_reevaluation_context_at(p_user_id uuid, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  observed_at timestamptz; profile public.user_profiles%ROWTYPE;
  receipt private.mobile_signup_strength_completion_receipts%ROWTYPE;
  source private.strength_week_source_versions%ROWTYPE;
  scope private.strength_week_scopes%ROWTYPE;
  admission private.mobile_signup_strength_request_admissions%ROWTYPE;
  current_epoch uuid; cycle private.mobile_reevaluation_cycles%ROWTYPE;
  zone text; base_day date; due_day date; reason text; cycle_wire jsonb := 'null'; calendar jsonb; legacy_authority jsonb;
BEGIN
  PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
  observed_at:=COALESCE(p_observed_at,clock_timestamp());
  IF NOT isfinite(observed_at) OR date_part('year',observed_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999 THEN
    RAISE EXCEPTION 'invalid_mobile_reevaluation_input' USING ERRCODE='22023';
  END IF;
  SELECT p.* INTO profile FROM public.user_profiles p WHERE p.user_id=p_user_id;
  IF NOT FOUND OR profile.onboarding_completed IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('reason','onboarding_incomplete');
  END IF;
  legacy_authority:=private.read_mobile_clinical_legacy_generation_at(p_user_id,observed_at);
  IF legacy_authority IS NOT NULL THEN
    IF EXISTS(SELECT 1 FROM private.mobile_signup_strength_completion_receipts r
      WHERE r.user_id=p_user_id AND r.epoch=(legacy_authority->>'epoch')::uuid AND r.outcome='first_fresh') THEN
      RAISE EXCEPTION 'mobile_reevaluation_origin_corrupt' USING ERRCODE='XX001'; END IF;
    RETURN private.mobile_legacy_reevaluation_context_at(p_user_id,observed_at);
  END IF;
  IF profile.onboarding_completed_at IS NULL THEN
    RETURN jsonb_build_object('reason','anchor_unproven');
  END IF;
  SELECT e.epoch INTO current_epoch FROM private.workout_strength_authority_epochs e WHERE e.user_id=p_user_id;
  SELECT r.* INTO receipt FROM private.mobile_signup_strength_completion_receipts r
    WHERE r.user_id=p_user_id AND r.epoch=current_epoch AND r.outcome='first_fresh'
      AND r.completed_at=profile.onboarding_completed_at;
  IF NOT FOUND THEN RETURN jsonb_build_object('reason','anchor_unproven'); END IF;
  SELECT a.* INTO admission FROM private.mobile_signup_strength_request_admissions a
    WHERE a.user_id=p_user_id AND a.admission_id=receipt.admission_id;
  SELECT s.* INTO scope FROM private.strength_week_scopes s
    WHERE s.user_id=p_user_id AND s.generation=receipt.generation;
  SELECT s.* INTO source FROM private.strength_week_source_versions s
    WHERE s.user_id=p_user_id AND s.generation=receipt.generation
      AND s.source_version_id=receipt.frequency_source_version_id;
  IF admission.admission_id IS NULL OR admission.epoch IS DISTINCT FROM receipt.epoch
    OR scope.generation IS NULL OR scope.predecessor_generation IS NOT NULL
    OR scope.open_operation_namespace IS DISTINCT FROM 'mobile_signup_completion_v1'
    OR scope.open_operation_key IS DISTINCT FROM receipt.admission_id::text
    OR source.source_version_id IS NULL OR source.source_kind IS DISTINCT FROM 'informed_frequency'
    OR source.fact IS DISTINCT FROM 'value' OR source.planned_days NOT BETWEEN 0 AND 7
    OR source.source_entity_id IS NOT NULL OR source.source_valid_until IS NOT NULL
    OR source.operation_namespace IS DISTINCT FROM 'mobile_signup_completion_v1'
    OR source.operation_key IS DISTINCT FROM receipt.admission_id::text
    OR NOT(admission.admitted_at<=receipt.completed_at AND receipt.completed_at<=scope.opened_at
      AND scope.opened_at<=source.observed_at AND source.observed_at<=receipt.recorded_at
      AND receipt.recorded_at<=observed_at)
    OR (receipt.completion_result->>'completed_at')::timestamptz IS DISTINCT FROM receipt.completed_at
    OR receipt.completion_result->>'user_id' IS DISTINCT FROM p_user_id::text
    OR receipt.completion_result->'onboarding_completed' IS DISTINCT FROM 'true'::jsonb THEN
    RAISE EXCEPTION 'mobile_reevaluation_origin_corrupt' USING ERRCODE='XX001';
  END IF;
  zone:=source.observed_timezone;
  IF NOT private.timezone_name_exists(zone) THEN
    RAISE EXCEPTION 'mobile_reevaluation_origin_corrupt' USING ERRCODE='XX001';
  END IF;
  base_day:=(receipt.completed_at AT TIME ZONE zone)::date;
  IF base_day NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-17' THEN
    RAISE EXCEPTION 'mobile_reevaluation_origin_corrupt' USING ERRCODE='XX001';
  END IF;
  due_day:=base_day+14;
  calendar:=private.mobile_clinical_calendar_base_at(p_user_id,receipt.admission_id,current_epoch,
    receipt.completed_at,zone,observed_at);
  base_day:=(calendar->>'base_date')::date;
  zone:=calendar->>'timezone';
  due_day:=base_day+14;
  SELECT c.* INTO cycle FROM private.mobile_reevaluation_cycles c WHERE c.user_id=p_user_id
    AND c.signup_generation=receipt.admission_id AND c.status IN('open','collecting','review_ready');
  IF FOUND THEN
    IF cycle.signup_epoch IS DISTINCT FROM current_epoch OR cycle.base_date IS DISTINCT FROM base_day
      OR cycle.due_date IS DISTINCT FROM due_day OR cycle.timezone_at_open IS DISTINCT FROM zone
      OR cycle.opened_at>observed_at THEN
      RAISE EXCEPTION 'mobile_reevaluation_cycle_corrupt' USING ERRCODE='XX001';
    END IF;
    cycle_wire:=private.mobile_reevaluation_cycle_wire(cycle);
  END IF;
  reason:=CASE WHEN cycle.kind='EARLY_FULL' THEN NULL WHEN (observed_at AT TIME ZONE zone)::date<due_day THEN 'not_due' ELSE NULL END;
  RETURN jsonb_build_object('reason',reason,'signup_generation',receipt.admission_id,
    'signup_epoch',current_epoch,'observed_at',observed_at,'last_full_id',calendar->'last_full_id',
    'authority',jsonb_build_object('kind','signup_receipt','generation',receipt.admission_id,'epoch',current_epoch,
      'completed_at',to_char(receipt.completed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'timezone_at_signup',source.observed_timezone),
    'clock',jsonb_build_object('base_date',to_char(base_day::timestamp,'YYYY-MM-DD'),
      'due_date',to_char(due_day::timestamp,'YYYY-MM-DD'),'timezone',zone),'cycle',cycle_wire);
END $function$;

CREATE OR REPLACE FUNCTION private.mobile_signup_clinical_safety_at(p_user_id uuid, p_submission jsonb, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE observed timestamptz;day date;birth date;zone text;years integer;state jsonb;
 height numeric;weight numeric;fat numeric;underage boolean;no_plan boolean;loss_guard boolean;
BEGIN
 PERFORM private.assert_trusted_backend();
 PERFORM private.mobile_reevaluation_lock_owner(p_user_id);
 LOCK TABLE public.global_config IN SHARE MODE;
 observed:=coalesce(p_observed_at,clock_timestamp());zone:=p_submission->>'timezone';
 IF NOT isfinite(observed) OR extract(year FROM observed AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
  OR jsonb_typeof(p_submission->'birth_date') IS DISTINCT FROM 'string'
  OR p_submission->>'birth_date' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  OR NOT private.timezone_name_exists(zone) THEN
  RAISE EXCEPTION 'invalid_onboarding_submission' USING ERRCODE='22023';
 END IF;
 day:=(observed AT TIME ZONE zone)::date;birth:=(p_submission->>'birth_date')::date;
 IF NOT isfinite(birth) OR extract(year FROM birth) NOT BETWEEN 1 AND 9999 OR birth>day THEN
  RAISE EXCEPTION 'invalid_onboarding_submission' USING ERRCODE='22023';
 END IF;
 years:=extract(year FROM day)::integer-extract(year FROM birth)::integer
  -CASE WHEN to_char(day,'MM-DD')<to_char(birth,'MM-DD') THEN 1 ELSE 0 END;
 underage:=years<18;
 height:=round((p_submission->>'height_cm')::numeric,2);weight:=round((p_submission->>'weight_kg')::numeric,2);
 fat:=round((p_submission->>'body_fat_percent')::numeric,2);
 IF height IS NULL OR weight IS NULL OR height NOT BETWEEN 100 AND 250 OR weight NOT BETWEEN 30 AND 300
  OR (fat IS NOT NULL AND fat NOT BETWEEN 3 AND 60) THEN
  RAISE EXCEPTION 'invalid_onboarding_submission' USING ERRCODE='22023';
 END IF;
 state:=private.mobile_health_state_wire(p_user_id);
 no_plan:=underage OR (state->>'declared_no_plan')::boolean;
 loss_guard:=(NOT underage AND weight*10000<18.5*height*height) OR coalesce(fat<=10,false);
 RETURN jsonb_build_object('version',1,'no_plan',no_plan,'hold_active',(state->>'hold_active')::boolean,
  'loss_guard',loss_guard,'hide_protein',no_plan OR (state->>'hide_protein')::boolean,'recording_allowed',true,
  'date',day::text,'timezone',zone,'observed_at',to_char(observed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
END $function$;

CREATE OR REPLACE FUNCTION private.record_mobile_weight_at(p_user_id uuid, p_value numeric, p_unit text, p_measured_at timestamp with time zone, p_idempotency_key text, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE zone text; observed_at timestamptz; weight numeric; epoch_id uuid;
 receipt private.mobile_weight_request_receipts%ROWTYPE;
 measurement private.mobile_weight_measurements%ROWTYPE; result jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF current_setting('transaction_isolation')<>'read committed' OR p_user_id IS NULL
   OR p_value IS NULL OR p_value::text IN('NaN','Infinity','-Infinity') OR p_value<=0 OR p_value>700
   OR p_unit IS NULL OR p_unit NOT IN('kg','lb') OR p_measured_at IS NULL OR NOT isfinite(p_measured_at)
   OR extract(year FROM p_measured_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
   OR p_idempotency_key IS NULL OR p_idempotency_key !~ '^[A-Za-z0-9._:-]{8,128}$' THEN
  RAISE EXCEPTION 'invalid weight payload' USING ERRCODE='22023';
 END IF;
 -- Same first lock as reset/cycle/photo/HOLD. Do not acquire workouts after it.
 SELECT u.timezone INTO zone FROM public.users u WHERE u.id=p_user_id AND u.status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'invalid weight payload' USING ERRCODE='22023'; END IF;
 SELECT * INTO receipt FROM private.mobile_weight_request_receipts
   WHERE user_id=p_user_id AND request_key=p_idempotency_key;
 IF FOUND THEN
  IF receipt.request_value<>p_value OR receipt.request_unit<>p_unit OR receipt.request_measured_at<>p_measured_at THEN
   RAISE EXCEPTION 'mobile_weight_request_conflict' USING ERRCODE='40001';
  END IF;
  -- No writes and no window revalidation: replay never reapplies to a reset/newer profile.
  RETURN receipt.result;
 END IF;
 IF zone IS NULL OR NOT private.timezone_name_exists(zone) THEN
  RAISE EXCEPTION 'invalid weight timezone' USING ERRCODE='22023';
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':weight',0)) THEN
  RAISE EXCEPTION 'mobile_weight_busy' USING ERRCODE='55P03';
 END IF;
 BEGIN
  PERFORM p.user_id FROM public.user_profiles p WHERE p.user_id=p_user_id FOR UPDATE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'mobile_weight_busy' USING ERRCODE='55P03';
 END;
 observed_at:=coalesce(p_observed_at,clock_timestamp());
 IF NOT isfinite(observed_at) OR extract(year FROM observed_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999 THEN
  RAISE EXCEPTION 'invalid weight clock' USING ERRCODE='22023';
 END IF;
 IF p_measured_at>observed_at+interval '5 minutes' OR p_measured_at<observed_at-interval '7 days' THEN
  RAISE EXCEPTION 'mobile_weight_measured_at_out_of_range' USING ERRCODE='22023';
 END IF;
 weight:=round(CASE p_unit WHEN 'lb' THEN p_value*0.45359237 ELSE p_value END,2);
 IF weight NOT BETWEEN 30 AND 300 THEN RAISE EXCEPTION 'weight out of range' USING ERRCODE='22023'; END IF;
 SELECT * INTO measurement FROM private.mobile_weight_measurements WHERE user_id=p_user_id AND measured_at=p_measured_at;
 IF FOUND AND measurement.weight_kg<>weight THEN
  RAISE EXCEPTION 'weight_measurement_conflict' USING ERRCODE='23505';
 END IF;
 result:=private.apply_weight_measurement(p_user_id,weight,p_measured_at,'mobile');
 IF measurement.id IS NULL THEN
  SELECT e.epoch INTO epoch_id FROM private.workout_strength_authority_epochs e WHERE e.user_id=p_user_id;
  INSERT INTO private.mobile_weight_measurements(user_id,weight_kg,measured_at,instant_source,received_at,observed_timezone,authority_epoch)
   VALUES(p_user_id,weight,p_measured_at,'measured',observed_at,zone,epoch_id) RETURNING * INTO measurement;
 END IF;
 INSERT INTO private.mobile_weight_request_receipts(user_id,request_key,request_value,request_unit,
   request_measured_at,measurement_id,result,received_at)
  VALUES(p_user_id,p_idempotency_key,p_value,p_unit,p_measured_at,measurement.id,result,observed_at);
 RETURN result;
END $function$;

CREATE OR REPLACE FUNCTION private.register_workout_strength_core(p_user_id uuid, p_expected_lifecycle_key uuid, p_operation_key text, p_original_operation_type text, p_catalogue_observation jsonb, p_catalogue_decision jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  invalid_authority CONSTANT jsonb :=
    '{"legacy_result":null,"strength":{"status":"forbidden","reason":"invalid_authority"}}'::jsonb;
  stale_workout CONSTANT jsonb :=
    '{"legacy_result":null,"strength":{"status":"forbidden","reason":"stale_workout"}}'::jsonb;
  command private.workout_strength_commands%ROWTYPE;
  operation private.workout_strength_operations%ROWTYPE;
  workout public.workout_logs%ROWTYPE;
  selected public.workout_types%ROWTYPE;
  args jsonb;
  legacy_result jsonb;
  strength jsonb;
  current_catalogue jsonb;
  row_wire jsonb;
  fact_wire jsonb;
  provider text;
  prepared_duration integer;
  provider_ids uuid[];
  workout_id uuid;
  previous_id uuid;
  row_id uuid;
  selected_id uuid;
  seen_slugs text[]:=ARRAY[]::text[];
  value_instant timestamptz;
  observation_key uuid;
  observed_at timestamptz;
  class_status text;
  class_reason text;
  match_method text;
  row_count bigint;
  resolution text;
  outcome text;
  owner_zone text;
  snapshot_date date;
  local_date date;
  calendar_status text;
  calendar_reason text;
  recorded_at timestamptz;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR p_expected_lifecycle_key IS NULL
    OR p_operation_key IS NULL OR p_operation_key=''
    OR p_original_operation_type IS NULL OR pg_catalog.btrim(p_original_operation_type)='' THEN
    RAISE EXCEPTION 'invalid_workout_strength_input' USING ERRCODE='22023';
  END IF;
  IF pg_catalog.current_setting('transaction_isolation')<>'read committed' THEN
    RAISE EXCEPTION 'workout_strength_requires_read_committed' USING ERRCODE='22023';
  END IF;
  -- Catalogue first, including replay. Never acquire SHARE after the advisory.
  LOCK TABLE public.workout_types IN SHARE MODE;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text||':workouts',0));
  SELECT u.timezone INTO owner_zone FROM public.users u
    WHERE u.id=p_user_id AND u.status='active' FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'workout_strength_patient_not_found' USING ERRCODE='P0002';
  END IF;
  PERFORM 1 FROM private.workout_strength_lifecycles l
    WHERE l.user_id=p_user_id AND l.lifecycle_key=p_expected_lifecycle_key AND l.closed_at IS NULL;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('legacy_result',NULL,
      'strength',pg_catalog.jsonb_build_object('status','forbidden','reason','stale_lifecycle'));
  END IF;

  -- Resolve an existing F1 before any new journal/envelope/catalogue decision.
  SELECT o.* INTO operation FROM private.workout_strength_operations o
    WHERE o.user_id=p_user_id AND o.lifecycle_key=p_expected_lifecycle_key AND o.operation_kind='capture'
      AND o.operation_key=(p_operation_key COLLATE "C")
      AND o.original_operation_type=(p_original_operation_type COLLATE "C");
  IF FOUND THEN
    strength:=public.resolve_confirmed_workout_strength_capture(
      p_user_id,p_expected_lifecycle_key,p_operation_key,p_original_operation_type);
    RETURN pg_catalog.jsonb_build_object('legacy_result',
      CASE WHEN strength->>'status' IN ('forbidden','conflict') THEN NULL ELSE operation.legacy_result END,
      'strength',strength);
  END IF;
  SELECT c.* INTO command FROM private.workout_strength_commands c
    WHERE c.user_id=p_user_id AND c.lifecycle_key=p_expected_lifecycle_key
      AND c.operation_key=(p_operation_key COLLATE "C")
      AND c.original_operation_type=(p_original_operation_type COLLATE "C");
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('legacy_result',NULL,'strength',
      pg_catalog.jsonb_build_object('status','unavailable','reason','operation_key_missing','confirmedWorkoutLogID',NULL));
  END IF;
  args:=command.legacy_arguments;
  -- Admission validated these values. Corrupt storage is an operational error,
  -- never permission to write another owner or to reinterpret the original type.
  IF (args->>'p_user_id')::uuid IS DISTINCT FROM p_user_id
    OR ((args->>'p_workout_type') COLLATE "C") IS DISTINCT FROM (p_original_operation_type COLLATE "C") THEN
    RAISE EXCEPTION 'invalid_workout_strength_stored_command' USING ERRCODE='22023';
  END IF;
  prepared_duration:=(args->>'p_duration_min')::numeric::integer;
  provider:=args->>'p_provider_message_id';

  -- Same legacy priority/raw predicates. Retain the chosen UUID, not a new
  -- oldest/newest policy. Empty provider skips early dedup, just as JS truthiness.
  IF provider IS NOT NULL AND provider<>'' THEN
    SELECT pg_catalog.array_agg(candidate.id) INTO provider_ids FROM (
      SELECT w.id FROM public.workout_logs w WHERE w.user_id=p_user_id
        AND (w.raw_provider_message_id COLLATE "C")=(provider COLLATE "C")
        AND (w.workout_type COLLATE "C")=(p_original_operation_type COLLATE "C") LIMIT 2
    ) candidate;
    IF pg_catalog.cardinality(provider_ids)>1 THEN
      RETURN pg_catalog.jsonb_build_object('legacy_result',NULL,'strength',
        pg_catalog.jsonb_build_object('status','unavailable','reason','identity_unproved','confirmedWorkoutLogID',NULL));
    ELSIF pg_catalog.cardinality(provider_ids)=1 THEN
      workout_id:=provider_ids[1];resolution:='provider_type_dedup';
    END IF;
  END IF;
  IF workout_id IS NULL THEN
    SELECT w.id INTO workout_id FROM public.workout_logs w WHERE w.user_id=p_user_id
      AND (w.workout_type COLLATE "C")=(p_original_operation_type COLLATE "C")
      AND w.duration_min=prepared_duration AND w.created_at>=command.recent_cutoff LIMIT 1;
    IF FOUND THEN resolution:='recent6h_dedup'; END IF;
  END IF;

  IF workout_id IS NULL THEN
    IF pg_catalog.jsonb_typeof(p_catalogue_decision) IS DISTINCT FROM 'object'
      OR pg_catalog.jsonb_typeof(p_catalogue_decision->'status') IS DISTINCT FROM 'string' THEN
      RETURN invalid_authority;
    END IF;
    IF p_catalogue_decision->'status'='"unavailable"'::jsonb THEN
      IF p_catalogue_observation IS NOT NULL
        OR NOT (p_catalogue_decision ?& ARRAY['status','reason'])
        OR p_catalogue_decision-ARRAY['status','reason']<>'{}'::jsonb
        OR (p_catalogue_decision->>'reason' COLLATE "C") NOT IN
          ('catalogue_read_error','catalogue_invalid','catalogue_incomplete')
        OR pg_catalog.jsonb_typeof(p_catalogue_decision->'reason') IS DISTINCT FROM 'string' THEN
        RETURN invalid_authority;
      END IF;
      class_status:='unavailable';class_reason:=p_catalogue_decision->>'reason';
    ELSE
      IF p_catalogue_decision->'status' NOT IN ('"matched"'::jsonb,'"unrecognized"'::jsonb)
        OR pg_catalog.jsonb_typeof(p_catalogue_observation) IS DISTINCT FROM 'object' THEN
        RETURN invalid_authority;
      END IF;
      IF NOT (p_catalogue_observation ?& ARRAY[
          'status','observationKey','observedAt','matcherVersion','complete','rowCount','activeRows'])
        OR p_catalogue_observation-ARRAY[
          'status','observationKey','observedAt','matcherVersion','complete','rowCount','activeRows']<>'{}'::jsonb
        OR p_catalogue_observation->'status' IS DISTINCT FROM '"available"'::jsonb
        OR p_catalogue_observation->'complete' IS DISTINCT FROM 'true'::jsonb
        OR p_catalogue_observation->'matcherVersion' IS DISTINCT FROM '"active_slug_then_unique_canonical_display_v1"'::jsonb
        OR pg_catalog.jsonb_typeof(p_catalogue_observation->'observationKey') IS DISTINCT FROM 'string'
        OR pg_catalog.jsonb_typeof(p_catalogue_observation->'observedAt') IS DISTINCT FROM 'string'
        OR pg_catalog.jsonb_typeof(p_catalogue_observation->'rowCount') IS DISTINCT FROM 'string'
        OR pg_catalog.jsonb_typeof(p_catalogue_observation->'activeRows') IS DISTINCT FROM 'array' THEN
        RETURN invalid_authority;
      END IF;
      IF (p_catalogue_observation->>'observationKey') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        OR (p_catalogue_observation->>'observedAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{6}Z$'
        OR (p_catalogue_observation->>'rowCount') !~ '^(0|[1-9][0-9]*)$' THEN
        RETURN invalid_authority;
      END IF;
      -- Only decoding untrusted catalogue literals is caught here. Do not put
      -- locks, the real writer, fact/binding inserts or transport in this block.
      BEGIN
        observation_key:=(p_catalogue_observation->>'observationKey')::uuid;
        observed_at:=(p_catalogue_observation->>'observedAt')::timestamptz;
        IF NOT pg_catalog.isfinite(observed_at)
          OR pg_catalog.to_char(observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
            <>p_catalogue_observation->>'observedAt'
          OR (p_catalogue_observation->>'rowCount')::numeric
            <>pg_catalog.jsonb_array_length(p_catalogue_observation->'activeRows') THEN
          RETURN invalid_authority;
        END IF;
        FOR row_wire IN SELECT value FROM pg_catalog.jsonb_array_elements(p_catalogue_observation->'activeRows') LOOP
          IF pg_catalog.jsonb_typeof(row_wire) IS DISTINCT FROM 'object' THEN RETURN invalid_authority; END IF;
          IF NOT (row_wire ?& ARRAY['id','slug','displayName','category','isActive','updatedAtLiteral'])
            OR row_wire-ARRAY['id','slug','displayName','category','isActive','updatedAtLiteral']<>'{}'::jsonb
            OR pg_catalog.jsonb_typeof(row_wire->'id') IS DISTINCT FROM 'string'
            OR pg_catalog.jsonb_typeof(row_wire->'slug') IS DISTINCT FROM 'string'
            OR pg_catalog.jsonb_typeof(row_wire->'displayName') IS DISTINCT FROM 'string'
            OR pg_catalog.jsonb_typeof(row_wire->'category') IS DISTINCT FROM 'string'
            OR pg_catalog.jsonb_typeof(row_wire->'updatedAtLiteral') IS DISTINCT FROM 'string'
            OR row_wire->'isActive' IS DISTINCT FROM 'true'::jsonb THEN RETURN invalid_authority; END IF;
          IF (row_wire->>'id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
            OR (row_wire->>'updatedAtLiteral') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{6}Z$'
            OR (row_wire->>'category' COLLATE "C") NOT IN ('musculacao','cardio','esporte','mobilidade')
            OR (row_wire->>'slug' COLLATE "C")=ANY(seen_slugs) THEN RETURN invalid_authority; END IF;
          row_id:=(row_wire->>'id')::uuid;
          value_instant:=(row_wire->>'updatedAtLiteral')::timestamptz;
          IF (previous_id IS NOT NULL AND row_id<=previous_id)
            OR NOT pg_catalog.isfinite(value_instant)
            OR pg_catalog.to_char(value_instant AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
              <>row_wire->>'updatedAtLiteral' THEN RETURN invalid_authority; END IF;
          previous_id:=row_id;seen_slugs:=pg_catalog.array_append(seen_slugs,row_wire->>'slug');
        END LOOP;
      EXCEPTION WHEN data_exception THEN
        RETURN invalid_authority;
      END;
      IF NOT (p_catalogue_decision ?& ARRAY['status','observationKey','matcherVersion','originalOperationType'])
        OR p_catalogue_decision->'observationKey' IS DISTINCT FROM p_catalogue_observation->'observationKey'
        OR p_catalogue_decision->'matcherVersion' IS DISTINCT FROM p_catalogue_observation->'matcherVersion'
        OR pg_catalog.jsonb_typeof(p_catalogue_decision->'originalOperationType') IS DISTINCT FROM 'string'
        OR (p_catalogue_decision->>'originalOperationType' COLLATE "C")<>(p_original_operation_type COLLATE "C") THEN
        RETURN invalid_authority;
      END IF;
      IF p_catalogue_decision->'status'='"matched"'::jsonb THEN
        IF NOT (p_catalogue_decision ?& ARRAY['method','selectedRowID'])
          OR p_catalogue_decision-ARRAY[
            'status','observationKey','matcherVersion','originalOperationType','method','selectedRowID']<>'{}'::jsonb
          OR pg_catalog.jsonb_typeof(p_catalogue_decision->'method') IS DISTINCT FROM 'string'
          OR (p_catalogue_decision->>'method' COLLATE "C") NOT IN ('active_slug','unique_active_display')
          OR pg_catalog.jsonb_typeof(p_catalogue_decision->'selectedRowID') IS DISTINCT FROM 'string' THEN
          RETURN invalid_authority;
        END IF;
        IF (p_catalogue_decision->>'selectedRowID') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
          RETURN invalid_authority;
        END IF;
        selected_id:=(p_catalogue_decision->>'selectedRowID')::uuid;
        IF NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(p_catalogue_observation->'activeRows') r
          WHERE r.value->>'id'=selected_id::text AND (r.value->>'slug' COLLATE "C")<>'outro') THEN
          RETURN invalid_authority;
        END IF;
        class_status:='matched';match_method:=p_catalogue_decision->>'method';
      ELSE
        IF NOT (p_catalogue_decision ? 'reason')
          OR p_catalogue_decision-ARRAY[
            'status','observationKey','matcherVersion','originalOperationType','reason']<>'{}'::jsonb
          OR pg_catalog.jsonb_typeof(p_catalogue_decision->'reason') IS DISTINCT FROM 'string'
          OR (p_catalogue_decision->>'reason' COLLATE "C") NOT IN
            ('no_active_match','ambiguous_active_name','generic_outro') THEN RETURN invalid_authority; END IF;
        class_status:='unrecognized';class_reason:=p_catalogue_decision->>'reason';
      END IF;
      -- Fresh statement after SHARE: count/order/all six row properties,
      -- including any competitor. New observation key/clock are not CAS values.
      current_catalogue:=public.get_workout_strength_catalogue_context();
      IF current_catalogue->'status' IS DISTINCT FROM '"available"'::jsonb
        OR (current_catalogue-ARRAY['observationKey','observedAt'])
          IS DISTINCT FROM (p_catalogue_observation-ARRAY['observationKey','observedAt']) THEN
        RETURN pg_catalog.jsonb_build_object('legacy_result',NULL,'strength',
          pg_catalog.jsonb_build_object('status','conflict','reason','source_observation_changed'));
      END IF;
      row_count:=(current_catalogue->>'rowCount')::bigint;
      IF class_status='matched' THEN
        SELECT t.* INTO STRICT selected FROM public.workout_types t WHERE t.id=selected_id AND t.is_active=true;
        -- This is a trusted TS decision + full-set CAS, not a SQL Unicode matcher.
      END IF;
    END IF;
    legacy_result:=private.register_workout_atomic_core(
      p_user_id:=(args->>'p_user_id')::uuid,p_date:=(args->>'p_date')::date,
      p_workout_type:=args->>'p_workout_type',p_duration_min:=prepared_duration,
      p_estimated_kcal:=(args->>'p_estimated_kcal')::numeric::integer,
      p_intensity:=args->>'p_intensity',p_notes:=args->>'p_notes',
      p_performed_at:=(args->>'p_performed_at')::timestamptz,
      p_provider_message_id:=provider,p_calories_target:=(args->>'p_calories_target')::numeric::integer,
      p_protein_target:=(args->>'p_protein_target')::numeric,
      p_replace_recent:=(args->>'p_replace_recent')::boolean,p_replace_since:=(args->>'p_replace_since')::timestamptz);
    IF legacy_result IS NULL
      OR pg_catalog.jsonb_typeof(legacy_result->'inserted') IS DISTINCT FROM 'boolean'
      OR pg_catalog.jsonb_typeof(legacy_result->'workout_log_id') IS DISTINCT FROM 'string' THEN
      RAISE EXCEPTION 'workout_strength_registration_identity_unproved' USING ERRCODE='P0002';
    END IF;
    workout_id:=(legacy_result->>'workout_log_id')::uuid;
    resolution:=CASE WHEN legacy_result->'inserted'='true'::jsonb THEN 'sql_insert' ELSE 'sql_replay' END;
  END IF;

  -- The real row owns the anchor. X26's response snapshot may be another day.
  SELECT w.* INTO workout FROM public.workout_logs w WHERE w.user_id=p_user_id AND w.id=workout_id;
  IF FOUND THEN
    SELECT s.date INTO snapshot_date FROM public.daily_snapshots s WHERE s.user_id=p_user_id AND s.id=workout.snapshot_id;
  END IF;
  IF workout.id IS NULL OR snapshot_date IS NULL THEN
    IF legacy_result IS NULL THEN RETURN stale_workout; END IF;
    RAISE EXCEPTION 'workout_strength_registration_identity_unproved' USING ERRCODE='P0002';
  END IF;
  recorded_at:=pg_catalog.clock_timestamp();
  IF resolution='sql_insert' THEN
    calendar_status:='unavailable';calendar_reason:='zone_unproved';
    IF owner_zone IS NOT NULL AND private.timezone_name_exists(owner_zone) THEN
      local_date:=(workout.performed_at AT TIME ZONE owner_zone)::date;
      IF local_date=snapshot_date THEN calendar_status:='proven';calendar_reason:=NULL;
      ELSE calendar_reason:='calendar_conflict'; END IF;
    END IF;
    -- A mandatory constraint failure also rolls back the original writer and
    -- correction. Non-representable anchors do not become successful gaps.
    INSERT INTO private.workout_strength_facts(
      user_id,workout_log_id,lifecycle_key,snapshot_id,stored_workout_type,performed_at,snapshot_date,
      classification_status,classification_reason,observation_key,observed_at,matcher_version,active_row_count,
      match_method,catalogue_id,catalogue_slug,catalogue_display_name,catalogue_category,catalogue_updated_at,
      calendar_status,calendar_reason,local_date,time_zone,zone_source,zone_observed_at,
      question_key,answer,answer_operation_key,answer_accepted_at,revision)
    VALUES(p_user_id,workout_id,p_expected_lifecycle_key,workout.snapshot_id,workout.workout_type,workout.performed_at,snapshot_date,
      class_status,class_reason,observation_key,observed_at,
      CASE WHEN class_status<>'unavailable' THEN 'active_slug_then_unique_canonical_display_v1' ELSE NULL END,row_count,
      match_method,selected.id,selected.slug,selected.display_name,selected.category,selected.updated_at,
      calendar_status,calendar_reason,CASE WHEN calendar_status='proven' THEN local_date ELSE NULL END,
      CASE WHEN calendar_status='proven' THEN owner_zone ELSE NULL END,
      CASE WHEN calendar_status='proven' THEN 'official_owner_zone_at_recording' ELSE NULL END,
      CASE WHEN calendar_status='proven' THEN recorded_at ELSE NULL END,
      CASE WHEN class_status='unrecognized' THEN pg_catalog.gen_random_uuid() ELSE NULL END,NULL,NULL,NULL,0);
    fact_wire:=private.workout_strength_fact_snapshot(p_user_id,p_expected_lifecycle_key,workout_id);
    IF fact_wire IS NULL THEN
      RAISE EXCEPTION 'workout_strength_registration_identity_unproved' USING ERRCODE='P0002';
    END IF;
    outcome:='fact';
  ELSE
    fact_wire:=private.workout_strength_fact_snapshot(p_user_id,p_expected_lifecycle_key,workout_id);
    IF fact_wire IS NOT NULL THEN outcome:='fact';
    ELSIF EXISTS (SELECT 1 FROM private.workout_strength_facts f WHERE f.user_id=p_user_id AND f.workout_log_id=workout_id) THEN
      IF legacy_result IS NULL THEN RETURN stale_workout; END IF;
      RAISE EXCEPTION 'workout_strength_registration_identity_unproved' USING ERRCODE='P0002';
    ELSE outcome:='legacy_provenance_gap'; END IF;
  END IF;
  INSERT INTO private.workout_strength_operations(
    user_id,lifecycle_key,operation_kind,operation_key,original_operation_type,original_workout_log_id,
    live_workout_log_id,created_at,resolution,capture_outcome,legacy_result)
  VALUES(p_user_id,p_expected_lifecycle_key,'capture',p_operation_key,p_original_operation_type,workout_id,
    workout_id,recorded_at,resolution,outcome,legacy_result);
  strength:=public.resolve_confirmed_workout_strength_capture(
    p_user_id,p_expected_lifecycle_key,p_operation_key,p_original_operation_type);
  IF (outcome='fact' AND strength->>'status' IS DISTINCT FROM 'reuse_existing')
    OR (outcome='legacy_provenance_gap' AND strength IS DISTINCT FROM
      pg_catalog.jsonb_build_object('status','unavailable','reason','legacy_provenance_gap',
        'confirmedWorkoutLogID',workout_id::text)) THEN
    RAISE EXCEPTION 'workout_strength_registration_identity_unproved' USING ERRCODE='P0002';
  END IF;
  IF resolution='sql_insert' THEN strength:=strength||'{"status":"committed"}'::jsonb; END IF;
  RETURN pg_catalog.jsonb_build_object('legacy_result',legacy_result,'strength',strength);
END;
$function$;

CREATE OR REPLACE FUNCTION private.routine_user_timezone(p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  v_timezone text;
BEGIN
  SELECT domain_user.timezone
  INTO v_timezone
  FROM public.users domain_user
  WHERE domain_user.id = p_user_id
    AND domain_user.status = 'active';

  IF v_timezone IS NULL OR NOT private.timezone_name_exists(v_timezone) THEN
    RAISE EXCEPTION 'routine_user_context_invalid' USING ERRCODE = '22023';
  END IF;

  RETURN v_timezone;
END;
$function$;

CREATE OR REPLACE FUNCTION private.strength_week_context_snapshot(p_user_id uuid, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE owner_exists boolean; invalid_storage boolean; result jsonb;
BEGIN
  IF p_user_id IS NULL OR (p_observed_at IS NOT NULL AND
    (NOT pg_catalog.isfinite(p_observed_at)
      OR pg_catalog.date_part('year',p_observed_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999))
  THEN RAISE EXCEPTION 'invalid_mobile_strength_week_input' USING ERRCODE = '22023'; END IF;
  WITH observation AS MATERIALIZED (
    SELECT COALESCE(p_observed_at,pg_catalog.clock_timestamp()) AS at
  ), owned AS MATERIALIZED (
    SELECT u.id,u.timezone FROM public.users AS u
      WHERE u.id = p_user_id AND u.status = 'active'
  ), scope AS MATERIALIZED (
    SELECT s.* FROM private.strength_week_scopes AS s JOIN owned AS u ON u.id=s.user_id
      WHERE s.closed_at IS NULL
  ), calendar AS MATERIALIZED (
    SELECT local_calendar.*,CASE WHEN local_calendar.supported THEN
      local_calendar.monday::timestamp AT TIME ZONE local_calendar.timezone ELSE NULL END AS week_start_at
    FROM (
    SELECT o.at,u.id,u.timezone,
      private.timezone_name_exists(u.timezone) AS supported,
      CASE WHEN private.timezone_name_exists(u.timezone)
        THEN pg_catalog.date_trunc('week',o.at AT TIME ZONE u.timezone)::date ELSE NULL END AS monday
    FROM observation AS o LEFT JOIN owned AS u ON true
    ) AS local_calendar
  ), all_sources AS MATERIALIZED (
    SELECT v.* FROM private.strength_week_source_versions AS v
      JOIN scope AS s ON s.user_id=v.user_id AND s.generation=v.generation
  ), winner AS MATERIALIZED (
    SELECT t.* FROM private.strength_week_targets AS t JOIN scope AS s
      ON s.user_id=t.user_id AND s.generation=t.generation
      JOIN calendar AS c ON c.monday=t.week_start
  ), selected_plan AS MATERIALIZED (
    SELECT v.* FROM all_sources AS v,calendar AS c
      WHERE v.source_kind='accepted_plan' AND v.effective_week_start<=c.monday
      ORDER BY v.effective_week_start DESC,v.source_order DESC LIMIT 1
  ), selected_frequency AS MATERIALIZED (
    SELECT v.* FROM all_sources AS v,calendar AS c
      WHERE v.source_kind='informed_frequency' AND v.effective_week_start<=c.monday
      ORDER BY v.effective_week_start DESC,v.source_order DESC LIMIT 1
  )
  SELECT c.id IS NOT NULL,
    w.target_id IS NULL AND EXISTS (
      SELECT 1 FROM all_sources AS v JOIN scope AS ss ON true
      WHERE v.observed_at < ss.opened_at
        OR NOT private.timezone_name_exists(v.observed_timezone)
    ),
    CASE
      WHEN s.generation IS NULL THEN pg_catalog.jsonb_build_object('status','unavailable','reason','missing_scope')
      WHEN NOT c.supported OR c.monday NOT BETWEEN DATE '0001-01-01' AND DATE '9999-12-31'
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported')
      WHEN w.target_id IS NOT NULL THEN pg_catalog.jsonb_build_object('status','ready','context',
        pg_catalog.jsonb_build_object('user_id',c.id,'generation',s.generation,'timezone',c.timezone,
          'week_start',pg_catalog.to_char(c.monday::timestamp,'YYYY-MM-DD'),
          'observed_at',pg_catalog.to_char(c.at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
          'kind','existing_target','target',private.strength_week_target_wire(w::private.strength_week_targets,
            wp::private.strength_week_source_versions,wf::private.strength_week_source_versions)))
      WHEN pg_catalog.date_part('year',c.week_start_at AT TIME ZONE 'UTC') NOT BETWEEN 1 AND 9999
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported')
      WHEN EXISTS(SELECT 1 FROM all_sources AS v
          WHERE v.source_kind='accepted_plan' AND v.observed_timezone<>c.timezone)
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported')
      WHEN p.source_version_id IS NULL
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','history_incomplete')
      WHEN (p.fact='absent' OR (p.fact='value' AND p.source_valid_until IS NOT NULL
          AND p.source_valid_until<c.week_start_at)) AND EXISTS(SELECT 1 FROM all_sources AS v
          WHERE v.source_kind='informed_frequency' AND v.observed_timezone<>c.timezone)
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','calendar_unsupported')
      WHEN (p.fact='absent' OR (p.fact='value' AND p.source_valid_until IS NOT NULL
          AND p.source_valid_until<c.week_start_at)) AND f.source_version_id IS NULL
        THEN pg_catalog.jsonb_build_object('status','unavailable','reason','history_incomplete')
      ELSE pg_catalog.jsonb_build_object('status','ready','context',
        pg_catalog.jsonb_build_object('user_id',c.id,'generation',s.generation,'timezone',c.timezone,
          'week_start',pg_catalog.to_char(c.monday::timestamp,'YYYY-MM-DD'),
          'observed_at',pg_catalog.to_char(c.at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
          'kind','source_facts',
          'week_start_at',pg_catalog.to_char(c.week_start_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
          'plan',pg_catalog.jsonb_build_object('coverage','covered','receipt',private.strength_week_source_wire(p::private.strength_week_source_versions)),
          'frequency',CASE WHEN f.source_version_id IS NULL THEN pg_catalog.jsonb_build_object('coverage','unknown')
            ELSE pg_catalog.jsonb_build_object('coverage','covered','receipt',private.strength_week_source_wire(f::private.strength_week_source_versions)) END,
          'source_proof',private.strength_week_proof_wire(p.source_version_id,p.source_order,f.source_version_id,f.source_order)))
    END
  INTO owner_exists,invalid_storage,result
  FROM calendar AS c LEFT JOIN scope AS s ON true LEFT JOIN winner AS w ON true
    LEFT JOIN all_sources AS wp ON wp.source_version_id=w.plan_source_version_id
    LEFT JOIN all_sources AS wf ON wf.source_version_id=w.frequency_source_version_id
    LEFT JOIN selected_plan AS p ON true LEFT JOIN selected_frequency AS f ON true;
  IF NOT owner_exists THEN
    RAISE EXCEPTION 'mobile_strength_week_patient_not_found' USING ERRCODE = 'P0002';
  END IF;
  IF invalid_storage THEN
    RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE = 'XX001';
  END IF;
  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION private.strength_week_target_wire(p_target private.strength_week_targets, p_plan private.strength_week_source_versions, p_frequency private.strength_week_source_versions)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE week_start_at timestamptz;plan_applicable boolean:=false;fallback_proven boolean:=false;
BEGIN
  IF p_target.target_id IS NULL
    OR (p_target.plan_source_version_id IS NOT NULL AND
      (p_plan.source_version_id IS DISTINCT FROM p_target.plan_source_version_id
       OR p_plan.user_id IS DISTINCT FROM p_target.user_id
       OR p_plan.generation IS DISTINCT FROM p_target.generation
       OR p_plan.source_kind IS DISTINCT FROM 'accepted_plan'))
    OR (p_target.frequency_source_version_id IS NOT NULL AND
      (p_frequency.source_version_id IS DISTINCT FROM p_target.frequency_source_version_id
       OR p_frequency.user_id IS DISTINCT FROM p_target.user_id
       OR p_frequency.generation IS DISTINCT FROM p_target.generation
       OR p_frequency.source_kind IS DISTINCT FROM 'informed_frequency'))
  THEN RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE = 'XX001'; END IF;
  -- Revalidate finite plan applicability against the frozen week's civil
  -- Monday and its original timezone, never the current owner timezone/clock.
  IF p_target.plan_source_version_id IS NOT NULL AND p_plan.fact='value' THEN
    IF p_plan.source_valid_until IS NULL THEN
      plan_applicable:=true;
    ELSE
      IF NOT private.timezone_name_exists(p_target.timezone_at_freeze) THEN
        RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE='XX001';
      END IF;
      week_start_at:=p_target.week_start::timestamp AT TIME ZONE p_target.timezone_at_freeze;
      plan_applicable:=p_plan.source_valid_until>=week_start_at;
    END IF;
  END IF;
  fallback_proven:=p_target.plan_source_version_id IS NOT NULL AND
    (p_plan.fact='absent' OR (p_plan.fact='value' AND p_plan.source_valid_until IS NOT NULL
      AND plan_applicable IS FALSE));
  IF (p_target.source = 'accepted_plan' AND
      (plan_applicable IS NOT TRUE OR p_plan.planned_days IS DISTINCT FROM p_target.planned_days))
    OR (p_target.source = 'informed_frequency' AND
      (fallback_proven IS NOT TRUE OR p_frequency.fact IS DISTINCT FROM 'value'
       OR p_frequency.planned_days IS DISTINCT FROM p_target.planned_days))
    OR (p_target.source = 'absent' AND
      (fallback_proven IS NOT TRUE OR p_frequency.fact IS DISTINCT FROM 'absent'))
  THEN RAISE EXCEPTION 'mobile_strength_week_storage_invalid' USING ERRCODE = 'XX001'; END IF;
  RETURN pg_catalog.jsonb_build_object(
    'target_id',p_target.target_id,'user_id',p_target.user_id,'generation',p_target.generation,
    'week_start',pg_catalog.to_char(p_target.week_start::timestamp,'YYYY-MM-DD'),
    'timezone_at_freeze',p_target.timezone_at_freeze,'planned_days',p_target.planned_days,
    'source',p_target.source,
    'source_key',CASE p_target.source WHEN 'accepted_plan' THEN p_plan.source_version_id
      WHEN 'informed_frequency' THEN p_frequency.source_version_id ELSE NULL END,
    'frozen_at',pg_catalog.to_char(p_target.frozen_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'source_proof',private.strength_week_proof_wire(
      p_plan.source_version_id,p_plan.source_order,p_frequency.source_version_id,p_frequency.source_order));
END;
$function$;

CREATE OR REPLACE FUNCTION private.training_execution_context_at(p_user uuid, p_auth uuid, p_session uuid, p_operation uuid, p_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE u public.users%ROWTYPE; e uuid; s jsonb; r jsonb; p jsonb; d date; opened date; observed timestamptz; c jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_user IS NULL OR p_auth IS NULL OR (p_session IS NULL) IS DISTINCT FROM (p_operation IS NULL) THEN
  RAISE EXCEPTION 'training_execution_invalid_input' USING ERRCODE='22023'; END IF;
 PERFORM private.lock_conversation_command_owner(p_user);
 SELECT * INTO STRICT u FROM public.users WHERE id=p_user;
 IF u.auth_user_id IS DISTINCT FROM p_auth THEN RAISE EXCEPTION 'training_execution_owner_changed' USING ERRCODE='42501'; END IF;
 IF NOT private.timezone_name_exists(u.timezone) THEN RAISE EXCEPTION 'training_execution_scope_unavailable' USING ERRCODE='55000'; END IF;
 SELECT epoch INTO e FROM private.workout_strength_authority_epochs WHERE user_id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'training_execution_epoch_unavailable' USING ERRCODE='55000'; END IF;
 observed:=coalesce(p_at,clock_timestamp());
 IF NOT isfinite(observed) OR observed>clock_timestamp() OR observed<clock_timestamp()-interval '5 minutes' THEN
  RAISE EXCEPTION 'training_execution_capture_expired' USING ERRCODE='40001'; END IF;
 d:=(observed AT TIME ZONE u.timezone)::date;
 IF d<>(clock_timestamp() AT TIME ZONE u.timezone)::date THEN RAISE EXCEPTION 'training_execution_scope_changed' USING ERRCODE='40001'; END IF;
 SELECT state INTO s FROM private.training_execution_sessions WHERE user_id=p_user AND session_id=p_session FOR UPDATE;
 SELECT receipt INTO r FROM private.training_execution_operations WHERE user_id=p_user AND operation_id=p_operation;
 opened:=coalesce((s->>'local_date')::date,d);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text||':'||opened::text,0));
 PERFORM 1 FROM public.daily_snapshots WHERE user_id=p_user AND date=opened AND day_closed FOR SHARE;
 IF FOUND THEN opened:=NULL; END IF;
 IF s IS NULL THEN
  SELECT to_jsonb(t) INTO p FROM public.training_plans t WHERE user_id=p_user AND active
   AND generated_at<=observed AND (valid_until IS NULL OR valid_until>observed)
   ORDER BY generated_at DESC,version DESC,id LIMIT 1 FOR SHARE;
 END IF;
 c:=jsonb_build_object('scope',jsonb_build_object('owner_id',p_user,'auth_user_id',p_auth,'epoch',e,
  'time_zone',u.timezone,'current_local_date',d::text,'open_local_date',opened::text,
  'observed_at',to_char(observed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),'recording_allowed',true),
  'plan',p,'session',s,'prior_receipt',r);
 RETURN jsonb_build_object('context',c,'context_hash',encode(sha256(convert_to(c::text,'UTF8')),'hex'));
END $function$;

CREATE OR REPLACE FUNCTION public.apply_conversation_meal_item_removal(p_user_id uuid, p_command_id uuid, p_operation_id uuid, p_input jsonb, p_expected_state jsonb, p_request_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE
  kind text := p_input->>'kind';
  gate text;
  request_hash text;
  prior private.conversation_meal_edit_ids%ROWTYPE;
  command_row private.conversation_meal_command_ids%ROWTYPE;
  fx private.conversation_meal_effects%ROWTYPE;
  head private.conversation_meal_edit_heads%ROWTYPE;
  target private.conversation_meal_edit_operations%ROWTYPE;
  owner public.users%ROWTYPE;
  snap public.daily_snapshots%ROWTYPE;
  anchor public.meal_logs%ROWTYPE;
  restored public.meal_logs%ROWTYPE;
  state jsonb;
  g jsonb;
  before_snap jsonb;
  before_all jsonb;
  expected_retained jsonb;
  retained jsonb;
  before_items jsonb := '[]'::jsonb;
  after_items jsonb;
  after_group jsonb;
  result jsonb;
  receipt jsonb;
  removed uuid[] := '{}';
  new_ids uuid[] := '{}';
  all_ids uuid[];
  revision integer;
  day date;
  clock timestamptz;
  deadline timestamptz;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_operation_id IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object'
     OR octet_length(p_input::text)>4096 OR kind IS NULL
     OR kind NOT IN ('remove','undo_remove')
     OR p_input->>'schema' IS DISTINCT FROM 'conversation.meal-edit.v1'
     OR coalesce(p_input->>'expected_version' !~ '^v1:[0-9a-f]{64}$',true) THEN
    RAISE EXCEPTION 'invalid_conversation_meal_item_removal' USING ERRCODE='22023';
  END IF;
  PERFORM private.conversation_semantic_uint(p_input->'expected_revision',2147483647);
  IF kind='remove' THEN
    PERFORM private.conversation_meal_keys(p_input,
      ARRAY['schema','kind','expected_revision','expected_version','record_id']);
    IF coalesce(p_input->>'record_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',true) THEN
      RAISE EXCEPTION 'invalid_conversation_meal_item_removal' USING ERRCODE='22023';
    END IF;
  ELSE
    PERFORM private.conversation_meal_keys(p_input,
      ARRAY['schema','kind','expected_revision','expected_version','target_operation_id']);
    IF coalesce(p_input->>'target_operation_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',true) THEN
      RAISE EXCEPTION 'invalid_conversation_meal_item_removal' USING ERRCODE='22023';
    END IF;
  END IF;
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 128 THEN
    RAISE EXCEPTION 'invalid_conversation_meal_edit_request' USING ERRCODE='22023';
  END IF;

  gate:=private.lock_conversation_meal(p_user_id,p_command_id);
  IF gate<>'current' THEN RETURN jsonb_build_object('action',gate); END IF;
  SELECT * INTO STRICT command_row FROM private.conversation_meal_command_ids
    WHERE user_id=p_user_id AND command_id=p_command_id;
  request_hash:=encode(sha256(convert_to(private.conversation_command_canonical(p_input),'UTF8')),'hex');
  SELECT * INTO prior FROM private.conversation_meal_edit_ids
    WHERE user_id=p_user_id AND command_id=p_command_id AND operation_id=p_operation_id FOR UPDATE;
  IF FOUND THEN
    IF prior.input_hash IS DISTINCT FROM request_hash OR prior.kind IS DISTINCT FROM kind THEN
      RETURN '{"action":"input_conflict"}';
    END IF;
    SELECT o.receipt INTO receipt FROM private.conversation_meal_edit_operations o
      WHERE o.user_id=p_user_id AND o.command_id=p_command_id AND o.operation_id=p_operation_id;
    IF receipt IS NULL THEN RETURN '{"action":"event_conflict"}'; END IF;
    RETURN jsonb_build_object('action','replay','command',
      private.conversation_meal_command_binding(command_row),'receipt',receipt);
  END IF;

  SELECT * INTO fx FROM private.conversation_meal_effects
    WHERE user_id=p_user_id AND command_id=p_command_id;
  IF NOT FOUND THEN RETURN '{"action":"absent"}'; END IF;
  SELECT * INTO head FROM private.conversation_meal_edit_heads
    WHERE user_id=p_user_id AND command_id=p_command_id FOR UPDATE;
  revision:=coalesce(head.revision,0);
  IF revision IS DISTINCT FROM (p_input->>'expected_revision')::numeric::integer OR revision=2147483647 THEN
    RETURN '{"action":"version_conflict"}';
  END IF;
  IF kind='undo_remove' THEN
    IF head.last_operation_id IS DISTINCT FROM (p_input->>'target_operation_id')::uuid THEN
      RETURN '{"action":"version_conflict"}';
    END IF;
    SELECT * INTO target FROM private.conversation_meal_edit_operations
      WHERE user_id=p_user_id AND command_id=p_command_id AND operation_id=head.last_operation_id;
    IF target.receipt->>'kind' IS DISTINCT FROM 'item_removed' THEN
      RETURN '{"action":"version_conflict"}';
    END IF;
    deadline:=(target.receipt->>'undo_expires_at')::timestamptz;
  END IF;

  SELECT * INTO owner FROM public.users WHERE id=p_user_id;
  IF owner.auth_user_id IS NULL OR owner.auth_user_id::text IS DISTINCT FROM p_expected_state#>>'{context,auth_user_id}' THEN
    RAISE EXCEPTION 'conversation_meal_edit_authenticated_context_changed' USING ERRCODE='40001';
  END IF;
  IF owner.timezone IS NULL OR NOT private.timezone_name_exists(owner.timezone) THEN
    RAISE EXCEPTION 'conversation_meal_edit_timezone_required' USING ERRCODE='22023';
  END IF;
  -- The current location of the group, including after a placement.
  day:=coalesce((head.after_group#>>'{0,consumed_at}')::timestamptz AT TIME ZONE owner.timezone,
    (fx.receipt->>'local_date')::date::timestamp)::date;
  IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':'||day::text,0)) THEN
    RAISE EXCEPTION 'conversation_meal_edit_day_busy' USING ERRCODE='55P03';
  END IF;
  SELECT * INTO snap FROM public.daily_snapshots
    WHERE id=coalesce((head.after_group#>>'{0,snapshot_id}')::uuid,(fx.original_facts#>>'{snapshot,id}')::uuid)
      AND user_id=p_user_id AND date=day FOR UPDATE NOWAIT;
  IF NOT FOUND THEN RETURN '{"action":"version_conflict"}'; END IF;
  PERFORM 1 FROM public.meal_logs WHERE snapshot_id=snap.id ORDER BY id FOR UPDATE NOWAIT;
  IF EXISTS(SELECT 1 FROM public.meal_logs WHERE snapshot_id=snap.id AND user_id<>p_user_id) THEN
    RAISE EXCEPTION 'conversation_meal_edit_foreign_snapshot' USING ERRCODE='40001';
  END IF;
  state:=private.conversation_meal_edit_state(p_user_id,p_command_id);
  g:=private.conversation_meal_edit_group(p_user_id,p_command_id);
  IF state IS NULL THEN RETURN '{"action":"version_conflict"}'; END IF;
  -- Undo restores only on the exact group this removal left.
  IF kind='undo_remove' AND g IS DISTINCT FROM head.after_group THEN
    RETURN '{"action":"version_conflict"}';
  END IF;
  IF NOT private.conversation_meal_edit_expected(state,p_expected_state) THEN
    RETURN '{"action":"version_conflict"}';
  END IF;
  clock:=clock_timestamp();
  IF snap.day_closed OR (clock AT TIME ZONE owner.timezone)::date IS DISTINCT FROM day OR EXISTS(
    SELECT 1 FROM jsonb_array_elements(g) x
    WHERE ((x->>'consumed_at')::timestamptz AT TIME ZONE owner.timezone)::date IS DISTINCT FROM day) THEN
    RETURN '{"action":"day_closed"}';
  END IF;
  IF deadline IS NOT NULL AND deadline<=clock THEN RETURN '{"action":"undo_expired"}'; END IF;
  before_snap:=to_jsonb(snap);
  SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]'),coalesce(array_agg(id ORDER BY id),'{}')
    INTO before_all,all_ids FROM public.meal_logs m WHERE snapshot_id=snap.id;

  IF kind='remove' THEN
    -- The last food leaves with the registration undo, never here.
    IF jsonb_array_length(g)<2 THEN RETURN '{"action":"last_item"}'; END IF;
    SELECT * INTO anchor FROM public.meal_logs
      WHERE id=(p_input->>'record_id')::uuid AND user_id=p_user_id
        AND raw_provider_message_id=fx.receipt->>'provider_key' AND snapshot_id=snap.id;
    IF NOT FOUND THEN RETURN '{"action":"version_conflict"}'; END IF;
    removed:=ARRAY[anchor.id];
    before_items:=jsonb_build_array(to_jsonb(anchor));
    result:=public.mutate_mobile_confirmed_meal(p_user_id,
      'cmeal-edit1:'||p_command_id::text||':'||p_operation_id::text||':remove','DELETE',
      '/api/mobile/v1/meal-records/'||anchor.id::text,request_hash,anchor.id,p_input->>'expected_version',
      removed,p_expected_state,NULL,NULL,NULL,p_request_id);
    IF result->>'action'='in_progress' THEN RETURN result; END IF;
    IF result->>'action' IS DISTINCT FROM 'completed' THEN
      RAISE EXCEPTION 'conversation_meal_edit_unlinked_c11_receipt' USING ERRCODE='40001';
    END IF;
  ELSE
    IF jsonb_array_length(target.before_items)<>1 OR jsonb_array_length(target.after_items)<>0 THEN
      RAISE EXCEPTION 'conversation_meal_edit_invalid_audit' USING ERRCODE='40001';
    END IF;
    IF jsonb_array_length(g)>=30 THEN RETURN '{"action":"version_conflict"}'; END IF;
    anchor:=jsonb_populate_record(NULL::public.meal_logs,target.before_items->0);
    IF anchor.user_id IS DISTINCT FROM p_user_id OR anchor.snapshot_id IS DISTINCT FROM snap.id
       OR anchor.raw_provider_message_id IS DISTINCT FROM fx.receipt->>'provider_key'
       OR ((anchor.consumed_at AT TIME ZONE owner.timezone)::date) IS DISTINCT FROM day THEN
      RETURN '{"action":"version_conflict"}';
    END IF;
    restored:=anchor;
    restored.id:=gen_random_uuid();
    restored.created_at:=clock_timestamp();
    INSERT INTO public.meal_logs SELECT restored.*;
    new_ids:=ARRAY[restored.id];
    IF (SELECT to_jsonb(m)-ARRAY['id','created_at'] FROM public.meal_logs m WHERE id=restored.id)
       IS DISTINCT FROM (to_jsonb(anchor)-ARRAY['id','created_at']) THEN
      RAISE EXCEPTION 'conversation_meal_edit_restore_facts_changed' USING ERRCODE='40001';
    END IF;
  END IF;

  -- Same current sum and rounding as C11; never restore an old whole snapshot.
  UPDATE public.daily_snapshots s SET calories_consumed=t.kcal,protein_g=t.p,carbs_g=t.c,fat_g=t.f,updated_at=clock_timestamp()
  FROM(SELECT round(coalesce(sum(kcal),0))::integer kcal,round(coalesce(sum(protein_g),0),2) p,
    round(coalesce(sum(carbs_g),0),2) c,round(coalesce(sum(fat_g),0),2) f
    FROM public.meal_logs WHERE snapshot_id=snap.id) t WHERE s.id=snap.id;
  SELECT * INTO snap FROM public.daily_snapshots WHERE id=snap.id;
  IF (to_jsonb(snap)-ARRAY['calories_consumed','protein_g','carbs_g','fat_g','daily_balance','updated_at']) IS DISTINCT FROM
     (before_snap-ARRAY['calories_consumed','protein_g','carbs_g','fat_g','daily_balance','updated_at']) THEN
    RAISE EXCEPTION 'conversation_meal_edit_unrelated_snapshot_changed' USING ERRCODE='40001';
  END IF;
  SELECT coalesce(jsonb_agg(x ORDER BY x->>'id'),'[]') INTO expected_retained
    FROM jsonb_array_elements(before_all) x WHERE NOT((x->>'id')::uuid=ANY(removed));
  SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]') INTO retained
    FROM public.meal_logs m WHERE snapshot_id=snap.id AND id=ANY(all_ids) AND NOT(id=ANY(removed));
  IF retained IS DISTINCT FROM expected_retained OR EXISTS(SELECT 1 FROM public.meal_logs WHERE id=ANY(removed))
     OR (SELECT count(*) FROM public.meal_logs WHERE snapshot_id=snap.id)
        IS DISTINCT FROM (cardinality(all_ids)-cardinality(removed)+cardinality(new_ids))::bigint THEN
    RAISE EXCEPTION 'conversation_meal_edit_unrelated_rows_changed' USING ERRCODE='40001';
  END IF;
  after_group:=private.conversation_meal_edit_group(p_user_id,p_command_id);
  IF jsonb_array_length(after_group) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'conversation_meal_edit_group_size_changed' USING ERRCODE='40001';
  END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY id),'[]') INTO after_items
    FROM public.meal_logs m WHERE id=ANY(new_ids);
  clock:=clock_timestamp();
  IF (clock AT TIME ZONE owner.timezone)::date IS DISTINCT FROM day THEN
    RAISE EXCEPTION 'conversation_meal_edit_midnight' USING ERRCODE='40001';
  END IF;
  IF deadline IS NOT NULL AND deadline<=clock THEN
    RAISE EXCEPTION 'conversation_meal_edit_deadline_passed' USING ERRCODE='40001';
  END IF;
  receipt:=jsonb_build_object('schema','conversation.meal-edit-effect.v1','owner_id',p_user_id,
    'command_id',p_command_id,'operation_id',p_operation_id,'input_hash',request_hash,
    'kind',CASE kind WHEN 'remove' THEN 'item_removed' ELSE 'item_remove_undone' END,
    'revision',revision+1,'applied_at',clock,
    'undo_expires_at',CASE kind WHEN 'remove' THEN clock+interval '5 minutes' ELSE NULL END,
    'target_operation_id',CASE kind WHEN 'undo_remove' THEN target.operation_id ELSE NULL END,
    'removed_item_ids',to_jsonb(removed),'new_item_ids',to_jsonb(new_ids),'next_record_id',new_ids[1],
    'snapshot',jsonb_build_object('id',snap.id,'date',snap.date,'calories_consumed',snap.calories_consumed,
      'protein_g',snap.protein_g,'carbs_g',snap.carbs_g,'fat_g',snap.fat_g,'daily_balance',snap.daily_balance));
  INSERT INTO private.conversation_meal_edit_ids
    VALUES (p_user_id,p_command_id,p_operation_id,command_row.epoch,request_hash,kind,clock);
  INSERT INTO private.conversation_meal_edit_operations
    VALUES (p_user_id,p_command_id,p_operation_id,receipt,before_items,after_items,g,after_group,clock);
  INSERT INTO private.conversation_meal_edit_heads VALUES (p_user_id,p_command_id,revision+1,p_operation_id,after_group)
    ON CONFLICT(user_id,command_id) DO UPDATE SET revision=EXCLUDED.revision,
      last_operation_id=EXCLUDED.last_operation_id,after_group=EXCLUDED.after_group;
  -- A late publication wait cannot move the change past TTL or midnight.
  clock:=clock_timestamp();
  IF (clock AT TIME ZONE owner.timezone)::date IS DISTINCT FROM day THEN
    RAISE EXCEPTION 'conversation_meal_edit_midnight' USING ERRCODE='40001';
  END IF;
  IF deadline IS NOT NULL AND deadline<=clock THEN
    RAISE EXCEPTION 'conversation_meal_edit_deadline_passed' USING ERRCODE='40001';
  END IF;
  RETURN jsonb_build_object('action','committed','command',
    private.conversation_meal_command_binding(command_row),'receipt',receipt);
END $function$;

CREATE OR REPLACE FUNCTION public.apply_conversation_meal_placement(p_user_id uuid, p_command_id uuid, p_operation_id uuid, p_input jsonb, p_expected_state jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO,YMD'
AS $function$
DECLARE
  kind text := p_input->>'kind';
  gate text;
  request_hash text;
  prior private.conversation_meal_edit_ids%ROWTYPE;
  command_row private.conversation_meal_command_ids%ROWTYPE;
  effect private.conversation_meal_effects%ROWTYPE;
  head private.conversation_meal_edit_heads%ROWTYPE;
  previous private.conversation_meal_edit_operations%ROWTYPE;
  owner public.users%ROWTYPE;
  origin public.daily_snapshots%ROWTYPE;
  destination public.daily_snapshots%ROWTYPE;
  state jsonb;
  before_group jsonb;
  after_group jsonb;
  receipt jsonb;
  edited_at timestamptz;
  undo_until timestamptz;
  local_today date;
  from_day date;
  to_day date;
  locked_day date;
  target_meal public.meal_type_enum;
  revision integer;
  changed integer;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_operation_id IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object'
     OR octet_length(p_input::text)>4096 OR kind IS NULL
     OR kind NOT IN ('placement','undo_placement')
     OR p_input->>'schema' IS DISTINCT FROM 'conversation.meal-edit.v1'
     OR coalesce(p_input->>'expected_version' !~ '^v1:[a-f0-9]{64}$',true) THEN
    RAISE EXCEPTION 'invalid meal placement input' USING ERRCODE='22023';
  END IF;
  PERFORM private.conversation_semantic_uint(p_input->'expected_revision',2147483647);
  IF kind='placement' THEN
    PERFORM private.conversation_meal_keys(p_input,
      ARRAY['schema','kind','expected_revision','expected_version','local_date','meal_type']);
    IF coalesce(p_input->>'local_date' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$',true)
       OR (p_input->>'local_date')::date::text IS DISTINCT FROM p_input->>'local_date'
       OR coalesce(p_input->>'meal_type' NOT IN ('cafe','almoco','lanche','jantar','ceia','outro'),true) THEN
      RAISE EXCEPTION 'invalid meal placement destination' USING ERRCODE='22023';
    END IF;
  ELSE
    PERFORM private.conversation_meal_keys(p_input,
      ARRAY['schema','kind','expected_revision','expected_version','target_operation_id']);
    IF coalesce(p_input->>'target_operation_id' !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$',true) THEN
      RAISE EXCEPTION 'invalid meal placement undo' USING ERRCODE='22023';
    END IF;
  END IF;

  gate:=private.lock_conversation_meal(p_user_id,p_command_id);
  IF gate<>'current' THEN RETURN jsonb_build_object('action',gate); END IF;
  SELECT * INTO STRICT command_row FROM private.conversation_meal_command_ids
    WHERE user_id=p_user_id AND command_id=p_command_id;
  request_hash:=encode(sha256(convert_to(private.conversation_command_canonical(p_input),'UTF8')),'hex');
  SELECT * INTO prior FROM private.conversation_meal_edit_ids
    WHERE user_id=p_user_id AND command_id=p_command_id AND operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.input_hash IS DISTINCT FROM request_hash OR prior.kind IS DISTINCT FROM kind THEN
      RETURN '{"action":"input_conflict"}';
    END IF;
    SELECT o.receipt INTO receipt FROM private.conversation_meal_edit_operations o
      WHERE o.user_id=p_user_id AND o.command_id=p_command_id AND o.operation_id=p_operation_id;
    IF receipt IS NULL THEN RETURN '{"action":"event_conflict"}'; END IF;
    RETURN jsonb_build_object('action','replay','command',
      private.conversation_meal_command_binding(command_row),'receipt',receipt);
  END IF;

  SELECT * INTO effect FROM private.conversation_meal_effects
    WHERE user_id=p_user_id AND command_id=p_command_id;
  IF NOT FOUND THEN RETURN '{"action":"absent"}'; END IF;
  SELECT * INTO head FROM private.conversation_meal_edit_heads
    WHERE user_id=p_user_id AND command_id=p_command_id FOR UPDATE;
  revision:=coalesce(head.revision,0);
  IF revision IS DISTINCT FROM (p_input->>'expected_revision')::numeric::integer OR revision=2147483647 THEN
    RETURN '{"action":"version_conflict"}';
  END IF;
  SELECT * INTO STRICT owner FROM public.users WHERE id=p_user_id;
  IF owner.auth_user_id IS NULL OR owner.auth_user_id::text IS DISTINCT FROM p_expected_state#>>'{context,auth_user_id}'
     OR owner.timezone IS NULL OR NOT private.timezone_name_exists(owner.timezone) THEN
    RAISE EXCEPTION 'meal placement context changed' USING ERRCODE='40001';
  END IF;

  from_day:=(p_expected_state#>>'{snapshot,date}')::date;
  IF kind='placement' THEN
    to_day:=(p_input->>'local_date')::date;
    target_meal:=(p_input->>'meal_type')::public.meal_type_enum;
  ELSE
    IF head.last_operation_id IS DISTINCT FROM (p_input->>'target_operation_id')::uuid THEN
      RETURN '{"action":"version_conflict"}';
    END IF;
    SELECT * INTO previous FROM private.conversation_meal_edit_operations
      WHERE user_id=p_user_id AND command_id=p_command_id AND operation_id=head.last_operation_id;
    IF previous.receipt->>'kind' IS DISTINCT FROM 'placement_saved' THEN
      RETURN '{"action":"version_conflict"}';
    END IF;
    undo_until:=(previous.receipt->>'undo_expires_at')::timestamptz;
    SELECT date INTO to_day FROM public.daily_snapshots
      WHERE user_id=p_user_id AND id=(previous.before_group#>>'{0,snapshot_id}')::uuid;
  END IF;

  IF from_day IS NULL OR to_day IS NULL THEN RETURN '{"action":"version_conflict"}'; END IF;
  FOR locked_day IN SELECT DISTINCT d FROM unnest(ARRAY[from_day,to_day]) AS days(d) ORDER BY d LOOP
    IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text||':'||locked_day::text,0)) THEN
      RAISE EXCEPTION 'meal placement day is busy' USING ERRCODE='55P03';
    END IF;
  END LOOP;
  PERFORM 1 FROM public.user_progress WHERE user_id=p_user_id FOR UPDATE NOWAIT;
  PERFORM 1 FROM public.daily_snapshots WHERE user_id=p_user_id AND date IN (from_day,to_day)
    ORDER BY id FOR UPDATE NOWAIT;
  SELECT * INTO origin FROM public.daily_snapshots WHERE user_id=p_user_id AND date=from_day;
  SELECT * INTO destination FROM public.daily_snapshots WHERE user_id=p_user_id AND date=to_day;
  IF origin.id IS NULL THEN RETURN '{"action":"version_conflict"}'; END IF;
  PERFORM 1 FROM public.meal_logs
    WHERE snapshot_id IN (origin.id,destination.id) ORDER BY id FOR UPDATE NOWAIT;
  IF EXISTS (SELECT 1 FROM public.meal_logs WHERE snapshot_id IN (origin.id,destination.id) AND user_id<>p_user_id) THEN
    RAISE EXCEPTION 'meal placement cross-owner snapshot' USING ERRCODE='40001';
  END IF;
  state:=private.conversation_meal_edit_state(p_user_id,p_command_id);
  before_group:=state->'items';
  IF state IS NULL OR before_group IS DISTINCT FROM coalesce(head.after_group,effect.original_facts->'logs')
     OR NOT private.conversation_meal_edit_expected(state,p_expected_state)
     OR (state#>>'{snapshot,id}')::uuid IS DISTINCT FROM origin.id THEN
    RETURN '{"action":"version_conflict"}';
  END IF;
  edited_at:=clock_timestamp();
  local_today:=(edited_at AT TIME ZONE owner.timezone)::date;
  IF to_day>local_today THEN RETURN '{"action":"invalid_date"}'; END IF;
  IF from_day>local_today OR origin.day_closed OR coalesce(destination.day_closed,false)
     OR EXISTS (SELECT 1 FROM public.daily_snapshots WHERE user_id=p_user_id
       AND day_closed AND date>=least(from_day,to_day))
     OR EXISTS (SELECT 1 FROM public.user_progress WHERE user_id=p_user_id
       AND last_active_date>=least(from_day,to_day)) THEN
    RETURN '{"action":"day_closed"}';
  END IF;
  IF undo_until IS NOT NULL AND undo_until<=edited_at THEN RETURN '{"action":"undo_expired"}'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(before_group) x
    WHERE ((x->>'consumed_at')::timestamptz AT TIME ZONE owner.timezone)::date<>from_day) THEN
    RETURN '{"action":"version_conflict"}';
  END IF;

  IF kind='placement' AND from_day=to_day AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(before_group) x
    WHERE x->>'meal_type' IS DISTINCT FROM target_meal::text
  ) THEN RETURN '{"action":"unchanged"}'; END IF;

  IF destination.id IS NULL THEN
    -- An open day without a snapshot has no proven historical goals.
    -- A concurrent producer can create it first, in which case we retry.
    INSERT INTO public.daily_snapshots(user_id,date) VALUES (p_user_id,to_day)
      ON CONFLICT (user_id,date) DO NOTHING RETURNING * INTO destination;
    IF destination.id IS NULL THEN RAISE EXCEPTION 'meal placement destination changed' USING ERRCODE='40001'; END IF;
  END IF;
  IF kind='placement' THEN
    UPDATE public.meal_logs m
    SET snapshot_id=destination.id, meal_type=target_meal,
        consumed_at=CASE WHEN from_day=to_day THEN m.consumed_at ELSE least(edited_at,
          (to_day+(m.consumed_at AT TIME ZONE owner.timezone)::time) AT TIME ZONE owner.timezone) END
    FROM jsonb_array_elements(before_group) x
    WHERE m.id=(x->>'id')::uuid AND m.user_id=p_user_id AND m.snapshot_id=origin.id;
  ELSE
    UPDATE public.meal_logs m
    SET snapshot_id=destination.id, meal_type=(x->>'meal_type')::public.meal_type_enum,
        consumed_at=(x->>'consumed_at')::timestamptz
    FROM jsonb_array_elements(previous.before_group) x
    WHERE m.id=(x->>'id')::uuid AND m.user_id=p_user_id AND m.snapshot_id=origin.id;
  END IF;
  GET DIAGNOSTICS changed=ROW_COUNT;
  IF changed<>jsonb_array_length(before_group) THEN
    RAISE EXCEPTION 'meal placement group changed' USING ERRCODE='40001';
  END IF;
  after_group:=private.conversation_meal_edit_group(p_user_id,p_command_id);
  IF (SELECT jsonb_agg(x-ARRAY['snapshot_id','meal_type','consumed_at'] ORDER BY x->>'id') FROM jsonb_array_elements(after_group) x)
     IS DISTINCT FROM (SELECT jsonb_agg(x-ARRAY['snapshot_id','meal_type','consumed_at'] ORDER BY x->>'id') FROM jsonb_array_elements(before_group) x)
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(after_group) x WHERE
       x->>'snapshot_id' IS DISTINCT FROM destination.id::text OR
       ((x->>'consumed_at')::timestamptz AT TIME ZONE owner.timezone)::date<>to_day) THEN
    RAISE EXCEPTION 'meal placement facts changed' USING ERRCODE='40001';
  END IF;

  IF origin.id IS DISTINCT FROM destination.id THEN
    UPDATE public.daily_snapshots s
    SET (calories_consumed,protein_g,carbs_g,fat_g)=(
      SELECT round(coalesce(sum(m.kcal),0))::integer,round(coalesce(sum(m.protein_g),0),2),
        round(coalesce(sum(m.carbs_g),0),2),round(coalesce(sum(m.fat_g),0),2)
      FROM public.meal_logs m WHERE m.snapshot_id=s.id
    ), updated_at=clock_timestamp()
    WHERE s.id IN (origin.id,destination.id);
    SELECT * INTO STRICT destination FROM public.daily_snapshots WHERE id=destination.id;
  END IF;

  edited_at:=clock_timestamp();
  IF (edited_at AT TIME ZONE owner.timezone)::date<>local_today OR
     (undo_until IS NOT NULL AND undo_until<=edited_at) THEN
    RAISE EXCEPTION 'meal placement timing changed' USING ERRCODE='40001';
  END IF;
  receipt:=jsonb_build_object('schema','conversation.meal-edit-effect.v1','owner_id',p_user_id,
    'command_id',p_command_id,'operation_id',p_operation_id,'input_hash',request_hash,
    'kind',CASE kind WHEN 'placement' THEN 'placement_saved' ELSE 'placement_undone' END,
    'revision',revision+1,'applied_at',edited_at,
    'undo_expires_at',CASE kind WHEN 'placement' THEN edited_at+interval '5 minutes' ELSE NULL END,
    'target_operation_id',CASE kind WHEN 'undo_placement' THEN previous.operation_id ELSE NULL END,
    'removed_item_ids',jsonb_build_array(),'new_item_ids',jsonb_build_array(),'next_record_id',NULL,
    'snapshot',jsonb_build_object('id',destination.id,'date',destination.date,
      'calories_consumed',destination.calories_consumed,'protein_g',destination.protein_g,
      'carbs_g',destination.carbs_g,'fat_g',destination.fat_g,'daily_balance',destination.daily_balance));
  INSERT INTO private.conversation_meal_edit_ids
    VALUES (p_user_id,p_command_id,p_operation_id,command_row.epoch,request_hash,kind,edited_at);
  INSERT INTO private.conversation_meal_edit_operations
    VALUES (p_user_id,p_command_id,p_operation_id,receipt,before_group,after_group,before_group,after_group,edited_at);
  INSERT INTO private.conversation_meal_edit_heads VALUES (p_user_id,p_command_id,revision+1,p_operation_id,after_group)
    ON CONFLICT(user_id,command_id) DO UPDATE SET revision=EXCLUDED.revision,
      last_operation_id=EXCLUDED.last_operation_id,after_group=EXCLUDED.after_group;
  RETURN jsonb_build_object('action','committed','command',
    private.conversation_meal_command_binding(command_row),'receipt',receipt);
END $function$;

CREATE OR REPLACE FUNCTION public.claim_flow_meal_gap_notice(p_user_id uuid, p_device_id uuid, p_topic text, p_date date, p_mode text, p_meal meal_type_enum)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  u public.users%ROWTYPE;
  device public.mobile_devices%ROWTYPE;
  prefs public.notification_preferences%ROWTYPE;
  subscription private.flow_meal_gap_devices%ROWTYPE;
  notice private.flow_meal_gap_notices%ROWTYPE;
  now_at timestamptz := clock_timestamp();
  local_now timestamp;
  local_hour integer;
  due_until timestamptz;
  other_pushes integer;
  flow_pushes integer;
  daytime_pushes integer;
  recent_daytime boolean;
  snapshot public.daily_snapshots%ROWTYPE;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR p_date IS NULL OR p_mode IS NULL OR p_mode NOT IN ('daytime','before_close','activity')
    OR ((p_mode = 'activity') <> (p_meal IS NULL))
    OR p_meal::text NOT IN ('cafe','almoco','lanche','jantar','ceia') THEN
    RAISE EXCEPTION 'invalid flow meal gap notice' USING ERRCODE = '22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':reminders:' || p_date::text, 0));
  SELECT * INTO u FROM public.users WHERE id = p_user_id AND status = 'active';
  IF NOT FOUND OR NOT private.timezone_name_exists(u.timezone)
    THEN RETURN NULL; END IF;
  local_now := now_at AT TIME ZONE u.timezone;
  local_hour := extract(hour FROM local_now)::integer;
  IF p_mode = 'activity' THEN
    PERFORM private.lock_conversation_command_owner(p_user_id);
    -- Same owner/day lock used by the app workout writer and day close.
    IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || p_date::text, 0))
      THEN RETURN NULL; END IF;
    now_at := clock_timestamp();
    local_now := now_at AT TIME ZONE u.timezone;
    local_hour := extract(hour FROM local_now)::integer;
  END IF;
  IF local_now::date <> p_date
    OR (p_mode = 'daytime' AND local_hour NOT BETWEEN 10 AND 19)
    OR (p_mode = 'before_close' AND local_hour NOT BETWEEN 21 AND 23)
    THEN RETURN NULL; END IF;

  SELECT * INTO device FROM public.mobile_devices WHERE id = p_device_id AND user_id = p_user_id AND active;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO subscription FROM private.flow_meal_gap_devices
  WHERE device_id = device.id AND user_id = p_user_id AND topic = p_topic;
  IF NOT FOUND OR (p_mode = 'daytime' AND NOT subscription.daytime_enabled)
    OR (p_mode = 'activity' AND NOT subscription.activity_enabled)
    OR (p_mode = 'before_close' AND NOT subscription.evening_enabled)
    THEN RETURN NULL; END IF;
  SELECT * INTO prefs FROM public.notification_preferences WHERE user_id = p_user_id AND push_enabled;
  IF NOT FOUND OR prefs.daily_push_limit = 0 OR coalesce(
    CASE WHEN prefs.quiet_hours_start <= prefs.quiet_hours_end THEN
      local_now::time >= prefs.quiet_hours_start AND local_now::time < prefs.quiet_hours_end
    ELSE local_now::time >= prefs.quiet_hours_start OR local_now::time < prefs.quiet_hours_end END, false
  ) THEN RETURN NULL; END IF;

  IF NOT coalesce((public.resolve_user_entitlement(p_user_id, 'bodyflow_full', now_at)->>'has_active_access')::boolean, false)
    OR private.flow_meal_gap_blocked(p_user_id, p_date, u.timezone, now_at)
    THEN RETURN NULL; END IF;

  IF p_mode = 'activity' THEN
    IF NOT private.flow_activity_check_in_due(u.id, p_date, local_now, now_at, u.metadata)
      OR private.flow_activity_check_in_resolved(u.id, p_date, u.timezone)
      OR private.flow_activity_check_in_processing(u.id, p_date, u.timezone, now_at)
      THEN RETURN NULL; END IF;
  ELSIF NOT private.flow_meal_gap_missing(p_user_id, p_date, u.timezone, p_meal) THEN
    RETURN NULL;
  END IF;

  IF p_mode = 'daytime' THEN
    IF EXISTS (
      SELECT 1 FROM public.meal_logs l WHERE l.user_id = p_user_id
        AND l.created_at > now_at - interval '4 hours'
    ) OR EXISTS (
      SELECT 1 FROM private.conversation_intake_ids i WHERE i.user_id = p_user_id
        AND i.invalidated_at IS NULL AND i.admitted_at > now_at - interval '1 hour'
    ) THEN RETURN NULL; END IF;
    IF p_meal::text NOT IN ('cafe','almoco') THEN
      SELECT * INTO snapshot FROM public.daily_snapshots WHERE user_id = p_user_id AND date = p_date;
      IF NOT FOUND OR snapshot.protein_target IS NULL OR snapshot.protein_target <= 0
        OR snapshot.protein_g IS NULL OR snapshot.protein_g >= snapshot.protein_target * 0.6
        THEN RETURN NULL; END IF;
    END IF;
  END IF;

  SELECT * INTO notice FROM private.flow_meal_gap_notices
    WHERE user_id = p_user_id AND local_date = p_date AND mode = p_mode
      AND (p_mode IN ('before_close','activity') OR meal_type = p_meal)
    FOR UPDATE;
  SELECT count(*) INTO other_pushes FROM public.reminder_events e
  WHERE e.user_id = p_user_id AND e.status = 'queued'
    AND (e.scheduled_for AT TIME ZONE u.timezone)::date = p_date;
  SELECT count(*), count(*) FILTER (WHERE n.mode = 'daytime'),
    coalesce(bool_or(n.mode = 'daytime' AND n.created_at > now_at - interval '4 hours'), false)
  INTO flow_pushes, daytime_pushes, recent_daytime FROM private.flow_meal_gap_notices n
  WHERE n.user_id = p_user_id AND n.local_date = p_date
    AND n.id IS DISTINCT FROM notice.id AND n.status IN ('claimed','retry','accepted');
  IF flow_pushes + other_pushes >= prefs.daily_push_limit
    OR (p_mode = 'daytime' AND (daytime_pushes >= 2 OR recent_daytime))
    THEN RETURN NULL; END IF;

  IF notice.id IS NOT NULL THEN
    IF notice.status NOT IN ('retry','claimed') OR notice.claim_until > now_at
      OR notice.attempt_count >= 3 OR notice.expires_at <= now_at
      OR notice.device_id IS DISTINCT FROM device.id OR notice.token_hash <> device.apns_token_hash
      OR notice.meal_type IS DISTINCT FROM p_meal
      THEN RETURN NULL; END IF;
    UPDATE private.flow_meal_gap_notices SET status = 'claimed', claim_id = gen_random_uuid(),
      claim_until = now_at + interval '2 minutes', attempt_count = attempt_count + 1
      WHERE id = notice.id RETURNING * INTO notice;
  ELSE
    due_until := least(
      now_at + CASE WHEN p_mode = 'activity' THEN interval '3 hours' ELSE interval '2 hours' END,
      CASE p_mode
        WHEN 'activity' THEN (p_date + 1)::timestamp AT TIME ZONE u.timezone
        WHEN 'before_close' THEN (p_date + 1)::timestamp AT TIME ZONE u.timezone
        ELSE (p_date::timestamp + interval '20 hours') AT TIME ZONE u.timezone
      END
    );
    INSERT INTO private.flow_meal_gap_notices(user_id, device_id, local_date, mode, meal_type,
      claim_until, attempt_count, expires_at, token_hash, created_at)
    VALUES (p_user_id, device.id, p_date, p_mode, p_meal, now_at + interval '2 minutes',
      1, due_until, device.apns_token_hash, now_at) RETURNING * INTO notice;
  END IF;

  RETURN jsonb_build_object('id', notice.id, 'claim_id', notice.claim_id, 'token', device.apns_token,
    'environment', device.apns_environment,
    'expires_at', least(notice.expires_at, now_at + interval '10 minutes'));
END $function$;

CREATE OR REPLACE FUNCTION public.complete_mobile_onboarding_atomic(p_user_id uuid, p_submission jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_now timestamptz := clock_timestamp();
  v_required_keys constant text[] := ARRAY[
    'name',
    'locale',
    'country',
    'timezone',
    'sex',
    'birth_date',
    'height_cm',
    'weight_kg',
    'objective',
    'activity_level',
    'training_frequency',
    'hunger_level',
    'wake_time',
    'bedtime',
    'food_organization',
    'persona',
    'document_actions'
  ];
  v_allowed_keys constant text[] := v_required_keys || ARRAY['body_fat_percent', 'water_intake'];
  v_action_count integer;
  v_current_count integer;
  v_required_count integer;
  v_matched_required_count integer;
  v_existing_completion timestamptz;
  v_existing_completed boolean;
  v_completed_at timestamptz;
  v_objective text;
  v_persona text;
  v_locale text;
  v_hunger text;
  v_body_fat numeric;
  v_requirement_keys text[];
  v_current_documents public.onboarding_legal_documents[];
  v_result jsonb;
  v_clinical jsonb;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF current_setting('transaction_isolation')<>'read committed' THEN
    RAISE EXCEPTION 'onboarding_requires_read_committed' USING ERRCODE='22023';
  END IF;

  IF p_user_id IS NULL
    OR p_submission IS NULL
    OR jsonb_typeof(p_submission) <> 'object'
    OR NOT (p_submission ?& v_required_keys)
    OR EXISTS (
      SELECT 1
      FROM jsonb_object_keys(p_submission) supplied_key
      WHERE supplied_key <> ALL(v_allowed_keys)
    ) THEN
    RAISE EXCEPTION 'invalid_onboarding_submission' USING ERRCODE = '22023';
  END IF;

  IF jsonb_typeof(p_submission -> 'name') <> 'string'
    OR char_length(btrim(p_submission ->> 'name')) NOT BETWEEN 1 AND 100
    OR p_submission ->> 'locale' NOT IN ('pt-BR', 'en-US')
    OR p_submission ->> 'country' !~ '^[A-Z]{2}$'
    OR NOT private.timezone_name_exists(p_submission ->> 'timezone')
    OR p_submission ->> 'sex' NOT IN ('masculino', 'feminino')
    OR p_submission ->> 'birth_date' !~ '^\d{4}-\d{2}-\d{2}$'
    OR jsonb_typeof(p_submission -> 'birth_date') IS DISTINCT FROM 'string'
    OR jsonb_typeof(p_submission -> 'height_cm') <> 'number'
    OR (p_submission ->> 'height_cm')::numeric NOT BETWEEN 100 AND 250
    OR jsonb_typeof(p_submission -> 'weight_kg') <> 'number'
    OR (p_submission ->> 'weight_kg')::numeric NOT BETWEEN 30 AND 300
    OR (
      p_submission ? 'body_fat_percent'
      AND (
        jsonb_typeof(p_submission -> 'body_fat_percent') <> 'number'
        OR (p_submission ->> 'body_fat_percent')::numeric NOT BETWEEN 3 AND 60
      )
    )
    OR (p_submission->'objective' IS DISTINCT FROM 'null'::jsonb AND
      (jsonb_typeof(p_submission->'objective') IS DISTINCT FROM 'string'
       OR p_submission->>'objective' NOT IN ('recomposicao','ganho_massa','manutencao')))
    OR p_submission ->> 'activity_level' NOT IN (
      'sedentario', 'leve', 'moderado', 'alto', 'atleta'
    )
    OR jsonb_typeof(p_submission -> 'training_frequency') <> 'number'
    OR (p_submission ->> 'training_frequency')::integer NOT BETWEEN 0 AND 7
    OR (
      p_submission ? 'water_intake'
      AND p_submission -> 'water_intake' <> 'null'::jsonb
      AND (jsonb_typeof(p_submission -> 'water_intake') IS DISTINCT FROM 'string'
        OR p_submission ->> 'water_intake' NOT IN ('pouco', 'moderado', 'bastante'))
    )
    OR p_submission ->> 'hunger_level' NOT IN ('pouca', 'moderada', 'muita')
    OR p_submission ->> 'wake_time' !~ '^(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$'
    OR p_submission ->> 'bedtime' !~ '^(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$'
    OR p_submission ->> 'food_organization' NOT IN ('sim', 'nao')
    OR jsonb_typeof(p_submission -> 'document_actions') <> 'array' THEN
    RAISE EXCEPTION 'invalid_onboarding_submission' USING ERRCODE = '22023';
  END IF;

  v_objective := p_submission ->> 'objective';
  v_persona := p_submission ->> 'persona';
  v_locale := p_submission ->> 'locale';
  v_hunger := p_submission ->> 'hunger_level';
  v_body_fat := CASE
    WHEN p_submission ? 'body_fat_percent'
      THEN (p_submission ->> 'body_fat_percent')::numeric
    ELSE NULL
  END;

  IF NOT EXISTS (
    SELECT 1
    FROM public.coach_personalities personality
    WHERE personality.code = v_persona
      AND personality.selectable
      AND personality.active
  ) THEN
    RAISE EXCEPTION 'invalid_onboarding_persona' USING ERRCODE = '23514';
  END IF;

  -- Preserve the namespace order of the existing keyed/photo wrappers.
  -- The n10 helper below only reenters the already held owner lock; it never
  -- acquires a workout namespace or initializes another authority.
  PERFORM pg_advisory_xact_lock(hashtextextended('mobile-onboarding:' || p_user_id::text, 0));

  SELECT profile.onboarding_completed, profile.onboarding_completed_at
  INTO v_existing_completed, v_existing_completion
  FROM public.users domain_user
  JOIN public.user_profiles profile ON profile.user_id = domain_user.id
  WHERE domain_user.id = p_user_id
    AND domain_user.status = 'active'
  FOR UPDATE OF domain_user, profile NOWAIT;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'onboarding_user_not_found' USING ERRCODE = 'P0002';
  END IF;

  LOCK TABLE public.onboarding_legal_documents IN EXCLUSIVE MODE;
  LOCK TABLE public.onboarding_legal_requirement_sets IN EXCLUSIVE MODE;
  LOCK TABLE public.global_config IN SHARE MODE;
  v_now:=clock_timestamp();
  IF v_existing_completed IS TRUE AND v_existing_completion IS NULL
   AND private.read_mobile_clinical_legacy_generation_at(p_user_id,v_now) IS NOT NULL THEN
   RAISE EXCEPTION 'mobile_legacy_signup_already_completed' USING ERRCODE='40001';
  END IF;

  SELECT requirement_set.document_keys
  INTO v_requirement_keys
  FROM public.onboarding_legal_requirement_sets requirement_set
  WHERE requirement_set.locale = v_locale
    AND requirement_set.publication_status = 'published'
    AND requirement_set.effective_at <= v_now
    AND requirement_set.published_at <= v_now
  ORDER BY
    requirement_set.effective_at DESC,
    requirement_set.published_at DESC,
    requirement_set.id DESC
  LIMIT 1;

  IF v_requirement_keys IS NULL THEN
    RAISE EXCEPTION 'onboarding_documents_unavailable' USING ERRCODE = '23514';
  END IF;

  SELECT array_agg(
    current_document::public.onboarding_legal_documents
    ORDER BY current_document.document_key
  )
  INTO v_current_documents
  FROM (
    SELECT DISTINCT ON (document.document_key)
      document.*
    FROM public.onboarding_legal_documents document
    WHERE document.locale = v_locale
      AND document.document_key = ANY(v_requirement_keys)
      AND document.publication_status = 'published'
      AND document.effective_at <= v_now
      AND document.published_at <= v_now
    ORDER BY
      document.document_key,
      document.effective_at DESC,
      document.published_at DESC,
      document.id DESC
  ) current_document;

  SELECT count(*), count(*) FILTER (WHERE required)
  INTO v_current_count, v_required_count
  FROM unnest(v_current_documents) document;

  IF v_current_count <> cardinality(v_requirement_keys)
    OR v_required_count <> v_current_count
    OR v_current_count > 16 THEN
    RAISE EXCEPTION 'onboarding_documents_unavailable' USING ERRCODE = '23514';
  END IF;

  SELECT jsonb_array_length(p_submission -> 'document_actions')
  INTO v_action_count;
  IF v_action_count < 1 OR v_action_count > 16
    OR v_action_count <> (
      SELECT count(DISTINCT action ->> 'document_key')
      FROM jsonb_array_elements(p_submission -> 'document_actions') action
    ) THEN
    RAISE EXCEPTION 'invalid_onboarding_document_actions' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_submission -> 'document_actions') action
    WHERE jsonb_typeof(action) <> 'object'
      OR NOT (action ?& ARRAY['document_key', 'version', 'locale', 'content_hash', 'action'])
      OR EXISTS (
        SELECT 1
        FROM jsonb_object_keys(action) action_key
        WHERE action_key <> ALL(ARRAY[
          'document_key', 'version', 'locale', 'content_hash', 'action'
        ])
      )
      OR action ->> 'document_key' !~ '^[a-z][a-z0-9_]{0,99}$'
      OR action ->> 'document_key' ~ '^dev_'
      OR action ->> 'version' !~ '^[A-Za-z0-9._-]{1,64}$'
      OR action ->> 'locale' <> v_locale
      OR action ->> 'content_hash' !~ '^[0-9a-f]{64}$'
      OR action ->> 'action' NOT IN ('acceptance', 'acknowledgement', 'consent')
  ) THEN
    RAISE EXCEPTION 'invalid_onboarding_document_actions' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_submission -> 'document_actions') action
    LEFT JOIN unnest(v_current_documents) document
      ON document.document_key = action ->> 'document_key'
      AND document.version = action ->> 'version'
      AND document.locale = action ->> 'locale'
      AND document.content_hash = action ->> 'content_hash'
      AND document.action_type = action ->> 'action'
    WHERE document.id IS NULL
  ) THEN
    RAISE EXCEPTION 'onboarding_document_version_mismatch' USING ERRCODE = '23514';
  END IF;

  SELECT count(*)
  INTO v_matched_required_count
  FROM unnest(v_current_documents) document
  JOIN jsonb_array_elements(p_submission -> 'document_actions') action
    ON document.document_key = action ->> 'document_key'
    AND document.version = action ->> 'version'
    AND document.locale = action ->> 'locale'
    AND document.content_hash = action ->> 'content_hash'
    AND document.action_type = action ->> 'action'
  WHERE document.required;

  IF v_matched_required_count <> v_required_count THEN
    RAISE EXCEPTION 'onboarding_required_action_missing' USING ERRCODE = '23514';
  END IF;

  IF v_existing_completion IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.users domain_user
      JOIN public.user_profiles profile ON profile.user_id = domain_user.id
      JOIN public.user_coach_preferences preference ON preference.user_id = domain_user.id
      WHERE domain_user.id = p_user_id
        AND domain_user.name = btrim(p_submission ->> 'name')
        AND domain_user.locale = v_locale
        AND domain_user.timezone = p_submission ->> 'timezone'
        AND domain_user.country = p_submission ->> 'country'
        AND domain_user.country_confirmed
        AND profile.sex = (p_submission ->> 'sex')::public.sex_enum
        AND profile.birth_date = (p_submission ->> 'birth_date')::date
        AND profile.height_cm = (p_submission ->> 'height_cm')::numeric
        AND profile.weight_kg = (p_submission ->> 'weight_kg')::numeric
        AND profile.body_fat_percent IS NOT DISTINCT FROM v_body_fat
        AND profile.activity_level = (p_submission ->> 'activity_level')::public.activity_enum
        AND profile.training_frequency = (p_submission ->> 'training_frequency')::smallint
        -- Missing/unknown is not a request to erase a historical answer.
        AND (p_submission ->> 'water_intake' IS NULL
          OR profile.water_intake IS NOT DISTINCT FROM
            (p_submission ->> 'water_intake')::public.water_enum)
        AND profile.hunger_level = (p_submission ->> 'hunger_level')::public.hunger_enum
        AND profile.wake_time = (p_submission ->> 'wake_time')::time
        AND profile.bedtime = (p_submission ->> 'bedtime')::time
        AND profile.food_organization = p_submission ->> 'food_organization'
        AND profile.current_protocol IS NOT DISTINCT FROM v_objective::public.protocol_enum
        AND profile.onboarding_step = 6
        AND profile.onboarding_completed
        AND profile.onboarding_completed_at = v_existing_completion
        AND preference.personality_code = v_persona
    ) THEN
      RAISE EXCEPTION 'onboarding_already_completed' USING ERRCODE = '23514';
    END IF;

    -- Reaccept records no new clinical choice. A historical NULL remains
    -- NULL after the18th birthday or a genuine FULL clearance of A4.
    v_clinical:=private.mobile_signup_clinical_safety_at(p_user_id,p_submission,v_now);
    INSERT INTO public.user_onboarding_legal_actions (
      user_id,
      legal_document_id,
      document_key,
      version,
      locale,
      content_hash,
      purpose,
      action_type,
      acted_at,
      created_at
    )
    SELECT
      p_user_id,
      document.id,
      document.document_key,
      document.version,
      document.locale,
      document.content_hash,
      document.purpose,
      document.action_type,
      v_now,
      v_now
    FROM unnest(v_current_documents) document
    JOIN jsonb_array_elements(p_submission -> 'document_actions') action
      ON document.document_key = action ->> 'document_key'
      AND document.version = action ->> 'version'
      AND document.locale = action ->> 'locale'
      AND document.content_hash = action ->> 'content_hash'
      AND document.action_type = action ->> 'action'
    ON CONFLICT (user_id, legal_document_id) DO NOTHING;

    SELECT jsonb_build_object(
      'user_id', p_user_id,
      'onboarding_completed', true,
      'completed_at', v_existing_completion,
      'objective', v_objective,
      'clinical_safety',v_clinical,
      'persona', v_persona,
      'document_actions', COALESCE(
        (
          SELECT jsonb_agg(
            jsonb_build_object(
              'document_key', action.document_key,
              'version', action.version,
              'locale', action.locale,
              'content_hash', action.content_hash,
              'purpose', action.purpose,
              'action', action.action_type,
              'acted_at', action.acted_at
            ) ORDER BY action.document_key
          )
          FROM public.user_onboarding_legal_actions action
          JOIN unnest(v_current_documents) document
            ON document.id = action.legal_document_id
          WHERE action.user_id = p_user_id
        ),
        '[]'::jsonb
      )
    ) INTO v_result;

    RETURN v_result;
  END IF;

  -- Only the fresh writer branch reaches this guard. Existing completion
  -- acknowledgements above remain independent of later rule/config changes.
  v_clinical:=private.assert_mobile_signup_clinical_eligible(p_user_id,p_submission,v_now);

  UPDATE public.users domain_user
  SET name = btrim(p_submission ->> 'name'),
      locale = v_locale,
      timezone = p_submission ->> 'timezone',
      country = p_submission ->> 'country',
      country_confirmed = true,
      updated_at = CASE
        WHEN domain_user.name IS DISTINCT FROM btrim(p_submission ->> 'name')
          OR domain_user.locale IS DISTINCT FROM v_locale
          OR domain_user.timezone IS DISTINCT FROM p_submission ->> 'timezone'
          OR domain_user.country IS DISTINCT FROM p_submission ->> 'country'
          OR NOT domain_user.country_confirmed
          THEN v_now
        ELSE domain_user.updated_at
      END
  WHERE domain_user.id = p_user_id;

  UPDATE public.user_profiles profile
  SET sex = (p_submission ->> 'sex')::public.sex_enum,
      birth_date = (p_submission ->> 'birth_date')::date,
      height_cm = (p_submission ->> 'height_cm')::numeric,
      weight_kg = (p_submission ->> 'weight_kg')::numeric,
      body_fat_measured_at = CASE
        WHEN profile.body_fat_percent IS DISTINCT FROM v_body_fat THEN v_now
        ELSE profile.body_fat_measured_at
      END,
      body_fat_percent = v_body_fat,
      activity_level = (p_submission ->> 'activity_level')::public.activity_enum,
      training_frequency = (p_submission ->> 'training_frequency')::smallint,
      water_intake = COALESCE((p_submission ->> 'water_intake')::public.water_enum,
        profile.water_intake),
      hunger_level = (p_submission ->> 'hunger_level')::public.hunger_enum,
      wake_time = (p_submission ->> 'wake_time')::time,
      bedtime = (p_submission ->> 'bedtime')::time,
      food_organization = p_submission ->> 'food_organization',
      cycle_start_weight_kg = CASE
        WHEN v_objective IN ('ganho_massa', 'manutencao')
          AND profile.current_protocol IS DISTINCT FROM v_objective::public.protocol_enum
          THEN (p_submission ->> 'weight_kg')::numeric
        ELSE profile.cycle_start_weight_kg
      END,
      cycle_start_bf_percent = CASE
        WHEN v_objective IN ('ganho_massa', 'manutencao')
          AND profile.current_protocol IS DISTINCT FROM v_objective::public.protocol_enum
          THEN v_body_fat
        ELSE profile.cycle_start_bf_percent
      END,
      cycle_start_training_freq = CASE
        WHEN v_objective IN ('ganho_massa', 'manutencao')
          AND profile.current_protocol IS DISTINCT FROM v_objective::public.protocol_enum
          THEN (p_submission ->> 'training_frequency')::smallint
        ELSE profile.cycle_start_training_freq
      END,
      cycle_start_at = CASE
        WHEN v_objective IN ('ganho_massa', 'manutencao')
          AND profile.current_protocol IS DISTINCT FROM v_objective::public.protocol_enum
          THEN v_now
        ELSE profile.cycle_start_at
      END,
      current_protocol = v_objective::public.protocol_enum,
      deficit_level = CASE
        WHEN v_objective = 'recomposicao' THEN CASE v_hunger
          WHEN 'muita' THEN 400
          WHEN 'moderada' THEN 500
          WHEN 'pouca' THEN 600
        END
        ELSE NULL
      END,
      onboarding_step = 6,
      onboarding_completed = true,
      onboarding_completed_at = COALESCE(profile.onboarding_completed_at, v_now),
      updated_at = CASE
        WHEN profile.onboarding_completed_at IS NULL THEN v_now
        ELSE profile.updated_at
      END
  WHERE profile.user_id = p_user_id
  RETURNING profile.onboarding_completed_at INTO v_completed_at;

  INSERT INTO public.user_coach_preferences (
    user_id,
    personality_code,
    selected_at,
    created_at,
    updated_at
  ) VALUES (
    p_user_id,
    v_persona,
    v_now,
    v_now,
    v_now
  )
  ON CONFLICT (user_id) DO UPDATE
  SET personality_code = EXCLUDED.personality_code,
      selected_at = CASE
        WHEN public.user_coach_preferences.personality_code = EXCLUDED.personality_code
          THEN public.user_coach_preferences.selected_at
        ELSE EXCLUDED.selected_at
      END,
      updated_at = CASE
        WHEN public.user_coach_preferences.personality_code = EXCLUDED.personality_code
          THEN public.user_coach_preferences.updated_at
        ELSE EXCLUDED.updated_at
      END;

  INSERT INTO public.user_onboarding_legal_actions (
    user_id,
    legal_document_id,
    document_key,
    version,
    locale,
    content_hash,
    purpose,
    action_type,
    acted_at,
    created_at
  )
  SELECT
    p_user_id,
    document.id,
    document.document_key,
    document.version,
    document.locale,
    document.content_hash,
    document.purpose,
    document.action_type,
    v_now,
    v_now
  FROM unnest(v_current_documents) document
  JOIN jsonb_array_elements(p_submission -> 'document_actions') action
    ON document.document_key = action ->> 'document_key'
    AND document.version = action ->> 'version'
    AND document.locale = action ->> 'locale'
    AND document.content_hash = action ->> 'content_hash'
    AND document.action_type = action ->> 'action'
  ON CONFLICT (user_id, legal_document_id) DO NOTHING;

  SELECT jsonb_build_object(
    'user_id', p_user_id,
    'onboarding_completed', true,
    'completed_at', v_completed_at,
    'objective', v_objective,
    'clinical_safety',v_clinical,
    'persona', v_persona,
    'document_actions', COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'document_key', action.document_key,
            'version', action.version,
            'locale', action.locale,
            'content_hash', action.content_hash,
            'purpose', action.purpose,
            'action', action.action_type,
            'acted_at', action.acted_at
          ) ORDER BY action.document_key
        )
        FROM public.user_onboarding_legal_actions action
        JOIN unnest(v_current_documents) document
          ON document.id = action.legal_document_id
        WHERE action.user_id = p_user_id
      ),
      '[]'::jsonb
    )
  ) INTO v_result;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finalize_mobile_daily_close_atomic(p_user_id uuid, p_snapshot_id uuid, p_day_status text, p_xp_total integer, p_level integer, p_current_streak integer, p_longest_streak integer, p_blocks_completed integer, p_deficit_block integer, p_badges_earned text[], p_last_active_date date, p_closed_at timestamp with time zone, p_expected_timezone text, p_expected_snapshot jsonb, p_expected_profile jsonb, p_expected_progress jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
 SET lock_timeout TO '2000ms'
AS $function$
DECLARE
  v_user public.users%ROWTYPE;
  v_profile jsonb;
  v_expected_profile public.user_profiles%ROWTYPE;
  v_expected_snapshot public.daily_snapshots%ROWTYPE;
  v_expected_progress public.user_progress%ROWTYPE;
  v_snapshot public.daily_snapshots%ROWTYPE;
  v_progress jsonb;
  v_created_progress uuid;
  v_now timestamptz;
  v_today date;
  v_start timestamptz;
  v_latest date;
  v_result jsonb;
  v_refusal jsonb := jsonb_build_object(
    'applied', false, 'already_closed', false, 'snapshot_id', p_snapshot_id);
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR p_snapshot_id IS NULL OR p_last_active_date IS NULL
    OR jsonb_typeof(p_expected_snapshot) IS DISTINCT FROM 'object'
    OR p_expected_snapshot->>'id' IS DISTINCT FROM p_snapshot_id::text
    OR p_expected_snapshot->>'user_id' IS DISTINCT FROM p_user_id::text
    OR p_expected_snapshot->>'date' IS DISTINCT FROM p_last_active_date::text
    OR p_expected_timezone IS NULL OR p_expected_timezone = '' THEN
    RAISE EXCEPTION 'invalid mobile daily close context' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_user_id::text||':workouts',0));
  SELECT * INTO v_user FROM public.users WHERE id = p_user_id FOR SHARE NOWAIT;
  IF NOT FOUND OR v_user.status::text IS DISTINCT FROM 'active' OR v_user.wpp IS NOT NULL
    OR v_user.timezone IS DISTINCT FROM p_expected_timezone
    OR NOT private.timezone_name_exists(v_user.timezone) THEN
    RETURN v_refusal || jsonb_build_object('reason', 'context_changed');
  END IF;
  SELECT to_jsonb(p) INTO v_profile FROM public.user_profiles p
    WHERE p.user_id = p_user_id FOR SHARE NOWAIT;
  IF NOT FOUND OR jsonb_typeof(p_expected_profile) IS DISTINCT FROM 'object' THEN
    RETURN v_refusal || jsonb_build_object('reason', 'profile_changed');
  END IF;
  -- Require every original key and reject extras. Typed records normalize
  -- equivalent timestamps/numerics without discarding precision or columns.
  IF NOT p_expected_profile ?& ARRAY(SELECT jsonb_object_keys(v_profile))
    OR (p_expected_profile - ARRAY(SELECT jsonb_object_keys(v_profile))) <> '{}'::jsonb THEN
    RETURN v_refusal || jsonb_build_object('reason', 'profile_changed');
  END IF;
  v_expected_profile := jsonb_populate_record(NULL::public.user_profiles, p_expected_profile);
  IF to_jsonb(v_expected_profile) IS DISTINCT FROM v_profile THEN
    RETURN v_refusal || jsonb_build_object('reason', 'profile_changed');
  END IF;

  -- Both existing advisory namespaces precede the snapshot row. Never wait
  -- holding that row for a registrar or the legacy finalizer's advisory.
  IF NOT pg_try_advisory_xact_lock(hashtextextended(
    p_user_id::text || ':' || p_last_active_date::text, 0))
    OR NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text || ':daily-close', 0)) THEN
    RAISE EXCEPTION 'mobile daily close busy' USING ERRCODE = '55P03';
  END IF;
  SELECT * INTO v_snapshot FROM public.daily_snapshots
    WHERE id = p_snapshot_id AND user_id = p_user_id FOR UPDATE NOWAIT;
  IF NOT FOUND OR v_snapshot.date IS DISTINCT FROM p_last_active_date THEN
    RETURN v_refusal || jsonb_build_object('reason', 'snapshot_changed');
  END IF;
  IF v_snapshot.day_closed THEN
    RETURN jsonb_build_object('applied', false, 'already_closed', true,
      'snapshot_id', p_snapshot_id, 'reason', 'already_closed');
  END IF;
  IF NOT p_expected_snapshot ?& ARRAY(SELECT jsonb_object_keys(to_jsonb(v_snapshot)))
    OR (p_expected_snapshot - ARRAY(SELECT jsonb_object_keys(to_jsonb(v_snapshot)))) <> '{}'::jsonb THEN
    RETURN v_refusal || jsonb_build_object('reason', 'snapshot_changed');
  END IF;
  v_expected_snapshot := jsonb_populate_record(NULL::public.daily_snapshots, p_expected_snapshot);
  IF to_jsonb(v_snapshot) IS DISTINCT FROM to_jsonb(v_expected_snapshot) THEN
    RETURN v_refusal || jsonb_build_object('reason', 'snapshot_changed');
  END IF;

  SELECT jsonb_build_object(
    'xp_total', p.xp_total, 'level', p.level, 'current_streak', p.current_streak,
    'longest_streak', p.longest_streak, 'blocks_completed', p.blocks_completed,
    'deficit_block', p.deficit_block, 'badges_earned', p.badges_earned,
    'last_active_date', p.last_active_date, 'updated_at', p.updated_at
  ) INTO v_progress FROM public.user_progress p
    WHERE p.user_id = p_user_id FOR UPDATE NOWAIT;
  IF v_progress IS NULL THEN
    IF p_expected_progress IS NOT NULL THEN
      RETURN v_refusal || jsonb_build_object('reason', 'progress_changed');
    END IF;
  ELSE
    IF jsonb_typeof(p_expected_progress) IS DISTINCT FROM 'object'
      OR NOT p_expected_progress ?& ARRAY(SELECT jsonb_object_keys(v_progress))
      OR (p_expected_progress - ARRAY(SELECT jsonb_object_keys(v_progress))) <> '{}'::jsonb THEN
      RETURN v_refusal || jsonb_build_object('reason', 'progress_changed');
    END IF;
    v_expected_progress := jsonb_populate_record(NULL::public.user_progress, p_expected_progress);
    IF v_progress IS DISTINCT FROM jsonb_build_object(
      'xp_total', v_expected_progress.xp_total, 'level', v_expected_progress.level,
      'current_streak', v_expected_progress.current_streak,
      'longest_streak', v_expected_progress.longest_streak,
      'blocks_completed', v_expected_progress.blocks_completed,
      'deficit_block', v_expected_progress.deficit_block,
      'badges_earned', v_expected_progress.badges_earned,
      'last_active_date', v_expected_progress.last_active_date,
      'updated_at', v_expected_progress.updated_at
    ) THEN RETURN v_refusal || jsonb_build_object('reason', 'progress_changed'); END IF;
  END IF;

  -- The post-lock server clock supplies eligibility, including the real UTC
  -- instant of local midnight (DST); no client timestamp can authorize today.
  v_now := clock_timestamp();
  v_today := (v_now AT TIME ZONE v_user.timezone)::date;
  v_start := v_today::timestamp AT TIME ZONE v_user.timezone;
  v_latest := v_today - CASE WHEN v_now - v_start >= interval '30 minutes' THEN 1 ELSE 2 END;
  IF p_last_active_date > v_latest THEN
    RETURN v_refusal || jsonb_build_object('reason', 'not_closable');
  END IF;

  IF v_progress IS NULL THEN
    -- Absence cannot be locked. Only our own insert permits delegation; a
    -- concurrent initializer is never adopted or overwritten. Any exception
    -- below rolls this insert back with the entire finalization transaction.
    INSERT INTO public.user_progress(user_id) VALUES (p_user_id)
      ON CONFLICT (user_id) DO NOTHING RETURNING user_id INTO v_created_progress;
    IF v_created_progress IS NULL THEN
      RAISE EXCEPTION 'mobile daily close progress appeared' USING ERRCODE = '40001';
    END IF;
  END IF;
  v_result := public.finalize_daily_close_atomic(
    p_user_id, p_snapshot_id, p_day_status, p_xp_total, p_level,
    p_current_streak, p_longest_streak, p_blocks_completed, p_deficit_block,
    p_badges_earned, p_last_active_date, v_now);
  IF v_result->'applied' IS DISTINCT FROM 'true'::jsonb
    OR v_result->'already_closed' IS DISTINCT FROM 'false'::jsonb
    OR v_result->>'snapshot_id' IS DISTINCT FROM p_snapshot_id::text
    OR v_result->>'day_status' IS DISTINCT FROM p_day_status THEN
    RAISE EXCEPTION 'mobile daily close delegation failed' USING ERRCODE = '40001';
  END IF;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.mutate_mobile_confirmed_meal(p_user_id uuid, p_idempotency_key text, p_request_method text, p_request_route text, p_request_hash text, p_record_id uuid, p_expected_version text, p_item_ids uuid[], p_expected_state jsonb, p_calculated_items jsonb, p_nutrition_mode text, p_quantity_change jsonb, p_request_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
 SET lock_timeout TO '2000ms'
AS $function$
DECLARE
  v_now timestamptz;
  v_request public.mobile_api_idempotency%ROWTYPE;
  v_inserted_claim uuid;
  v_user public.users%ROWTYPE;
  v_snapshot public.daily_snapshots%ROWTYPE;
  v_anchor public.meal_logs%ROWTYPE;
  v_context jsonb;
  v_actual_state jsonb;
  v_typed_expected_state jsonb;
  v_expected_user public.users%ROWTYPE;
  v_expected_snapshot public.daily_snapshots%ROWTYPE;
  v_expected_items jsonb;
  v_quantity_item public.meal_logs%ROWTYPE;
  v_quantity_ratio double precision;
  v_quantity_rounded double precision[];
  v_before_snapshot jsonb;
  v_before_retained jsonb;
  v_after_retained jsonb;
  v_date date;
  v_snapshot_id uuid;
  v_timezone text;
  v_group_ids uuid[];
  v_before_ids uuid[];
  v_new_ids uuid[] := ARRAY[]::uuid[];
  v_remaining_group_ids uuid[];
  v_selected_count integer;
  v_changed_count integer;
  v_expected_inserted integer;
  v_registered jsonb;
  v_body jsonb;
  v_completed boolean;
BEGIN
  PERFORM private.assert_trusted_backend();

  -- Protocol identity precedes replay; no business/context/target/calculation guards here.
  IF p_user_id IS NULL OR p_record_id IS NULL
    OR p_request_method IS NULL OR p_request_method NOT IN ('PATCH', 'DELETE')
    OR p_request_route IS DISTINCT FROM '/api/mobile/v1/meal-records/' || p_record_id::text
    OR p_request_hash IS NULL OR p_request_hash !~ '^[0-9a-f]{64}$'
    OR p_idempotency_key IS NULL OR char_length(p_idempotency_key) NOT BETWEEN 8 AND 128
    OR p_idempotency_key !~ '^[A-Za-z0-9._:-]+$'
    OR p_request_id IS NULL OR char_length(p_request_id) NOT BETWEEN 1 AND 128 THEN
    RAISE EXCEPTION 'mobile meal request identity is invalid' USING ERRCODE = '22023';
  END IF;

  IF NOT pg_try_advisory_xact_lock(hashtextextended(
    'mobile-confirmed-meal:' || p_user_id::text || ':' || p_idempotency_key, 0
  )) THEN
    RETURN jsonb_build_object('action', 'in_progress');
  END IF;

  SELECT * INTO v_request FROM public.mobile_api_idempotency
  WHERE user_id = p_user_id AND idempotency_key = p_idempotency_key FOR UPDATE NOWAIT;
  IF NOT FOUND THEN
    v_now := clock_timestamp();
    INSERT INTO public.mobile_api_idempotency (
      user_id, idempotency_key, request_method, request_route, request_hash,
      created_at, updated_at, expires_at
    ) VALUES (
      p_user_id, p_idempotency_key, p_request_method, p_request_route, p_request_hash,
      v_now, v_now, v_now + interval '24 hours'
    ) ON CONFLICT (user_id, idempotency_key) DO NOTHING RETURNING id INTO v_inserted_claim;
    SELECT * INTO v_request FROM public.mobile_api_idempotency
    WHERE user_id = p_user_id AND idempotency_key = p_idempotency_key FOR UPDATE NOWAIT;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'mobile meal request disappeared' USING ERRCODE = '40001';
    END IF;
  END IF;

  IF v_request.request_method IS DISTINCT FROM p_request_method
    OR v_request.request_route IS DISTINCT FROM p_request_route
    OR v_request.request_hash IS DISTINCT FROM p_request_hash THEN
    RETURN jsonb_build_object('action', 'conflict');
  END IF;
  -- Completed identity wins over expiry, absent targets, closed day, or changed country.
  IF v_request.state = 'completed' THEN
    RETURN jsonb_build_object('action', 'replay',
      'response_status', v_request.response_status, 'response_body', v_request.response_body);
  END IF;
  v_now := clock_timestamp();
  IF v_inserted_claim IS NULL AND v_request.state = 'processing'
    AND v_request.updated_at > v_now - interval '10 minutes' THEN
    RETURN jsonb_build_object('action', 'in_progress');
  END IF;
  IF v_inserted_claim IS NULL THEN
    UPDATE public.mobile_api_idempotency SET state = 'processing', response_status = NULL,
      response_body = NULL, attempt_count = attempt_count + 1,
      updated_at = v_now, expires_at = v_now + interval '24 hours'
    WHERE id = v_request.id;
  END IF;

  -- These are operation guards only for a fresh, not-yet-completed mutation.
  IF p_expected_version IS NULL OR p_expected_version !~ '^v1:[0-9a-f]{64}$'
    OR p_expected_state IS NULL OR jsonb_typeof(p_expected_state) IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_expected_state->'context') IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_expected_state->'snapshot') IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_expected_state->'items') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'mobile meal expected state is invalid' USING ERRCODE = '22023';
  END IF;
  IF COALESCE(cardinality(p_item_ids), 0) NOT BETWEEN 1 AND 30
    OR array_ndims(p_item_ids) IS DISTINCT FROM 1
    OR array_position(p_item_ids, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'mobile meal selection is invalid' USING ERRCODE = '22023';
  END IF;
  SELECT count(DISTINCT id)::integer INTO v_selected_count FROM unnest(p_item_ids) AS selected(id);
  IF v_selected_count <> cardinality(p_item_ids) THEN
    RAISE EXCEPTION 'mobile meal ids must be unique' USING ERRCODE = '22023';
  END IF;
  IF p_request_method = 'PATCH' AND (
    v_selected_count <> 1 OR p_item_ids[1] IS DISTINCT FROM p_record_id
  ) THEN
    RAISE EXCEPTION 'mobile meal PATCH edits one anchored food item' USING ERRCODE = '22023';
  END IF;
  IF p_request_method = 'DELETE' AND (p_calculated_items IS NOT NULL
    OR p_nutrition_mode IS NOT NULL OR p_quantity_change IS NOT NULL) THEN
    RAISE EXCEPTION 'mobile meal DELETE cannot contain replacement calculation' USING ERRCODE = '22023';
  END IF;
  IF p_request_method = 'PATCH' AND (p_nutrition_mode IS NULL
    OR p_nutrition_mode NOT IN ('quantity_only', 'recalculated')
    OR (p_nutrition_mode = 'recalculated' AND p_quantity_change IS NOT NULL)) THEN
    RAISE EXCEPTION 'mobile meal backend nutrition mode is invalid' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_user FROM public.users WHERE id = p_user_id FOR SHARE NOWAIT;
  IF NOT FOUND OR v_user.status::text IS DISTINCT FROM 'active'
    OR v_user.auth_user_id IS NULL
    OR v_user.auth_user_id::text IS DISTINCT FROM p_expected_state->'context'->>'auth_user_id' THEN
    RAISE EXCEPTION 'mobile meal authenticated context changed' USING ERRCODE = '40001';
  END IF;
  v_context := jsonb_build_object('id', v_user.id, 'auth_user_id', v_user.auth_user_id,
    'country', v_user.country, 'country_confirmed', v_user.country_confirmed,
    'timezone', v_user.timezone, 'status', v_user.status, 'wpp', v_user.wpp,
    'updated_at', v_user.updated_at);
  -- Reject unknown/missing keys before typed conversion. No timestamp precision is discarded.
  IF (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(p_expected_state) AS keys(key))
      IS DISTINCT FROM ARRAY['context', 'items', 'snapshot']::text[]
    OR (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(p_expected_state->'context') AS keys(key))
      IS DISTINCT FROM (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(v_context) AS keys(key)) THEN
    RAISE EXCEPTION 'mobile meal expected context keys differ' USING ERRCODE = '22023';
  END IF;
  v_expected_user := jsonb_populate_record(NULL::public.users, p_expected_state->'context');
  IF v_context IS DISTINCT FROM jsonb_build_object('id', v_expected_user.id,
    'auth_user_id', v_expected_user.auth_user_id, 'country', v_expected_user.country,
    'country_confirmed', v_expected_user.country_confirmed, 'timezone', v_expected_user.timezone,
    'status', v_expected_user.status, 'wpp', v_expected_user.wpp, 'updated_at', v_expected_user.updated_at) THEN
    RAISE EXCEPTION 'mobile meal official context changed' USING ERRCODE = '40001';
  END IF;
  IF p_request_method = 'PATCH' AND p_nutrition_mode = 'recalculated' AND (
    NOT v_user.country_confirmed OR NULLIF(btrim(v_user.country), '') IS NULL
  ) THEN
    RAISE EXCEPTION 'mobile meal confirmed country required' USING ERRCODE = '22023';
  END IF;
  v_timezone := v_user.timezone;
  IF v_timezone IS NULL OR NOT private.timezone_name_exists(v_timezone) THEN
    RAISE EXCEPTION 'mobile meal official timezone required' USING ERRCODE = '22023';
  END IF;
  -- wpp never blocks this authenticated API. Country is required only for fresh catalog calculation.
  v_date := (p_expected_state->'snapshot'->>'date')::date;
  v_snapshot_id := (p_expected_state->'snapshot'->>'id')::uuid;
  IF v_date IS NULL OR v_snapshot_id IS NULL THEN
    RAISE EXCEPTION 'mobile meal snapshot identity is invalid' USING ERRCODE = '22023';
  END IF;
  -- Same owner:date lock as existing base/scoped registration, before snapshot locks.
  IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_date::text, 0)) THEN
    RAISE EXCEPTION 'mobile meal date is busy' USING ERRCODE = '55P03';
  END IF;
  SELECT * INTO v_snapshot FROM public.daily_snapshots
  WHERE id = v_snapshot_id AND user_id = p_user_id AND date = v_date FOR UPDATE NOWAIT;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'mobile meal snapshot changed' USING ERRCODE = '40001';
  END IF;
  IF (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(p_expected_state->'snapshot') AS keys(key))
    IS DISTINCT FROM (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(to_jsonb(v_snapshot)) AS keys(key)) THEN
    RAISE EXCEPTION 'mobile meal expected snapshot keys differ' USING ERRCODE = '22023';
  END IF;
  v_expected_snapshot := jsonb_populate_record(NULL::public.daily_snapshots, p_expected_state->'snapshot');
  -- UUID order, including remaining rows used by the existing sum(snapshot_id) formula.
  PERFORM 1 FROM public.meal_logs WHERE snapshot_id = v_snapshot_id ORDER BY id FOR UPDATE NOWAIT;
  IF EXISTS (SELECT 1 FROM public.meal_logs WHERE snapshot_id = v_snapshot_id AND user_id <> p_user_id) THEN
    RAISE EXCEPTION 'mobile meal snapshot contains foreign-owner rows' USING ERRCODE = '40001';
  END IF;
  SELECT * INTO v_anchor FROM public.meal_logs
  WHERE id = p_record_id AND user_id = p_user_id AND snapshot_id = v_snapshot_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'mobile meal anchor changed' USING ERRCODE = '40001';
  END IF;
  IF jsonb_array_length(p_expected_state->'items') NOT BETWEEN 1 AND 30 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_expected_state->'items') AS expected(item)
    WHERE jsonb_typeof(item) IS DISTINCT FROM 'object'
  ) THEN
    RAISE EXCEPTION 'mobile meal expected full rows are invalid' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_expected_state->'items') AS expected(item)
    WHERE (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(item) AS keys(key))
      IS DISTINCT FROM (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(to_jsonb(v_anchor)) AS keys(key))
  ) THEN
    RAISE EXCEPTION 'mobile meal expected full row keys differ' USING ERRCODE = '22023';
  END IF;
  SELECT COALESCE(jsonb_agg(to_jsonb(jsonb_populate_record(NULL::public.meal_logs, item))
    ORDER BY (item->>'id')::uuid), '[]'::jsonb) INTO v_expected_items
  FROM jsonb_array_elements(p_expected_state->'items') AS expected(item);
  SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO v_group_ids
  FROM public.meal_logs WHERE user_id = p_user_id AND snapshot_id = v_snapshot_id
    AND ((v_anchor.raw_provider_message_id IS NULL AND id = p_record_id)
      OR (v_anchor.raw_provider_message_id IS NOT NULL
        AND raw_provider_message_id = v_anchor.raw_provider_message_id));
  IF cardinality(v_group_ids) NOT BETWEEN 1 AND 30 OR NOT (p_item_ids <@ v_group_ids) THEN
    RAISE EXCEPTION 'mobile meal official group selection changed' USING ERRCODE = '40001';
  END IF;
  SELECT jsonb_build_object('context', v_context, 'snapshot', to_jsonb(v_snapshot),
    'items', COALESCE(jsonb_agg(to_jsonb(meal) ORDER BY meal.id), '[]'::jsonb))
  INTO v_actual_state FROM public.meal_logs AS meal WHERE meal.id = ANY(v_group_ids);
  v_typed_expected_state := jsonb_build_object('context', v_context,
    'snapshot', to_jsonb(v_expected_snapshot), 'items', v_expected_items);
  IF v_actual_state IS DISTINCT FROM v_typed_expected_state THEN
    RAISE EXCEPTION 'mobile meal version state changed' USING ERRCODE = '40001';
  END IF;
  -- Authoritative clock after locks. Snapshot date AND every group timestamp must match.
  v_now := clock_timestamp();
  IF v_snapshot.day_closed OR v_date IS DISTINCT FROM (v_now AT TIME ZONE v_timezone)::date
    OR EXISTS (SELECT 1 FROM public.meal_logs WHERE id = ANY(v_group_ids)
      AND (consumed_at AT TIME ZONE v_timezone)::date IS DISTINCT FROM v_date) THEN
    RAISE EXCEPTION 'mobile meal current open local day required' USING ERRCODE = '40001';
  END IF;
  v_before_snapshot := to_jsonb(v_snapshot);
  SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]),
    COALESCE(jsonb_agg(to_jsonb(meal) ORDER BY id) FILTER (WHERE NOT (id = ANY(p_item_ids))), '[]'::jsonb)
  INTO v_before_ids, v_before_retained FROM public.meal_logs AS meal WHERE snapshot_id = v_snapshot_id;

  IF p_request_method = 'PATCH' THEN
    IF p_calculated_items IS NULL OR jsonb_typeof(p_calculated_items) IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'mobile meal backend calculated items required' USING ERRCODE = '22023';
    END IF;
    v_expected_inserted := jsonb_array_length(p_calculated_items);
    IF cardinality(v_group_ids) - v_selected_count + v_expected_inserted > 30 THEN
      RAISE EXCEPTION 'mobile meal resulting group exceeds30items' USING ERRCODE = '22023';
    END IF;
    IF v_expected_inserted NOT BETWEEN 1 AND 30 OR EXISTS (
      SELECT 1 FROM jsonb_to_recordset(p_calculated_items) AS item(source text)
      WHERE (p_nutrition_mode = 'recalculated' AND item.source IS NULL)
        OR item.source IN ('no_match', 'composite_rejected', 'category_mismatch', 'protein_mismatch')
    ) THEN
      RAISE EXCEPTION 'mobile meal nutrition unresolved' USING ERRCODE = '22023';
    END IF;
    IF p_nutrition_mode = 'quantity_only' THEN
      -- The mode/proof are authenticated backend values, never client request fields.
      -- Compare to the official anchor AFTER whole-state/version/context locks.
      IF v_expected_inserted <> 1 OR p_quantity_change IS NULL
        OR jsonb_typeof(p_quantity_change) IS DISTINCT FROM 'object'
        OR (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(p_quantity_change) AS keys(key))
          IS DISTINCT FROM ARRAY['quantity_g']::text[]
        OR jsonb_typeof(p_quantity_change->'quantity_g') IS DISTINCT FROM 'number'
        OR jsonb_typeof(p_calculated_items->0) IS DISTINCT FROM 'object'
        OR (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(p_calculated_items->0) AS keys(key))
          IS DISTINCT FROM ARRAY['carbs_g', 'confidence', 'fat_g', 'food_db_id', 'food_name',
            'kcal', 'protein_g', 'quantity_g', 'source']::text[] THEN
        RAISE EXCEPTION 'mobile meal quantity proof is invalid' USING ERRCODE = '22023';
      END IF;
      IF EXISTS (SELECT 1 FROM unnest(ARRAY['quantity_g', 'kcal', 'protein_g', 'carbs_g', 'fat_g']) AS fields(field)
        WHERE jsonb_typeof((p_calculated_items->0)->field) IS DISTINCT FROM 'number') THEN
        RAISE EXCEPTION 'mobile meal quantity nutrients must be numeric' USING ERRCODE = '22023';
      END IF;
      v_quantity_item := jsonb_populate_record(NULL::public.meal_logs, p_calculated_items->0);
      IF v_anchor.quantity_g IS NULL OR v_anchor.quantity_g <= 0 OR v_anchor.quantity_g > 9999
        OR v_anchor.kcal IS NULL OR v_anchor.kcal < 0 OR v_anchor.kcal > 99999
        OR v_anchor.protein_g IS NULL OR v_anchor.protein_g < 0 OR v_anchor.protein_g > 9999
        OR v_anchor.carbs_g IS NULL OR v_anchor.carbs_g < 0 OR v_anchor.carbs_g > 9999
        OR v_anchor.fat_g IS NULL OR v_anchor.fat_g < 0 OR v_anchor.fat_g > 9999
        OR v_anchor.kcal > v_anchor.quantity_g * 9.5 + 5
        OR v_anchor.protein_g + v_anchor.carbs_g + v_anchor.fat_g > v_anchor.quantity_g * 1.1 + 5
        OR (v_anchor.source IN ('canonical_exact', 'canonical_fuzzy') AND v_anchor.food_db_id IS NULL)
        OR v_anchor.source IN ('no_match', 'composite_rejected', 'category_mismatch', 'protein_mismatch')
        OR v_quantity_item.food_name IS DISTINCT FROM v_anchor.food_name
        OR v_quantity_item.source IS DISTINCT FROM v_anchor.source
        OR v_quantity_item.food_db_id IS DISTINCT FROM v_anchor.food_db_id
        OR v_quantity_item.confidence IS DISTINCT FROM v_anchor.confidence
        OR v_quantity_item.quantity_g IS NULL OR v_quantity_item.quantity_g <= 0 OR v_quantity_item.quantity_g > 9999
        OR v_quantity_item.quantity_g IS DISTINCT FROM (p_quantity_change->>'quantity_g')::numeric
        OR v_quantity_item.quantity_g IS DISTINCT FROM ((p_calculated_items->0)->>'quantity_g')::numeric THEN
        RAISE EXCEPTION 'mobile meal quantity provenance changed' USING ERRCODE = '22023';
      END IF;
      -- Existing JS helper: ratio binary64, round((value+EPSILON)*10^d)/10^d.
      -- For nonnegative x, use floor(x)+(fraction>=0.5), not floor(x+0.5) with its extra rounding.
      -- Exact JS/PG goldens remain a REQUIRED runtime gate; no equivalence is claimed here.
      v_quantity_ratio := v_quantity_item.quantity_g::double precision / v_anchor.quantity_g::double precision;
      SELECT array_agg((floor(value) + CASE WHEN value - floor(value) >= 0.5 THEN 1 ELSE 0 END)
        / CASE WHEN ordinal = 1 THEN 10 ELSE 100 END ORDER BY ordinal)
      INTO v_quantity_rounded
      FROM unnest(ARRAY[
        (v_anchor.kcal::double precision * v_quantity_ratio + 2.220446049250313e-16::double precision) * 10,
        (v_anchor.protein_g::double precision * v_quantity_ratio + 2.220446049250313e-16::double precision) * 100,
        (v_anchor.carbs_g::double precision * v_quantity_ratio + 2.220446049250313e-16::double precision) * 100,
        (v_anchor.fat_g::double precision * v_quantity_ratio + 2.220446049250313e-16::double precision) * 100
      ]) WITH ORDINALITY AS scaled(value, ordinal);
      IF v_quantity_item.kcal::double precision IS DISTINCT FROM
          v_quantity_rounded[1]
        OR v_quantity_item.protein_g::double precision IS DISTINCT FROM
          v_quantity_rounded[2]
        OR v_quantity_item.carbs_g::double precision IS DISTINCT FROM
          v_quantity_rounded[3]
        OR v_quantity_item.fat_g::double precision IS DISTINCT FROM
          v_quantity_rounded[4] THEN
        RAISE EXCEPTION 'mobile meal quantity proportional values differ' USING ERRCODE = '22023';
      END IF;
    END IF;
    v_registered := public.register_meal_atomic_scoped(
      p_user_id => p_user_id, p_date => v_date, p_meal_type => v_anchor.meal_type,
      p_items => p_calculated_items, p_replace => true, p_replace_meal_types => NULL,
      p_consumed_at => v_anchor.consumed_at, p_provider_message_id => v_anchor.raw_provider_message_id,
      p_calories_target => v_snapshot.calories_target, p_protein_target => v_snapshot.protein_target,
      p_replace_log_ids => p_item_ids
    );
    IF (v_registered->>'replaced_count')::integer IS DISTINCT FROM 1
      OR (v_registered->>'inserted_count')::integer IS DISTINCT FROM v_expected_inserted
      OR (v_registered->>'snapshot_id')::uuid IS DISTINCT FROM v_snapshot_id THEN
      RAISE EXCEPTION 'mobile meal scoped replacement incomplete' USING ERRCODE = '40001';
    END IF;
    SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO v_new_ids
    FROM public.meal_logs WHERE snapshot_id = v_snapshot_id AND NOT (id = ANY(v_before_ids));
    IF cardinality(v_new_ids) IS DISTINCT FROM v_expected_inserted THEN
      RAISE EXCEPTION 'mobile meal official replacement ids incomplete' USING ERRCODE = '40001';
    END IF;
    IF EXISTS (SELECT 1 FROM public.meal_logs WHERE id = ANY(v_new_ids) AND (
      user_id IS DISTINCT FROM p_user_id OR snapshot_id IS DISTINCT FROM v_snapshot_id
      OR meal_type IS DISTINCT FROM v_anchor.meal_type OR consumed_at IS DISTINCT FROM v_anchor.consumed_at
      OR raw_provider_message_id IS DISTINCT FROM v_anchor.raw_provider_message_id
    )) THEN
      RAISE EXCEPTION 'mobile meal replacement headers changed' USING ERRCODE = '40001';
    END IF;
    UPDATE public.meal_logs SET image_url = v_anchor.image_url, raw_message_id = v_anchor.raw_message_id
    WHERE id = ANY(v_new_ids) AND user_id = p_user_id AND snapshot_id = v_snapshot_id;
    GET DIAGNOSTICS v_changed_count = ROW_COUNT;
    IF v_changed_count IS DISTINCT FROM v_expected_inserted THEN
      RAISE EXCEPTION 'mobile meal replacement origin incomplete' USING ERRCODE = '40001';
    END IF;
    IF p_nutrition_mode = 'quantity_only' AND EXISTS (
      SELECT 1 FROM public.meal_logs WHERE id = ANY(v_new_ids) AND (
        food_name IS DISTINCT FROM v_anchor.food_name OR source IS DISTINCT FROM v_anchor.source
        OR food_db_id IS DISTINCT FROM v_anchor.food_db_id OR confidence IS DISTINCT FROM v_anchor.confidence
        OR image_url IS DISTINCT FROM v_anchor.image_url OR raw_message_id IS DISTINCT FROM v_anchor.raw_message_id
        OR quantity_g IS DISTINCT FROM v_quantity_item.quantity_g OR kcal IS DISTINCT FROM v_quantity_item.kcal
        OR protein_g IS DISTINCT FROM v_quantity_item.protein_g OR carbs_g IS DISTINCT FROM v_quantity_item.carbs_g
        OR fat_g IS DISTINCT FROM v_quantity_item.fat_g
      )
    ) THEN
      RAISE EXCEPTION 'mobile meal quantity publication changed' USING ERRCODE = '40001';
    END IF;
  ELSE
    DELETE FROM public.meal_logs WHERE id = ANY(p_item_ids) AND user_id = p_user_id AND snapshot_id = v_snapshot_id;
    GET DIAGNOSTICS v_changed_count = ROW_COUNT;
    IF v_changed_count IS DISTINCT FROM v_selected_count THEN
      RAISE EXCEPTION 'mobile meal finite delete incomplete' USING ERRCODE = '40001';
    END IF;
  END IF;

  -- The existing official rounding/formulas; all other snapshot columns remain untouched.
  UPDATE public.daily_snapshots AS snapshot SET calories_consumed = totals.calories_consumed,
    protein_g = totals.protein_g, carbs_g = totals.carbs_g, fat_g = totals.fat_g,
    updated_at = clock_timestamp()
  FROM (SELECT round(COALESCE(sum(kcal), 0))::integer AS calories_consumed,
    round(COALESCE(sum(protein_g), 0), 2) AS protein_g,
    round(COALESCE(sum(carbs_g), 0), 2) AS carbs_g,
    round(COALESCE(sum(fat_g), 0), 2) AS fat_g
    FROM public.meal_logs WHERE snapshot_id = v_snapshot_id) AS totals
  WHERE snapshot.id = v_snapshot_id AND snapshot.user_id = p_user_id;
  GET DIAGNOSTICS v_changed_count = ROW_COUNT;
  IF v_changed_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'mobile meal snapshot publication incomplete' USING ERRCODE = '40001';
  END IF;
  SELECT * INTO v_snapshot FROM public.daily_snapshots WHERE id = v_snapshot_id;
  IF (to_jsonb(v_snapshot) - ARRAY['calories_consumed', 'protein_g', 'carbs_g', 'fat_g', 'daily_balance', 'updated_at'])
    IS DISTINCT FROM (v_before_snapshot - ARRAY['calories_consumed', 'protein_g', 'carbs_g', 'fat_g', 'daily_balance', 'updated_at']) THEN
    RAISE EXCEPTION 'mobile meal unrelated snapshot columns changed' USING ERRCODE = '40001';
  END IF;
  SELECT COALESCE(jsonb_agg(to_jsonb(meal) ORDER BY id), '[]'::jsonb) INTO v_after_retained
  FROM public.meal_logs AS meal WHERE snapshot_id = v_snapshot_id
    AND id = ANY(v_before_ids) AND NOT (id = ANY(p_item_ids));
  IF v_after_retained IS DISTINCT FROM v_before_retained THEN
    RAISE EXCEPTION 'mobile meal untouched rows changed' USING ERRCODE = '40001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.meal_logs WHERE id = ANY(p_item_ids)) THEN
    RAISE EXCEPTION 'mobile meal selected ids still present' USING ERRCODE = '40001';
  END IF;
  v_now := clock_timestamp();
  IF (v_now AT TIME ZONE v_timezone)::date IS DISTINCT FROM v_date THEN
    RAISE EXCEPTION 'mobile meal local date changed before completion' USING ERRCODE = '40001';
  END IF;
  SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO v_remaining_group_ids
  FROM public.meal_logs WHERE user_id = p_user_id AND snapshot_id = v_snapshot_id
    AND ((v_anchor.raw_provider_message_id IS NULL AND id = ANY(v_new_ids))
      OR (v_anchor.raw_provider_message_id IS NOT NULL
        AND raw_provider_message_id = v_anchor.raw_provider_message_id));
  -- Public receipt allowlist accepted by root; method/status/owner stay in HTTP/ledger/auth.
  v_body := jsonb_build_object('data', jsonb_build_object(
    'record_id', p_record_id, 'operation', CASE WHEN p_request_method = 'PATCH' THEN 'updated' ELSE 'deleted' END,
    'removed_item_ids', to_jsonb(p_item_ids), 'new_item_ids', to_jsonb(v_new_ids),
    'next_record_id', CASE WHEN p_request_method = 'PATCH' THEN v_new_ids[1]
      ELSE v_remaining_group_ids[1] END,
    'snapshot', jsonb_build_object('id', v_snapshot.id, 'date', v_snapshot.date,
      'calories_consumed', v_snapshot.calories_consumed,
      'protein_g', v_snapshot.protein_g, 'carbs_g', v_snapshot.carbs_g, 'fat_g', v_snapshot.fat_g,
      'daily_balance', v_snapshot.daily_balance)),
    'meta', jsonb_build_object('api_version', 'v1', 'request_id', p_request_id));
  v_completed := public.complete_mobile_api_request(v_request.id, p_user_id, 200, v_body);
  IF v_completed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'mobile meal receipt completion failed' USING ERRCODE = '40001';
  END IF;
  RETURN jsonb_build_object('action', 'completed', 'response_status', 200, 'response_body', v_body);
END;
$function$;

CREATE OR REPLACE FUNCTION public.reset_mobile_inactive_streak_atomic(p_user_id uuid, p_expected_timezone text, p_expected_progress jsonb, p_expected_latest_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
 SET lock_timeout TO '2000ms'
AS $function$
DECLARE
  v_user public.users%ROWTYPE;
  v_progress public.user_progress%ROWTYPE;
  v_expected public.user_progress%ROWTYPE;
  v_now timestamptz;
  v_today date;
  v_start timestamptz;
  v_latest date;
  v_gap integer;
  v_refusal jsonb := jsonb_build_object('applied',false,'user_id',p_user_id);
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR p_expected_latest_date IS NULL OR
    p_expected_timezone IS NULL OR p_expected_timezone = '' OR
    jsonb_typeof(p_expected_progress) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'invalid mobile inactivity context' USING ERRCODE='22023';
  END IF;
  SELECT * INTO v_user FROM public.users WHERE id=p_user_id FOR SHARE NOWAIT;
  IF NOT FOUND OR v_user.status::text IS DISTINCT FROM 'active' OR v_user.wpp IS NOT NULL
    OR v_user.timezone IS DISTINCT FROM p_expected_timezone
    OR NOT private.timezone_name_exists(v_user.timezone) THEN
    RETURN v_refusal || jsonb_build_object('reason','context_changed');
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text || ':daily-close',0)) THEN
    RAISE EXCEPTION 'mobile inactivity busy' USING ERRCODE='55P03';
  END IF;
  SELECT * INTO v_progress FROM public.user_progress WHERE user_id=p_user_id FOR UPDATE NOWAIT;
  IF NOT FOUND OR NOT p_expected_progress ?& ARRAY['current_streak','last_active_date','updated_at']
    OR (p_expected_progress - ARRAY['current_streak','last_active_date','updated_at']) <> '{}'::jsonb THEN
    RETURN v_refusal || jsonb_build_object('reason','progress_changed');
  END IF;
  v_expected := jsonb_populate_record(NULL::public.user_progress,p_expected_progress);
  IF v_progress.current_streak IS DISTINCT FROM v_expected.current_streak OR
    v_progress.last_active_date IS DISTINCT FROM v_expected.last_active_date OR
    v_progress.updated_at IS DISTINCT FROM v_expected.updated_at THEN
    RETURN v_refusal || jsonb_build_object('reason','progress_changed');
  END IF;
  v_now := clock_timestamp();
  v_today := (v_now AT TIME ZONE v_user.timezone)::date;
  v_start := v_today::timestamp AT TIME ZONE v_user.timezone;
  v_latest := v_today - CASE WHEN v_now-v_start >= interval '30 minutes' THEN 1 ELSE 2 END;
  IF v_latest IS DISTINCT FROM p_expected_latest_date THEN
    RETURN v_refusal || jsonb_build_object('reason','context_changed');
  END IF;
  v_gap := v_latest-v_progress.last_active_date;
  IF v_progress.current_streak <= 0 OR v_progress.last_active_date IS NULL OR v_gap < 2 THEN
    RETURN v_refusal || jsonb_build_object('reason','not_inactive');
  END IF;
  UPDATE public.user_progress SET current_streak=0,updated_at=v_now WHERE user_id=p_user_id;
  RETURN jsonb_build_object('applied',true,'user_id',p_user_id,
    'previous_streak',v_progress.current_streak,'last_active_date',v_progress.last_active_date,
    'gap_days',v_gap,'latest_closable_date',v_latest);
END;
$function$;


DO $after$
DECLARE expected jsonb; actual text;
BEGIN
  FOR expected IN SELECT value FROM jsonb_array_elements($pins$[{"signature":"private.admit_conversation_intake_legacy_v2(uuid,uuid,jsonb)","body_md5":"211d938584b655534cd5bd1d3bbbfde5"},{"signature":"private.admit_mobile_clinical_legacy_generation_at(uuid,timestamp with time zone)","body_md5":"d0548e3052d492679d5b7b07082a1b2a"},{"signature":"private.apply_conversation_meal_edit(uuid,uuid,uuid,jsonb,jsonb,jsonb,text,jsonb,text,text)","body_md5":"4bd346b81a6369a8140d29088ed23cc9"},{"signature":"private.capture_mobile_clinical_context_at(uuid,text,uuid,timestamp with time zone)","body_md5":"6638dbabe0175e7b9b560e1a1e962362"},{"signature":"private.capture_mobile_clinical_day_close_at(uuid,date,date,text,timestamp with time zone)","body_md5":"c892b336320894dbc9d2a52d3b7b74c9"},{"signature":"private.capture_mobile_current_clinical_state_at(uuid,text,jsonb,jsonb,timestamp with time zone)","body_md5":"dcbecb6a34534b5abeef89386f806de6"},{"signature":"private.capture_mobile_registration_feedback_v2(uuid,uuid)","body_md5":"fc3305958a4915b134ee89ccdb4f6dd8"},{"signature":"private.capture_strength_week_source_at(uuid,uuid,text,text,smallint,uuid,timestamp with time zone,text,text,timestamp with time zone)","body_md5":"b8eeff0de9ca7fcaa8af8bbd09bcc4f3"},{"signature":"private.conversation_intake_context(uuid,uuid)","body_md5":"9b95f0bb34d3e4d77a9ba3c1582de5cb"},{"signature":"private.freeze_mobile_strength_week_target_at(uuid,uuid,text,date,jsonb,jsonb,timestamp with time zone)","body_md5":"77f5d5f2eb222e85d8c45737e11886f8"},{"signature":"private.journey_social_timezone(uuid,uuid)","body_md5":"313dd0fb90962014a8e7a3fac318f7cd"},{"signature":"private.mobile_clinical_calendar_base_at(uuid,uuid,uuid,timestamp with time zone,text,timestamp with time zone)","body_md5":"26e52737a19d2ec36858a99db8b8b307"},{"signature":"private.mobile_clinical_strength_week_origin(uuid,uuid)","body_md5":"a54a6d73cf6a4362ccf551bcbd8eb01e"},{"signature":"private.mobile_reevaluation_context_at(uuid,timestamp with time zone)","body_md5":"0a571a62f3e1dbb3ab6ebf45e3626ec5"},{"signature":"private.mobile_signup_clinical_safety_at(uuid,jsonb,timestamp with time zone)","body_md5":"e3e6b6075575cee277244659d02df9f2"},{"signature":"private.record_mobile_weight_at(uuid,numeric,text,timestamp with time zone,text,timestamp with time zone)","body_md5":"32f03e19632e57da222a436b130babbd"},{"signature":"private.register_workout_strength_core(uuid,uuid,text,text,jsonb,jsonb)","body_md5":"f2e5afab09a624516e86a6ce0e047ea0"},{"signature":"private.routine_user_timezone(uuid)","body_md5":"42dfce3b78cb516bd35e289a188e6409"},{"signature":"private.strength_week_context_snapshot(uuid,timestamp with time zone)","body_md5":"3f338c414f3c04caaefb0c2fcefbdac5"},{"signature":"private.strength_week_target_wire(private.strength_week_targets,private.strength_week_source_versions,private.strength_week_source_versions)","body_md5":"2db4caa27e584e61ce56349e4991b0a6"},{"signature":"private.training_execution_context_at(uuid,uuid,uuid,uuid,timestamp with time zone)","body_md5":"9c01f3aceb0d293d8a26cc69064c085d"},{"signature":"apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)","body_md5":"2f2617dd673fcadad7771c812df331e3"},{"signature":"apply_conversation_meal_placement(uuid,uuid,uuid,jsonb,jsonb)","body_md5":"122870e4a9ee813e0c3ede50d9214e92"},{"signature":"claim_flow_meal_gap_notice(uuid,uuid,text,date,text,meal_type_enum)","body_md5":"888dcb800f37db9c3ee9aac5e5b30bda"},{"signature":"complete_mobile_onboarding_atomic(uuid,jsonb)","body_md5":"6b0dffe3cae6562b09b232d20678b58b"},{"signature":"finalize_mobile_daily_close_atomic(uuid,uuid,text,integer,integer,integer,integer,integer,integer,text[],date,timestamp with time zone,text,jsonb,jsonb,jsonb)","body_md5":"cfeefdedd8008bc27e79886dbc9d44f6"},{"signature":"mutate_mobile_confirmed_meal(uuid,text,text,text,text,uuid,text,uuid[],jsonb,jsonb,text,jsonb,text)","body_md5":"0df9c2d489891070b6b7800d28ad185d"},{"signature":"reset_mobile_inactive_streak_atomic(uuid,text,jsonb,date)","body_md5":"3ec589c0a5b7e9ffed33ca0df63b5427"}]$pins$::jsonb) LOOP
    SELECT md5(prosrc) INTO actual FROM pg_proc WHERE oid=to_regprocedure(expected->>'signature');
    IF actual IS DISTINCT FROM expected->>'body_md5' THEN
      RAISE EXCEPTION 'timezone_name_cache_rewrite_mismatch: %', expected->>'signature' USING ERRCODE='55000';
    END IF;
  END LOOP;
END
$after$;
