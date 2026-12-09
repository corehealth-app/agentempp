-- C2 (W2, 2026-12-09): the Flow's food education comment written by a model,
-- stored ONCE per registration receipt. Rereading the conversation never calls
-- the model again and never changes the text. A refused, failed or late
-- generation is stored as `reviewed_template` (no text): readers use the
-- reviewed fixed text of the sealed receipt, exactly as before.
-- The sealed `registration.feedback.v3` receipt does not change.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE private.registration_education_v2 (
  user_id uuid NOT NULL,
  origin text NOT NULL,
  registration_id uuid NOT NULL,
  catalog_version text NOT NULL CHECK (catalog_version = 'registration.education.v2'),
  source text NOT NULL CHECK (source IN ('model', 'reviewed_template')),
  text text,
  model text CHECK (model IS NULL OR (char_length(model) BETWEEN 1 AND 200 AND model !~ '[[:cntrl:]]')),
  prompt_version text NOT NULL CHECK (char_length(prompt_version) BETWEEN 1 AND 100 AND prompt_version ~ '^[a-z0-9.-]+$'),
  refusal text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
  PRIMARY KEY (user_id, origin, registration_id),
  FOREIGN KEY (user_id, origin, registration_id)
    REFERENCES private.mobile_registration_feedback_v3 (user_id, origin, registration_id) ON DELETE CASCADE,
  CHECK (
    (source = 'model' AND refusal IS NULL AND model IS NOT NULL AND text IS NOT NULL
      AND char_length(text) BETWEEN 1 AND 700 AND btrim(text) = text
      -- The Flow never presents itself as the physician nor names the method.
      AND text !~* '(\mmpp\M|menescal|dr\.?[[:space:]]*roberto)')
    OR (source = 'reviewed_template' AND text IS NULL AND refusal ~ '^[a-z_]{1,40}$')
  )
);
CREATE INDEX registration_education_v2_recent ON private.registration_education_v2 (user_id, created_at DESC)
  WHERE source = 'model';
ALTER TABLE private.registration_education_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.registration_education_v2 FROM PUBLIC, anon, authenticated, service_role;

-- Immutable: only the cascade from the receipt (or the account) removes a row.
CREATE FUNCTION private.guard_registration_education_v2() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (
    SELECT 1 FROM private.mobile_registration_feedback_v3 f
    WHERE f.user_id = OLD.user_id AND f.origin = OLD.origin AND f.registration_id = OLD.registration_id
  ) THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'immutable_registration_education_v2' USING ERRCODE = '22023';
END $$;
CREATE TRIGGER immutable_registration_education_v2 BEFORE UPDATE OR DELETE ON private.registration_education_v2
  FOR EACH ROW EXECUTE FUNCTION private.guard_registration_education_v2();

CREATE FUNCTION private.registration_education_v2_entry(e private.registration_education_v2) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object('origin', e.origin, 'registration_id', e.registration_id,
    'catalog_version', e.catalog_version, 'source', e.source, 'text', e.text, 'model', e.model,
    'prompt_version', e.prompt_version, 'refusal', e.refusal)
$$;

