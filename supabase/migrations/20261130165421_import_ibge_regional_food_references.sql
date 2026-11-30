-- IBGE POF 2008-2009, Tabela 1: composição nutricional por 100 g de parte comestível.
-- https://ftp.ibge.gov.br/Orcamentos_Familiares/Pesquisa_de_Orcamentos_Familiares_2008_2009/Tabelas_de_Composicao_Nutricional_dos_Alimentos_Consumidos_no_Brasil/tab01.zip
-- SHA-256: 446fd1bb7d9c9c8c8ab4113b3a43973a769c5fff9cb5b02d352ff237f010976e
-- source_ref has the published food and preparation codes. Unreported fiber stays NULL.
-- ENDEF, item 244 (Feijoada caseira): https://www.ibge.gov.br/biblioteca/visualizacao/livros/liv13738.pdf
-- The ENDEF fiber method is not equivalent to POF total dietary fiber; keep it NULL.
-- These references describe comparable recipes. A photo does not establish those ingredients.
INSERT INTO public.food_db AS existing (
  name_pt, category, kcal_per_100g, protein_g, carbs_g, fat_g, fiber_g,
  source, country_code, is_verified, source_ref
) VALUES
  ('Banana frita', 'Frutas e derivados', 213.10, 1.22, 25.47, 13.25, 2.90,
    'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:6801101:5'),
  ('Brigadeiro', 'Alimentos preparados', 334.48, 7.52, 54.86, 10.14, 0.23, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:6903601:99'),
  ('Pamonha', 'Alimentos preparados', 171.00, 2.60, 30.70, 4.80, 2.40, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:6905101:99'),
  ('Queijo de coalho', 'Laticínios', 373.00, 24.48, 0.68, 30.28, NULL, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:7902005:99'),
  ('Bobó de camarão', 'Alimentos preparados', 72.10, 2.63, 5.48, 4.42, 0.15, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8505601:99'),
  ('Caruru baiano', 'Alimentos preparados', 215.87, 6.07, 4.07, 20.07, 1.41, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8505701:99'),
  ('Galinhada', 'Alimentos preparados', 143.50, 4.47, 23.93, 3.07, 0.65, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8506301:99'),
  ('Moqueca baiana', 'Alimentos preparados', 130.13, 13.62, 1.66, 7.54, 0.17, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8506401:99'),
  ('Tutu de feijão', 'Alimentos preparados', 123.76, 5.41, 22.34, 1.64, 4.04, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8507001:99'),
  ('Moqueca capixaba', 'Alimentos preparados', 100.52, 14.34, 1.75, 3.66, 0.18, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8507101:99'),
  ('Açaí com granola', 'Alimentos preparados', 110.00, 0.70, 21.50, 3.70, 1.70, 'IBGE_POF_2008_2009', 'BR', true, 'IBGE_POF_2008_2009:8507801:99'),
  ('Feijoada caseira', 'Alimentos preparados', 152, 8.6, 10.5, 8.6, NULL,
    'IBGE_ENDEF', 'BR', true, 'IBGE_ENDEF:244')
ON CONFLICT (name_norm, country_code) DO UPDATE SET
  category = EXCLUDED.category,
  kcal_per_100g = EXCLUDED.kcal_per_100g,
  protein_g = EXCLUDED.protein_g,
  carbs_g = EXCLUDED.carbs_g,
  fat_g = EXCLUDED.fat_g,
  fiber_g = EXCLUDED.fiber_g,
  source = EXCLUDED.source,
  is_verified = EXCLUDED.is_verified,
  source_ref = EXCLUDED.source_ref
WHERE existing.is_verified IS FALSE AND existing.source_ref IS NULL;
