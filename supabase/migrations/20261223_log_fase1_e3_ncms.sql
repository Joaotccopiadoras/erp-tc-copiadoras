-- =====================================================================
-- Logística · Fase 1 · Entrega 3 · Catálogo de NCMs
-- Tabela log_ncms por empresa, para escolher o NCM na aba Fiscal da ficha
-- do produto por busca paginada (código ou grupo), com CEST padrão.
--
--   1. log_ncms: codigo (8 dígitos, único por tenant), grupo (ex.:
--      "Cartuchos de toner"), descricao, cest_padrao (7 dígitos, opcional),
--      ativo e auditoria (fn_log_auditoria). Inativar em vez de excluir.
--   2. RLS por tenant: leitura, cadastro e edição para a empresa;
--      exclusão só admin; anon sem acesso.
--   3. Índices pg_trgm em codigo e grupo (busca com ILIKE).
--   4. Backfill: NCMs de 8 dígitos já usados em log_produtos_fiscal,
--      grupo "A classificar"; CEST padrão quando todos os produtos daquele
--      NCM usam o mesmo CEST. Não altera nenhum produto.
--
-- log_produtos_fiscal.ncm continua texto (sem FK): o catálogo é a lista de
-- apoio para a escolha; NCMs inativos não somem dos produtos.
--
-- Para colar e rodar no SQL Editor do Supabase: sem BEGIN/COMMIT externos,
-- sem TEMP TABLE, sem schema auxiliar; checagens em blocos DO
-- independentes. Pode ser rodada de novo. Requer a E3
-- (20261223_log_fase1_e3_catalogo_storage.sql). ANTES: backup.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Guardas
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.log_produtos_fiscal') IS NULL
     OR to_regprocedure('public.fn_log_auditoria()') IS NULL
     OR to_regprocedure('public.fn_log_produto_salvar(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'NCMs abortada: aplique antes a E3 (20261223_log_fase1_e3_catalogo_storage.sql).';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
                 WHERE e.extname = 'pg_trgm' AND n.nspname = 'extensions') THEN
    RAISE EXCEPTION 'NCMs abortada: pg_trgm não está no schema extensions (aplique a E1).';
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 1. Tabela
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.log_ncms (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id       uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  codigo          text NOT NULL,
  grupo           text NOT NULL,
  descricao       text,
  cest_padrao     text,
  ativo           boolean NOT NULL DEFAULT true,
  criado_em       timestamptz NOT NULL DEFAULT now(),
  criado_por      uuid DEFAULT auth.uid(),
  atualizado_em   timestamptz NOT NULL DEFAULT now(),
  atualizado_por  uuid,
  CONSTRAINT log_ncms_codigo_chk    CHECK (codigo ~ '^[0-9]{8}$'),
  CONSTRAINT log_ncms_grupo_chk     CHECK (length(btrim(grupo)) BETWEEN 1 AND 120),
  CONSTRAINT log_ncms_descricao_chk CHECK (descricao IS NULL OR length(descricao) <= 500),
  CONSTRAINT log_ncms_cest_chk      CHECK (cest_padrao IS NULL OR cest_padrao ~ '^[0-9]{7}$'),
  CONSTRAINT log_ncms_tenant_codigo_uk UNIQUE (tenant_id, codigo)
);

COMMENT ON TABLE public.log_ncms IS
  'Catálogo de NCMs da empresa para a aba Fiscal do produto (busca por código ou grupo, CEST padrão). Inativar em vez de excluir; log_produtos_fiscal.ncm segue como texto.';

DROP TRIGGER IF EXISTS trg_log_ncms_auditoria ON public.log_ncms;
CREATE TRIGGER trg_log_ncms_auditoria
  BEFORE INSERT OR UPDATE ON public.log_ncms
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria();

-- ---------------------------------------------------------------------
-- 2. RLS
-- ---------------------------------------------------------------------
ALTER TABLE public.log_ncms ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.log_ncms FROM anon;
REVOKE ALL ON public.log_ncms FROM PUBLIC;

