-- =====================================================================
-- Migration: 20261217_osr_fase3
-- Objetivo : Fase 3 do submódulo de Recondicionamento (OSR).
--            Incremental sobre 20261217_osr_fase2.sql (já aplicada).
--   1. Ficha técnica: osr_fichas_tecnicas + osr_fichas_tecnicas_insumos
--      (carcaça de origem -> produto final + insumos previstos)
--   2. Bancada fracionada: osr_bancada_lotes + osr_itens_insumos
--      (saldo do lote mantido por trigger, inclusive em DML direto)
--   3. log_requisicoes: vínculo com a OSR (osr_ordem_id, documento_ref)
--   4. osr_itens: custos de insumos/carcaça e rastreio da transformação
--   5. osr_ordens: PDF da Via Gerencial
--   6. Funções:
--        fn_osr_pode_ver_custos / fn_osr_empresa_atual
--        fn_osr_requisitar_insumo, fn_osr_bancada_receber
--        fn_osr_registrar_consumo, fn_osr_estornar_consumo
--        fn_osr_movimentar_estoque_item (carcaça -> produto final)
--        fn_osr_finalizar_item (tempo real + custos + estoque; retorna jsonb)
--        fn_osr_payload_pdf, fn_osr_registrar_pdf
--   7. Views: vw_osr_custos_itens, vw_osr_custos_ordens,
--      vw_osr_bancada_lotes, vw_osr_requisicoes_insumo, vw_osr_fichas_busca
--
-- Estoque do ERP (legado, sem tenant_id): só o saldo global
-- (log_produtos.estoque_atual) e o extrato (log_movimentacoes), como as
-- telas de Requisições/Entradas. log_produto_saldos/log_saldos não mudam.
--
-- Funções SECURITY INVOKER (RLS multi-tenant aplicada), exceto
-- fn_osr_pode_ver_custos e fn_osr_empresa_atual (DEFINER, restritas ao
-- usuário/tenant atual, como fn_tenant_atual).
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase3_check.sql
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 0. Guarda: fase 2 aplicada
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regprocedure('public.fn_osr_cronometro_iniciar(uuid)') IS NULL
     OR to_regclass('public.osr_apontamentos_tempo') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'osr_ativos'
                      AND column_name = 'propriedade_carcaca') THEN
    RAISE EXCEPTION 'Pré-requisito ausente: aplique antes 20261217_osr_fase2.sql.';
  END IF;
  -- Colunas legadas usadas pelas funções/views (conforme supabase/schema.json)
  IF (SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public'
        AND (table_name, column_name) IN (
          ('log_requisicoes', 'criado_em'), ('log_requisicoes', 'motivo_aplicacao'),
          ('log_produtos', 'estoque_atual'), ('log_produtos', 'custo_base'), ('log_produtos', 'atualizado_em'),
          ('log_movimentacoes', 'documento_ref'), ('log_movimentacoes', 'usuario_nome'),
          ('log_movimentacoes', 'centro_custo'), ('log_movimentacoes', 'custo_unitario'))) <> 9 THEN
    RAISE EXCEPTION 'Estrutura legada divergente do schema.json (log_requisicoes/log_produtos/log_movimentacoes). Revise antes de aplicar.';
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. Ficha técnica (carcaça de origem -> produto final + insumos)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_fichas_tecnicas (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id          uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_origem_id  uuid NOT NULL REFERENCES public.log_produtos(id),
  produto_final_id   uuid NOT NULL REFERENCES public.log_produtos(id),
  tempo_padrao_min   integer,
  ativo              boolean NOT NULL DEFAULT true,
  observacoes        text,
  criado_em          timestamptz NOT NULL DEFAULT now(),
  atualizado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por         text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_fichas_produtos_distintos_chk CHECK (produto_origem_id <> produto_final_id),
  CONSTRAINT osr_fichas_tempo_chk CHECK (tempo_padrao_min IS NULL OR tempo_padrao_min > 0)
);

-- Uma ficha ATIVA por carcaça de origem (por empresa)
CREATE UNIQUE INDEX IF NOT EXISTS osr_fichas_origem_ativa_uk
  ON public.osr_fichas_tecnicas (tenant_id, produto_origem_id) WHERE ativo;
CREATE INDEX IF NOT EXISTS osr_fichas_final_idx ON public.osr_fichas_tecnicas (produto_final_id);

COMMENT ON TABLE public.osr_fichas_tecnicas IS
  'Mapeia a carcaça (osr_ativos.produto_id) para o produto final recondicionado. Usada na transformação de estoque ao concluir item de carcaça EMPRESA.';

CREATE TABLE IF NOT EXISTS public.osr_fichas_tecnicas_insumos (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id            uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ficha_id             uuid NOT NULL REFERENCES public.osr_fichas_tecnicas(id) ON DELETE CASCADE,
  produto_id           uuid NOT NULL REFERENCES public.log_produtos(id),
  quantidade_prevista  numeric NOT NULL,
  unidade_medida       text NOT NULL DEFAULT 'un',
  criado_em            timestamptz NOT NULL DEFAULT now(),
  atualizado_em        timestamptz NOT NULL DEFAULT now(),
  criado_por           text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_fichas_insumos_qtd_chk CHECK (quantidade_prevista > 0),
  CONSTRAINT osr_fichas_insumos_unidade_chk CHECK (unidade_medida IN ('un', 'g', 'kg', 'ml', 'l')),
  CONSTRAINT osr_fichas_insumos_produto_uk UNIQUE (ficha_id, produto_id)
);

CREATE INDEX IF NOT EXISTS osr_fichas_insumos_ficha_idx ON public.osr_fichas_tecnicas_insumos (ficha_id);

-- ---------------------------------------------------------------------
-- 2. Bancada fracionada
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_bancada_lotes (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id           uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id          uuid NOT NULL REFERENCES public.log_produtos(id),
  requisicao_id       uuid REFERENCES public.log_requisicoes(id) ON DELETE SET NULL,
  quantidade_inicial  numeric NOT NULL,
  saldo               numeric NOT NULL,
  unidade_medida      text NOT NULL DEFAULT 'un',
  custo_total         numeric NOT NULL DEFAULT 0,
  custo_unitario      numeric GENERATED ALWAYS AS (custo_total / quantidade_inicial) STORED,
  status              text NOT NULL DEFAULT 'Aberto',
  recebido_em         timestamptz NOT NULL DEFAULT now(),
  recebido_por        text DEFAULT (auth.jwt() ->> 'email'),
  criado_em           timestamptz NOT NULL DEFAULT now(),
  atualizado_em       timestamptz NOT NULL DEFAULT now(),
  criado_por          text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_lotes_qtd_chk     CHECK (quantidade_inicial > 0),
  CONSTRAINT osr_lotes_saldo_chk   CHECK (saldo >= 0 AND saldo <= quantidade_inicial),
  CONSTRAINT osr_lotes_custo_chk   CHECK (custo_total >= 0),
  CONSTRAINT osr_lotes_unidade_chk CHECK (unidade_medida IN ('un', 'g', 'kg', 'ml', 'l')),
  CONSTRAINT osr_lotes_status_chk  CHECK (status IN ('Aberto', 'Esgotado'))
);

-- Uma requisição gera no máximo um lote
CREATE UNIQUE INDEX IF NOT EXISTS osr_lotes_requisicao_uk
  ON public.osr_bancada_lotes (requisicao_id) WHERE requisicao_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS osr_lotes_tenant_status_idx ON public.osr_bancada_lotes (tenant_id, status);
CREATE INDEX IF NOT EXISTS osr_lotes_produto_idx       ON public.osr_bancada_lotes (produto_id);

COMMENT ON TABLE public.osr_bancada_lotes IS
  'Insumos retirados do estoque (requisição "Insumo p/ Recondicionamento" atendida) e controlados na bancada em unidade de consumo. O estoque comercial já foi baixado no atendimento.';

