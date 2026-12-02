-- Exercise the strict lookup used by "Comi 70 g de melancia."
DO $test$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.search_food_trgm('melancia', 0.9, 5, 'BR') AS hit
    JOIN public.food_db AS alias ON alias.id = hit.id
    JOIN public.food_db AS official ON official.source_ref = 'TACO4:235'
    WHERE alias.name_norm = 'melancia'
      AND alias.source_ref = 'TACO4:235:alias:BR:melancia'
      AND alias.is_verified IS TRUE
      AND ROW(alias.kcal_per_100g, alias.protein_g, alias.carbs_g, alias.fat_g, alias.fiber_g)
        IS NOT DISTINCT FROM
        ROW(official.kcal_per_100g, official.protein_g, official.carbs_g, official.fat_g, official.fiber_g)
      AND round(alias.kcal_per_100g * 0.7, 2) = 22.83
  ) THEN
    RAISE EXCEPTION 'melancia must resolve to the verified raw watermelon reference';
  END IF;

  IF EXISTS (SELECT 1 FROM public.search_food_trgm('melancia com açúcar', 0.9, 5, 'BR'))
    OR NOT EXISTS (SELECT 1 FROM public.search_food_trgm('Melancia, crua', 0.9, 5, 'BR')) THEN
    RAISE EXCEPTION 'watermelon alias must preserve strict lookup for nearby names';
  END IF;
END $test$;
