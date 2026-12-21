-- =====================================================================
-- Migration: 20261218_osr_fase4_e1_seguranca
-- Objetivo : Fase 4 / Entrega 1 do Recondicionamento (OSR): segurança
--            e governança. Incremental sobre as Fases 1, 2 e 3 (aplicadas).
--   1. Pré-checagens anti-lockout (aborta se alguma empresa ficaria sem admin)
--   2. permissoes: RLS por empresa; só admin altera privilégios; ninguém
--      altera os próprios privilégios; a empresa nunca fica sem admin;
--      autocadastro entra sem empresa (pendente até um admin assumir)
--   3. sistema_webhooks: registros legados atribuídos à empresa única,
--      tenant_id obrigatório, RLS por empresa, escrita só por admin,
--      URL nova obrigatoriamente https://
--   4. osr_parametros: parâmetros por empresa (retenção de PDFs etc.)
--   5. osr_pdf_versoes: histórico de PDFs gerados (com backfill)
--   6. fn_osr_registrar_pdf v2: grava a versão, aplica a retenção e
--      devolve os arquivos a remover (a Edge Function osr-n8n apaga)
--   7. fn_osr_pdfs_aplicar_retencao: limpeza retroativa (admin)
--   8. fn_osr_salvar_ficha_tecnica: cabeçalho + insumos em 1 transação
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e1_check.sql
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Pré-checagens anti-lockout
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_sem_admin text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Abortado: nenhum administrador com empresa definida em permissoes. Defina ao menos um is_admin = true com tenant_id antes de aplicar.';
  END IF;

  SELECT string_agg(t.tenant_id::text, ', ') INTO v_sem_admin
  FROM (
    SELECT tenant_id
    FROM public.permissoes
    WHERE tenant_id IS NOT NULL
    GROUP BY tenant_id
    HAVING count(*) FILTER (WHERE coalesce(is_admin, false)) = 0
  ) t;
  IF v_sem_admin IS NOT NULL THEN
    RAISE EXCEPTION 'Abortado: empresa(s) sem administrador em permissoes: %. Promova um administrador antes de aplicar.', v_sem_admin;
  END IF;
END
$$;

-- Empresa única usada no backfill dos registros legados sem tenant_id
CREATE OR REPLACE FUNCTION pg_temp.fn_fase4_empresa_unica()
RETURNS uuid
LANGUAGE plpgsql
AS $$
DECLARE
  v_qtd integer;
  v_id  uuid;
BEGIN
  SELECT count(DISTINCT tenant_id) INTO v_qtd FROM public.permissoes WHERE tenant_id IS NOT NULL;
  IF v_qtd = 1 THEN
    SELECT DISTINCT tenant_id INTO v_id FROM public.permissoes WHERE tenant_id IS NOT NULL;
    RETURN v_id;
  END IF;
  SELECT count(*) INTO v_qtd FROM public.empresas_saas;
  IF v_qtd = 1 THEN
    SELECT id INTO v_id FROM public.empresas_saas;
    RETURN v_id;
  END IF;
  RETURN NULL;
END;
$$;

-- ---------------------------------------------------------------------
-- 2. permissoes
-- ---------------------------------------------------------------------
-- Admin do usuário atual (DEFINER: evita recursão de RLS). Mesma regra
-- de casamento de e-mail de fn_tenant_atual.
CREATE OR REPLACE FUNCTION public.fn_is_admin_atual()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT p.is_admin
    FROM public.permissoes p
    WHERE lower(p.email)      = lower(auth.jwt() ->> 'email')
       OR lower(p.email_auth) = lower(auth.jwt() ->> 'email')
    ORDER BY p.is_admin DESC NULLS LAST
    LIMIT 1
  ), false);
$$;

