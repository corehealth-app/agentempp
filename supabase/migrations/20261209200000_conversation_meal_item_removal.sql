-- C3 (paridade com o WhatsApp, W4; 2026-12-09): excluir UM alimento de uma
-- refeição da conversa, com desfazer em 5 minutos, na mesma trilha auditada da
-- edição ligada (ids, operações e cabeça da edição).
--
-- O DELETE é o mesmo do C11 (`mutate_mobile_confirmed_meal`), com a CAS do
-- estado completo e a soma oficial do dia. O último alimento não sai por aqui:
-- a refeição inteira sai pelo desfazer do registro. O desfazer devolve a linha
-- exata (todas as colunas, novo id), como o desfazer do `save`.
--
-- Os diários paginados já leem só os tipos 'saved', 'save_undone' e
-- 'registration_undone' (20261126220500): a exclusão aparece no grupo atual,
-- não no histórico. A leitura de unidades do painel passa a seguir também o
-- desfazer da exclusão, para o alimento devolvido manter a unidade.
--
-- PREPARADA, NÃO APLICADA: aplicar em qualquer banco exige o ok do Eduardo
-- nomeando o alvo.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE private.conversation_meal_edit_ids
  DROP CONSTRAINT conversation_meal_edit_ids_kind_check,
  ADD CONSTRAINT conversation_meal_edit_ids_kind_check CHECK (
    kind IN ('save','undo_save','undo_registration','placement','undo_placement','remove','undo_remove')
  );

CREATE FUNCTION public.apply_conversation_meal_item_removal(
  p_user_id uuid,p_command_id uuid,p_operation_id uuid,p_input jsonb,p_expected_state jsonb,p_request_id text
) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
 SET timezone='UTC' SET datestyle='ISO,YMD' AS $$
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
  IF owner.timezone IS NULL OR NOT EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=owner.timezone) THEN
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
END $$;

-- The nutrition panel keeps the unit of a food that came back by undo
-- ("1 scoop" stays "1 scoop"): a restored row walks back, through its removal,
-- to the row it replaces, exactly as a save undo already does.
DO $units$
DECLARE
  definition text:=pg_get_functiondef('public.read_nutrition_window_units(uuid,uuid[])'::regprocedure);
  kinds text:='o.receipt->>''kind'' IN (''saved'',''save_undone'')';
  anchor text:='restored:=true;cursor_row:=target.before_items->0;';
BEGIN
  IF (length(definition)-length(replace(definition,kinds,'')))/length(kinds)<>2
     OR (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
    RAISE EXCEPTION 'meal item removal nutrition display dependency changed';
  END IF;
  definition:=replace(definition,kinds,
    'o.receipt->>''kind'' IN (''saved'',''save_undone'',''item_remove_undone'')');
  definition:=replace(definition,anchor,anchor||'
     ELSIF op.receipt->>''kind''=''item_remove_undone'' THEN
      SELECT * INTO target FROM private.conversation_meal_edit_operations o WHERE o.user_id=p_user_id AND o.command_id=fx.command_id
       AND o.operation_id=(op.receipt->>''target_operation_id'')::uuid;
      IF target.receipt->>''kind'' IS DISTINCT FROM ''item_removed'' OR jsonb_array_length(target.before_items)<>1
       OR cursor_row-(ARRAY[''id'',''created_at'']||placement_fields) IS DISTINCT FROM
       (target.before_items->0)-(ARRAY[''id'',''created_at'']||placement_fields) THEN EXIT;END IF;
      restored:=true;cursor_row:=target.before_items->0;');
  EXECUTE definition;
END $units$;

REVOKE ALL ON FUNCTION public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.apply_conversation_meal_item_removal(uuid,uuid,uuid,jsonb,jsonb,text) TO service_role;
COMMIT;
