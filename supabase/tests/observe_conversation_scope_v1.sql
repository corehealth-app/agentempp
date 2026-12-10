-- observe_conversation_scope_v1 ("Flow mais rápido", MOBILE_FLOW_FAST_SCOPE_SINGLE_TRIP).
-- Synthetic rows only; everything rolls back. Run with psql -v ON_ERROR_STOP=1.
BEGIN;
SET LOCAL search_path=pg_catalog;
SELECT set_config('request.jwt.claim','{"role":"service_role"}',true);
CREATE FUNCTION pg_temp.ok(condition boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %',label;END IF;RAISE NOTICE 'ok: %',label;END $$;
DO $$
DECLARE u uuid:=gen_random_uuid();a uuid:=gen_random_uuid();e uuid:=gen_random_uuid();
 other uuid:=gen_random_uuid();r jsonb;separate jsonb;refused boolean;
BEGIN
 INSERT INTO auth.users(id) VALUES(a);
 INSERT INTO public.users(id,auth_user_id,email,name,locale,status,timezone,country,country_confirmed)
  VALUES(u,a,'scope-'||u||'@example.invalid','Teste','pt-BR','active','UTC','BR',true);
 INSERT INTO private.workout_strength_authority_epochs(user_id,epoch,changed_at) VALUES(u,e,clock_timestamp());

 -- Same clinical function and the same patient fields as the separate reads.
 r:=public.observe_conversation_scope_v1(a,u,e);
 separate:=public.get_mobile_current_clinical_state(u,'profile',NULL,jsonb_build_object('epoch',e));
 PERFORM pg_temp.ok(r->>'schema'='conversation.scope-observation.v1','schema');
 PERFORM pg_temp.ok(r->'admin'='false'::jsonb AND r->'admin_after'='false'::jsonb,'not admin, before and after');
 PERFORM pg_temp.ok(r->'patient'=jsonb_build_object('id',u,'authUserId',a,'email','scope-'||u||'@example.invalid',
  'name','Teste','locale','pt-BR','timezone','UTC','country','BR','countryConfirmed',true,'status','active')
  AND r->'patient_after'=r->'patient','patient row in the loadPatient shape');
 -- observed_at and the context hash that covers it are per call.
 PERFORM pg_temp.ok((r->'clinical')-'observed_at'-'context_hash'=separate-'observed_at'-'context_hash'
  AND r#>>'{clinical,epoch}'=e::text,'clinical state equals get_mobile_current_clinical_state');

 -- Expected epoch keeps the 40001 binding of the clinical capture.
 BEGIN
  PERFORM public.observe_conversation_scope_v1(a,u,gen_random_uuid());
  RAISE EXCEPTION 'stale epoch accepted';
 EXCEPTION WHEN serialization_failure THEN PERFORM pg_temp.ok(true,'stale epoch refused with 40001');
 END;

 -- A refused mapping never reads the clinical state.
 r:=public.observe_conversation_scope_v1(a,other,e);
 PERFORM pg_temp.ok(r->'clinical'='null'::jsonb AND r->'patient'->>'id'=u::text,'other owner: no clinical read');
 -- A patient identity cannot also be an admin (existing trigger), so an
 -- admin identity is checked on its own Auth ID.
 INSERT INTO public.admin_users(id,email) VALUES(other,'admin-'||u||'@example.invalid');
 r:=public.observe_conversation_scope_v1(other,u,e);
 PERFORM pg_temp.ok(r->'admin'='true'::jsonb AND r->'clinical'='null'::jsonb,'admin: no clinical read');
 UPDATE public.users SET status='blocked' WHERE id=u;
 r:=public.observe_conversation_scope_v1(a,u,e);
 PERFORM pg_temp.ok(r->'clinical'='null'::jsonb AND r#>>'{patient,status}'='blocked','inactive: no clinical read');
 UPDATE public.users SET status='active' WHERE id=u;
 r:=public.observe_conversation_scope_v1(gen_random_uuid(),u,e);
 PERFORM pg_temp.ok(r->'patient'='null'::jsonb AND r->'clinical'='null'::jsonb,'unknown Auth user: no patient');

 BEGIN
  PERFORM public.observe_conversation_scope_v1(a,u,NULL);
  RAISE EXCEPTION 'null epoch accepted';
 EXCEPTION WHEN invalid_parameter_value THEN PERFORM pg_temp.ok(true,'null argument refused');
 END;

 -- Only the trusted backend.
 PERFORM set_config('request.jwt.claim','{"role":"authenticated"}',true);
 BEGIN
  PERFORM public.observe_conversation_scope_v1(a,u,e);
  RAISE EXCEPTION 'untrusted JWT accepted';
 EXCEPTION WHEN insufficient_privilege THEN PERFORM pg_temp.ok(true,'untrusted JWT role refused');
 END;
 PERFORM set_config('request.jwt.claim','{"role":"service_role"}',true);
 FOR r IN SELECT to_jsonb(x) FROM unnest(ARRAY['anon','authenticated']) AS x LOOP
  refused:=false;
  EXECUTE format('SET LOCAL ROLE %I',r#>>'{}');
  BEGIN
   PERFORM public.observe_conversation_scope_v1(a,u,e);
  EXCEPTION WHEN insufficient_privilege THEN refused:=true;
  END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.ok(refused,'role '||(r#>>'{}')||' cannot call it');
 END LOOP;
 EXECUTE 'SET LOCAL ROLE service_role';
 r:=public.observe_conversation_scope_v1(a,u,e);
 EXECUTE 'RESET ROLE';
 PERFORM pg_temp.ok(r#>>'{clinical,epoch}'=e::text,'service role can call it');
END $$;
SELECT pg_temp.ok((SELECT prosecdef AND proconfig=ARRAY['search_path=pg_catalog'] FROM pg_proc
 WHERE oid='public.observe_conversation_scope_v1(uuid,uuid,uuid)'::regprocedure),'fixed secure search path');
SELECT pg_temp.ok(NOT has_function_privilege('anon','public.observe_conversation_scope_v1(uuid,uuid,uuid)','EXECUTE')
 AND NOT has_function_privilege('authenticated','public.observe_conversation_scope_v1(uuid,uuid,uuid)','EXECUTE')
 AND has_function_privilege('service_role','public.observe_conversation_scope_v1(uuid,uuid,uuid)','EXECUTE'),
 'grants: service role only');
ROLLBACK;