-- Proteções que a RLS sozinha não cobre
CREATE OR REPLACE FUNCTION public.fn_permissoes_protege_privilegios()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_email  text := lower(auth.jwt() ->> 'email');
  v_proprio boolean;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    -- Admin assume um usuário pendente (autocadastro sem empresa)
    IF NEW.tenant_id IS NULL AND OLD.tenant_id IS NULL AND public.fn_is_admin_atual() THEN
      NEW.tenant_id := public.fn_tenant_atual();
    END IF;

    v_proprio := v_email IS NOT NULL
                 AND (lower(OLD.email) = v_email OR lower(coalesce(OLD.email_auth, '')) = v_email);
    IF v_proprio AND (
         coalesce(NEW.is_admin, false)          IS DISTINCT FROM coalesce(OLD.is_admin, false)
      OR coalesce(NEW.acesso_financeiro, false) IS DISTINCT FROM coalesce(OLD.acesso_financeiro, false)
      OR NEW.tenant_id                          IS DISTINCT FROM OLD.tenant_id) THEN
      RAISE EXCEPTION 'Você não pode alterar os próprios privilégios. Peça a outro administrador.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- A empresa nunca fica sem administrador
  IF coalesce(OLD.is_admin, false) AND OLD.tenant_id IS NOT NULL AND (
       TG_OP = 'DELETE'
       OR NOT coalesce(NEW.is_admin, false)
       OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id) THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.permissoes p
      WHERE p.tenant_id = OLD.tenant_id AND coalesce(p.is_admin, false) AND p.id <> OLD.id
    ) THEN
      RAISE EXCEPTION 'Operação bloqueada: este é o último administrador da empresa.' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DROP TRIGGER IF EXISTS trg_permissoes_protege_privilegios ON public.permissoes;
CREATE TRIGGER trg_permissoes_protege_privilegios
  BEFORE UPDATE OR DELETE ON public.permissoes
  FOR EACH ROW EXECUTE FUNCTION public.fn_permissoes_protege_privilegios();

-- Remove TODAS as policies atuais (legadas "ALL true" e as de 20261213)
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = 'permissoes' LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.permissoes', r.policyname);
  END LOOP;
END
$$;

ALTER TABLE public.permissoes ENABLE ROW LEVEL SECURITY;

-- Leitura: a própria linha, a mesma empresa e (admin) os pendentes sem empresa
CREATE POLICY permissoes_select ON public.permissoes
  FOR SELECT TO authenticated
  USING (
    lower(email) = lower(auth.jwt() ->> 'email')
    OR lower(email_auth) = lower(auth.jwt() ->> 'email')
    OR tenant_id = public.fn_tenant_atual()
    OR (tenant_id IS NULL AND public.fn_is_admin_atual())
  );

-- Inserção: admin na própria empresa, ou autocadastro SEM empresa e SEM privilégio
CREATE POLICY permissoes_insert ON public.permissoes
  FOR INSERT TO authenticated
  WITH CHECK (
    (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual())
    OR (
      lower(email_auth) = lower(auth.jwt() ->> 'email')
      AND tenant_id IS NULL
      AND NOT coalesce(is_admin, false)
      AND NOT coalesce(acesso_financeiro, false)
      AND NOT coalesce(pode_editar_os, false)
      AND NOT coalesce(pode_ver_dp_global, false)
    )
  );

-- Atualização e exclusão: só admin (da própria empresa ou de pendentes)
CREATE POLICY permissoes_update ON public.permissoes
  FOR UPDATE TO authenticated
  USING (public.fn_is_admin_atual() AND (tenant_id = public.fn_tenant_atual() OR tenant_id IS NULL))
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());

CREATE POLICY permissoes_delete ON public.permissoes
  FOR DELETE TO authenticated
  USING (public.fn_is_admin_atual() AND (tenant_id = public.fn_tenant_atual() OR tenant_id IS NULL));

REVOKE ALL ON public.permissoes FROM anon;

-- Login é por e-mail real: fecha a enumeração de e-mails por nome de usuário
DO $$
BEGIN
  IF to_regprocedure('public.get_email_by_username(text)') IS NOT NULL THEN
    EXECUTE 'REVOKE EXECUTE ON FUNCTION public.get_email_by_username(text) FROM PUBLIC, anon';
  END IF;