-- First writer wins, like the receipts. Returns the stored entry either way.
CREATE FUNCTION public.record_registration_education_v2(
  p_user_id uuid, p_origin text, p_registration_id uuid, p_entry jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog SET "TimeZone" = 'UTC' AS $$
DECLARE receipt private.mobile_registration_feedback_v3%ROWTYPE; stored private.registration_education_v2%ROWTYPE;
  inserted boolean := false;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR p_registration_id IS NULL OR p_origin IS NULL
    OR p_origin NOT IN ('pending_registration', 'conversation_workout')
    OR jsonb_typeof(p_entry) IS DISTINCT FROM 'object'
    OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_entry) k)
      IS DISTINCT FROM ARRAY['model', 'prompt_version', 'refusal', 'source', 'text']
    OR jsonb_typeof(p_entry->'source') IS DISTINCT FROM 'string'
    OR jsonb_typeof(p_entry->'prompt_version') IS DISTINCT FROM 'string'
    OR jsonb_typeof(p_entry->'text') NOT IN ('string', 'null')
    OR jsonb_typeof(p_entry->'model') NOT IN ('string', 'null')
    OR jsonb_typeof(p_entry->'refusal') NOT IN ('string', 'null') THEN
    RAISE EXCEPTION 'invalid_registration_education_v2' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id AND status = 'active') THEN
    RETURN '{"action":"absent"}';
  END IF;
  SELECT * INTO receipt FROM private.mobile_registration_feedback_v3
    WHERE user_id = p_user_id AND origin = p_origin AND registration_id = p_registration_id;
  IF NOT FOUND THEN RETURN '{"action":"absent"}'; END IF;
  -- A paused or unavailable guidance keeps its reviewed text: never a model text.
  IF p_entry->>'source' = 'model' AND receipt.feedback->>'guidance' IS DISTINCT FROM 'available' THEN
    RAISE EXCEPTION 'registration_education_v2_guidance_not_available' USING ERRCODE = '22023';
  END IF;
  INSERT INTO private.registration_education_v2 (user_id, origin, registration_id, catalog_version,
    source, text, model, prompt_version, refusal)
  VALUES (p_user_id, p_origin, p_registration_id, 'registration.education.v2', p_entry->>'source',
    p_entry->>'text', p_entry->>'model', p_entry->>'prompt_version', p_entry->>'refusal')
  ON CONFLICT DO NOTHING
  RETURNING true INTO inserted;
  SELECT * INTO stored FROM private.registration_education_v2
    WHERE user_id = p_user_id AND origin = p_origin AND registration_id = p_registration_id;
  RETURN jsonb_build_object('action', CASE WHEN inserted THEN 'recorded' ELSE 'existing' END,
    'entry', private.registration_education_v2_entry(stored));
END $$;

-- The stored entries for the receipts of one page (up to 100 keys).
CREATE FUNCTION public.read_registration_education_v2(p_user_id uuid, p_keys jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog SET "TimeZone" = 'UTC' AS $$
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL OR jsonb_typeof(p_keys) IS DISTINCT FROM 'array' OR jsonb_array_length(p_keys) > 100
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_keys) k
      WHERE jsonb_typeof(k) IS DISTINCT FROM 'object'
        OR (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(k) x) IS DISTINCT FROM ARRAY['origin', 'registration_id']
        OR k->>'origin' IS NULL OR k->>'origin' NOT IN ('pending_registration', 'conversation_workout')
        OR k->>'registration_id' IS NULL
        OR k->>'registration_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
    RAISE EXCEPTION 'invalid_registration_education_v2_read' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id AND status = 'active') THEN
    RETURN '[]';
  END IF;
  RETURN coalesce((
    SELECT jsonb_agg(private.registration_education_v2_entry(e) ORDER BY e.created_at, e.registration_id)
    FROM private.registration_education_v2 e
    WHERE e.user_id = p_user_id AND (e.origin, e.registration_id) IN (
      SELECT k->>'origin', (k->>'registration_id')::uuid FROM jsonb_array_elements(p_keys) k)
  ), '[]');
END $$;

-- The person's latest model texts, so the next comment can vary (up to 3).
CREATE FUNCTION public.read_recent_registration_education_v2(p_user_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog SET "TimeZone" = 'UTC' AS $$
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_user_id IS NULL THEN RAISE EXCEPTION 'invalid_registration_education_v2_read' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id AND status = 'active') THEN
    RETURN '[]';
  END IF;
  RETURN coalesce((
    SELECT jsonb_agg(r.text ORDER BY r.created_at DESC)
    FROM (SELECT e.text, e.created_at FROM private.registration_education_v2 e
      WHERE e.user_id = p_user_id AND e.source = 'model'
      ORDER BY e.created_at DESC LIMIT 3) r
  ), '[]');
END $$;

REVOKE ALL ON FUNCTION public.record_registration_education_v2(uuid, text, uuid, jsonb),
  public.read_registration_education_v2(uuid, jsonb),
  public.read_recent_registration_education_v2(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_registration_education_v2(uuid, text, uuid, jsonb),
  public.read_registration_education_v2(uuid, jsonb),
  public.read_recent_registration_education_v2(uuid) TO service_role;
REVOKE ALL ON FUNCTION private.guard_registration_education_v2(),
  private.registration_education_v2_entry(private.registration_education_v2) FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
