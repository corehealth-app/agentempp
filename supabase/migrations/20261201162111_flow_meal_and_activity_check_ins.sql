-- Extend the existing private Flow notice outbox and preserve all meal receipts.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE private.flow_meal_gap_devices
  ADD COLUMN activity_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN evening_enabled boolean NOT NULL DEFAULT true;

ALTER TABLE private.flow_meal_gap_notices
  DROP CONSTRAINT flow_meal_gap_notices_mode_check,
  DROP CONSTRAINT flow_meal_gap_notices_meal_type_check,
  ALTER COLUMN meal_type DROP NOT NULL,
  ADD CONSTRAINT flow_meal_gap_notices_mode_check CHECK (mode IN ('daytime', 'before_close', 'activity')),
  ADD CONSTRAINT flow_meal_gap_notices_meal_type_check CHECK (
    (mode = 'activity' AND meal_type IS NULL) OR (
      mode <> 'activity' AND meal_type IS NOT NULL AND
      meal_type::text IN ('cafe', 'almoco', 'lanche', 'jantar', 'ceia'))
  );
CREATE UNIQUE INDEX flow_meal_gap_one_activity
  ON private.flow_meal_gap_notices(user_id, local_date) WHERE mode = 'activity';

-- Legacy iOS clients keep using the six-argument registration. Only an
-- explicit setting from the new app enables the additional check-in.
CREATE OR REPLACE FUNCTION public.configure_flow_meal_gap_device(
  p_user_id uuid, p_device_id uuid, p_topic text, p_enabled boolean, p_daytime_enabled boolean
) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_enabled IS NULL OR p_daytime_enabled IS NULL OR p_topic IS NULL THEN
    RAISE EXCEPTION 'invalid flow meal gap preferences' USING ERRCODE = '22023';
  END IF;
  PERFORM 1 FROM public.mobile_devices
    WHERE id = p_device_id AND user_id = p_user_id AND (active OR NOT p_enabled)
    FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF NOT p_enabled THEN
    DELETE FROM private.flow_meal_gap_devices WHERE device_id = p_device_id AND user_id = p_user_id;
  ELSE
    INSERT INTO public.notification_preferences(user_id) VALUES (p_user_id) ON CONFLICT DO NOTHING;
    INSERT INTO private.flow_meal_gap_devices(device_id, user_id, topic, daytime_enabled)
    VALUES (p_device_id, p_user_id, p_topic, p_daytime_enabled)
    ON CONFLICT (device_id) DO UPDATE SET
      user_id = EXCLUDED.user_id, topic = EXCLUDED.topic,
      daytime_enabled = EXCLUDED.daytime_enabled, activity_enabled = false,
      evening_enabled = true, updated_at = clock_timestamp();
  END IF;
  RETURN true;
END $$;

CREATE FUNCTION public.register_flow_check_in_device(
  p_user_id uuid, p_installation_id text, p_apns_environment text, p_apns_token text,
  p_topic text, p_daytime_enabled boolean, p_activity_enabled boolean,
  p_evening_enabled boolean
) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  device uuid;
BEGIN
  PERFORM private.assert_trusted_backend();
  IF p_activity_enabled IS NULL OR p_evening_enabled IS NULL
    OR NOT (p_daytime_enabled OR p_activity_enabled OR p_evening_enabled) THEN
    RAISE EXCEPTION 'invalid Flow check-in preference' USING ERRCODE = '22023';
  END IF;
  device := public.register_flow_meal_gap_device(
    p_user_id, p_installation_id, p_apns_environment, p_apns_token, p_topic, p_daytime_enabled);
  UPDATE private.flow_meal_gap_devices SET activity_enabled = p_activity_enabled, evening_enabled = p_evening_enabled
    WHERE device_id = device AND user_id = p_user_id;
  RETURN device;