END
$$;

REVOKE ALL ON FUNCTION public.fn_is_admin_atual()                   FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_permissoes_protege_privilegios()   FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_is_admin_atual()                TO authenticated;

-- ---------------------------------------------------------------------
-- 3. sistema_webhooks
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_empresa uuid := pg_temp.fn_fase4_empresa_unica();
BEGIN
  IF EXISTS (SELECT 1 FROM public.sistema_webhooks WHERE tenant_id IS NULL) THEN
    IF v_empresa IS NULL THEN
      RAISE EXCEPTION 'Abortado: há gatilhos sem empresa e mais de uma empresa cadastrada. Defina sistema_webhooks.tenant_id manualmente.';
    END IF;
    UPDATE public.sistema_webhooks SET tenant_id = v_empresa WHERE tenant_id IS NULL;
  END IF;
END
$$;

ALTER TABLE public.sistema_webhooks ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual();
ALTER TABLE public.sistema_webhooks ALTER COLUMN tenant_id SET NOT NULL;

-- URL nova sempre https:// (NOT VALID: não reprova registros antigos)
ALTER TABLE public.sistema_webhooks DROP CONSTRAINT IF EXISTS sistema_webhooks_url_https_chk;
ALTER TABLE public.sistema_webhooks
  ADD CONSTRAINT sistema_webhooks_url_https_chk CHECK (url ~* '^https://[^[:space:]]+$') NOT VALID;

CREATE INDEX IF NOT EXISTS sistema_webhooks_tenant_evento_idx
  ON public.sistema_webhooks (tenant_id, evento) WHERE ativo;

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sistema_webhooks' LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.sistema_webhooks', r.policyname);
  END LOOP;
END
$$;

ALTER TABLE public.sistema_webhooks ENABLE ROW LEVEL SECURITY;

-- Leitura pela empresa (a Exportação de Relatórios legada lê a URL no navegador)
CREATE POLICY sistema_webhooks_select ON public.sistema_webhooks
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual());

CREATE POLICY sistema_webhooks_insert ON public.sistema_webhooks
  FOR INSERT TO authenticated
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());

CREATE POLICY sistema_webhooks_update ON public.sistema_webhooks
  FOR UPDATE TO authenticated
  USING (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual())
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());

CREATE POLICY sistema_webhooks_delete ON public.sistema_webhooks
  FOR DELETE TO authenticated
  USING (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());

REVOKE ALL ON public.sistema_webhooks FROM anon;

-- ---------------------------------------------------------------------
-- 4. osr_parametros (uma linha por empresa)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_parametros (
  tenant_id              uuid PRIMARY KEY DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  retencao_pdfs          integer NOT NULL DEFAULT 3,
  max_fotos_comprovante  integer NOT NULL DEFAULT 12,
  pct_rendimento_minimo  numeric NOT NULL DEFAULT 50,
  garantia_padrao_dias   integer,
  atualizado_em          timestamptz NOT NULL DEFAULT now(),
  atualizado_por         text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_parametros_retencao_chk CHECK (retencao_pdfs BETWEEN 1 AND 20),
  CONSTRAINT osr_parametros_fotos_chk    CHECK (max_fotos_comprovante BETWEEN 1 AND 48),
  CONSTRAINT osr_parametros_pct_chk      CHECK (pct_rendimento_minimo BETWEEN 0 AND 100),
  CONSTRAINT osr_parametros_garantia_chk CHECK (garantia_padrao_dias IS NULL OR garantia_padrao_dias BETWEEN 0 AND 1825)
);

COMMENT ON TABLE public.osr_parametros IS
  'Parâmetros do Recondicionamento por empresa: retenção de PDFs, fotos do comprovante, rendimento mínimo e garantia padrão.';

