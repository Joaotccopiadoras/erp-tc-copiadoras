-- =====================================================================
-- Migration: 20261217_osr_fase3_pdf_gerencial
-- Objetivo : restringir os PDFs da Via Gerencial (com custos) no bucket
--            privado osr-anexos a administrador ou acesso financeiro
--            (fn_osr_pode_ver_custos), em leitura, envio e exclusão.
--            Incremental sobre 20261217_osr_fase2.sql e
--            20261217_osr_fase3.sql (já aplicadas).
--
-- Caminho gerado por fn_osr_payload_pdf:
--   {tenant_id}/{ordem_id}/pdf/OSR-000123-v3-gerencial.pdf
-- Demais arquivos (anexos, Via Operacional) seguem só o isolamento por
-- tenant, como antes. O n8n grava com a service_role (fora do RLS).
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase3_pdf_gerencial_check.sql
-- =====================================================================
BEGIN;

-- Identifica um PDF da Via Gerencial pelo caminho no bucket
CREATE OR REPLACE FUNCTION public.fn_osr_storage_pdf_gerencial(p_nome text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT coalesce(
    split_part(p_nome, '/', 3) = 'pdf'
    AND lower(p_nome) LIKE '%-gerencial.pdf',
    false);
$$;

COMMENT ON FUNCTION public.fn_osr_storage_pdf_gerencial(text)
  IS 'true para {tenant}/{ordem}/pdf/*-gerencial.pdf (Via Gerencial da OSR, com custos).';

REVOKE ALL ON FUNCTION public.fn_osr_storage_pdf_gerencial(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_storage_pdf_gerencial(text) TO authenticated;

DROP POLICY IF EXISTS osr_anexos_storage_select ON storage.objects;
DROP POLICY IF EXISTS osr_anexos_storage_insert ON storage.objects;
DROP POLICY IF EXISTS osr_anexos_storage_delete ON storage.objects;

CREATE POLICY osr_anexos_storage_select ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'osr-anexos'
    AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text
    AND (NOT public.fn_osr_storage_pdf_gerencial(name) OR public.fn_osr_pode_ver_custos())
  );

CREATE POLICY osr_anexos_storage_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'osr-anexos'
    AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text
    AND (NOT public.fn_osr_storage_pdf_gerencial(name) OR public.fn_osr_pode_ver_custos())
  );

CREATE POLICY osr_anexos_storage_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'osr-anexos'
    AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text
    AND (NOT public.fn_osr_storage_pdf_gerencial(name) OR public.fn_osr_pode_ver_custos())
  );
-- Continua sem UPDATE (arquivos imutáveis) e sem políticas para anon.

COMMIT;

-- =====================================================================
-- ROLLBACK (manual): volta às políticas da Fase 2 (só isolamento por tenant)
--   BEGIN;
--   DROP POLICY IF EXISTS osr_anexos_storage_select ON storage.objects;
--   DROP POLICY IF EXISTS osr_anexos_storage_insert ON storage.objects;
--   DROP POLICY IF EXISTS osr_anexos_storage_delete ON storage.objects;
--   CREATE POLICY osr_anexos_storage_select ON storage.objects FOR SELECT TO authenticated
--     USING (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);
--   CREATE POLICY osr_anexos_storage_insert ON storage.objects FOR INSERT TO authenticated
--     WITH CHECK (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);
--   CREATE POLICY osr_anexos_storage_delete ON storage.objects FOR DELETE TO authenticated
--     USING (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);
--   DROP FUNCTION IF EXISTS public.fn_osr_storage_pdf_gerencial(text);
--   COMMIT;
-- =====================================================================