END $$;
REVOKE ALL ON FUNCTION public.register_flow_check_in_device(uuid,text,text,text,text,boolean,boolean,boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_flow_check_in_device(uuid,text,text,text,text,boolean,boolean,boolean)
  TO service_role;

-- Keep the legacy training day and delivery hour, but read the active plan
-- from the same source as the app, including plans confirmed in Flow.
CREATE FUNCTION private.flow_activity_check_in_due(
  p_user uuid, p_day date, p_local timestamp, p_now timestamptz, p_meta jsonb
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  WITH schedule AS (
    SELECT CASE WHEN p_meta->>'training_delivery_hour' ~ '^([0-9]|1[0-9]|2[0-3])$'
      THEN (p_meta->>'training_delivery_hour')::integer ELSE 7 END AS first_hour
  )
  SELECT extract(hour FROM p_local)::integer BETWEEN first_hour AND first_hour + 2
    AND EXISTS (
      SELECT 1 FROM (
        SELECT t.weekly_schedule FROM public.training_plans t
        WHERE t.user_id = p_user AND t.active AND t.generated_at <= p_now
          AND (t.valid_until IS NULL OR t.valid_until > p_now)
        ORDER BY t.generated_at DESC, t.version DESC, t.id
        LIMIT 1
      ) t CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(t.weekly_schedule) = 'array'
          THEN t.weekly_schedule ELSE '[]'::jsonb END
      ) d
      WHERE regexp_replace(
        translate(lower(btrim(d->>'day')), 'çá', 'ca'), '[[:space:]-]+feira$', ''
      ) IN (
        (ARRAY['dom','seg','ter','qua','qui','sex','sab'])[extract(dow FROM p_day)::integer + 1],
        (ARRAY['domingo','segunda','terca','quarta','quinta','sexta','sabado'])[extract(dow FROM p_day)::integer + 1]
      )
    ) FROM schedule;
$$;

CREATE FUNCTION private.flow_activity_check_in_resolved(
  p_user uuid, p_day date, p_zone text
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.workout_logs w WHERE w.user_id = p_user
      AND w.performed_at >= (p_day::timestamp AT TIME ZONE p_zone)
      AND w.performed_at < ((p_day + 1)::timestamp AT TIME ZONE p_zone)
  ) OR EXISTS (
    SELECT 1 FROM public.product_events e WHERE e.user_id = p_user
      AND e.event = 'flow.activity_check_in_declined'
      AND e.properties->>'local_date' = p_day::text
  );
$$;

CREATE FUNCTION private.flow_activity_check_in_processing(
  p_user uuid, p_day date, p_zone text, p_now timestamptz
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM private.training_execution_sessions t WHERE t.user_id = p_user
      AND t.state->>'local_date' = p_day::text AND t.state->>'phase' = 'in_progress'
  ) OR EXISTS (
    SELECT 1 FROM private.conversation_intake_ids i
    JOIN private.conversation_intake_inputs x USING (user_id, intake_id)
    JOIN private.conversation_intake_routing_results r USING (user_id, intake_id)
    WHERE i.user_id = p_user AND i.invalidated_at IS NULL
      AND i.admitted_at BETWEEN p_now - interval '30 minutes' AND p_now
      AND coalesce(x.admitted_local_date, (i.admitted_at AT TIME ZONE p_zone)::date) = p_day
      AND r.decision->>'kind' = 'workout.report'
      AND NOT EXISTS (
        SELECT 1 FROM private.conversation_workout_effects e
        WHERE e.user_id = i.user_id AND e.command_id = i.reserved_child_id
      )
  );
$$;

REVOKE ALL ON FUNCTION private.flow_activity_check_in_due(uuid,date,timestamp,timestamptz,jsonb),
  private.flow_activity_check_in_resolved(uuid,date,text),
  private.flow_activity_check_in_processing(uuid,date,text,timestamptz)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.read_flow_meal_gap_activity(p_user_id uuid, p_date date)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE zone text; now_at timestamptz := statement_timestamp();
BEGIN
  PERFORM private.assert_trusted_backend();
  SELECT u.timezone INTO zone FROM public.users u
    JOIN pg_catalog.pg_timezone_names z ON z.name = u.timezone
    WHERE u.id = p_user_id AND u.status = 'active';
  IF NOT FOUND OR p_date IS DISTINCT FROM (now_at AT TIME ZONE zone)::date THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'blocked', private.flow_meal_gap_blocked(p_user_id, p_date, zone, now_at),
    'last_intake_at', (SELECT max(i.admitted_at) FROM private.conversation_intake_ids i
      WHERE i.user_id = p_user_id AND i.invalidated_at IS NULL
        AND i.admitted_at BETWEEN now_at - interval '1 hour' AND now_at),
    'activity_due', EXISTS (
        SELECT 1 FROM private.flow_meal_gap_devices f JOIN public.mobile_devices d
        ON d.id = f.device_id AND d.user_id = f.user_id AND d.active
        WHERE f.user_id = p_user_id AND f.activity_enabled
      ) AND private.flow_activity_check_in_due(
        p_user_id, p_date, now_at AT TIME ZONE zone, now_at,
        (SELECT u.metadata FROM public.users u WHERE u.id = p_user_id))
      AND NOT private.flow_activity_check_in_resolved(p_user_id, p_date, zone)
      AND NOT private.flow_activity_check_in_processing(p_user_id, p_date, zone, now_at),
    'accepted', (SELECT coalesce(jsonb_agg(jsonb_build_object(
      'mode', n.mode, 'meal', n.meal_type, 'at', n.accepted_at) ORDER BY n.accepted_at), '[]'::jsonb)
      FROM private.flow_meal_gap_notices n
      WHERE n.user_id = p_user_id AND n.local_date = p_date AND n.status = 'accepted' AND n.mode <> 'activity')
  );