CREATE TABLE IF NOT EXISTS public.osr_itens_insumos (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id          uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id           uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  item_id            uuid NOT NULL REFERENCES public.osr_itens(id) ON DELETE CASCADE,
  lote_id            uuid NOT NULL REFERENCES public.osr_bancada_lotes(id),
  produto_id         uuid NOT NULL REFERENCES public.log_produtos(id),
  quantidade         numeric NOT NULL,
  unidade_medida     text NOT NULL,
  custo_unitario     numeric NOT NULL,
  custo_total        numeric GENERATED ALWAYS AS (round(quantidade * custo_unitario, 4)) STORED,
  modo_lancamento    text NOT NULL DEFAULT 'QUANTIDADE',
  saldo_lote_antes   numeric,
  saldo_lote_depois  numeric,
  criado_em          timestamptz NOT NULL DEFAULT now(),
  criado_por         text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_itens_insumos_qtd_chk  CHECK (quantidade > 0),
  CONSTRAINT osr_itens_insumos_modo_chk CHECK (modo_lancamento IN ('QUANTIDADE', 'SALDO_RESTANTE'))
);

CREATE INDEX IF NOT EXISTS osr_itens_insumos_item_idx  ON public.osr_itens_insumos (item_id);
CREATE INDEX IF NOT EXISTS osr_itens_insumos_ordem_idx ON public.osr_itens_insumos (ordem_id);
CREATE INDEX IF NOT EXISTS osr_itens_insumos_lote_idx  ON public.osr_itens_insumos (lote_id);

-- ---------------------------------------------------------------------
-- 3. Requisição de insumo vinculada à OSR (colunas aditivas no legado)
-- ---------------------------------------------------------------------
ALTER TABLE public.log_requisicoes
  ADD COLUMN IF NOT EXISTS osr_ordem_id  uuid REFERENCES public.osr_ordens(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS documento_ref text;

CREATE INDEX IF NOT EXISTS log_requisicoes_osr_ordem_idx ON public.log_requisicoes (osr_ordem_id);

COMMENT ON COLUMN public.log_requisicoes.osr_ordem_id  IS 'OSR que pediu o insumo (motivo "Insumo p/ Recondicionamento").';
COMMENT ON COLUMN public.log_requisicoes.documento_ref IS 'Referência exibida ao estoquista, ex.: OSR-000123.';

-- ---------------------------------------------------------------------
-- 4. osr_itens: custos e rastreio da transformação de estoque
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_itens
  ADD COLUMN IF NOT EXISTS custo_insumos          numeric,
  ADD COLUMN IF NOT EXISTS custo_carcaca          numeric,
  ADD COLUMN IF NOT EXISTS ficha_tecnica_id       uuid REFERENCES public.osr_fichas_tecnicas(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS produto_final_id       uuid REFERENCES public.log_produtos(id),
  -- Sem FK: log_movimentacoes é legado (sem garantia de PK/unique declarada no schema.json)
  ADD COLUMN IF NOT EXISTS mov_saida_carcaca_id   uuid,
  ADD COLUMN IF NOT EXISTS mov_entrada_final_id   uuid,
  ADD COLUMN IF NOT EXISTS estoque_movimentado_em timestamptz;

COMMENT ON COLUMN public.osr_itens.custo_insumos IS 'Soma dos insumos de bancada consumidos (snapshot na finalização).';
COMMENT ON COLUMN public.osr_itens.custo_carcaca IS 'custo_base da carcaça baixada na transformação (somente carcaça EMPRESA com ficha).';

-- ---------------------------------------------------------------------
-- 5. osr_ordens: PDF da Via Gerencial (pdf_url = Via Operacional)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ordens
  ADD COLUMN IF NOT EXISTS pdf_gerencial_url       text,
  ADD COLUMN IF NOT EXISTS pdf_gerencial_gerado_em timestamptz;

COMMENT ON COLUMN public.osr_ordens.pdf_url           IS 'Via Operacional (sem custos): storage_path no bucket osr-anexos ou URL.';
COMMENT ON COLUMN public.osr_ordens.pdf_gerencial_url IS 'Via Gerencial (com custos): storage_path no bucket osr-anexos ou URL.';
COMMENT ON COLUMN public.osr_ordens.pdf_versao        IS 'Contador de PDFs gerados (as duas vias).';

-- Bloqueio de OSR finalizada: libera também as colunas da Via Gerencial
CREATE OR REPLACE FUNCTION public.fn_osr_bloquear_edicao_finalizada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_status         text;
  v_livres_ordem   text[] := ARRAY['status_faturamento', 'faturamento_id', 'orcamento_id', 'valor_orcado',
                                   'valor_faturado', 'pdf_url', 'pdf_gerado_em', 'pdf_versao',
                                   'pdf_gerencial_url', 'pdf_gerencial_gerado_em',
                                   'observacoes_tecnicas', 'atualizado_em'];
  v_livres_item    text[] := ARRAY['observacoes_tecnicas', 'atualizado_em'];
BEGIN
  IF TG_TABLE_NAME = 'osr_ordens' THEN
    IF OLD.status IN ('Concluída', 'Cancelada')
       AND (to_jsonb(NEW) - v_livres_ordem) IS DISTINCT FROM (to_jsonb(OLD) - v_livres_ordem) THEN
      RAISE EXCEPTION 'A OSR está % e não pode mais ser editada.', lower(OLD.status) USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  -- osr_itens
  SELECT o.status INTO v_status
  FROM public.osr_ordens o
  WHERE o.id = CASE WHEN TG_OP = 'DELETE' THEN OLD.ordem_id ELSE NEW.ordem_id END;

  -- Ordem inexistente (exclusão em cascata) ou ainda aberta: segue
  IF v_status IS NULL OR v_status NOT IN ('Concluída', 'Cancelada') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF TG_OP = 'UPDATE'
     AND (to_jsonb(NEW) - v_livres_item) IS NOT DISTINCT FROM (to_jsonb(OLD) - v_livres_item) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'A OSR está % e seus itens não podem mais ser alterados.', lower(v_status) USING ERRCODE = 'P0001';
END;
$$;

-- ---------------------------------------------------------------------
-- 1 + 2. Triggers de integridade
-- ---------------------------------------------------------------------

-- Insumo da ficha herda o tenant da ficha (ficha de outro tenant é invisível pela RLS)
CREATE OR REPLACE FUNCTION public.fn_osr_fichas_insumos_tenant()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_tenant uuid;
BEGIN
  SELECT f.tenant_id INTO v_tenant FROM public.osr_fichas_tecnicas f WHERE f.id = NEW.ficha_id;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Ficha técnica não encontrada.' USING ERRCODE = '22023';
  END IF;
  NEW.tenant_id := v_tenant;
  RETURN NEW;
END;
$$;

-- Consumo de insumo: valida o item, mantém o saldo do lote e congela o custo.
-- Vale para RPC e para DML direto (a RLS permite DML no próprio tenant).
CREATE OR REPLACE FUNCTION public.fn_osr_itens_insumos_sync()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_item_status   text;
  v_ordem_status  text;
  v_ordem_id      uuid;
  v_tenant        uuid;
  v_lote          public.osr_bancada_lotes%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'Lançamento de insumo não pode ser alterado: estorne e lance novamente.' USING ERRCODE = 'P0001';
  END IF;

  IF TG_OP = 'INSERT' THEN
    SELECT i.status, i.ordem_id, i.tenant_id, o.status
      INTO v_item_status, v_ordem_id, v_tenant, v_ordem_status
    FROM public.osr_itens i
    JOIN public.osr_ordens o ON o.id = i.ordem_id
    WHERE i.id = NEW.item_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
    END IF;
    IF v_ordem_status NOT IN ('Pendente', 'Em Andamento') OR v_item_status <> 'Em Andamento' THEN
      RAISE EXCEPTION 'Só é possível lançar insumos em item em andamento de OSR aberta.' USING ERRCODE = 'P0001';
    END IF;

    SELECT * INTO v_lote FROM public.osr_bancada_lotes WHERE id = NEW.lote_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Lote da bancada não encontrado.' USING ERRCODE = '22023';
    END IF;
    IF NEW.quantidade IS NULL OR NEW.quantidade <= 0 THEN
      RAISE EXCEPTION 'Informe uma quantidade maior que zero.' USING ERRCODE = '22023';
    END IF;
    IF NEW.quantidade > v_lote.saldo THEN
      RAISE EXCEPTION 'Saldo insuficiente no lote: restam % %.', trim_scale(v_lote.saldo), v_lote.unidade_medida
        USING ERRCODE = 'P0001';
    END IF;

    NEW.tenant_id         := v_tenant;
    NEW.ordem_id          := v_ordem_id;
    NEW.produto_id        := v_lote.produto_id;
    NEW.unidade_medida    := v_lote.unidade_medida;
    NEW.custo_unitario    := v_lote.custo_unitario;
    NEW.saldo_lote_antes  := v_lote.saldo;
    NEW.saldo_lote_depois := v_lote.saldo - NEW.quantidade;
    NEW.modo_lancamento   := coalesce(NEW.modo_lancamento, 'QUANTIDADE');

    UPDATE public.osr_bancada_lotes
    SET saldo  = saldo - NEW.quantidade,
        status = CASE WHEN saldo - NEW.quantidade = 0 THEN 'Esgotado' ELSE 'Aberto' END
    WHERE id = NEW.lote_id;

    RETURN NEW;
  END IF;

  -- DELETE (estorno): só com o item em andamento; exclusão em cascata segue
  SELECT i.status, o.status INTO v_item_status, v_ordem_status
  FROM public.osr_itens i
  JOIN public.osr_ordens o ON o.id = i.ordem_id
  WHERE i.id = OLD.item_id;
  IF FOUND AND (v_item_status <> 'Em Andamento' OR v_ordem_status NOT IN ('Pendente', 'Em Andamento')) THEN
    RAISE EXCEPTION 'Só é possível estornar insumos de item em andamento de OSR aberta.' USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.osr_bancada_lotes
  SET saldo  = least(quantidade_inicial, saldo + OLD.quantidade),
      status = 'Aberto'
  WHERE id = OLD.lote_id;

  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_osr_fichas_atualizado_em ON public.osr_fichas_tecnicas;
CREATE TRIGGER trg_osr_fichas_atualizado_em BEFORE UPDATE ON public.osr_fichas_tecnicas
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

DROP TRIGGER IF EXISTS trg_osr_fichas_insumos_atualizado_em ON public.osr_fichas_tecnicas_insumos;
CREATE TRIGGER trg_osr_fichas_insumos_atualizado_em BEFORE UPDATE ON public.osr_fichas_tecnicas_insumos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

DROP TRIGGER IF EXISTS trg_osr_fichas_insumos_tenant ON public.osr_fichas_tecnicas_insumos;
CREATE TRIGGER trg_osr_fichas_insumos_tenant BEFORE INSERT OR UPDATE OF ficha_id ON public.osr_fichas_tecnicas_insumos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_fichas_insumos_tenant();

DROP TRIGGER IF EXISTS trg_osr_lotes_atualizado_em ON public.osr_bancada_lotes;
CREATE TRIGGER trg_osr_lotes_atualizado_em BEFORE UPDATE ON public.osr_bancada_lotes
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

DROP TRIGGER IF EXISTS trg_osr_itens_insumos_sync ON public.osr_itens_insumos;
CREATE TRIGGER trg_osr_itens_insumos_sync BEFORE INSERT OR UPDATE OR DELETE ON public.osr_itens_insumos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_itens_insumos_sync();

DROP TRIGGER IF EXISTS trg_auditoria_osr_fichas ON public.osr_fichas_tecnicas;
CREATE TRIGGER trg_auditoria_osr_fichas AFTER INSERT OR UPDATE OR DELETE ON public.osr_fichas_tecnicas
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

DROP TRIGGER IF EXISTS trg_auditoria_osr_fichas_insumos ON public.osr_fichas_tecnicas_insumos;
CREATE TRIGGER trg_auditoria_osr_fichas_insumos AFTER INSERT OR UPDATE OR DELETE ON public.osr_fichas_tecnicas_insumos
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

DROP TRIGGER IF EXISTS trg_auditoria_osr_lotes ON public.osr_bancada_lotes;
CREATE TRIGGER trg_auditoria_osr_lotes AFTER INSERT OR UPDATE OR DELETE ON public.osr_bancada_lotes
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

DROP TRIGGER IF EXISTS trg_auditoria_osr_itens_insumos ON public.osr_itens_insumos;
CREATE TRIGGER trg_auditoria_osr_itens_insumos AFTER INSERT OR UPDATE OR DELETE ON public.osr_itens_insumos
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

-- ---------------------------------------------------------------------
-- 1 + 2. RLS multi-tenant (anon bloqueado)
--   Fichas: exclusão só por administrador (padrão de osr_defeitos).
-- ---------------------------------------------------------------------
DO $$
DECLARE
  t             text;
  v_delete_using text;
BEGIN
  FOREACH t IN ARRAY ARRAY['osr_fichas_tecnicas', 'osr_fichas_tecnicas_insumos',
                           'osr_bancada_lotes', 'osr_itens_insumos'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);

    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_update_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_delete_tenant', t);

    v_delete_using := CASE WHEN t = 'osr_fichas_tecnicas'
                           THEN 'tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual()'
                           ELSE 'tenant_id = public.fn_tenant_atual()' END;

    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())',
      t || '_select_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_insert_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_update_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)',
      t || '_delete_tenant', t, v_delete_using);

    EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;
