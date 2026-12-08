-- Observabilidade da leitura de foto (vision_reading.v1).
--
-- Somente medição: nenhuma regra de negócio lê estas tabelas. Uma linha por
-- leitura de visão (worker ou bateria de QA) e eventos posteriores
-- (resolução no catálogo, fechamento) em tabela própria. Ambas são
-- append-only; o único UPDATE permitido é a limpeza de retenção do JSON bruto.
-- Sem dado pessoal: usuário entra como hash, a foto como SHA-256.
BEGIN;

CREATE TABLE public.vision_readings (
  reading_id uuid PRIMARY KEY,
  schema text NOT NULL DEFAULT 'vision_reading.v1' CHECK (schema = 'vision_reading.v1'),
  -- Identidade
  registration_id uuid,
  command_id uuid,
  attachment_id uuid,
  user_hash text CHECK (user_hash IS NULL OR user_hash ~ '^[a-f0-9]{64}$'),
  channel text NOT NULL CHECK (channel IN ('app', 'whatsapp_legado', 'n8n', 'qa')),
  app_build text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  -- Entrada
  image_sha256 text NOT NULL CHECK (image_sha256 ~ '^[a-f0-9]{64}$'),
  image_bytes integer NOT NULL CHECK (image_bytes > 0),
  image_mime text,
  image_w integer,
  image_h integer,
  caption_present boolean NOT NULL,
  caption_hash text CHECK (caption_hash IS NULL OR caption_hash ~ '^[a-f0-9]{64}$'),
  prompt_version text,
  catalog_version text,
  -- Versões congeladas do ambiente (SHA do worker, do BFF, rótulo da bateria)
  versions jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(versions) = 'object'),
  -- Chamada principal ao modelo (análise da refeição)
  model_requested text,
  model_effective text,
  provider_upstream text,
  openrouter_generation_id text,
  temperature numeric,
  top_p numeric,
  seed bigint,
  max_tokens integer,
  response_format text,
  fallback_used boolean,
  retries integer NOT NULL DEFAULT 0,
  http_status integer,
  latency_ms integer,
  tokens_in integer,
  tokens_out integer,
  cost_usd numeric,
  -- Todas as chamadas físicas da leitura (classificação, refeição, releitura, rótulo)
  calls jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(calls) = 'array'),
  -- Saída bruta, antes de qualquer normalização (retida por 30 dias)
  vision_raw_json jsonb,
  -- Saída normalizada
  classification text,
  result_status text,
  items jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(items) = 'array'),
  error_category text,
  raw_purged_at timestamptz
);

CREATE INDEX vision_readings_image_sha256_idx ON public.vision_readings (image_sha256);
CREATE INDEX vision_readings_created_at_idx ON public.vision_readings (created_at);
CREATE INDEX vision_readings_model_effective_idx ON public.vision_readings (model_effective);
CREATE INDEX vision_readings_attachment_id_idx ON public.vision_readings (attachment_id);

CREATE TABLE public.vision_reading_outcomes (
  outcome_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reading_id uuid,
  attachment_id uuid,
  command_id uuid,
  registration_id uuid,
  user_hash text CHECK (user_hash IS NULL OR user_hash ~ '^[a-f0-9]{64}$'),
  channel text NOT NULL CHECK (channel IN ('app', 'whatsapp_legado', 'n8n', 'qa')),
  kind text NOT NULL CHECK (kind IN ('resolution', 'closing')),
  -- Por item: label, gramas, candidates (top 5 com score), chosen_ref,
  -- kcal_per_100g, kcal_computed, rule_applied
  items jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(items) = 'array'),
  kcal_saved numeric,
  portion_question_asked boolean,
  -- Bateria (canal qa): o mapeamento do app pediria a porção/revisão.
  portion_question_expected boolean,
  confidence_threshold numeric,
  status text,
  reason text,
  catalog_version text,
  versions jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(versions) = 'object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX vision_reading_outcomes_attachment_id_idx ON public.vision_reading_outcomes (attachment_id);
CREATE INDEX vision_reading_outcomes_reading_id_idx ON public.vision_reading_outcomes (reading_id);
CREATE INDEX vision_reading_outcomes_created_at_idx ON public.vision_reading_outcomes (created_at);
CREATE INDEX vision_reading_outcomes_items_chosen_ref_idx
  ON public.vision_reading_outcomes USING gin (items jsonb_path_ops);