INSERT INTO public.osr_parametros (tenant_id)
SELECT id FROM public.empresas_saas
ON CONFLICT (tenant_id) DO NOTHING;

DROP TRIGGER IF EXISTS trg_osr_parametros_atualizado_em ON public.osr_parametros;
CREATE TRIGGER trg_osr_parametros_atualizado_em BEFORE UPDATE ON public.osr_parametros
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

ALTER TABLE public.osr_parametros ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS osr_parametros_select ON public.osr_parametros;
DROP POLICY IF EXISTS osr_parametros_insert ON public.osr_parametros;
DROP POLICY IF EXISTS osr_parametros_update ON public.osr_parametros;
CREATE POLICY osr_parametros_select ON public.osr_parametros
  FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
CREATE POLICY osr_parametros_insert ON public.osr_parametros
  FOR INSERT TO authenticated
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());
CREATE POLICY osr_parametros_update ON public.osr_parametros
  FOR UPDATE TO authenticated
  USING (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual())
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());
REVOKE ALL ON public.osr_parametros FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.osr_parametros TO authenticated;

-- Parâmetros da empresa atual, com os padrões quando não houver linha
CREATE OR REPLACE FUNCTION public.fn_osr_parametros()
RETURNS public.osr_parametros
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v public.osr_parametros%ROWTYPE;
BEGIN
  SELECT * INTO v FROM public.osr_parametros WHERE tenant_id = public.fn_tenant_atual();
  IF NOT FOUND THEN
    v.tenant_id := public.fn_tenant_atual();
    v.retencao_pdfs := 3;
    v.max_fotos_comprovante := 12;
    v.pct_rendimento_minimo := 50;
  END IF;
  RETURN v;
END;
$$;

-- ---------------------------------------------------------------------
-- 5. osr_pdf_versoes (histórico dos PDFs gerados)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_pdf_versoes (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id        uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id         uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  via              text NOT NULL,
  versao           integer NOT NULL,
  storage_path     text NOT NULL,
  gerado_em        timestamptz NOT NULL DEFAULT now(),
  gerado_por       text DEFAULT (auth.jwt() ->> 'email'),
  removido_em      timestamptz,
  removido_motivo  text,
  CONSTRAINT osr_pdf_versoes_via_chk CHECK (via IN ('OPERACIONAL', 'GERENCIAL', 'COMPROVANTE_ENTREGA')),
  CONSTRAINT osr_pdf_versoes_versao_chk CHECK (versao > 0),
  CONSTRAINT osr_pdf_versoes_uk UNIQUE (ordem_id, versao),
  CONSTRAINT osr_pdf_versoes_path_chk CHECK (
    storage_path ~* '^https?://' OR split_part(storage_path, '/', 1) = tenant_id::text)
);

CREATE INDEX IF NOT EXISTS osr_pdf_versoes_ordem_idx ON public.osr_pdf_versoes (ordem_id, via, versao DESC);

COMMENT ON TABLE public.osr_pdf_versoes IS
  'Histórico dos PDFs da OSR. removido_em: arquivo apagado do bucket pela retenção (osr_parametros.retencao_pdfs).';

ALTER TABLE public.osr_pdf_versoes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS osr_pdf_versoes_select ON public.osr_pdf_versoes;
DROP POLICY IF EXISTS osr_pdf_versoes_insert ON public.osr_pdf_versoes;
DROP POLICY IF EXISTS osr_pdf_versoes_update ON public.osr_pdf_versoes;
-- Via Gerencial: só administrador ou acesso financeiro
CREATE POLICY osr_pdf_versoes_select ON public.osr_pdf_versoes
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual() AND (via <> 'GERENCIAL' OR public.fn_osr_pode_ver_custos()));
CREATE POLICY osr_pdf_versoes_insert ON public.osr_pdf_versoes
  FOR INSERT TO authenticated
  WITH CHECK (tenant_id = public.fn_tenant_atual() AND (via <> 'GERENCIAL' OR public.fn_osr_pode_ver_custos()));