END
$$;

-- ---------------------------------------------------------------------
-- 6.1 Permissões auxiliares (DEFINER, restritas ao usuário/tenant atual)
-- ---------------------------------------------------------------------
-- Pode ver custos (Via Gerencial): administrador ou acesso financeiro
CREATE OR REPLACE FUNCTION public.fn_osr_pode_ver_custos()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT bool_or(coalesce(p.is_admin, false) OR coalesce(p.acesso_financeiro, false))
    FROM public.permissoes p
    WHERE lower(p.email)      = lower(auth.jwt() ->> 'email')
       OR lower(p.email_auth) = lower(auth.jwt() ->> 'email')
  ), false);
$$;

-- Dados da empresa do usuário (empresas_saas não tem policy de leitura)
CREATE OR REPLACE FUNCTION public.fn_osr_empresa_atual()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object('id', e.id, 'nome_fantasia', e.nome_fantasia, 'cnpj', e.cnpj)
  FROM public.empresas_saas e
  WHERE e.id = public.fn_tenant_atual();
$$;

-- Nome do usuário logado (para requisição e extrato do estoque)
CREATE OR REPLACE FUNCTION public.fn_osr_nome_usuario_atual()
RETURNS text
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT coalesce(
    (SELECT nullif(btrim(p.nome), '')
     FROM public.permissoes p
     WHERE lower(p.email)      = lower(auth.jwt() ->> 'email')
        OR lower(p.email_auth) = lower(auth.jwt() ->> 'email')
     ORDER BY p.is_admin DESC NULLS LAST
     LIMIT 1),
    auth.jwt() ->> 'email'
  );
$$;

