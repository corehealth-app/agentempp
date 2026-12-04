-- The photo draft qualifies a whole name with the strict verified lookup.
DO $test$
DECLARE
  alias_name text;
BEGIN
  FOREACH alias_name IN ARRAY ARRAY['morango', 'morangos'] LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM public.search_food_trgm(alias_name, 0.9, 5, 'BR') AS hit
      JOIN public.food_db AS alias ON alias.id = hit.id
      JOIN public.food_db AS official ON official.source_ref = 'TACO4:239'
        AND official.country_code = 'BR' AND official.is_verified IS TRUE
      WHERE alias.name_norm = alias_name
        AND alias.source_ref = 'TACO4:239:alias:BR:' || alias_name
        AND alias.is_verified IS TRUE
        AND ROW(alias.kcal_per_100g, alias.protein_g, alias.carbs_g, alias.fat_g, alias.fiber_g)
          IS NOT DISTINCT FROM
          ROW(official.kcal_per_100g, official.protein_g, official.carbs_g, official.fat_g, official.fiber_g)
        AND round(alias.kcal_per_100g * 0.85, 2) = 25.63
    ) THEN
      RAISE EXCEPTION '% must resolve to the verified raw strawberry reference', alias_name;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM public.search_food_trgm('Morango, cru', 0.9, 5, 'BR')
    WHERE name_pt = 'Morango, cru'
  ) OR EXISTS (
    SELECT 1 FROM public.search_food_trgm('iogurte, sabor morango', 0.9, 5, 'BR')
    WHERE name_pt IN ('morango', 'morangos')
  ) THEN
    RAISE EXCEPTION 'strawberry aliases must preserve qualified and derived food lookups';
  END IF;
END $test$;
