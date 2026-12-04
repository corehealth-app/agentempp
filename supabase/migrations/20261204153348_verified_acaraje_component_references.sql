-- Nutrition per 100 g of edible portion. These rows represent separate
-- portions only: a plain fried cake, dry shrimp and tomato vinagrete.
-- Santos, UFBA, "Composição química e valor nutritivo de acarajé e abará",
-- Table 7, sample AC (without accompaniments); fiber was not reported.
-- https://repositorio.ufba.br/bitstream/ri/11438/1/Disserta%C3%A7%C3%A3o_Nut_Maria%20Auxiliadora%20Santos.pdf
-- USDA FNDDS 2021–2023, "Shrimp, dried", food code 26319170.
-- Source: FNDDS At A Glance spreadsheet, "FNDDS Nutrient Values".
-- https://www.ars.usda.gov/ARSUserFiles/80400530/apps/2021-2023%20FNDDS%20At%20A%20Glance%20-%20FNDDS%20Nutrient%20Values.xlsx
-- TBCA BRC0171B: tomato, onion, apple vinegar, olive oil, parsley.
-- https://www.tbca.net.br/base-dados-en/int_statistical_composition.php?cod_produto=BRC0171B
DO $migration$
DECLARE
  reference record;
  verified public.food_db%ROWTYPE;
BEGIN
  FOR reference IN SELECT * FROM (VALUES
    ('Acarajé sem acompanhamento', 'Alimentos preparados',
     271.80, 9.02, 27.86, 13.81, NULL::numeric, 'UFBA_SANTOS_ACARAJE',
     'UFBA:11438:TABLE_7:AC', 'BR'),
    ('Camarão seco USDA FNDDS', 'Pescados e frutos do mar',
     250.00, 51.05, 0.00, 3.40, 0.00, 'USDA_FNDDS_2021_2023',
     'USDA_FNDDS_2021_2023:26319170:PT_BR', 'US'),
    ('Molho para salada, vinagrete (campanha), sem sal', 'Alimentos preparados',
     97.00, 0.90, 5.75, 8.11, 1.03, 'TBCA_PREPARATIONS',
     'TBCA:BRC0171B', 'BR')
  ) AS components(name, category, kcal, protein, carbs, fat, fiber, source, source_ref, country)
  LOOP
    INSERT INTO public.food_db (
      name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
      country_code, source, is_verified, source_ref
    ) VALUES (
      reference.name, reference.category, reference.kcal, reference.protein,
      reference.carbs, reference.fat, reference.fiber, reference.country, reference.source,
      true, reference.source_ref
    )
    ON CONFLICT (name_norm, country_code) DO NOTHING;

    SELECT * INTO STRICT verified
    FROM public.food_db
    WHERE name_pt = reference.name AND country_code = reference.country;
    IF verified.is_verified IS DISTINCT FROM true
      OR ROW(verified.category, verified.kcal_per_100g, verified.protein_g,
             verified.carbs_g, verified.fat_g, verified.fiber_g, verified.source,
             verified.source_ref) IS DISTINCT FROM
         ROW(reference.category, reference.kcal, reference.protein, reference.carbs,
             reference.fat, reference.fiber, reference.source, reference.source_ref) THEN
      RAISE EXCEPTION 'verified_acaraje_component_reference_conflict: %', reference.source_ref;
    END IF;
  END LOOP;
END $migration$;