-- ---------------------------------------------------------------------
-- 6.2 Requisição de insumo aberta de dentro da OSR
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_requisitar_insumo(
  p_ordem_id    uuid,
  p_produto_id  uuid,
  p_quantidade  numeric,
  p_prioridade  text DEFAULT 'Normal'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem       public.osr_ordens%ROWTYPE;
  v_produto     text;
  v_prioridade  text := coalesce(nullif(btrim(p_prioridade), ''), 'Normal');
  v_numero      text;
  v_id          uuid;
BEGIN
  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'A OSR está %: não é possível requisitar insumos.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;
  IF p_quantidade IS NULL OR p_quantidade <= 0 THEN
    RAISE EXCEPTION 'Informe uma quantidade maior que zero.' USING ERRCODE = '22023';
  END IF;
  IF v_prioridade NOT IN ('Normal', 'Urgente', 'Emergência') THEN
    RAISE EXCEPTION 'Prioridade inválida: use Normal, Urgente ou Emergência.' USING ERRCODE = '22023';
  END IF;

  SELECT p.nome INTO v_produto FROM public.log_produtos p WHERE p.id = p_produto_id;
  IF v_produto IS NULL THEN
    RAISE EXCEPTION 'Produto não encontrado no catálogo.' USING ERRCODE = '22023';
  END IF;

  v_numero := 'OSR-' || lpad(v_ordem.numero_osr::text, 6, '0');

  INSERT INTO public.log_requisicoes (
    setor_solicitante, usuario_id, colaborador_nome, produto_id, produto_texto, quantidade,
    motivo_aplicacao, prioridade, status, osr_ordem_id, documento_ref
  ) VALUES (
    'Técnico / Assistência', auth.uid(), public.fn_osr_nome_usuario_atual(), p_produto_id, v_produto, p_quantidade,
    'Insumo p/ Recondicionamento', v_prioridade, 'Pendente', p_ordem_id, v_numero
  )
  RETURNING id INTO v_id;

  RETURN jsonb_build_object('id', v_id, 'documento_ref', v_numero, 'produto', v_produto, 'quantidade', p_quantidade);
END;
$$;

-- ---------------------------------------------------------------------
-- 6.3 Recebimento na bancada (requisição atendida -> lote)
--     p_quantidade_consumo: quantidade em unidade de consumo
--     (ex.: 1 frasco = 1000 g). Padrão: a quantidade da requisição em 'un'.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_bancada_receber(
  p_requisicao_id       uuid,
  p_quantidade_consumo  numeric DEFAULT NULL,
  p_unidade             text    DEFAULT NULL
)
RETURNS public.osr_bancada_lotes
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_req      public.log_requisicoes%ROWTYPE;
  v_custo    numeric;
  v_unidade  text := coalesce(nullif(lower(btrim(p_unidade)), ''), 'un');
  v_qtd      numeric;
  v_lote     public.osr_bancada_lotes%ROWTYPE;
BEGIN
  SELECT * INTO v_req FROM public.log_requisicoes WHERE id = p_requisicao_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Requisição não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_req.motivo_aplicacao IS DISTINCT FROM 'Insumo p/ Recondicionamento' THEN
    RAISE EXCEPTION 'Somente requisições "Insumo p/ Recondicionamento" entram na bancada.' USING ERRCODE = 'P0001';
  END IF;
  IF v_req.status IS DISTINCT FROM 'Atendido' THEN
    RAISE EXCEPTION 'A requisição ainda não foi atendida pelo estoque (status: %).', coalesce(v_req.status, '—')
      USING ERRCODE = 'P0001';
  END IF;
  IF v_req.produto_id IS NULL THEN
    RAISE EXCEPTION 'A requisição não tem produto do catálogo vinculado.' USING ERRCODE = 'P0001';
  END IF;
  -- Requisição vinculada a OSR: a OSR precisa ser do tenant do usuário (RLS)
  IF v_req.osr_ordem_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.osr_ordens o WHERE o.id = v_req.osr_ordem_id) THEN
    RAISE EXCEPTION 'Requisição vinculada a uma OSR de outra empresa.' USING ERRCODE = '42501';
  END IF;
  IF v_unidade NOT IN ('un', 'g', 'kg', 'ml', 'l') THEN
    RAISE EXCEPTION 'Unidade inválida: use un, g, kg, ml ou l.' USING ERRCODE = '22023';
  END IF;

  v_qtd := coalesce(p_quantidade_consumo, v_req.quantidade);
  IF v_qtd IS NULL OR v_qtd <= 0 THEN
    RAISE EXCEPTION 'Informe a quantidade recebida na bancada.' USING ERRCODE = '22023';
  END IF;

  SELECT coalesce(p.custo_base, 0) INTO v_custo FROM public.log_produtos p WHERE p.id = v_req.produto_id;

  BEGIN
    INSERT INTO public.osr_bancada_lotes (produto_id, requisicao_id, quantidade_inicial, saldo, unidade_medida, custo_total)
    VALUES (v_req.produto_id, v_req.id, v_qtd, v_qtd, v_unidade, round(coalesce(v_req.quantidade, 0) * v_custo, 4))
    RETURNING * INTO v_lote;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Esta requisição já foi recebida na bancada.' USING ERRCODE = 'P0001';
  END;

  RETURN v_lote;
END;
$$;

-- ---------------------------------------------------------------------
-- 6.4 Consumo de insumo no item (quantidade usada OU saldo restante)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_registrar_consumo(
  p_item_id          uuid,
  p_lote_id          uuid,
  p_quantidade_usada numeric DEFAULT NULL,
  p_saldo_restante   numeric DEFAULT NULL
)
RETURNS public.osr_itens_insumos
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_lote     public.osr_bancada_lotes%ROWTYPE;
  v_qtd      numeric;
  v_modo     text;
  v_consumo  public.osr_itens_insumos%ROWTYPE;
