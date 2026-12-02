-- Match the ordinary Portuguese name to the existing verified TACO IV row.
DO $migration$
DECLARE
  upstream public.food_db%ROWTYPE;
  existing public.food_db%ROWTYPE;
  alias_ref constant text := 'TACO4:235:alias:BR:melancia';
  alias_source constant text := 'TACO_IV_OFFICIAL_2011_ALIAS';
BEGIN
  SELECT * INTO STRICT upstream
  FROM public.food_db
  WHERE source_ref = 'TACO4:235' AND country_code = 'BR' AND is_verified IS TRUE;

  IF upstream.name_pt IS DISTINCT FROM 'Melancia, crua'
    OR upstream.source IS DISTINCT FROM 'TACO_IV_OFFICIAL_2011' THEN
    RAISE EXCEPTION 'verified_watermelon_upstream_mismatch';
  END IF;

  SELECT * INTO existing FROM public.food_db
  WHERE name_norm = 'melancia' AND country_code = 'BR'
  FOR UPDATE;

  IF NOT FOUND THEN
    INSERT INTO public.food_db
      (name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
       country_code, source, is_verified, source_ref)
    VALUES ('melancia', upstream.category, upstream.kcal_per_100g, upstream.protein_g,
      upstream.carbs_g, upstream.fat_g, upstream.fiber_g, 'BR',
      alias_source, true, alias_ref);
  ELSIF existing.is_verified IS FALSE AND existing.source = 'alias'
    AND existing.source_ref IS NULL THEN
    UPDATE public.food_db
    SET category = upstream.category,
        kcal_per_100g = upstream.kcal_per_100g,
        protein_g = upstream.protein_g,
        carbs_g = upstream.carbs_g,
        fat_g = upstream.fat_g,
        fiber_g = upstream.fiber_g,
        source = alias_source,
        is_verified = true,
        source_ref = alias_ref
    WHERE id = existing.id;
  ELSIF existing.source_ref IS DISTINCT FROM alias_ref
    OR existing.source IS DISTINCT FROM alias_source
    OR existing.is_verified IS DISTINCT FROM true
    OR ROW(existing.category, existing.kcal_per_100g, existing.protein_g,
           existing.carbs_g, existing.fat_g, existing.fiber_g)
       IS DISTINCT FROM
       ROW(upstream.category, upstream.kcal_per_100g, upstream.protein_g,
           upstream.carbs_g, upstream.fat_g, upstream.fiber_g) THEN
    RAISE EXCEPTION 'verified_watermelon_alias_conflict';
  END IF;
END $migration$;
