-- private.timezone_name_exists answers exactly like
-- EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=X). Rolls back.
BEGIN;

DO $test$
DECLARE
  mismatches bigint;
  stale bigint;
BEGIN
  SELECT count(*) INTO mismatches
  FROM (
    SELECT z.name FROM pg_catalog.pg_timezone_names z
    UNION ALL
    SELECT x FROM unnest(ARRAY[
      'America/Sao_Paulo', 'america/sao_paulo', 'America/Sao_Paulo ', ' America/Sao_Paulo',
      'Brazil/East', 'UTC', 'utc', 'Z', 'EST', 'BRT', 'UTC+3', '-03', '<-03>3', 'Etc/GMT+3',
      'Factory', 'posixrules', 'right/America/Sao_Paulo', '', 'Not/AZone'
    ]) x
  ) s(name)
  WHERE private.timezone_name_exists(s.name)
    IS DISTINCT FROM EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name=s.name);
  IF mismatches <> 0 THEN
    RAISE EXCEPTION 'timezone_name_exists disagrees on % names', mismatches;
  END IF;
  IF private.timezone_name_exists(NULL) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'timezone_name_exists(NULL) must be false';
  END IF;

  -- A cache from another server version is ignored, never trusted.
  UPDATE private.timezone_name_cache SET server_version_num = 'other';
  INSERT INTO private.timezone_name_cache(name, server_version_num)
  VALUES ('Not/AZone', current_setting('server_version_num'));
  SELECT count(*) INTO stale
  FROM unnest(ARRAY['America/Sao_Paulo', 'UTC']) n
  WHERE NOT private.timezone_name_exists(n);
  IF stale <> 0 OR private.timezone_name_exists('Not/AZone') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'version-stamped cache misbehaves';
  END IF;

  IF has_function_privilege('anon', 'private.timezone_name_exists(text)', 'execute')
     OR has_function_privilege('authenticated', 'private.timezone_name_exists(text)', 'execute') THEN
    RAISE EXCEPTION 'timezone_name_exists must not be executable by app roles';
  END IF;
END
$test$;

ROLLBACK;
