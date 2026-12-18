-- Verificação de 20261217_osr_fase3_pdf_gerencial.sql (somente leitura).
-- Cada linha deve trazer ok = true.

-- 1) Classificação dos caminhos
SELECT caso, esperado, public.fn_osr_storage_pdf_gerencial(caminho) AS obtido,
       public.fn_osr_storage_pdf_gerencial(caminho) = esperado AS ok
FROM (VALUES
  ('gerencial',            't/o/pdf/OSR-000123-v3-gerencial.pdf', true),
  ('gerencial maiúsculo',  't/o/pdf/OSR-000123-v3-GERENCIAL.PDF', true),
  ('operacional',          't/o/pdf/OSR-000123-v3-operacional.pdf', false),
  ('anexo comum',          't/o/foto-gerencial.pdf',              false),
  ('anexo imagem',         't/o/1b2c.jpg',                        false),
  ('nulo',                 NULL,                                  false)
) AS v(caso, caminho, esperado);

-- 2) As três políticas do bucket usam a nova restrição
SELECT policyname, cmd,
       coalesce(qual, '') || coalesce(with_check, '') LIKE '%fn_osr_storage_pdf_gerencial%' AS ok
FROM pg_policies
WHERE schemaname = 'storage' AND tablename = 'objects'
  AND policyname IN ('osr_anexos_storage_select', 'osr_anexos_storage_insert', 'osr_anexos_storage_delete')
ORDER BY policyname;

-- 3) Sem política de UPDATE no bucket e sem acesso para anon
SELECT count(*) = 0 AS ok
FROM pg_policies
WHERE schemaname = 'storage' AND tablename = 'objects'
  AND policyname LIKE 'osr_anexos_storage_%'
  AND (cmd = 'UPDATE' OR 'anon' = ANY (roles));
