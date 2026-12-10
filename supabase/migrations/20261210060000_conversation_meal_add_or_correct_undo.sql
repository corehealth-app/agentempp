-- C4 "Adiciono ou corrijo?" (10/12/2026, decisão do Eduardo: "Era correção"
-- apaga de verdade os registros anteriores da mesma refeição).
--
-- O app registra ao enviar e pergunta DEPOIS: se a pessoa diz que era
-- correção, os registros anteriores da mesma refeição (até 2 h antes) saem.
-- O caminho é o "Desfazer registro" da conversa (`undo_registration`): ele já
-- tira o grupo inteiro, grava o recibo `registration_undone` e todos os
-- leitores (diário, página da conversa, app) já o entendem. O que impedia era
-- o prazo de 5 minutos depois do registro.
--
-- Esta migration acrescenta à entrada do `undo_registration` um campo
-- opcional, `"reason": "add_or_correct"`. Com ele, o prazo de 5 minutos não
-- vale; continuam valendo todas as outras travas: registro nunca editado
-- (revisão 0 e o grupo igual ao original), dia aberto, mesmo dia local, CAS
-- do estado completo, soma oficial do dia. Sem o campo, nada muda.
--
-- Não há tipo novo de operação nem recibo novo: o leitor que mapeia o tipo
-- da operação para o recibo continua igual.
--
-- APLICAR só com o ok do Eduardo nomeando o alvo.
BEGIN;
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE
  definition text;
  old_keys text := 'ELSIF kind=''undo_registration'' THEN
  PERFORM private.conversation_meal_keys(v,ARRAY[''schema'',''kind'',''expected_revision'',''expected_version'']);';
  new_keys text := 'ELSIF kind=''undo_registration'' THEN
  -- C4: optional "reason":"add_or_correct" (the correction of "Adiciono ou corrijo?").
  PERFORM private.conversation_meal_keys(v-''reason'',ARRAY[''schema'',''kind'',''expected_revision'',''expected_version'']);
  IF v ? ''reason'' AND v->''reason'' IS DISTINCT FROM ''"add_or_correct"''::jsonb THEN
   RAISE EXCEPTION ''invalid_conversation_meal_edit'' USING ERRCODE=''22023'';END IF;';
  old_deadline text := 'ELSIF p_kind=''undo_registration'' THEN deadline:=fx.committed_at+interval ''5 minutes'';END IF;';
  new_deadline text := 'ELSIF p_kind=''undo_registration'' AND NOT(p_input ? ''reason'') THEN deadline:=fx.committed_at+interval ''5 minutes'';END IF;';
BEGIN
  definition := pg_get_functiondef('private.assert_conversation_meal_edit_input(jsonb,text)'::regprocedure);
  -- Already applied (by hand on staging, then by a push): nothing to do.
  IF strpos(definition,new_keys)>0 AND strpos(pg_get_functiondef(
    'private.apply_conversation_meal_edit(uuid,uuid,uuid,jsonb,jsonb,jsonb,text,jsonb,text,text)'::regprocedure),new_deadline)>0 THEN
    RETURN;
  END IF;
  IF (length(definition)-length(replace(definition,old_keys,'')))/length(old_keys)<>1 THEN
    RAISE EXCEPTION 'add_or_correct_undo: assert_conversation_meal_edit_input changed';
  END IF;
  EXECUTE replace(definition,old_keys,new_keys);

  definition := pg_get_functiondef(
    'private.apply_conversation_meal_edit(uuid,uuid,uuid,jsonb,jsonb,jsonb,text,jsonb,text,text)'::regprocedure);
  IF (length(definition)-length(replace(definition,old_deadline,'')))/length(old_deadline)<>1 THEN
    RAISE EXCEPTION 'add_or_correct_undo: apply_conversation_meal_edit changed';
  END IF;
  EXECUTE replace(definition,old_deadline,new_deadline);
END $patch$;

COMMIT;