CREATE POLICY osr_pdf_versoes_update ON public.osr_pdf_versoes
  FOR UPDATE TO authenticated
  USING (tenant_id = public.fn_tenant_atual() AND (via <> 'GERENCIAL' OR public.fn_osr_pode_ver_custos()))
  WITH CHECK (tenant_id = public.fn_tenant_atual() AND (via <> 'GERENCIAL' OR public.fn_osr_pode_ver_custos()));
-- Sem DELETE: o histórico é permanente (sai junto com a OSR)
REVOKE ALL ON public.osr_pdf_versoes FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.osr_pdf_versoes TO authenticated;

-- Backfill: o último PDF de cada via já gravado em osr_ordens
INSERT INTO public.osr_pdf_versoes (tenant_id, ordem_id, via, versao, storage_path, gerado_em, gerado_por)
SELECT o.tenant_id, o.id, x.via,
       coalesce(nullif(substring(x.arquivo FROM '-v([0-9]+)-[a-z_]+\.pdf$'), '')::integer, o.pdf_versao),
       x.arquivo, coalesce(x.gerado_em, o.atualizado_em), 'backfill fase 4'
FROM public.osr_ordens o
CROSS JOIN LATERAL (VALUES
  ('OPERACIONAL', o.pdf_url, o.pdf_gerado_em),
  ('GERENCIAL',   o.pdf_gerencial_url, o.pdf_gerencial_gerado_em)
) AS x(via, arquivo, gerado_em)
WHERE x.arquivo IS NOT NULL AND o.pdf_versao > 0
ON CONFLICT (ordem_id, versao) DO NOTHING;

