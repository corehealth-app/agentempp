-- "Flow mais rápido" (09/12/2026), chave MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP.
-- Aditiva: uma função nova, só para o service role. Nenhuma tabela, função ou
-- permissão existente muda. Sem a chave ligada, ninguém chama esta função.
--
-- Faz numa ida só ao banco as leituras que a observação do escopo da conversa
-- fazia em cinco idas: admin, paciente, estado clínico atual (a MESMA função
-- get_mobile_current_clinical_state, com a época esperada) e de novo admin e
-- paciente. A checagem do token continua no serviço de login (Auth), antes e
-- depois desta chamada. O servidor decodifica a resposta na mesma ordem e com
-- os mesmos erros das leituras separadas.

DO $guard$
BEGIN
  IF to_regprocedure('public.get_mobile_current_clinical_state(uuid,text,jsonb,jsonb)') IS NULL
     OR to_regprocedure('private.assert_trusted_backend()') IS NULL
     OR to_regclass('public.admin_users') IS NULL
     OR to_regclass('public.users') IS NULL THEN
    RAISE EXCEPTION 'observe_conversation_scope_v1_dependencies_missing' USING ERRCODE = '55000';
  END IF;
  IF to_regprocedure('public.observe_conversation_scope_v1(uuid,uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'observe_conversation_scope_v1_already_exists' USING ERRCODE = '55000';
  END IF;
END
$guard$;

CREATE FUNCTION public.observe_conversation_scope_v1(
  p_auth_user_id uuid,
  p_owner_id uuid,
  p_expected_epoch uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_admin boolean;
  v_patient jsonb;
  v_clinical jsonb;
  v_admin_after boolean;
  v_patient_after jsonb;
  _transport_message text;
  _transport_detail text;
  _transport_hint text;
BEGIN
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_auth_user_id IS NULL OR p_owner_id IS NULL OR p_expected_epoch IS NULL THEN
    RAISE EXCEPTION 'invalid_conversation_scope_observation' USING ERRCODE = '22023';
  END IF;

  -- Each statement reads its own committed snapshot (READ COMMITTED), in the
  -- same order as the separate reads it replaces.
  v_admin := EXISTS (SELECT 1 FROM public.admin_users AS a WHERE a.id = p_auth_user_id);
  SELECT jsonb_build_object(
           'id', u.id, 'authUserId', u.auth_user_id, 'email', u.email, 'name', u.name,
           'locale', u.locale, 'timezone', u.timezone, 'country', u.country,
           'countryConfirmed', u.country_confirmed, 'status', u.status)
    INTO v_patient
    FROM public.users AS u
   WHERE u.auth_user_id = p_auth_user_id;

  -- A refused mapping never reads the clinical state.
  IF v_admin OR v_patient IS NULL
     OR (v_patient ->> 'id') IS DISTINCT FROM p_owner_id::text
     OR (v_patient ->> 'status') IS DISTINCT FROM 'active' THEN
    RETURN jsonb_build_object(
      'schema', 'conversation.scope-observation.v1',
      'admin', v_admin, 'patient', v_patient, 'clinical', NULL,
      'admin_after', NULL, 'patient_after', NULL);
  END IF;

  v_clinical := public.get_mobile_current_clinical_state(
    p_owner_id, 'profile', NULL, jsonb_build_object('epoch', p_expected_epoch));

  v_admin_after := EXISTS (SELECT 1 FROM public.admin_users AS a WHERE a.id = p_auth_user_id);
  SELECT jsonb_build_object(
           'id', u.id, 'authUserId', u.auth_user_id, 'email', u.email, 'name', u.name,
           'locale', u.locale, 'timezone', u.timezone, 'country', u.country,
           'countryConfirmed', u.country_confirmed, 'status', u.status)
    INTO v_patient_after
    FROM public.users AS u
   WHERE u.auth_user_id = p_auth_user_id;

  RETURN jsonb_build_object(
    'schema', 'conversation.scope-observation.v1',
    'admin', v_admin, 'patient', v_patient, 'clinical', v_clinical,
    'admin_after', v_admin_after, 'patient_after', v_patient_after);
END;
EXCEPTION WHEN serialization_failure THEN
  -- Same PostgREST translation as get_mobile_current_clinical_state: only the
  -- RPC named by the server-owned request context answers 40001 as 409.
  IF current_setting('request.path', true) = '/rpc/observe_conversation_scope_v1'
      AND current_setting('request.method', true) IN ('POST', 'GET', 'HEAD') THEN
    GET STACKED DIAGNOSTICS _transport_message = MESSAGE_TEXT,
      _transport_detail = PG_EXCEPTION_DETAIL, _transport_hint = PG_EXCEPTION_HINT;
    RAISE SQLSTATE 'PGRST' USING
      MESSAGE = jsonb_build_object('code', '40001', 'message', _transport_message,
        'details', nullif(_transport_detail, ''), 'hint', nullif(_transport_hint, ''))::text,
      DETAIL = '{"status":409,"headers":{}}';
  END IF;
  RAISE;
END;
$function$;

COMMENT ON FUNCTION public.observe_conversation_scope_v1(uuid, uuid, uuid) IS
  'Flow mais rápido: admin, paciente e estado clínico do escopo da conversa numa ida só. Só service role.';

REVOKE ALL ON FUNCTION public.observe_conversation_scope_v1(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.observe_conversation_scope_v1(uuid, uuid, uuid) TO service_role;