BEGIN
  IF (p_quantidade_usada IS NULL) = (p_saldo_restante IS NULL) THEN
    RAISE EXCEPTION 'Informe a quantidade usada OU o saldo restante na bancada.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_lote FROM public.osr_bancada_lotes WHERE id = p_lote_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Lote da bancada não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_lote.status <> 'Aberto' THEN
    RAISE EXCEPTION 'O lote está esgotado.' USING ERRCODE = 'P0001';
  END IF;

  IF p_saldo_restante IS NOT NULL THEN
    IF p_saldo_restante < 0 OR p_saldo_restante > v_lote.saldo THEN
      RAISE EXCEPTION 'Saldo restante deve estar entre 0 e % %.', trim_scale(v_lote.saldo), v_lote.unidade_medida
        USING ERRCODE = '22023';
    END IF;
    v_qtd  := v_lote.saldo - p_saldo_restante;
    v_modo := 'SALDO_RESTANTE';
  ELSE
    v_qtd  := p_quantidade_usada;
    v_modo := 'QUANTIDADE';
  END IF;

  IF v_qtd <= 0 THEN
    RAISE EXCEPTION 'Nada a lançar: a quantidade usada precisa ser maior que zero.' USING ERRCODE = '22023';
  END IF;

  -- produto/custo/saldo: preenchidos e validados por fn_osr_itens_insumos_sync
  INSERT INTO public.osr_itens_insumos (item_id, lote_id, quantidade, modo_lancamento,
                                        ordem_id, produto_id, unidade_medida, custo_unitario)
  VALUES (p_item_id, p_lote_id, v_qtd, v_modo,
          (SELECT ordem_id FROM public.osr_itens WHERE id = p_item_id),
          v_lote.produto_id, v_lote.unidade_medida, v_lote.custo_unitario)
  RETURNING * INTO v_consumo;

  RETURN v_consumo;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_osr_estornar_consumo(p_consumo_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_consumo public.osr_itens_insumos%ROWTYPE;
BEGIN
  DELETE FROM public.osr_itens_insumos WHERE id = p_consumo_id RETURNING * INTO v_consumo;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Lançamento de insumo não encontrado.' USING ERRCODE = '22023';
  END IF;
  RETURN jsonb_build_object('lote_id', v_consumo.lote_id, 'quantidade_devolvida', v_consumo.quantidade);
END;
$$;

-- ---------------------------------------------------------------------
-- 6.5 Transformação de estoque: carcaça (Saída) -> produto final (Entrada)
--     Só carcaça EMPRESA com ficha ativa. Idempotente por item.
--     Carcaça sem saldo: bloqueia (lance a entrada da carcaça antes).
--     Custo da Entrada = carcaça (custo_base) + insumos + mão de obra.
--     log_produtos.custo_base NÃO é alterado. Oportunidade nunca entra.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_movimentar_estoque_item(p_item_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item          public.osr_itens%ROWTYPE;
  v_ativo         public.osr_ativos%ROWTYPE;
  v_ficha         public.osr_fichas_tecnicas%ROWTYPE;
  v_numero        text;
  v_usuario       text := auth.jwt() ->> 'email';
  v_usuario_nome  text := public.fn_osr_nome_usuario_atual();
  v_origem_nome   text;
  v_origem_saldo  integer;
  v_custo_carcaca numeric;
  v_final_nome    text;
  v_custo_final   numeric;
  v_mov_saida     uuid;
  v_mov_entrada   uuid;
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_item.estoque_movimentado_em IS NOT NULL THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Estoque já movimentado para este item.');
  END IF;
  IF v_item.status <> 'Concluído' THEN
    RAISE EXCEPTION 'Somente item concluído com sucesso movimenta o estoque.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_ativo FROM public.osr_ativos WHERE id = v_item.ativo_id;
  IF v_ativo.propriedade_carcaca = 'CLIENTE' THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Carcaça do cliente: sem movimentação de estoque.');
  END IF;
  IF v_ativo.produto_id IS NULL THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Item sem produto do catálogo: sem movimentação de estoque.');
  END IF;

  SELECT * INTO v_ficha
  FROM public.osr_fichas_tecnicas
  WHERE produto_origem_id = v_ativo.produto_id AND ativo
  LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Sem ficha técnica ativa para este produto: sem movimentação de estoque.');
  END IF;

  SELECT 'OSR-' || lpad(o.numero_osr::text, 6, '0') INTO v_numero
  FROM public.osr_ordens o WHERE o.id = v_item.ordem_id;

  -- 1. Baixa da carcaça (atômica, sem saldo negativo)
  SELECT p.nome, coalesce(p.estoque_atual, 0) INTO v_origem_nome, v_origem_saldo
  FROM public.log_produtos p WHERE p.id = v_ficha.produto_origem_id;

  UPDATE public.log_produtos
  SET estoque_atual = estoque_atual - 1,
      atualizado_em = now()
  WHERE id = v_ficha.produto_origem_id
    AND coalesce(estoque_atual, 0) >= 1
  RETURNING coalesce(custo_base, 0) INTO v_custo_carcaca;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Estoque insuficiente da carcaça "%" (saldo: %). Lance a entrada da carcaça no estoque antes de concluir o item.',
      v_origem_nome, v_origem_saldo USING ERRCODE = 'P0001';
  END IF;

  INSERT INTO public.log_movimentacoes (
    produto_id, tipo, quantidade, custo_unitario, documento, documento_ref, fornecedor_cliente,
    centro_custo, usuario_id, usuario, usuario_nome
  ) VALUES (
    v_ficha.produto_origem_id, 'Saída', 1, v_custo_carcaca, v_numero, v_ativo.numero_serie,
    'Recondicionamento (carcaça)', 'Recondicionamento', auth.uid(), v_usuario, v_usuario_nome
  )
  RETURNING id INTO v_mov_saida;

  -- 2. Entrada do produto final com o custo real apurado
  v_custo_final := round(v_custo_carcaca + coalesce(v_item.custo_insumos, 0) + coalesce(v_item.custo_mao_obra, 0), 4);

  UPDATE public.log_produtos
  SET estoque_atual = coalesce(estoque_atual, 0) + 1,
      atualizado_em = now()
  WHERE id = v_ficha.produto_final_id
  RETURNING nome INTO v_final_nome;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto final da ficha técnica não encontrado.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.log_movimentacoes (
    produto_id, tipo, quantidade, custo_unitario, documento, documento_ref, fornecedor_cliente,
    centro_custo, usuario_id, usuario, usuario_nome
  ) VALUES (
    v_ficha.produto_final_id, 'Entrada', 1, v_custo_final, v_numero, v_ativo.numero_serie,
    'Recondicionamento (produto final)', 'Recondicionamento', auth.uid(), v_usuario, v_usuario_nome
  )
  RETURNING id INTO v_mov_entrada;

  UPDATE public.osr_itens
  SET ficha_tecnica_id       = v_ficha.id,
      produto_final_id       = v_ficha.produto_final_id,
      custo_carcaca          = v_custo_carcaca,
      mov_saida_carcaca_id   = v_mov_saida,
      mov_entrada_final_id   = v_mov_entrada,
      estoque_movimentado_em = now()
  WHERE id = p_item_id;

  RETURN jsonb_build_object(
    'movimentado', true,
    'motivo', null,
    'produto_origem', v_origem_nome,
    'produto_final', v_final_nome,
    'custo_carcaca', v_custo_carcaca,
    'custo_entrada', v_custo_final
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 6.6 Finalização do item (mesma assinatura; retorno passa a jsonb)
--     * fecha o cronômetro aberto
--     * tempo real = soma dos apontamentos (min. arredondado p/ cima);
--       sem apontamento, usa p_tempo_min (legado)
--     * mão de obra e oportunidade por segmento (valor/hora do técnico
--       de cada apontamento); snapshot = valor/hora médio ponderado
--     * custo_insumos = soma dos consumos de bancada
--     * SUCESSO: transformação de estoque (fn_osr_movimentar_estoque_item)
-- ---------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text);

CREATE FUNCTION public.fn_osr_finalizar_item(
  p_item_id            uuid,
  p_resultado          text,
  p_tempo_min          integer,
  p_servico_executado  text    DEFAULT NULL,
  p_laudo              text    DEFAULT NULL,
  p_sem_condicoes      boolean DEFAULT false,
  p_motivo             text    DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item        public.osr_itens%ROWTYPE;
  v_ordem       public.osr_ordens%ROWTYPE;
  v_resultado   text := upper(btrim(coalesce(p_resultado, '')));
  v_motivo      text := nullif(btrim(p_motivo), '');
  v_servico     text := nullif(btrim(p_servico_executado), '');
  v_sem_cond    boolean := coalesce(p_sem_condicoes, false);
  v_agora       timestamptz := now();
  v_qtd_apont   integer := 0;
  v_segundos    numeric := 0;
  v_tempo       integer;
  v_vh          numeric := 0;
  v_vo          numeric := 0;
  v_mo          numeric := 0;
  v_op          numeric := 0;
  v_insumos     numeric := 0;
  v_estoque     jsonb := jsonb_build_object('movimentado', false, 'motivo', 'Item descartado: sem movimentação de estoque.');
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_item.status <> 'Em Andamento' THEN
    RAISE EXCEPTION 'Somente itens em andamento podem ser finalizados.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = v_item.ordem_id;
  IF v_ordem.status IN ('Concluída', 'Cancelada') THEN
    RAISE EXCEPTION 'A OSR já está %.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;

  IF v_resultado NOT IN ('SUCESSO', 'FALHA') THEN
    RAISE EXCEPTION 'Resultado inválido: use SUCESSO (deu certo) ou FALHA (não deu certo).' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'SUCESSO' AND v_servico IS NULL THEN
    RAISE EXCEPTION 'Descreva o serviço executado.' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'FALHA' AND v_motivo IS NULL THEN
    RAISE EXCEPTION 'Informe o motivo do descarte para reciclagem.' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'SUCESSO' AND v_sem_cond AND v_motivo IS NULL THEN
    RAISE EXCEPTION 'Informe por que a carcaça não suporta novos recondicionamentos.' USING ERRCODE = '22023';
  END IF;

  -- Fecha o cronômetro em aberto (relógio do servidor)
  UPDATE public.osr_apontamentos_tempo
  SET pausado_em       = v_agora,
      duracao_segundos = greatest(0, floor(extract(epoch FROM v_agora - iniciado_em)))::integer,
      observacao_tempo = concat_ws(' · ', nullif(btrim(observacao_tempo), ''), 'Encerrado na finalização do item')
  WHERE item_id = p_item_id AND pausado_em IS NULL;

  SELECT count(*),
         coalesce(sum(a.duracao_segundos), 0),
         coalesce(sum(a.duracao_segundos / 3600.0 * coalesce(c.valor_hora, 0)), 0),
         coalesce(sum(a.duracao_segundos / 3600.0 * coalesce(c.valor_hora_oportunidade, 0)), 0)
    INTO v_qtd_apont, v_segundos, v_mo, v_op
  FROM public.osr_apontamentos_tempo a
  LEFT JOIN public.rh_colaboradores c ON c.id = a.tecnico_id
  WHERE a.item_id = p_item_id;

  IF v_qtd_apont > 0 THEN
    -- Tempo real apurado pelo cronômetro
    v_tempo := greatest(1, ceil(v_segundos / 60.0))::integer;
    IF v_segundos > 0 THEN
      v_vh := round(v_mo / (v_segundos / 3600.0), 4);
      v_vo := round(v_op / (v_segundos / 3600.0), 4);
    END IF;
    v_mo := round(v_mo, 2);
    v_op := round(v_op, 2);
  ELSE
    -- Sem cronômetro: tempo informado (fluxo legado)
    IF p_tempo_min IS NULL OR p_tempo_min <= 0 THEN
      RAISE EXCEPTION 'Informe o tempo gasto em minutos.' USING ERRCODE = '22023';
    END IF;
    v_tempo := p_tempo_min;
    SELECT coalesce(c.valor_hora, 0), coalesce(c.valor_hora_oportunidade, 0)
      INTO v_vh, v_vo
    FROM public.rh_colaboradores c
    WHERE c.id = v_ordem.tecnico_id;
    v_vh := coalesce(v_vh, 0);
    v_vo := coalesce(v_vo, 0);
    v_mo := round(v_tempo / 60.0 * v_vh, 2);
    v_op := round(v_tempo / 60.0 * v_vo, 2);
  END IF;

  SELECT coalesce(round(sum(ii.custo_total), 2), 0) INTO v_insumos
  FROM public.osr_itens_insumos ii
  WHERE ii.item_id = p_item_id;

  UPDATE public.osr_itens
  SET status                            = CASE WHEN v_resultado = 'SUCESSO' THEN 'Concluído' ELSE 'Descartado' END,
      tempo_gasto_min                   = v_tempo,
      servico_executado                 = v_servico,
      laudo                             = nullif(btrim(p_laudo), ''),
      valor_hora_custo_snapshot         = v_vh,
      valor_hora_oportunidade_snapshot  = v_vo,
      custo_mao_obra                    = v_mo,
      custo_oportunidade                = v_op,
      custo_insumos                     = v_insumos,
      data_conclusao                    = v_agora
  WHERE id = p_item_id;

  IF v_resultado = 'SUCESSO' THEN
    UPDATE public.osr_ativos
    SET status                    = 'Disponível',
        sem_condicoes_novo_recond = sem_condicoes_novo_recond OR v_sem_cond,
        motivo_sem_condicoes      = CASE WHEN v_sem_cond THEN v_motivo ELSE motivo_sem_condicoes END
    WHERE id = v_item.ativo_id;

    v_estoque := public.fn_osr_movimentar_estoque_item(p_item_id);
  ELSE
    UPDATE public.osr_ativos
    SET status                    = 'Descartado',
        data_descarte             = v_agora,
        motivo_descarte           = v_motivo,
        descartado_por            = auth.jwt() ->> 'email',
        sem_condicoes_novo_recond = true,
        motivo_sem_condicoes      = coalesce(motivo_sem_condicoes, v_motivo)
    WHERE id = v_item.ativo_id;
  END IF;

  RETURN jsonb_build_object(
    'resultado', v_resultado,
    'tempo_min', v_tempo,
    'tempo_pelo_cronometro', v_qtd_apont > 0,
    'custo_mao_obra', v_mo,
    'custo_oportunidade', v_op,
    'custo_insumos', v_insumos,
    'custo_real', v_insumos + v_mo,
    'estoque', v_estoque
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Views de custo, bancada, requisições e fichas
-- ---------------------------------------------------------------------

-- Custos por item. Itens finalizados: valores gravados na finalização.
-- Itens em andamento: estimativa pelos apontamentos (inclui o segmento aberto).
-- custo_real = insumos + mão de obra. Oportunidade fica SEMPRE separada.
CREATE OR REPLACE VIEW public.vw_osr_custos_itens
WITH (security_invoker = true)
AS
SELECT
  i.id                                                              AS item_id,
  i.tenant_id,
  i.ordem_id,
  i.status,
  coalesce(ap.qtd_apontamentos, 0)                                  AS qtd_apontamentos,
  coalesce(ap.cronometro_rodando, false)                            AS cronometro_rodando,
  coalesce(ap.segundos, 0)::integer                                 AS segundos_apontados,
  coalesce(i.tempo_gasto_min, ceil(coalesce(ap.segundos, 0) / 60.0)::integer) AS tempo_real_min,
  coalesce(ins.custo, 0)                                            AS custo_insumos,
  coalesce(i.custo_mao_obra, round(ap.mo, 2), 0)                    AS custo_mao_obra,
  round(coalesce(ins.custo, 0) + coalesce(i.custo_mao_obra, round(ap.mo, 2), 0), 2) AS custo_real,
  coalesce(i.custo_oportunidade, round(ap.op, 2), 0)                AS custo_oportunidade,
  i.custo_carcaca,
  (i.custo_mao_obra IS NULL)                                        AS custo_parcial,
  i.estoque_movimentado_em
FROM public.osr_itens i
LEFT JOIN LATERAL (
  SELECT count(*)::integer                                          AS qtd_apontamentos,
         bool_or(a.pausado_em IS NULL)                              AS cronometro_rodando,
         sum(s.seg)                                                 AS segundos,
         sum(s.seg / 3600.0 * coalesce(c.valor_hora, 0))            AS mo,
         sum(s.seg / 3600.0 * coalesce(c.valor_hora_oportunidade, 0)) AS op
  FROM public.osr_apontamentos_tempo a
  LEFT JOIN public.rh_colaboradores c ON c.id = a.tecnico_id
  CROSS JOIN LATERAL (
    SELECT coalesce(a.duracao_segundos, greatest(0, extract(epoch FROM now() - a.iniciado_em)))::numeric AS seg
  ) s
  WHERE a.item_id = i.id
) ap ON true
LEFT JOIN LATERAL (
  SELECT round(sum(ii.custo_total), 2) AS custo
  FROM public.osr_itens_insumos ii
  WHERE ii.item_id = i.id
) ins ON true;

CREATE OR REPLACE VIEW public.vw_osr_custos_ordens
WITH (security_invoker = true)
AS
SELECT
  c.ordem_id,
  c.tenant_id,
  count(*)::integer               AS total_itens,
  sum(c.tempo_real_min)::integer  AS tempo_real_min,
  sum(c.custo_insumos)            AS custo_insumos,
  sum(c.custo_mao_obra)           AS custo_mao_obra,
  sum(c.custo_real)               AS custo_real,
  sum(c.custo_oportunidade)       AS custo_oportunidade,
  sum(coalesce(c.custo_carcaca, 0)) AS custo_carcacas,
  bool_or(c.custo_parcial)        AS custo_parcial,
  bool_or(c.cronometro_rodando)   AS cronometro_rodando
FROM public.vw_osr_custos_itens c
GROUP BY c.ordem_id, c.tenant_id;

CREATE OR REPLACE VIEW public.vw_osr_bancada_lotes
WITH (security_invoker = true)
AS
SELECT
  l.id,
  l.tenant_id,
  l.produto_id,
  l.requisicao_id,
  l.quantidade_inicial,
  l.saldo,
  l.unidade_medida,
  l.custo_total,
  l.custo_unitario,
  l.status,
  l.recebido_em,
  l.recebido_por,
  p.nome                AS produto_nome,
  p.sku                 AS produto_sku,
  r.documento_ref,
  r.osr_ordem_id,
  r.colaborador_nome,
  lower(concat_ws(' ', p.nome, p.sku, r.documento_ref, r.colaborador_nome, l.unidade_medida)) AS texto_busca
FROM public.osr_bancada_lotes l
JOIN public.log_produtos p        ON p.id = l.produto_id
LEFT JOIN public.log_requisicoes r ON r.id = l.requisicao_id;

-- Requisições de insumo do recondicionamento. Vinculadas a OSR: só as
-- OSR visíveis ao tenant (RLS de osr_ordens); sem vínculo: legado.
CREATE OR REPLACE VIEW public.vw_osr_requisicoes_insumo
WITH (security_invoker = true)
AS
SELECT
  r.id,
  r.osr_ordem_id,
  r.documento_ref,
  r.produto_id,
  r.produto_texto,
  r.quantidade,
  r.prioridade,
  r.status,
  r.colaborador_nome,
  r.setor_solicitante,
  r.criado_em,
  r.data_atendimento,
  r.observacoes_atendimento,
  o.numero_osr,
  l.id                      AS lote_id,
  (l.id IS NOT NULL)        AS recebido,
  lower(concat_ws(' ', r.produto_texto, r.documento_ref, r.colaborador_nome)) AS texto_busca
FROM public.log_requisicoes r
LEFT JOIN public.osr_ordens o        ON o.id = r.osr_ordem_id
LEFT JOIN public.osr_bancada_lotes l ON l.requisicao_id = r.id
WHERE r.motivo_aplicacao = 'Insumo p/ Recondicionamento'
  AND (r.osr_ordem_id IS NULL OR o.id IS NOT NULL);

CREATE OR REPLACE VIEW public.vw_osr_fichas_busca
WITH (security_invoker = true)
AS
SELECT
  f.id,
  f.tenant_id,
  f.produto_origem_id,
  f.produto_final_id,
  f.tempo_padrao_min,
  f.ativo,
  f.observacoes,
  f.atualizado_em,
  po.nome   AS origem_nome,
  po.sku    AS origem_sku,
  coalesce(po.estoque_atual, 0) AS origem_estoque,
  pf.nome   AS final_nome,
  pf.sku    AS final_sku,
  coalesce(pf.estoque_atual, 0) AS final_estoque,
  (SELECT count(*)::integer FROM public.osr_fichas_tecnicas_insumos fi WHERE fi.ficha_id = f.id) AS total_insumos,
  lower(concat_ws(' ', po.nome, po.sku, po.modelo, pf.nome, pf.sku, pf.modelo)) AS texto_busca
FROM public.osr_fichas_tecnicas f
JOIN public.log_produtos po ON po.id = f.produto_origem_id
JOIN public.log_produtos pf ON pf.id = f.produto_final_id;

REVOKE ALL ON public.vw_osr_custos_itens        FROM anon;
REVOKE ALL ON public.vw_osr_custos_ordens       FROM anon;
REVOKE ALL ON public.vw_osr_bancada_lotes       FROM anon;
REVOKE ALL ON public.vw_osr_requisicoes_insumo  FROM anon;
REVOKE ALL ON public.vw_osr_fichas_busca        FROM anon;
GRANT SELECT ON public.vw_osr_custos_itens       TO authenticated;
GRANT SELECT ON public.vw_osr_custos_ordens      TO authenticated;
GRANT SELECT ON public.vw_osr_bancada_lotes      TO authenticated;
GRANT SELECT ON public.vw_osr_requisicoes_insumo TO authenticated;
GRANT SELECT ON public.vw_osr_fichas_busca       TO authenticated;

-- ---------------------------------------------------------------------
-- 6.7 PDF da OSR (n8n + Gotenberg)
--     fn_osr_payload_pdf: payload único montado no servidor.
--       OPERACIONAL: sem nenhum campo de custo.
--       GERENCIAL  : com custos; exige admin ou acesso financeiro.
--     fn_osr_registrar_pdf: grava o arquivo e incrementa pdf_versao.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_payload_pdf(p_ordem_id uuid, p_via text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_via        text := upper(btrim(coalesce(p_via, '')));
  v_gerencial  boolean;
  v_o          public.osr_ordens%ROWTYPE;
  v_numero     text;
  v_versao     integer;
  v_tz         constant text := 'America/Belem';
  v_fmt        constant text := 'DD/MM/YYYY HH24:MI';
  v_cliente    jsonb;
  v_tecnico    jsonb;
  v_req        text;
  v_itens      jsonb;
  v_totais     jsonb;
  v_ct         record;
BEGIN
  IF v_via NOT IN ('OPERACIONAL', 'GERENCIAL') THEN
    RAISE EXCEPTION 'Via inválida: use OPERACIONAL ou GERENCIAL.' USING ERRCODE = '22023';
  END IF;
  v_gerencial := v_via = 'GERENCIAL';
  IF v_gerencial AND NOT public.fn_osr_pode_ver_custos() THEN
    RAISE EXCEPTION 'Sem permissão para a Via Gerencial (requer administrador ou acesso financeiro).' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;

  v_numero := 'OSR-' || lpad(v_o.numero_osr::text, 6, '0');
  v_versao := v_o.pdf_versao + 1;

  SELECT jsonb_build_object('codigo', lpad(coalesce(c.codigo_sequencial, 0)::text, 4, '0'),
                            'nome', coalesce(c.nome_fantasia, c.razao_social),
                            'cnpj_cpf', c.cnpj_cpf)
    INTO v_cliente
  FROM public.log_clientes c WHERE c.id = v_o.cliente_id;
  v_cliente := coalesce(v_cliente, jsonb_build_object('codigo', '0000', 'nome', 'Estoque próprio', 'cnpj_cpf', null));

  SELECT jsonb_build_object('nome', t.nome, 'sigla', t.sigla_tecnico) INTO v_tecnico
  FROM public.rh_colaboradores t WHERE t.id = v_o.tecnico_id;

  SELECT concat_ws(' · ', r.produto_texto || ' (x' || trim_scale(r.quantidade) || ')', r.colaborador_nome, r.setor_solicitante)
    INTO v_req
  FROM public.log_requisicoes r WHERE r.id = v_o.requisicao_id;

  SELECT coalesce(jsonb_agg(x.obj ORDER BY x.seq), '[]'::jsonb) INTO v_itens
  FROM (
    SELECT
      row_number() OVER (ORDER BY i.criado_em, i.id) AS seq,
      jsonb_build_object(
        'seq',                 row_number() OVER (ORDER BY i.criado_em, i.id),
        'descricao',           coalesce(pr.nome, a.descricao, 'Item sem descrição'),
        'tipo_item',           a.tipo_item,
        'numero_serie',        btrim(a.numero_serie),
        'numero_serie_original', a.numero_serie_original,
        'propriedade_carcaca', a.propriedade_carcaca,
        'defeito',             concat_ws(' — ', d.descricao, nullif(btrim(i.defeito_relatado), '')),
        'servico_executado',   i.servico_executado,
        'laudo',               i.laudo,
        'observacoes_tecnicas', i.observacoes_tecnicas,
        'status',              i.status,
        'motivo_descarte',     CASE WHEN i.status = 'Descartado' THEN a.motivo_descarte END,
        'data_conclusao',      to_char(i.data_conclusao AT TIME ZONE v_tz, v_fmt),
        'tempo_real_min',      ci.tempo_real_min,
        'insumos',             coalesce(ins.resumo, '[]'::jsonb),
        'estoque', jsonb_build_object(
                     'movimentado',   i.estoque_movimentado_em IS NOT NULL,
                     'carcaca',       CASE WHEN i.estoque_movimentado_em IS NOT NULL THEN pr.nome END,
                     'produto_final', pf.nome)
      )
      || CASE WHEN v_gerencial THEN jsonb_build_object(
           'custos', jsonb_build_object(
             'insumos',         ci.custo_insumos,
             'mao_obra',        ci.custo_mao_obra,
             'real',            ci.custo_real,
             'oportunidade',    ci.custo_oportunidade,
             'carcaca',         i.custo_carcaca,
             'parcial',         ci.custo_parcial,
             'insumos_detalhe', coalesce(ins.detalhe, '[]'::jsonb)))
         ELSE '{}'::jsonb END AS obj
    FROM public.osr_itens i
    JOIN public.osr_ativos a              ON a.id = i.ativo_id
    LEFT JOIN public.log_produtos pr      ON pr.id = a.produto_id
    LEFT JOIN public.log_produtos pf      ON pf.id = i.produto_final_id
    LEFT JOIN public.osr_defeitos d       ON d.id = i.defeito_id
    LEFT JOIN public.vw_osr_custos_itens ci ON ci.item_id = i.id
    LEFT JOIN LATERAL (
      SELECT
        jsonb_agg(jsonb_build_object('produto', g.nome, 'quantidade', trim_scale(g.qtd), 'unidade', g.unidade_medida)
                  ORDER BY g.nome) AS resumo,
        jsonb_agg(jsonb_build_object('produto', g.nome, 'quantidade', trim_scale(g.qtd), 'unidade', g.unidade_medida,
                                     'custo_unitario', round(g.custo / nullif(g.qtd, 0), 4),
                                     'custo_total', round(g.custo, 2))
                  ORDER BY g.nome) AS detalhe
      FROM (
        SELECT p.nome, ii.unidade_medida, sum(ii.quantidade) AS qtd, sum(ii.custo_total) AS custo
        FROM public.osr_itens_insumos ii
        JOIN public.log_produtos p ON p.id = ii.produto_id
        WHERE ii.item_id = i.id
        GROUP BY p.nome, ii.unidade_medida
      ) g
    ) ins ON true
    WHERE i.ordem_id = p_ordem_id
  ) x;

  SELECT * INTO v_ct FROM public.vw_osr_custos_ordens WHERE ordem_id = p_ordem_id;

  v_totais := jsonb_build_object('itens', coalesce(v_ct.total_itens, 0), 'tempo_real_min', coalesce(v_ct.tempo_real_min, 0))
    || CASE WHEN v_gerencial THEN jsonb_build_object(
         'custos', jsonb_build_object(
           'insumos',      coalesce(v_ct.custo_insumos, 0),
           'mao_obra',     coalesce(v_ct.custo_mao_obra, 0),
           'real',         coalesce(v_ct.custo_real, 0),
           'oportunidade', coalesce(v_ct.custo_oportunidade, 0),
           'carcacas',     coalesce(v_ct.custo_carcacas, 0),
           'parcial',      coalesce(v_ct.custo_parcial, false)))
       ELSE '{}'::jsonb END;

  RETURN jsonb_build_object(
    'evento',              'osr_gerar_pdf',
    'via',                 v_via,
    'versao',              v_versao,
    'gerado_em',           to_char(now() AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS') || '-03:00',
    'gerado_em_formatado', to_char(now() AT TIME ZONE v_tz, v_fmt),
    'gerado_por',          auth.jwt() ->> 'email',
    'empresa',             public.fn_osr_empresa_atual(),
    'destino', jsonb_build_object(
      'bucket',       'osr-anexos',
      'storage_path', v_o.tenant_id::text || '/' || v_o.id::text || '/pdf/' || v_numero
                      || '-v' || v_versao || '-' || lower(v_via) || '.pdf'),
    'ordem', jsonb_build_object(
      'id',                   v_o.id,
      'numero',               v_numero,
      'status',               v_o.status,
      'prioridade',           v_o.prioridade,
      'origem',               v_o.origem,
      'data_abertura',        to_char(v_o.data_abertura AT TIME ZONE v_tz, v_fmt),
      'data_inicio',          to_char(v_o.data_inicio AT TIME ZONE v_tz, v_fmt),
      'data_conclusao',       to_char(v_o.data_conclusao AT TIME ZONE v_tz, v_fmt),
      'observacoes',          v_o.observacoes,
      'observacoes_tecnicas', v_o.observacoes_tecnicas,
      'motivo_cancelamento',  v_o.motivo_cancelamento,
      'requisicao_ref',       v_req),
    'cliente',             v_cliente,
    'tecnico',             v_tecnico,
    'itens',               v_itens,
    'totais',              v_totais
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_osr_registrar_pdf(p_ordem_id uuid, p_via text, p_arquivo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_via      text := upper(btrim(coalesce(p_via, '')));
  v_arquivo  text := nullif(btrim(p_arquivo), '');
  v_tenant   uuid;
  v_versao   integer;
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
  -- storage_path na pasta do próprio tenant, ou URL absoluta (alternativa file_url)
  IF v_arquivo !~* '^https?://' AND split_part(v_arquivo, '/', 1) <> v_tenant::text THEN
    RAISE EXCEPTION 'Caminho do PDF fora da pasta da empresa.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.osr_ordens
  SET pdf_url                 = CASE WHEN v_via = 'OPERACIONAL' THEN v_arquivo ELSE pdf_url END,
      pdf_gerado_em           = CASE WHEN v_via = 'OPERACIONAL' THEN now() ELSE pdf_gerado_em END,
      pdf_gerencial_url       = CASE WHEN v_via = 'GERENCIAL' THEN v_arquivo ELSE pdf_gerencial_url END,
      pdf_gerencial_gerado_em = CASE WHEN v_via = 'GERENCIAL' THEN now() ELSE pdf_gerencial_gerado_em END,
      pdf_versao              = pdf_versao + 1
  WHERE id = p_ordem_id
  RETURNING pdf_versao INTO v_versao;

  RETURN jsonb_build_object('via', v_via, 'versao', v_versao, 'arquivo', v_arquivo);
END;
$$;

-- ---------------------------------------------------------------------
-- 6.x Permissões das funções
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_pode_ver_custos()                                   FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_empresa_atual()                                     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_nome_usuario_atual()                                FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_requisitar_insumo(uuid, uuid, numeric, text)        FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_bancada_receber(uuid, numeric, text)                FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_registrar_consumo(uuid, uuid, numeric, numeric)     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_estornar_consumo(uuid)                              FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_movimentar_estoque_item(uuid)                       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_payload_pdf(uuid, text)                             FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)                     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_fichas_insumos_tenant()                             FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_itens_insumos_sync()                                FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_bloquear_edicao_finalizada()                        FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fn_osr_pode_ver_custos()                                TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_empresa_atual()                                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_nome_usuario_atual()                             TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_requisitar_insumo(uuid, uuid, numeric, text)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_bancada_receber(uuid, numeric, text)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_registrar_consumo(uuid, uuid, numeric, numeric)  TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_estornar_consumo(uuid)                           TO authenticated;
-- SECURITY INVOKER chamada por fn_osr_finalizar_item: o authenticated precisa de EXECUTE
-- (idempotente por item e só age em item concluído)
GRANT EXECUTE ON FUNCTION public.fn_osr_movimentar_estoque_item(uuid)                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_payload_pdf(uuid, text)                          TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)                  TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência — APAGA fichas, lotes e consumos;
-- movimentações de estoque já lançadas em log_movimentacoes permanecem):
--   BEGIN;
--   DROP VIEW     IF EXISTS public.vw_osr_custos_ordens;
--   DROP VIEW     IF EXISTS public.vw_osr_custos_itens;
--   DROP VIEW     IF EXISTS public.vw_osr_bancada_lotes;
--   DROP VIEW     IF EXISTS public.vw_osr_requisicoes_insumo;
--   DROP VIEW     IF EXISTS public.vw_osr_fichas_busca;
--   DROP FUNCTION IF EXISTS public.fn_osr_registrar_pdf(uuid, text, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_payload_pdf(uuid, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text);
--   -- reaplicar fn_osr_finalizar_item de 20261216_osr_fase1_complemento.sql (retorno void)
--   DROP FUNCTION IF EXISTS public.fn_osr_movimentar_estoque_item(uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_estornar_consumo(uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_registrar_consumo(uuid, uuid, numeric, numeric);
--   DROP FUNCTION IF EXISTS public.fn_osr_bancada_receber(uuid, numeric, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_requisitar_insumo(uuid, uuid, numeric, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_nome_usuario_atual();
--   DROP FUNCTION IF EXISTS public.fn_osr_empresa_atual();
--   DROP FUNCTION IF EXISTS public.fn_osr_pode_ver_custos();
--   DROP TABLE    IF EXISTS public.osr_itens_insumos;
--   DROP TABLE    IF EXISTS public.osr_bancada_lotes;
--   ALTER TABLE public.osr_itens DROP COLUMN IF EXISTS custo_insumos, DROP COLUMN IF EXISTS custo_carcaca,
--     DROP COLUMN IF EXISTS ficha_tecnica_id, DROP COLUMN IF EXISTS produto_final_id,
--     DROP COLUMN IF EXISTS mov_saida_carcaca_id, DROP COLUMN IF EXISTS mov_entrada_final_id,
--     DROP COLUMN IF EXISTS estoque_movimentado_em;
--   DROP TABLE    IF EXISTS public.osr_fichas_tecnicas_insumos;
--   DROP TABLE    IF EXISTS public.osr_fichas_tecnicas;
--   DROP FUNCTION IF EXISTS public.fn_osr_itens_insumos_sync();
--   DROP FUNCTION IF EXISTS public.fn_osr_fichas_insumos_tenant();
--   ALTER TABLE public.log_requisicoes DROP COLUMN IF EXISTS osr_ordem_id, DROP COLUMN IF EXISTS documento_ref;
--   ALTER TABLE public.osr_ordens DROP COLUMN IF EXISTS pdf_gerencial_url, DROP COLUMN IF EXISTS pdf_gerencial_gerado_em;
--   -- reaplicar fn_osr_bloquear_edicao_finalizada de 20261217_osr_fase2.sql
--   COMMIT;
-- =====================================================================