-- ---------------------------------------------------------------------
-- 6. fn_osr_registrar_pdf v2 (mesma assinatura; retorno ampliado)
--    Grava a versão, aplica a retenção por via e devolve em "remover"
--    os storage_path que a Edge Function osr-n8n apaga do bucket.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_registrar_pdf(p_ordem_id uuid, p_via text, p_arquivo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_via       text := upper(btrim(coalesce(p_via, '')));
  v_arquivo   text := nullif(btrim(p_arquivo), '');
  v_tenant    uuid;
  v_versao    integer;
  v_retencao  integer;
  v_remover   jsonb;
BEGIN
  IF v_via NOT IN ('OPERACIONAL', 'GERENCIAL') THEN
    RAISE EXCEPTION 'Via inválida: use OPERACIONAL ou GERENCIAL.' USING ERRCODE = '22023';
  END IF;
  IF v_via = 'GERENCIAL' AND NOT public.fn_osr_pode_ver_custos() THEN
    RAISE EXCEPTION 'Sem permissão para a Via Gerencial (requer administrador ou acesso financeiro).' USING ERRCODE = '42501';
  END IF;
  IF v_arquivo IS NULL THEN
    RAISE EXCEPTION 'O servidor de PDF não devolveu o arquivo.' USING ERRCODE = '22023';
  END IF;

  SELECT tenant_id INTO v_tenant FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  -- storage_path na pasta de PDFs da própria OSR, ou URL https absoluta
  IF v_arquivo !~* '^https://'
     AND v_arquivo NOT LIKE v_tenant::text || '/' || p_ordem_id::text || '/pdf/%' THEN
    RAISE EXCEPTION 'Caminho do PDF fora da pasta da OSR.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.osr_ordens
  SET pdf_url                 = CASE WHEN v_via = 'OPERACIONAL' THEN v_arquivo ELSE pdf_url END,
      pdf_gerado_em           = CASE WHEN v_via = 'OPERACIONAL' THEN now() ELSE pdf_gerado_em END,
      pdf_gerencial_url       = CASE WHEN v_via = 'GERENCIAL' THEN v_arquivo ELSE pdf_gerencial_url END,
      pdf_gerencial_gerado_em = CASE WHEN v_via = 'GERENCIAL' THEN now() ELSE pdf_gerencial_gerado_em END,
      pdf_versao              = pdf_versao + 1
  WHERE id = p_ordem_id
  RETURNING pdf_versao INTO v_versao;

  INSERT INTO public.osr_pdf_versoes (tenant_id, ordem_id, via, versao, storage_path)
  VALUES (v_tenant, p_ordem_id, v_via, v_versao, v_arquivo)
  ON CONFLICT (ordem_id, versao) DO UPDATE
    SET via = EXCLUDED.via, storage_path = EXCLUDED.storage_path, gerado_em = now(), removido_em = NULL;

  -- Retenção: mantém as N versões mais recentes desta via
  SELECT retencao_pdfs INTO v_retencao FROM public.fn_osr_parametros();
  WITH excedentes AS (
    SELECT id
    FROM public.osr_pdf_versoes
    WHERE ordem_id = p_ordem_id AND via = v_via AND removido_em IS NULL
    ORDER BY versao DESC
    OFFSET greatest(coalesce(v_retencao, 3), 1)
  ),
  marcadas AS (
    UPDATE public.osr_pdf_versoes v
    SET removido_em = now(), removido_motivo = 'Retenção: mantidas as ' || coalesce(v_retencao, 3) || ' versões mais recentes'
    FROM excedentes e
    WHERE v.id = e.id
    RETURNING v.storage_path
  )
  SELECT coalesce(jsonb_agg(storage_path) FILTER (WHERE storage_path !~* '^https?://'), '[]'::jsonb)
    INTO v_remover
  FROM marcadas;

  RETURN jsonb_build_object('via', v_via, 'versao', v_versao, 'arquivo', v_arquivo, 'remover', v_remover);
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Limpeza retroativa (admin): por OSR, os arquivos a MANTER na pasta
--    {tenant}/{ordem}/pdf/. A Edge Function lista a pasta e apaga o resto
--    (inclusive PDFs antigos anteriores ao histórico).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_pdfs_aplicar_retencao(p_offset integer DEFAULT 0, p_limite integer DEFAULT 50)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_retencao integer;
  v_lote     jsonb;
  v_total    integer;
BEGIN
  IF NOT public.fn_is_admin_atual() THEN
    RAISE EXCEPTION 'Somente administradores podem limpar PDFs antigos.' USING ERRCODE = '42501';
  END IF;
  SELECT retencao_pdfs INTO v_retencao FROM public.fn_osr_parametros();
  v_retencao := greatest(coalesce(v_retencao, 3), 1);

  -- Marca os excedentes de cada via
  UPDATE public.osr_pdf_versoes v
  SET removido_em = now(), removido_motivo = 'Retenção (limpeza retroativa)'
  FROM (
    SELECT id, row_number() OVER (PARTITION BY ordem_id, via ORDER BY versao DESC) AS pos
    FROM public.osr_pdf_versoes
    WHERE removido_em IS NULL AND tenant_id = public.fn_tenant_atual()
  ) r
  WHERE v.id = r.id AND r.pos > v_retencao;

  SELECT count(*) INTO v_total
  FROM public.osr_ordens o
  WHERE o.tenant_id = public.fn_tenant_atual() AND o.pdf_versao > 0;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'ordem_id', o.id,
           'pasta',    o.tenant_id::text || '/' || o.id::text || '/pdf',
           'manter',   coalesce((
              SELECT jsonb_agg(v.storage_path)
              FROM public.osr_pdf_versoes v
              WHERE v.ordem_id = o.id AND v.removido_em IS NULL AND v.storage_path !~* '^https?://'
           ), '[]'::jsonb)) ORDER BY o.numero_osr), '[]'::jsonb)
    INTO v_lote
  FROM (
    SELECT * FROM public.osr_ordens
    WHERE tenant_id = public.fn_tenant_atual() AND pdf_versao > 0
    ORDER BY numero_osr
    OFFSET greatest(p_offset, 0) LIMIT least(greatest(p_limite, 1), 200)
  ) o;

  RETURN jsonb_build_object('total', v_total, 'offset', greatest(p_offset, 0), 'ordens', v_lote);
