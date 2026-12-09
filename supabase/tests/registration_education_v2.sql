-- C2: comentário de educação gravado uma vez por recibo v3.
BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL timezone = 'UTC';
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
CREATE TEMP TABLE education_assertions(label text PRIMARY KEY) ON COMMIT DROP;
CREATE FUNCTION pg_temp.ok(value boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF value IS DISTINCT FROM true THEN RAISE EXCEPTION 'EDU_ASSERT:%', label; END IF;
  INSERT INTO education_assertions VALUES (label);
END $$;
CREATE FUNCTION pg_temp.fails(statement text, code text, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE statement;
  RAISE EXCEPTION 'EDU_ASSERT:% (no error)', label;
EXCEPTION WHEN OTHERS THEN
  IF SQLSTATE IS DISTINCT FROM code THEN RAISE EXCEPTION 'EDU_ASSERT:% (got % %)', label, SQLSTATE, SQLERRM; END IF;
  INSERT INTO education_assertions VALUES (label);
END $$;
-- A sealed v3 receipt, seeded directly (its own tests cover how it is made).
CREATE FUNCTION pg_temp.receipt(u uuid, r uuid, guidance text DEFAULT 'available') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.users(id, email, status, timezone, country, country_confirmed)
    VALUES (u, u::text || '@education-v2.invalid', 'active', 'UTC', 'BR', true) ON CONFLICT DO NOTHING;
  INSERT INTO public.pending_registrations(id, user_id, status, proposal, expires_at)
    VALUES (r, u, 'confirmed', '{"kind":"meal"}', clock_timestamp() + interval '1 day');
  INSERT INTO private.mobile_registration_feedback_v3(user_id, origin, registration_id, pending_id, event_hash, source_hash, feedback)
    VALUES (u, 'pending_registration', r, r, repeat('a', 64), repeat('b', 64),
      jsonb_build_object('schema', 'registration.feedback.v3', 'registration_id', r, 'guidance', guidance));
END $$;
CREATE FUNCTION pg_temp.entry(source text, body text, refusal text DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('source', source, 'text', body,
    'model', CASE WHEN source = 'model' THEN 'anthropic/claude-haiku-4.5' END,
    'prompt_version', 'flow-education.2026-12-09', 'refusal', refusal)
$$;

DO $$
DECLARE
  u uuid := 'e2000000-0000-4000-8000-000000000001';
  r uuid := 'e2000000-0000-4000-8000-000000000002';
  r2 uuid := 'e2000000-0000-4000-8000-000000000003';
  paused uuid := 'e2000000-0000-4000-8000-000000000004';
  other uuid := 'e2000000-0000-4000-8000-000000000005';
  other_r uuid := 'e2000000-0000-4000-8000-000000000006';
  text1 text := 'O frango desfiado trouxe 33 g de proteína para o almoço.' || chr(10) || chr(10) || 'A farofa pode vir numa porção menor.';
  v jsonb;
BEGIN
  PERFORM pg_temp.receipt(u, r);
  PERFORM pg_temp.receipt(u, r2);
  PERFORM pg_temp.receipt(u, paused, 'paused');
  PERFORM pg_temp.receipt(other, other_r);

  v := public.record_registration_education_v2(u, 'pending_registration', r, pg_temp.entry('model', text1));
  PERFORM pg_temp.ok(v->>'action' = 'recorded' AND v#>>'{entry,text}' = text1
    AND v#>>'{entry,catalog_version}' = 'registration.education.v2' AND v#>>'{entry,source}' = 'model', 'model text is recorded');
  v := public.record_registration_education_v2(u, 'pending_registration', r, pg_temp.entry('model', 'Outro texto sobre o frango.'));
  PERFORM pg_temp.ok(v->>'action' = 'existing' AND v#>>'{entry,text}' = text1, 'first writer wins: a second generation never replaces the text');
  v := public.record_registration_education_v2(u, 'pending_registration', r2, pg_temp.entry('reviewed_template', NULL, 'timeout'));
  PERFORM pg_temp.ok(v->>'action' = 'recorded' AND v#>'{entry,text}' = 'null' AND v#>>'{entry,refusal}' = 'timeout',
    'a refusal is recorded without text, so the reviewed text stays');
  v := public.record_registration_education_v2(u, 'pending_registration', r2, pg_temp.entry('model', text1));
  PERFORM pg_temp.ok(v->>'action' = 'existing' AND v#>>'{entry,source}' = 'reviewed_template', 'a late model text never replaces the recorded template');

  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', u, 'pending_registration', paused,
    pg_temp.entry('model', text1)), '22023', 'paused guidance never stores a model text');
  v := public.record_registration_education_v2(u, 'pending_registration', paused, pg_temp.entry('reviewed_template', NULL, 'clinical_pause'));
  PERFORM pg_temp.ok(v->>'action' = 'recorded', 'paused guidance records the reviewed template');

  PERFORM pg_temp.ok(public.record_registration_education_v2(u, 'pending_registration', other_r, pg_temp.entry('model', text1))->>'action' = 'absent',
    'another person''s receipt is absent');
  PERFORM pg_temp.ok(public.record_registration_education_v2(u, 'pending_registration', gen_random_uuid(), pg_temp.entry('model', text1))->>'action' = 'absent',
    'an unknown receipt is absent');
  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', other, 'pending_registration', other_r,
    pg_temp.entry('model', 'Pelo Método MPP, o frango é ótimo.')), '23514', 'the method name is refused by the table');
  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', other, 'pending_registration', other_r,
    pg_temp.entry('model', repeat('a', 701))), '23514', 'text over 700 characters is refused');
  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', other, 'pending_registration', other_r,
    pg_temp.entry('reviewed_template', 'texto', 'timeout')), '23514', 'a template entry never carries text');
  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', other, 'pending_registration', other_r,
    pg_temp.entry('model', text1) || '{"extra":1}'), '22023', 'unknown keys are refused');
  PERFORM pg_temp.fails(format('SELECT public.record_registration_education_v2(%L,%L,%L,%L)', other, 'conversation_meal', other_r,
    pg_temp.entry('model', text1)), '22023', 'unknown origin is refused');

  v := public.read_registration_education_v2(u, jsonb_build_array(
    jsonb_build_object('origin', 'pending_registration', 'registration_id', r),
    jsonb_build_object('origin', 'pending_registration', 'registration_id', r2),
    jsonb_build_object('origin', 'pending_registration', 'registration_id', other_r)));
  PERFORM pg_temp.ok(jsonb_array_length(v) = 2 AND v @> jsonb_build_array(jsonb_build_object('registration_id', r, 'text', text1)),
    'the page read returns only the owner''s entries');
  PERFORM pg_temp.ok(public.read_recent_registration_education_v2(u) = jsonb_build_array(text1), 'recent texts are model texts only');
  PERFORM pg_temp.fails(format('SELECT public.read_registration_education_v2(%L,%L)', u,
    jsonb_build_array(jsonb_build_object('origin', 'pending_registration'))), '22023', 'a read key needs origin and id');

  PERFORM pg_temp.fails(format('UPDATE private.registration_education_v2 SET text=%L WHERE registration_id=%L', 'x', r), '22023',
    'a stored text never changes');
  PERFORM pg_temp.fails(format('DELETE FROM private.registration_education_v2 WHERE registration_id=%L', r), '22023',
    'a stored text is not deleted alone');
  DELETE FROM public.users WHERE id = u;
  PERFORM pg_temp.ok(NOT EXISTS (SELECT 1 FROM private.registration_education_v2 WHERE user_id = u), 'account deletion removes the entries');
END $$;

DO $$
BEGIN
  PERFORM pg_temp.ok(
    has_function_privilege('service_role', 'public.record_registration_education_v2(uuid,text,uuid,jsonb)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.record_registration_education_v2(uuid,text,uuid,jsonb)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.read_registration_education_v2(uuid,jsonb)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.read_recent_registration_education_v2(uuid)', 'EXECUTE')
    AND NOT has_table_privilege('service_role', 'private.registration_education_v2', 'SELECT'),
    'only the backend reads and writes, through the functions');
END $$;
SELECT count(*) AS registration_education_assertions FROM education_assertions;
ROLLBACK;