END $$;

CREATE OR REPLACE FUNCTION public.claim_flow_meal_gap_notice(
  p_user_id uuid, p_device_id uuid, p_topic text, p_date date, p_mode text,
  p_meal public.meal_type_enum
) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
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
  IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name = u.timezone)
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
END $$;

CREATE OR REPLACE FUNCTION public.read_flow_meal_gap_notice(p_user_id uuid, p_notice_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  notice private.flow_meal_gap_notices%ROWTYPE;
  zone text;
  now_at timestamptz := statement_timestamp();
  state text;
BEGIN
  PERFORM private.assert_trusted_backend();
  SELECT n.* INTO notice FROM private.flow_meal_gap_notices n
    WHERE n.id = p_notice_id AND n.user_id = p_user_id
      AND (n.status = 'accepted' OR (n.status = 'claimed' AND n.claim_until > now_at));
  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT u.timezone INTO zone FROM public.users u
    JOIN pg_catalog.pg_timezone_names z ON z.name = u.timezone
    WHERE u.id = p_user_id AND u.status = 'active';
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF (CASE WHEN notice.mode = 'activity'
      THEN private.flow_activity_check_in_resolved(p_user_id, notice.local_date, zone)
      ELSE NOT private.flow_meal_gap_missing(p_user_id, notice.local_date, zone, notice.meal_type)
    END) THEN
    state := 'resolved';
  ELSIF notice.local_date <> (now_at AT TIME ZONE zone)::date OR EXISTS (
    SELECT 1 FROM public.daily_snapshots s
    WHERE s.user_id = p_user_id AND s.date = notice.local_date AND s.day_closed
  ) THEN state := 'expired';
  ELSIF private.flow_meal_gap_blocked(p_user_id, notice.local_date, zone, now_at)
    OR (notice.mode = 'activity' AND private.flow_activity_check_in_processing(
      p_user_id, notice.local_date, zone, now_at)) THEN
    state := 'processing';
  ELSE
    state := 'pending';
  END IF;

  RETURN jsonb_build_object('id', notice.id, 'local_date', notice.local_date,
    'meal_type', notice.meal_type, 'state', state)
    || CASE WHEN notice.mode = 'activity' THEN '{"kind":"activity"}'::jsonb ELSE '{}'::jsonb END;
END $$;

CREATE OR REPLACE FUNCTION public.skip_flow_meal_gap_notice(p_user_id uuid, p_notice_id uuid)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  current_notice jsonb;
  meal_day date;
  at_time timestamptz;
BEGIN
  PERFORM private.assert_trusted_backend();
  current_notice := public.read_flow_meal_gap_notice(p_user_id, p_notice_id);
  IF current_notice IS NULL OR current_notice->>'state' <> 'pending' THEN
    RETURN current_notice;
  END IF;

  -- Serialize against app registrations and the day-close reader/writer.
  -- Re-read after locking: a prior answer, a meal or a close may have won.
  PERFORM private.lock_conversation_command_owner(p_user_id);
  meal_day := (current_notice->>'local_date')::date;
  IF NOT pg_try_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || meal_day::text, 0)) THEN
    RAISE EXCEPTION 'flow reminder day is busy' USING ERRCODE = '55P03';
  END IF;
  current_notice := public.read_flow_meal_gap_notice(p_user_id, p_notice_id);
  IF current_notice IS NULL OR current_notice->>'state' <> 'pending' THEN
    RETURN current_notice;
  END IF;

  at_time := clock_timestamp();
  IF meal_day IS DISTINCT FROM (SELECT (at_time AT TIME ZONE u.timezone)::date
                                 FROM public.users u WHERE u.id = p_user_id) THEN
    RETURN jsonb_set(current_notice, '{state}', '"expired"');
  END IF;
  INSERT INTO public.product_events(user_id, event, occurred_at, properties)
  VALUES (p_user_id, CASE WHEN current_notice->>'kind' = 'activity'
    THEN 'flow.activity_check_in_declined' ELSE 'meal.user_skipped' END, at_time, jsonb_build_object(
    'local_date', meal_day, 'meal_type', current_notice->>'meal_type',
    'flow_notice_id', p_notice_id, 'source_timestamp', at_time
  ));
  RETURN jsonb_set(current_notice, '{state}', '"resolved"');
END $$;

COMMIT;