END;
$$;

-- ---------------------------------------------------------------------
-- 8. fn_osr_salvar_ficha_tecnica: cabeçalho + insumos em 1 transação
--    p_cabecalho: {produto_origem_id, produto_final_id, tempo_padrao_min, observacoes}
--    p_insumos  : [{produto_id, quantidade_prevista, unidade_medida}]
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_salvar_ficha_tecnica(
  p_ficha_id  uuid,
  p_cabecalho jsonb,
  p_insumos   jsonb DEFAULT '[]'::jsonb
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_id       uuid := p_ficha_id;
  v_origem   uuid := nullif(p_cabecalho ->> 'produto_origem_id', '')::uuid;
  v_final    uuid := nullif(p_cabecalho ->> 'produto_final_id', '')::uuid;
  v_tempo    integer := nullif(p_cabecalho ->> 'tempo_padrao_min', '')::numeric::integer;
  v_obs      text := nullif(btrim(p_cabecalho ->> 'observacoes'), '');
  v_insumos  jsonb := coalesce(p_insumos, '[]'::jsonb);
  v_qtd_dup  integer;
BEGIN
  IF v_origem IS NULL THEN
    RAISE EXCEPTION 'Selecione a carcaça (produto de origem).' USING ERRCODE = '22023';
  END IF;
  IF v_final IS NULL THEN
    RAISE EXCEPTION 'Selecione o produto final recondicionado.' USING ERRCODE = '22023';
  END IF;
  IF v_origem = v_final THEN
    RAISE EXCEPTION 'O produto final deve ser diferente da carcaça de origem.' USING ERRCODE = '22023';
  END IF;
  IF v_tempo IS NOT NULL AND v_tempo <= 0 THEN
    RAISE EXCEPTION 'O tempo padrão deve ser maior que zero.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_typeof(v_insumos) <> 'array' THEN
    RAISE EXCEPTION 'Lista de insumos inválida.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_insumos) e
    WHERE nullif(e ->> 'produto_id', '') IS NULL
       OR coalesce(nullif(e ->> 'quantidade_prevista', '')::numeric, 0) <= 0
  ) THEN
    RAISE EXCEPTION 'Informe o insumo e a quantidade prevista (maior que zero) de todos os itens.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_insumos) e
    WHERE coalesce(e ->> 'unidade_medida', 'un') NOT IN ('un', 'g', 'kg', 'ml', 'l')
  ) THEN
    RAISE EXCEPTION 'Unidade de medida inválida: use un, g, kg, ml ou l.' USING ERRCODE = '22023';
  END IF;
  SELECT count(*) - count(DISTINCT e ->> 'produto_id') INTO v_qtd_dup FROM jsonb_array_elements(v_insumos) e;
  IF v_qtd_dup > 0 THEN
    RAISE EXCEPTION 'O mesmo insumo foi informado mais de uma vez.' USING ERRCODE = '22023';
  END IF;

  BEGIN
    IF v_id IS NULL THEN
      INSERT INTO public.osr_fichas_tecnicas (produto_origem_id, produto_final_id, tempo_padrao_min, observacoes)
      VALUES (v_origem, v_final, v_tempo, v_obs)
      RETURNING id INTO v_id;
    ELSE
      UPDATE public.osr_fichas_tecnicas
      SET produto_origem_id = v_origem,
          produto_final_id  = v_final,
          tempo_padrao_min  = v_tempo,
          observacoes       = v_obs
      WHERE id = v_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Ficha técnica não encontrada.' USING ERRCODE = '22023';
      END IF;
    END IF;
  EXCEPTION WHEN unique_violation THEN
    -- 22023 (e não 23505) para a mensagem chegar intacta à tela
    RAISE EXCEPTION 'Já existe uma ficha técnica ativa para esta carcaça. Desative-a antes de ativar outra.'
      USING ERRCODE = '22023';
  END;

  -- Remove os insumos retirados e grava (insere/atualiza) os informados
  DELETE FROM public.osr_fichas_tecnicas_insumos fi
  WHERE fi.ficha_id = v_id
    AND NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_insumos) e WHERE (e ->> 'produto_id')::uuid = fi.produto_id);

  INSERT INTO public.osr_fichas_tecnicas_insumos (ficha_id, produto_id, quantidade_prevista, unidade_medida)
  SELECT v_id,
         (e ->> 'produto_id')::uuid,
         (e ->> 'quantidade_prevista')::numeric,
         coalesce(e ->> 'unidade_medida', 'un')
  FROM jsonb_array_elements(v_insumos) e
  ON CONFLICT (ficha_id, produto_id) DO UPDATE
    SET quantidade_prevista = EXCLUDED.quantidade_prevista,
        unidade_medida      = EXCLUDED.unidade_medida;

  RETURN v_id;