DROP POLICY IF EXISTS log_ncms_select_tenant ON public.log_ncms;
DROP POLICY IF EXISTS log_ncms_insert_tenant ON public.log_ncms;
DROP POLICY IF EXISTS log_ncms_update_tenant ON public.log_ncms;
DROP POLICY IF EXISTS log_ncms_delete_admin  ON public.log_ncms;

CREATE POLICY log_ncms_select_tenant ON public.log_ncms
  FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
CREATE POLICY log_ncms_insert_tenant ON public.log_ncms
  FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual());
CREATE POLICY log_ncms_update_tenant ON public.log_ncms
  FOR UPDATE TO authenticated
  USING (tenant_id = public.fn_tenant_atual())
  WITH CHECK (tenant_id = public.fn_tenant_atual());
CREATE POLICY log_ncms_delete_admin ON public.log_ncms
  FOR DELETE TO authenticated USING (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual());

GRANT SELECT, INSERT, UPDATE, DELETE ON public.log_ncms TO authenticated;

-- ---------------------------------------------------------------------
-- 3. Índices (busca por código ou grupo, ordem por código)
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS log_ncms_codigo_trgm_idx ON public.log_ncms USING gin (codigo extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS log_ncms_grupo_trgm_idx  ON public.log_ncms USING gin (grupo extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS log_ncms_tenant_ativo_idx ON public.log_ncms (tenant_id, ativo, codigo);

-- ---------------------------------------------------------------------
-- 4. Backfill a partir dos produtos (só insere o que falta)
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_qtd integer;
BEGIN
  INSERT INTO public.log_ncms (tenant_id, codigo, grupo, descricao, cest_padrao)
  SELECT f.tenant_id,
         f.ncm,
         'A classificar',
         'Importado dos produtos cadastrados (E3).',
         CASE WHEN count(DISTINCT f.cest) FILTER (WHERE f.cest ~ '^[0-9]{7}$') = 1
                   AND count(*) FILTER (WHERE f.cest IS NOT NULL AND f.cest !~ '^[0-9]{7}$') = 0
              THEN min(f.cest) FILTER (WHERE f.cest ~ '^[0-9]{7}$') END
  FROM public.log_produtos_fiscal f
  WHERE f.ncm ~ '^[0-9]{8}$'
  GROUP BY f.tenant_id, f.ncm
  ON CONFLICT (tenant_id, codigo) DO NOTHING;
  GET DIAGNOSTICS v_qtd = ROW_COUNT;
  RAISE NOTICE 'NCMs: % código(s) importado(s) dos produtos.', v_qtd;
END $$;

-- ---------------------------------------------------------------------
-- 5. Verificação
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_faltando integer;
BEGIN
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.log_ncms'::regclass) THEN
    RAISE EXCEPTION 'NCMs: RLS desligada em log_ncms.';
  END IF;
  IF (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'log_ncms') <> 4 THEN
    RAISE EXCEPTION 'NCMs: políticas de log_ncms incompletas.';
  END IF;
  IF has_table_privilege('anon', 'public.log_ncms', 'SELECT') THEN
    RAISE EXCEPTION 'NCMs: anon ainda lê log_ncms.';
  END IF;
  IF to_regclass('public.log_ncms_codigo_trgm_idx') IS NULL OR to_regclass('public.log_ncms_grupo_trgm_idx') IS NULL THEN
    RAISE EXCEPTION 'NCMs: índices trigram ausentes.';
  END IF;
  SELECT count(*) INTO v_faltando
  FROM (SELECT DISTINCT tenant_id, ncm FROM public.log_produtos_fiscal WHERE ncm ~ '^[0-9]{8}$') f
  WHERE NOT EXISTS (SELECT 1 FROM public.log_ncms n WHERE n.tenant_id = f.tenant_id AND n.codigo = f.ncm);
  IF v_faltando > 0 THEN
    RAISE EXCEPTION 'NCMs: % NCM(s) dos produtos ficaram fora do catálogo.', v_faltando;
  END IF;
  RAISE NOTICE 'Catálogo de NCMs aplicado.';
END $$;

-- =====================================================================
-- ROLLBACK (manual, revisar antes; não altera produtos):
--
--   DROP TABLE IF EXISTS public.log_ncms;
--   -- (remove junto políticas, índices e o gatilho trg_log_ncms_auditoria)
-- =====================================================================
