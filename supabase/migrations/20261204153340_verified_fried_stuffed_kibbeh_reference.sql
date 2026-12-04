-- Mania Foods, Quibe Recheado com Catupiry 30 g, sold already fried.
-- https://maniafoods.com.br/produto/quibe-recheado-com-catupiry-2/
-- The 30 g label lists 57.06 kcal, 2.04 g protein, 5.7 g carbs, 2.9 g fat and
-- 1.4 g fiber. Scale to 100 g and use as a whole-food comparable. The label
-- includes the filling and does not identify the brand of a photographed food.
DO $migration$
DECLARE
  reference_name constant text := 'Quibe de carne frito recheado com Catupiry Mania Foods';
  reference_source constant text := 'MANUFACTURER_LABEL_BR';
  reference_key constant text := 'MANIA_FOODS_LABEL:FRIED_CATUPIRY_KIBBEH_30G';
  verified public.food_db%ROWTYPE;
BEGIN
  INSERT INTO public.food_db (
    name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
    country_code, source, is_verified, source_ref
  ) VALUES (
    reference_name, 'Alimentos preparados', 190.20, 6.80, 19.00, 9.67, 4.67,
    'BR', reference_source, true, reference_key
  )
  ON CONFLICT (name_norm, country_code) DO NOTHING;

  SELECT * INTO STRICT verified
  FROM public.food_db
  WHERE name_pt = reference_name AND country_code = 'BR';
  IF verified.is_verified IS DISTINCT FROM true
    OR verified.source IS DISTINCT FROM reference_source
    OR verified.source_ref IS DISTINCT FROM reference_key
    OR ROW(verified.category, verified.kcal_per_100g, verified.protein_g,
           verified.carbs_g, verified.fat_g, verified.fiber_g) IS DISTINCT FROM
       ROW('Alimentos preparados'::text, 190.20, 6.80, 19.00, 9.67, 4.67) THEN
    RAISE EXCEPTION 'verified_fried_stuffed_kibbeh_reference_conflict';
  END IF;
END $migration$;