END;
$$;

-- ---------------------------------------------------------------------
-- Permissões das funções
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_parametros()                                  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_pdfs_aplicar_retencao(integer, integer)       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_salvar_ficha_tecnica(uuid, jsonb, jsonb)      FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_parametros()                               TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_pdfs_aplicar_retencao(integer, integer)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_salvar_ficha_tecnica(uuid, jsonb, jsonb)   TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência). ATENÇÃO: reabre permissoes e
-- sistema_webhooks para qualquer usuário logado (estado anterior inseguro).
--   BEGIN;
--   -- 8 / 7
--   DROP FUNCTION IF EXISTS public.fn_osr_salvar_ficha_tecnica(uuid, jsonb, jsonb);
--   DROP FUNCTION IF EXISTS public.fn_osr_pdfs_aplicar_retencao(integer, integer);
--   -- 6: reaplique a definição de fn_osr_registrar_pdf de 20261217_osr_fase3.sql
--   -- 5 / 4
--   DROP TABLE    IF EXISTS public.osr_pdf_versoes;
--   DROP FUNCTION IF EXISTS public.fn_osr_parametros();
--   DROP TABLE    IF EXISTS public.osr_parametros;
--   -- 3
--   DROP POLICY IF EXISTS sistema_webhooks_select ON public.sistema_webhooks;
--   DROP POLICY IF EXISTS sistema_webhooks_insert ON public.sistema_webhooks;
--   DROP POLICY IF EXISTS sistema_webhooks_update ON public.sistema_webhooks;
--   DROP POLICY IF EXISTS sistema_webhooks_delete ON public.sistema_webhooks;
--   CREATE POLICY "Permitir acesso total aos webhooks" ON public.sistema_webhooks
--     FOR ALL TO authenticated USING (true) WITH CHECK (true);
--   ALTER TABLE public.sistema_webhooks DROP CONSTRAINT IF EXISTS sistema_webhooks_url_https_chk;
--   ALTER TABLE public.sistema_webhooks ALTER COLUMN tenant_id DROP NOT NULL;
--   ALTER TABLE public.sistema_webhooks ALTER COLUMN tenant_id DROP DEFAULT;
--   DROP INDEX IF EXISTS public.sistema_webhooks_tenant_evento_idx;
--   -- 2
--   DROP TRIGGER  IF EXISTS trg_permissoes_protege_privilegios ON public.permissoes;
--   DROP FUNCTION IF EXISTS public.fn_permissoes_protege_privilegios();
--   DROP POLICY IF EXISTS permissoes_select ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_insert ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_update ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_delete ON public.permissoes;
--   CREATE POLICY "Acesso total a permissoes para autenticados" ON public.permissoes
--     FOR ALL TO authenticated USING (true) WITH CHECK (true);
--   -- (fn_is_admin_atual permanece: é usada pelas policies de outras tabelas)
--   COMMIT;
-- =====================================================================
