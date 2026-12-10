-- W10 / várias atividades numa mensagem, parte 3: de onde vem cada treino
-- extra no diário. Desenho: docs/mobile/conversation-workout-multiple-activities.md.
-- * O diário privado (read_conversation_journal_page_v3/v4) lista os treinos
--   extras (activity.index >= 1) como eventos 'workout' próprios, sem dizer de
--   qual mensagem vieram. A mensagem pode estar em outra página do diário.
-- * Esta leitura nova, só de leitura e só para o backend, devolve, para cada
--   comando de treino pedido, a entrada (intake) e a posição dele na seleção
--   conversation.intake-selection.v3 já selada. Só ids técnicos e números.
-- * Nada existente muda: as páginas v3/v4 ficam byte a byte como estão.
-- Depende de 20261210010000_conversation_workout_activities_wiring.sql.
BEGIN;

SET LOCAL lock_timeout='5s';
DO $preflight$
BEGIN
 IF current_user<>'postgres'
 OR to_regclass('private.conversation_intake_workout_activities') IS NULL
 OR to_regclass('private.conversation_intake_selections') IS NULL
 OR to_regprocedure('private.conversation_journal_activities_v3(uuid,uuid,uuid,uuid,jsonb)') IS NULL
 OR to_regprocedure('private.conversation_intake_binding(private.conversation_intake_ids)') IS NULL
 OR to_regprocedure('public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[])') IS NOT NULL THEN
  RAISE EXCEPTION 'journal_activity_origins_unknown_substrate';END IF;
END $preflight$;

-- Uma passada só: as entradas marcadas, vivas e da época atual cuja seleção
-- v3 lista algum comando pedido (1 a 25, sem repetição). Cada entrada é
-- conferida uma vez: o binding da seleção, selected_at, o comando principal
-- (filho reservado, vivo, da época, com o hash da seleção) e todos os comandos
-- extras pela mesma função que o diário usa (conversation_journal_activities_v3).
-- A conferência é a da parte v3 do diário, não a da página inteira (cápsula,
-- decisão), que segue valendo para quem lê a página. Comando que não é
-- atividade de uma mensagem, comando em duas mensagens, ou seleção que não
-- confere, devolve event_conflict: quem lê só pergunta por comandos que dizem
-- ser atividade. A resposta segue a ordem do pedido.
CREATE FUNCTION public.read_conversation_journal_activity_origins_v1(p_user_id uuid,p_expected_epoch uuid,p_command_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog SET timezone='UTC' SET datestyle='ISO,YMD' AS $$
DECLARE v_epoch uuid;kid uuid;iid uuid;n integer;x jsonb;ord bigint;key text;hits jsonb:='{}';origins jsonb:='[]';
 c private.conversation_intake_ids%ROWTYPE;w private.conversation_workout_command_ids%ROWTYPE;sel jsonb;
BEGIN
 PERFORM private.assert_trusted_backend();
 IF p_user_id IS NULL OR p_expected_epoch IS NULL OR p_command_ids IS NULL OR array_ndims(p_command_ids) IS DISTINCT FROM 1
  OR cardinality(p_command_ids) NOT BETWEEN 1 AND 25 OR array_position(p_command_ids,NULL) IS NOT NULL
  OR (SELECT count(DISTINCT q) FROM unnest(p_command_ids) q)<>cardinality(p_command_ids)
  OR current_setting('transaction_isolation')<>'read committed' THEN
  RAISE EXCEPTION 'invalid_conversation_journal_activity_origins' USING ERRCODE='22023';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=p_user_id AND status='active') THEN RETURN '{"action":"absent"}';END IF;
 SELECT e.epoch INTO v_epoch FROM private.workout_strength_authority_epochs e WHERE user_id=p_user_id;
 IF v_epoch IS NULL OR p_expected_epoch IS DISTINCT FROM v_epoch THEN RETURN '{"action":"stale_epoch"}';END IF;
 BEGIN -- Dado histórico corrompido recusa, sem engolir erro de argumento.
 FOR iid,sel IN
  SELECT i.intake_id,s.selection FROM private.conversation_intake_workout_activities a
  JOIN private.conversation_intake_ids i ON i.user_id=a.user_id AND i.intake_id=a.intake_id
  JOIN private.conversation_intake_selections s ON s.user_id=i.user_id AND s.intake_id=i.intake_id
  WHERE a.user_id=p_user_id AND i.epoch=v_epoch AND i.invalidated_at IS NULL
   AND s.selection->>'schema'='conversation.intake-selection.v3'
   AND EXISTS(SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(s.selection->'commands')='array' THEN s.selection->'commands' ELSE '[]' END) e
    WHERE e->>'command_id'=ANY(p_command_ids::text[]))
 LOOP
  SELECT * INTO c FROM private.conversation_intake_ids WHERE user_id=p_user_id AND intake_id=iid;
  SELECT * INTO w FROM private.conversation_workout_command_ids WHERE user_id=p_user_id AND command_id=c.reserved_child_id;
  -- Qualquer NULL (campo faltando na seleção selada) também recusa.
  IF (sel->'intake' IS DISTINCT FROM private.conversation_intake_binding(c)
   OR NOT isfinite((sel->>'selected_at')::timestamptz) OR (sel->>'selected_at')::timestamptz<c.admitted_at
   OR w.command_id IS NULL OR w.invalidated_at IS NOT NULL OR w.epoch IS DISTINCT FROM v_epoch
   OR w.input_hash IS DISTINCT FROM sel#>>'{commands,0,input_hash}'
   OR NOT private.conversation_journal_activities_v3(p_user_id,v_epoch,c.intake_id,c.reserved_child_id,sel)) IS NOT FALSE THEN
   RETURN '{"action":"event_conflict"}';END IF;
  n:=jsonb_array_length(sel->'commands');
  FOR x,ord IN SELECT t.e,t.o FROM jsonb_array_elements(sel->'commands') WITH ORDINALITY t(e,o) LOOP
   key:=((x->>'command_id')::uuid)::text;
   IF key::uuid=ANY(p_command_ids) THEN
    IF hits ? key THEN RETURN '{"action":"event_conflict"}';END IF;
    hits:=hits||jsonb_build_object(key,jsonb_build_object('command_id',key,'intake_id',c.intake_id,
     'primary_command_id',c.reserved_child_id,'index',ord-1,'count',n));
   END IF;
  END LOOP;
 END LOOP;
 FOREACH kid IN ARRAY p_command_ids LOOP
  IF NOT hits ? kid::text THEN RETURN '{"action":"event_conflict"}';END IF;
  origins:=origins||jsonb_build_array(hits->kid::text);
 END LOOP;
 RETURN jsonb_build_object('action','available','schema','conversation.journal-activity-origins.v1','owner_id',p_user_id,'epoch',v_epoch,'origins',origins);
 EXCEPTION WHEN data_exception THEN RETURN '{"action":"event_conflict"}';
 END;
END $$;
REVOKE ALL ON FUNCTION public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.read_conversation_journal_activity_origins_v1(uuid,uuid,uuid[]) TO service_role;
COMMIT;
