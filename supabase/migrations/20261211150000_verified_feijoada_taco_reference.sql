-- Feijoada from the official TACO IV workbook (NEPA/Unicamp, 4a edição,
-- sha256 a66b8ec528daeabc63bc2b015fc9bd8c6d76b941c2fc0ed93a4311d449302d14).
--
-- The workbook prints item 540 with the malformed name "L", so
-- scripts/generate-official-food-migrations.mjs skips it. Item 540 sits between
-- "Feijão tropeiro mineiro" (539) and "Frango, com açafrão" (541) in the
-- "Alimentos preparados" group, and its values (116.93 kcal, 8.67 g protein,
-- 6.48 g fat, 11.64 g carbohydrate, 5.09 g fibre per 100 g) are the published
-- TACO values for Feijoada. Rounded to two decimals like the TACO import.
--
-- The unverified legacy alias "feijoada" (215 kcal, no source) occupies the
-- name, so it is upgraded in place, as the verified watermelon alias did.
-- Decision of 2026-12-11: prepared dishes use TACO first, IBGE only when TACO
-- has no row. "Feijoada caseira" (IBGE_ENDEF:244) stays in the catalogue.
DO $migration$
DECLARE
  existing public.food_db%ROWTYPE;
  taco_ref constant text := 'TACO4:540';
  taco_source constant text := 'TACO_IV_OFFICIAL_2011';
  taco_category constant text := 'Alimentos preparados';
  taco_kcal constant numeric := 116.93;
  taco_protein constant numeric := 8.67;
  taco_carbs constant numeric := 11.64;
  taco_fat constant numeric := 6.48;
  taco_fiber constant numeric := 5.09;
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.food_db
    WHERE source_ref = taco_ref AND name_norm IS DISTINCT FROM 'feijoada'
  ) THEN
    RAISE EXCEPTION 'verified_feijoada_ref_taken';
  END IF;

  SELECT * INTO existing FROM public.food_db
  WHERE name_norm = 'feijoada' AND country_code = 'BR'
  FOR UPDATE;

  IF NOT FOUND THEN
    INSERT INTO public.food_db
      (name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
       country_code, source, is_verified, source_ref)
    VALUES ('Feijoada', taco_category, taco_kcal, taco_protein, taco_carbs,
      taco_fat, taco_fiber, 'BR', taco_source, true, taco_ref);
  ELSIF existing.is_verified IS FALSE AND existing.source = 'alias'
    AND existing.source_ref IS NULL THEN
    UPDATE public.food_db
    SET name_pt = 'Feijoada',
        category = taco_category,
        kcal_per_100g = taco_kcal,
        protein_g = taco_protein,
        carbs_g = taco_carbs,
        fat_g = taco_fat,
        fiber_g = taco_fiber,
        source = taco_source,
        is_verified = true,
        source_ref = taco_ref
    WHERE id = existing.id;
  ELSIF existing.source_ref IS DISTINCT FROM taco_ref
    OR existing.source IS DISTINCT FROM taco_source
    OR existing.is_verified IS DISTINCT FROM true
    OR ROW(existing.category, existing.kcal_per_100g, existing.protein_g,
           existing.carbs_g, existing.fat_g, existing.fiber_g)
       IS DISTINCT FROM
       ROW(taco_category, taco_kcal, taco_protein, taco_carbs, taco_fat, taco_fiber) THEN
    RAISE EXCEPTION 'verified_feijoada_conflict';
  END IF;
END $migration$;
