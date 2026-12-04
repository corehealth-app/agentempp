-- Qualify the names returned for plain strawberries using the existing
-- verified TACO reference. The aliases retain the original lookup surface.
DO $migration$
DECLARE
  official public.food_db%ROWTYPE;
  existing public.food_db%ROWTYPE;
  alias_name text;
  alias_ref text;
  alias_source constant text := 'TACO_IV_OFFICIAL_2011_ALIAS';
BEGIN
  SELECT * INTO STRICT official FROM public.food_db
  WHERE source_ref = 'TACO4:239' AND country_code = 'BR' AND is_verified IS TRUE;

  IF official.name_pt IS DISTINCT FROM 'Morango, cru'
    OR official.source IS DISTINCT FROM 'TACO_IV_OFFICIAL_2011' THEN
    RAISE EXCEPTION 'verified_strawberry_upstream_mismatch';
  END IF;

  FOREACH alias_name IN ARRAY ARRAY['morango', 'morangos'] LOOP
    alias_ref := 'TACO4:239:alias:BR:' || alias_name;
    SELECT * INTO existing FROM public.food_db
    WHERE name_norm = alias_name AND country_code = 'BR'
    FOR UPDATE;

    IF NOT FOUND THEN
      INSERT INTO public.food_db
        (name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
         country_code, source, is_verified, source_ref)
      VALUES (alias_name, official.category, official.kcal_per_100g, official.protein_g,
        official.carbs_g, official.fat_g, official.fiber_g, 'BR', alias_source, true, alias_ref);
    ELSIF existing.is_verified IS FALSE AND existing.source = 'alias'
      AND existing.source_ref IS NULL THEN
      UPDATE public.food_db
      SET category = official.category,
          kcal_per_100g = official.kcal_per_100g,
          protein_g = official.protein_g,
          carbs_g = official.carbs_g,
          fat_g = official.fat_g,
          fiber_g = official.fiber_g,
          source = alias_source,
          is_verified = true,
          source_ref = alias_ref
      WHERE id = existing.id;
    ELSIF existing.source_ref IS DISTINCT FROM alias_ref
      OR existing.source IS DISTINCT FROM alias_source
      OR existing.is_verified IS DISTINCT FROM true
      OR ROW(existing.category, existing.kcal_per_100g, existing.protein_g,
             existing.carbs_g, existing.fat_g, existing.fiber_g) IS DISTINCT FROM
         ROW(official.category, official.kcal_per_100g, official.protein_g,
             official.carbs_g, official.fat_g, official.fiber_g) THEN
      RAISE EXCEPTION 'verified_strawberry_alias_conflict: %', alias_name;
    END IF;
  END LOOP;
END $migration$;