-- Append-only: nada de UPDATE/DELETE, exceto a limpeza de retenção abaixo.
CREATE OR REPLACE FUNCTION private.vision_observability_append_only()
RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $function$
BEGIN
  IF TG_OP = 'UPDATE'
     AND TG_TABLE_NAME = 'vision_readings'
     AND current_setting('performe.vision_retention', true) = 'on'
     AND NEW.vision_raw_json IS NULL
     AND NEW.raw_purged_at IS NOT NULL
     AND (to_jsonb(NEW) - ARRAY['vision_raw_json', 'raw_purged_at', 'calls'])
       = (to_jsonb(OLD) - ARRAY['vision_raw_json', 'raw_purged_at', 'calls'])
  THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'vision observability tables are append-only' USING ERRCODE = '42501';
END;
$function$;

CREATE TRIGGER vision_readings_append_only
  BEFORE UPDATE OR DELETE ON public.vision_readings
  FOR EACH ROW EXECUTE FUNCTION private.vision_observability_append_only();
CREATE TRIGGER vision_reading_outcomes_append_only
  BEFORE UPDATE OR DELETE ON public.vision_reading_outcomes
  FOR EACH ROW EXECUTE FUNCTION private.vision_observability_append_only();

-- Retenção: o JSON bruto (e o conteúdo bruto de cada chamada) sai após 30 dias;
-- o restante da linha fica.
CREATE OR REPLACE FUNCTION private.purge_vision_reading_raw_json()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $function$
DECLARE
  purged integer;
BEGIN
  PERFORM set_config('performe.vision_retention', 'on', true);
  UPDATE public.vision_readings r
     SET vision_raw_json = NULL,
         raw_purged_at = clock_timestamp(),
         calls = (
           SELECT coalesce(jsonb_agg(c - 'response_body'), '[]'::jsonb)
             FROM jsonb_array_elements(r.calls) AS c
         )
   WHERE r.raw_purged_at IS NULL
     AND r.created_at < clock_timestamp() - interval '30 days';
  GET DIAGNOSTICS purged = ROW_COUNT;
  PERFORM set_config('performe.vision_retention', 'off', true);
  RETURN purged;
END;
$function$;

REVOKE ALL ON FUNCTION private.vision_observability_append_only() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.purge_vision_reading_raw_json() FROM PUBLIC, anon, authenticated, service_role;

SELECT cron.schedule(
  'performe-vision-reading-raw-retention',
  '17 4 * * *',
  'SELECT private.purge_vision_reading_raw_json();'
);

-- Acesso apenas por service role.
ALTER TABLE public.vision_readings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vision_reading_outcomes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vision_readings FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.vision_reading_outcomes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.vision_readings TO service_role;
GRANT SELECT, INSERT ON public.vision_reading_outcomes TO service_role;

-- Leitura para a exportação: recibo final e edições do usuário dos comandos
-- de foto observados. Só leitura; nenhuma coluna de identidade do usuário.
CREATE OR REPLACE FUNCTION public.vision_observability_meal_effects(p_command_ids uuid[])
RETURNS TABLE (
  command_id uuid,
  committed_at timestamptz,
  receipt jsonb,
  edits jsonb
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $function$
  SELECT e.command_id,
         e.committed_at,
         e.receipt,
         coalesce((
           SELECT jsonb_agg(jsonb_build_object(
                    'operation_id', o.operation_id,
                    'applied_at', o.applied_at,
                    'before_items', o.before_items,
                    'after_items', o.after_items
                  ) ORDER BY o.applied_at)
             FROM private.conversation_meal_edit_operations o
            WHERE o.user_id = e.user_id AND o.command_id = e.command_id
         ), '[]'::jsonb) AS edits
    FROM private.conversation_meal_effects e
   WHERE e.command_id = ANY (p_command_ids)
     AND cardinality(p_command_ids) <= 1000;
$function$;

REVOKE ALL ON FUNCTION public.vision_observability_meal_effects(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vision_observability_meal_effects(uuid[]) TO service_role;

COMMIT;
