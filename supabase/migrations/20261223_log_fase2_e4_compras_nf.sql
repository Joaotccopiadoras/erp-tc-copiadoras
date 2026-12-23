-- =====================================================================
-- Logística · Fase 2 · Entrega 4
-- Ordens de Compra com ciclo de status e recebimento por item, Entrada de
-- NF atômica (estoque + pedido + financeiro + séries + CT-e) e reposição.
--
--   1. Saneamento multi-tenant (tenant_id + RLS, anon bloqueado) de
--      log_fornecedores, log_pedidos_compra, log_pedidos_compra_itens,
--      log_documentos_entrada, log_ctes e log_numeros_serie. Backfill do
--      tenant: itens pelo pedido; o resto pela única empresa existente.
--      ATENÇÃO: log_fornecedores.portal_senha continua em texto puro (fica
--      só visível à própria empresa); tratar em entrega futura.
--   2. Pedido de compra: status RASCUNHO, ENVIADO, RECEBIDO_PARCIAL,
--      CONCLUIDO, CANCELADO (legado: Aberto -> ENVIADO; Concluído/Recebido
--      -> CONCLUIDO com recebido = pedido; Cancelado -> CANCELADO).
--      Itens: quantidade_pedida (era quantidade), custo_unitario_previsto
--      (era preco_unitario), quantidade_recebida, previsão e observação,
--      quantidades numeric(12,3). Itens e cabeçalho só mudam no RASCUNHO;
--      status e quantidade recebida só pelas RPCs (marca log.compras_rpc).
--   3. RPCs de pedido: fn_log_pedido_compra_salvar(jsonb) e
--      fn_log_pedido_compra_acao(uuid, text, text) (ENVIAR, VOLTAR_RASCUNHO,
--      CANCELAR, ENCERRAR).
--   4. Entrada de NF: log_documentos_entrada ganha pedido_compra_id,
--      local_id e criado_por; nova log_documentos_entrada_itens.
--      fn_log_entrada_nf_registrar(jsonb) grava tudo numa transação.
--   5. vw_log_catalogo_disponibilidade.qtd_em_compra = soma de
--      GREATEST(pedida - recebida, 0) dos pedidos ENVIADO/RECEBIDO_PARCIAL
--      (fn_log_catalogo_buscar lê a view: filtro "em compra" já acompanha).
--   6. fn_log_reposicao_buscar: saldo negativo, abaixo do mínimo ou no
--      ponto de pedido, já descontando o que está em compra.
--
-- PUBLICAÇÃO: a tela legada de Compras (pages/Compras.tsx) grava status
-- 'Aberto' e as colunas antigas dos itens; depois desta migration ela deixa
-- de criar pedidos. Aplique junto com o front da Etapa 4B. A tela legada de
-- Entradas continua funcionando até a 4C.
--
-- Para colar e rodar no SQL Editor do Supabase: sem BEGIN/COMMIT externos,
-- sem TEMP TABLE, sem schema auxiliar; checagens em blocos DO
-- independentes. Pode ser rodada de novo. ANTES: backup.
-- DEPOIS: supabase/tests/log_fase2_e4_check.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Guardas
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_empresas integer;
  v_sem_tenant boolean := false;
  r record;
BEGIN
  IF to_regprocedure('public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean)') IS NULL
     OR to_regprocedure('public.fn_log_produto_salvar(jsonb)') IS NULL
     OR to_regclass('public.log_ncms') IS NULL THEN
    RAISE EXCEPTION 'E4 abortada: aplique antes a E3 completa (catálogo e NCMs).';
  END IF;

  -- Backfill de tenant_id só é seguro com uma única empresa
  SELECT count(*) INTO v_empresas FROM public.empresas_saas;
  FOR r IN SELECT unnest(ARRAY['log_fornecedores', 'log_pedidos_compra', 'log_documentos_entrada',
                               'log_ctes', 'log_numeros_serie']) AS t LOOP
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_schema = 'public' AND table_name = r.t AND column_name = 'tenant_id') THEN
      EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I)', r.t) INTO v_sem_tenant;
      IF v_sem_tenant AND v_empresas <> 1 THEN
        RAISE EXCEPTION 'E4 abortada: % tem registros sem tenant_id e há % empresas; defina o tenant manualmente.', r.t, v_empresas;
      END IF;
    END IF;
  END LOOP;

  -- Status antigos encontrados (para conferência)
  FOR r IN SELECT coalesce(status, '(nulo)') AS status, count(*) AS qtd
           FROM public.log_pedidos_compra GROUP BY 1 ORDER BY 1 LOOP
    RAISE NOTICE 'Pedidos de compra com status "%": %', r.status, r.qtd;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 1. tenant_id + backfill
-- ---------------------------------------------------------------------
ALTER TABLE public.log_fornecedores         ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_pedidos_compra       ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_pedidos_compra_itens ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_documentos_entrada   ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_ctes                 ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_numeros_serie        ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);

UPDATE public.log_fornecedores       SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;
UPDATE public.log_pedidos_compra     SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;
UPDATE public.log_documentos_entrada SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;
UPDATE public.log_ctes               SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;
UPDATE public.log_numeros_serie      SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;
UPDATE public.log_pedidos_compra_itens it SET tenant_id = pc.tenant_id
FROM public.log_pedidos_compra pc WHERE pc.id = it.pedido_id AND it.tenant_id IS NULL;
-- Itens órfãos (sem pedido): ficam com a empresa única
UPDATE public.log_pedidos_compra_itens SET tenant_id = (SELECT id FROM public.empresas_saas LIMIT 1) WHERE tenant_id IS NULL;

ALTER TABLE public.log_fornecedores         ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_pedidos_compra       ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_pedidos_compra_itens ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_documentos_entrada   ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_ctes                 ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_numeros_serie        ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;

-- ---------------------------------------------------------------------
-- 2. Pedido de compra: colunas, status e itens
-- ---------------------------------------------------------------------
-- 2.1 A view de disponibilidade usa quantidade/status dos pedidos: troca
--     provisória (sem dependência) para permitir a mudança de tipo; a
--     versão final é recriada na seção 5 (mesma transação).
CREATE OR REPLACE VIEW public.vw_log_catalogo_disponibilidade
WITH (security_invoker = true)
AS
SELECT
  p.id                                         AS produto_id,
  p.tenant_id,
  p.sku,
  p.nome,
  p.part_number,
  p.tipo_item,
  p.condicao,
  p.unidade_medida,
  p.ativo,
  p.publicar_marketplace,
  p.preco_venda,
  p.custo_medio,
  p.ultimo_custo,
  p.estoque_minimo,
  0::numeric                                   AS saldo_disponivel_total,
  0::numeric                                   AS saldo_reservado_total,
  0::numeric                                   AS saldo_disponivel_venda,
  '[]'::jsonb                                  AS saldos_por_local,
  0::integer                                   AS qtd_em_recondicionamento,
  NULL::numeric                                AS nota_media,
  0::integer                                   AS qtd_avaliacoes,
  0::numeric                                   AS qtd_em_compra,
  p.marca_fabricante_id,
  mf.nome                                      AS marca_fabricante_nome,
  p.categoria_id,
  ct.nome                                      AS categoria_nome,
  p.familia_id,
  fm.nome                                      AS familia_nome,
  p.perfil_id,
  pf.nome                                      AS perfil_nome,
  p.imagem_path,
  p.imagem_thumb_path,
  p.modelo                                     AS modelo_legado
FROM public.log_produtos p
LEFT JOIN public.log_marcas mf     ON mf.id = p.marca_fabricante_id
LEFT JOIN public.log_categorias ct ON ct.id = p.categoria_id
LEFT JOIN public.log_familias fm   ON fm.id = p.familia_id
LEFT JOIN public.log_perfis pf     ON pf.id = p.perfil_id;

-- 2.2 Cabeçalho
ALTER TABLE public.log_pedidos_compra
  ADD COLUMN IF NOT EXISTS enviado_em       timestamptz,
  ADD COLUMN IF NOT EXISTS concluido_em     timestamptz,
  ADD COLUMN IF NOT EXISTS cancelado_em     timestamptz,
  ADD COLUMN IF NOT EXISTS motivo_cancelamento text,
  ADD COLUMN IF NOT EXISTS criado_em        timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS criado_por       uuid DEFAULT auth.uid(),
  ADD COLUMN IF NOT EXISTS atualizado_em    timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS atualizado_por   uuid;

-- Remove toda CHECK sobre status (a antiga log_pedidos_compra_status_check
-- só aceita os valores legados e barraria a migração; e a nossa, se rodar
-- de novo) antes de converter; a nova é criada logo abaixo.
DO $$
DECLARE
  c record;
BEGIN
  FOR c IN
    SELECT con.conname, pg_get_constraintdef(con.oid) AS def
    FROM pg_constraint con
    WHERE con.conrelid = 'public.log_pedidos_compra'::regclass
      AND con.contype = 'c'
      AND (SELECT a.attnum FROM pg_attribute a
           WHERE a.attrelid = con.conrelid AND a.attname = 'status' AND NOT a.attisdropped) = ANY (con.conkey)
  LOOP
    RAISE NOTICE 'E4: removendo CHECK % de log_pedidos_compra.status: %', c.conname, c.def;
    EXECUTE format('ALTER TABLE public.log_pedidos_compra DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;

UPDATE public.log_pedidos_compra SET status = CASE
    WHEN lower(btrim(coalesce(status, ''))) IN ('rascunho') THEN 'RASCUNHO'
    WHEN lower(btrim(coalesce(status, ''))) IN ('recebido parcial', 'recebido_parcial', 'parcial') THEN 'RECEBIDO_PARCIAL'
    WHEN lower(btrim(coalesce(status, ''))) IN ('concluído', 'concluido', 'recebido', 'entregue', 'finalizado') THEN 'CONCLUIDO'
    WHEN lower(btrim(coalesce(status, ''))) IN ('cancelado', 'cancelada') THEN 'CANCELADO'
    ELSE 'ENVIADO'   -- 'Aberto', vazio ou desconhecido: pedido em andamento
  END
WHERE status IS NULL OR status NOT IN ('RASCUNHO', 'ENVIADO', 'RECEBIDO_PARCIAL', 'CONCLUIDO', 'CANCELADO');

ALTER TABLE public.log_pedidos_compra
  ALTER COLUMN status SET DEFAULT 'RASCUNHO',
  ALTER COLUMN status SET NOT NULL,
  ALTER COLUMN valor_frete TYPE numeric(14,2),
  ALTER COLUMN valor_total TYPE numeric(14,2),
  ADD CONSTRAINT log_pedidos_compra_status_chk
    CHECK (status IN ('RASCUNHO', 'ENVIADO', 'RECEBIDO_PARCIAL', 'CONCLUIDO', 'CANCELADO'));

UPDATE public.log_pedidos_compra SET valor_frete = 0 WHERE valor_frete IS NULL;
UPDATE public.log_pedidos_compra SET valor_total = 0 WHERE valor_total IS NULL;
ALTER TABLE public.log_pedidos_compra
  ALTER COLUMN valor_frete SET DEFAULT 0, ALTER COLUMN valor_frete SET NOT NULL,
  ALTER COLUMN valor_total SET DEFAULT 0, ALTER COLUMN valor_total SET NOT NULL;

COMMENT ON COLUMN public.log_pedidos_compra.status IS
  'RASCUNHO (editável) -> ENVIADO -> RECEBIDO_PARCIAL -> CONCLUIDO; CANCELADO. Muda só por fn_log_pedido_compra_acao e fn_log_entrada_nf_registrar.';

-- 2.3 Itens: nomes novos, recebimento e tipos
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
             AND table_name = 'log_pedidos_compra_itens' AND column_name = 'quantidade') THEN
    ALTER TABLE public.log_pedidos_compra_itens RENAME COLUMN quantidade TO quantidade_pedida;
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
             AND table_name = 'log_pedidos_compra_itens' AND column_name = 'preco_unitario') THEN
    ALTER TABLE public.log_pedidos_compra_itens RENAME COLUMN preco_unitario TO custo_unitario_previsto;
  END IF;
END $$;

ALTER TABLE public.log_pedidos_compra_itens
  ADD COLUMN IF NOT EXISTS quantidade_recebida numeric(12,3) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS previsao_entrega    date,
  ADD COLUMN IF NOT EXISTS observacao          text,
  ADD COLUMN IF NOT EXISTS criado_em           timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS criado_por          uuid DEFAULT auth.uid(),
  ADD COLUMN IF NOT EXISTS atualizado_em       timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS atualizado_por      uuid;

ALTER TABLE public.log_pedidos_compra_itens
  ALTER COLUMN quantidade_pedida       TYPE numeric(12,3) USING round(quantidade_pedida, 3),
  ALTER COLUMN custo_unitario_previsto TYPE numeric(14,4) USING round(custo_unitario_previsto, 4),
  ALTER COLUMN total_item              TYPE numeric(14,2) USING round(total_item, 2),
  ALTER COLUMN custo_unitario_previsto SET DEFAULT 0,
  ALTER COLUMN total_item              SET DEFAULT 0;

-- Pedidos concluídos no legado: histórico coerente (recebido = pedido)
UPDATE public.log_pedidos_compra_itens it SET quantidade_recebida = it.quantidade_pedida
FROM public.log_pedidos_compra pc
WHERE pc.id = it.pedido_id AND pc.status = 'CONCLUIDO' AND it.quantidade_recebida = 0;

-- CHECKs (NOT VALID se houver legado fora da regra; vale para o que vier)
DO $$
DECLARE
  v_ruins integer;
BEGIN
  ALTER TABLE public.log_pedidos_compra_itens DROP CONSTRAINT IF EXISTS log_pedidos_compra_itens_qtd_chk;
  SELECT count(*) INTO v_ruins FROM public.log_pedidos_compra_itens
  WHERE NOT (quantidade_pedida > 0 AND quantidade_recebida >= 0 AND custo_unitario_previsto >= 0);
  IF v_ruins = 0 THEN
    ALTER TABLE public.log_pedidos_compra_itens ADD CONSTRAINT log_pedidos_compra_itens_qtd_chk
      CHECK (quantidade_pedida > 0 AND quantidade_recebida >= 0 AND custo_unitario_previsto >= 0);
  ELSE
    ALTER TABLE public.log_pedidos_compra_itens ADD CONSTRAINT log_pedidos_compra_itens_qtd_chk
      CHECK (quantidade_pedida > 0 AND quantidade_recebida >= 0 AND custo_unitario_previsto >= 0) NOT VALID;
    RAISE NOTICE 'E4: % item(ns) de pedido legado fora da regra de quantidade/custo (CHECK criado NOT VALID).', v_ruins;
  END IF;
END $$;

-- Item pertence ao pedido: excluir o pedido (rascunho) leva os itens
DO $$
DECLARE
  c record;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint
           WHERE conrelid = 'public.log_pedidos_compra_itens'::regclass AND contype = 'f'
             AND confrelid = 'public.log_pedidos_compra'::regclass LOOP
    EXECUTE format('ALTER TABLE public.log_pedidos_compra_itens DROP CONSTRAINT %I', c.conname);
  END LOOP;
  ALTER TABLE public.log_pedidos_compra_itens
    ADD CONSTRAINT log_pedidos_compra_itens_pedido_fk FOREIGN KEY (pedido_id)
    REFERENCES public.log_pedidos_compra(id) ON DELETE CASCADE;
END $$;

COMMENT ON COLUMN public.log_pedidos_compra_itens.quantidade_recebida IS
  'Soma das entradas de NF vinculadas (fn_log_entrada_nf_registrar). Pode passar da pedida só com permitir_excedente.';

CREATE INDEX IF NOT EXISTS log_pedidos_compra_tenant_idx      ON public.log_pedidos_compra (tenant_id, status, data_pedido DESC);
CREATE INDEX IF NOT EXISTS log_pedidos_compra_fornecedor_idx  ON public.log_pedidos_compra (fornecedor_id);
CREATE INDEX IF NOT EXISTS log_pedidos_compra_itens_pedido_idx ON public.log_pedidos_compra_itens (pedido_id);

-- 2.4 Regras de edição (marca log.compras_rpc ligada pelas RPCs)
CREATE OR REPLACE FUNCTION public.fn_log_compras_rpc_ativo()
RETURNS boolean
LANGUAGE sql
VOLATILE
SET search_path = public
AS $$
  SELECT coalesce(current_setting('log.compras_rpc', true), '') = 'on'
      OR current_user NOT IN ('authenticated', 'anon', 'service_role');
$$;

CREATE OR REPLACE FUNCTION public.fn_log_pedido_compra_regras()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF public.fn_log_compras_rpc_ativo() THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'RASCUNHO' THEN
      RAISE EXCEPTION 'Pedido de compra nasce como RASCUNHO; use as ações do pedido para enviar.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  IF TG_OP = 'DELETE' THEN
    IF OLD.status <> 'RASCUNHO' THEN
      RAISE EXCEPTION 'Só pedidos em rascunho podem ser excluídos; cancele o pedido %.', OLD.numero_pedido USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'O status do pedido muda só pelas ações do pedido (enviar, cancelar, encerrar).' USING ERRCODE = '42501';
  END IF;
  IF OLD.status <> 'RASCUNHO' THEN
    RAISE EXCEPTION 'O pedido % não está em rascunho e não pode ser alterado.', OLD.numero_pedido USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_log_pedido_compra_itens_regras()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_status text;
  v_pedido uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.pedido_id ELSE NEW.pedido_id END;
BEGIN
  IF TG_OP <> 'DELETE' THEN
    NEW.total_item := round(coalesce(NEW.quantidade_pedida, 0) * coalesce(NEW.custo_unitario_previsto, 0), 2);
  END IF;
  IF public.fn_log_compras_rpc_ativo() THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.quantidade_recebida IS DISTINCT FROM OLD.quantidade_recebida THEN
    RAISE EXCEPTION 'A quantidade recebida muda só pela entrada de NF.' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'INSERT' AND coalesce(NEW.quantidade_recebida, 0) <> 0 THEN
    RAISE EXCEPTION 'A quantidade recebida muda só pela entrada de NF.' USING ERRCODE = '42501';
  END IF;
  SELECT status INTO v_status FROM public.log_pedidos_compra WHERE id = v_pedido;
  IF v_status IS DISTINCT FROM 'RASCUNHO' THEN
    -- Cascata da exclusão do próprio rascunho: o pedido já saiu
    IF TG_OP = 'DELETE' AND v_status IS NULL THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'Itens só podem ser alterados com o pedido em rascunho.' USING ERRCODE = '42501';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_pedidos_compra_regras ON public.log_pedidos_compra;
CREATE TRIGGER trg_log_pedidos_compra_regras
  BEFORE INSERT OR UPDATE OR DELETE ON public.log_pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_pedido_compra_regras();
DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_regras ON public.log_pedidos_compra_itens;
CREATE TRIGGER trg_log_pedidos_compra_itens_regras
  BEFORE INSERT OR UPDATE OR DELETE ON public.log_pedidos_compra_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_pedido_compra_itens_regras();

DROP TRIGGER IF EXISTS trg_log_pedidos_compra_auditoria ON public.log_pedidos_compra;
CREATE TRIGGER trg_log_pedidos_compra_auditoria
  BEFORE INSERT OR UPDATE ON public.log_pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria();
DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_auditoria ON public.log_pedidos_compra_itens;
CREATE TRIGGER trg_log_pedidos_compra_itens_auditoria
  BEFORE INSERT OR UPDATE ON public.log_pedidos_compra_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria();

-- Referências do mesmo tenant
DROP TRIGGER IF EXISTS trg_log_pedidos_compra_tenant_refs ON public.log_pedidos_compra;
CREATE TRIGGER trg_log_pedidos_compra_tenant_refs
  BEFORE INSERT OR UPDATE ON public.log_pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('fornecedor_id', 'log_fornecedores');
DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_tenant_refs ON public.log_pedidos_compra_itens;
CREATE TRIGGER trg_log_pedidos_compra_itens_tenant_refs
  BEFORE INSERT OR UPDATE ON public.log_pedidos_compra_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('pedido_id', 'log_pedidos_compra', 'produto_id', 'log_produtos');

-- ---------------------------------------------------------------------
-- 3. Entrada de NF: vínculo com pedido e itens
-- ---------------------------------------------------------------------
ALTER TABLE public.log_documentos_entrada
  ADD COLUMN IF NOT EXISTS pedido_compra_id uuid REFERENCES public.log_pedidos_compra(id),
  ADD COLUMN IF NOT EXISTS local_id         uuid REFERENCES public.log_locais_estoque(id),
  ADD COLUMN IF NOT EXISTS criado_por       uuid DEFAULT auth.uid();

CREATE INDEX IF NOT EXISTS log_documentos_entrada_tenant_idx ON public.log_documentos_entrada (tenant_id, data_lancamento DESC);
CREATE INDEX IF NOT EXISTS log_documentos_entrada_pedido_idx ON public.log_documentos_entrada (pedido_compra_id);

-- Mesma chave de acesso não entra duas vezes na empresa (se o legado deixar)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.log_documentos_entrada
                 WHERE nullif(btrim(chave_acesso), '') IS NOT NULL
                 GROUP BY tenant_id, btrim(chave_acesso) HAVING count(*) > 1) THEN
    CREATE UNIQUE INDEX IF NOT EXISTS log_documentos_entrada_chave_uk
      ON public.log_documentos_entrada (tenant_id, btrim(chave_acesso))
      WHERE nullif(btrim(chave_acesso), '') IS NOT NULL;
  ELSE
    RAISE NOTICE 'E4: há chaves de acesso repetidas no legado; índice único não criado (a RPC recusa repetição).';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.log_documentos_entrada_itens (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  documento_id           uuid NOT NULL REFERENCES public.log_documentos_entrada(id) ON DELETE RESTRICT,
  produto_id             uuid NOT NULL REFERENCES public.log_produtos(id),
  pedido_compra_item_id  uuid REFERENCES public.log_pedidos_compra_itens(id),
  codigo_fornecedor      text,
  descricao_fornecedor   text,
  quantidade_embalagem   numeric(12,3),
  fator_conversao        numeric(12,3) NOT NULL DEFAULT 1,
  quantidade             numeric(12,3) NOT NULL,
  custo_unitario         numeric(14,4) NOT NULL DEFAULT 0,
  local_id               uuid REFERENCES public.log_locais_estoque(id),
  movimentacao_id        uuid REFERENCES public.log_movimentacoes(id),
  saldo_total_anterior   numeric(12,3),
  saldo_local_anterior   numeric(12,3),
  criado_em              timestamptz NOT NULL DEFAULT now(),
  criado_por             uuid DEFAULT auth.uid(),
  CONSTRAINT log_documentos_entrada_itens_qtd_chk CHECK (quantidade > 0 AND fator_conversao > 0 AND custo_unitario >= 0)
);
CREATE INDEX IF NOT EXISTS log_documentos_entrada_itens_doc_idx  ON public.log_documentos_entrada_itens (documento_id);
CREATE INDEX IF NOT EXISTS log_documentos_entrada_itens_ped_idx  ON public.log_documentos_entrada_itens (pedido_compra_item_id);
CREATE INDEX IF NOT EXISTS log_documentos_entrada_itens_prod_idx ON public.log_documentos_entrada_itens (produto_id);

COMMENT ON TABLE public.log_documentos_entrada_itens IS
  'Itens da NF de entrada (fn_log_entrada_nf_registrar): vínculo com o item do pedido de compra, código do fornecedor, embalagem x fator e o saldo antes da entrada (regularização de saldo negativo). Somente leitura para o app.';

DROP TRIGGER IF EXISTS trg_log_documentos_entrada_tenant_refs ON public.log_documentos_entrada;
CREATE TRIGGER trg_log_documentos_entrada_tenant_refs
  BEFORE INSERT OR UPDATE ON public.log_documentos_entrada
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs(
    'fornecedor_id', 'log_fornecedores', 'transportadora_id', 'log_fornecedores',
    'pedido_compra_id', 'log_pedidos_compra', 'local_id', 'log_locais_estoque');
DROP TRIGGER IF EXISTS trg_log_ctes_tenant_refs ON public.log_ctes;
CREATE TRIGGER trg_log_ctes_tenant_refs
  BEFORE INSERT OR UPDATE ON public.log_ctes
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs(
    'transportadora_id', 'log_fornecedores', 'documento_entrada_id', 'log_documentos_entrada');
DROP TRIGGER IF EXISTS trg_log_numeros_serie_tenant_refs ON public.log_numeros_serie;
CREATE TRIGGER trg_log_numeros_serie_tenant_refs
  BEFORE INSERT OR UPDATE ON public.log_numeros_serie
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('produto_id', 'log_produtos', 'local_id', 'log_locais_estoque');

-- Índices de busca do fornecedor (modal pesquisável)
CREATE INDEX IF NOT EXISTS log_fornecedores_tenant_idx ON public.log_fornecedores (tenant_id, razao_social);
CREATE INDEX IF NOT EXISTS log_fornecedores_razao_trgm_idx ON public.log_fornecedores USING gin (razao_social extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS log_fornecedores_fantasia_trgm_idx ON public.log_fornecedores USING gin (nome_fantasia extensions.gin_trgm_ops);

-- ---------------------------------------------------------------------
-- 4. RLS
-- ---------------------------------------------------------------------
DO $$
DECLARE
  -- tabela, regra de exclusão
  v_regras text[][] := ARRAY[
    ARRAY['log_fornecedores',         'ADMIN'],
    ARRAY['log_pedidos_compra',       'TENANT'],   -- gatilho: só rascunho
    ARRAY['log_pedidos_compra_itens', 'TENANT'],   -- gatilho: só rascunho
    ARRAY['log_documentos_entrada',   'TENANT'],   -- legado (Entradas) até a 4C; com movimento a FK impede
    ARRAY['log_ctes',                 'TENANT'],
    ARRAY['log_numeros_serie',        'TENANT']];
  t      text;
  p      record;
  i      integer;
  v_del  text;
BEGIN
  FOR p IN SELECT tablename, policyname FROM pg_policies
           WHERE schemaname = 'public'
             AND tablename IN ('log_fornecedores', 'log_pedidos_compra', 'log_pedidos_compra_itens',
                               'log_documentos_entrada', 'log_ctes', 'log_numeros_serie', 'log_documentos_entrada_itens')
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, p.tablename);
  END LOOP;

  FOR i IN 1 .. array_length(v_regras, 1) LOOP
    t := v_regras[i][1];
    v_del := CASE v_regras[i][2] WHEN 'ADMIN' THEN 'tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual()'
                                 ELSE 'tenant_id = public.fn_tenant_atual()' END;
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())', t || '_select_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual())', t || '_insert_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual())', t || '_update_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)', t || '_delete_tenant', t, v_del);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;

  -- Itens da NF: escrita só pela RPC (INVOKER grava como o usuário: insert
  -- liberado no tenant; sem update/delete pelo app)
  ALTER TABLE public.log_documentos_entrada_itens ENABLE ROW LEVEL SECURITY;
  REVOKE ALL ON public.log_documentos_entrada_itens FROM anon;
  REVOKE UPDATE, DELETE, TRUNCATE ON public.log_documentos_entrada_itens FROM authenticated;
  CREATE POLICY log_documentos_entrada_itens_select_tenant ON public.log_documentos_entrada_itens
    FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
  CREATE POLICY log_documentos_entrada_itens_insert_tenant ON public.log_documentos_entrada_itens
    FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual() AND public.fn_log_compras_rpc_ativo());
  GRANT SELECT, INSERT ON public.log_documentos_entrada_itens TO authenticated;
END $$;

-- ---------------------------------------------------------------------
-- 5. Disponibilidade: qtd_em_compra = saldo a receber dos pedidos ativos
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_log_catalogo_disponibilidade
WITH (security_invoker = true)
AS
SELECT
  p.id                                         AS produto_id,
  p.tenant_id,
  p.sku,
  p.nome,
  p.part_number,
  p.tipo_item,
  p.condicao,
  p.unidade_medida,
  p.ativo,
  p.publicar_marketplace,
  p.preco_venda,
  p.custo_medio,
  p.ultimo_custo,
  p.estoque_minimo,
  coalesce(sl.saldo_total, 0)                  AS saldo_disponivel_total,
  coalesce(sl.reservado_total, 0)              AS saldo_reservado_total,
  coalesce(sl.saldo_venda, 0)                  AS saldo_disponivel_venda,
  coalesce(sl.por_local, '[]'::jsonb)          AS saldos_por_local,
  coalesce(rc.qtd, 0)                          AS qtd_em_recondicionamento,
  av.nota_media,
  coalesce(av.qtd, 0)                          AS qtd_avaliacoes,
  coalesce(oc.qtd, 0)                          AS qtd_em_compra,
  p.marca_fabricante_id,
  mf.nome                                      AS marca_fabricante_nome,
  p.categoria_id,
  ct.nome                                      AS categoria_nome,
  p.familia_id,
  fm.nome                                      AS familia_nome,
  p.perfil_id,
  pf.nome                                      AS perfil_nome,
  p.imagem_path,
  p.imagem_thumb_path,
  p.modelo                                     AS modelo_legado
FROM public.log_produtos p
LEFT JOIN public.log_marcas mf     ON mf.id = p.marca_fabricante_id
LEFT JOIN public.log_categorias ct ON ct.id = p.categoria_id
LEFT JOIN public.log_familias fm   ON fm.id = p.familia_id
LEFT JOIN public.log_perfis pf     ON pf.id = p.perfil_id
LEFT JOIN LATERAL (
  SELECT sum(s.quantidade_disponivel)                                   AS saldo_total,
         sum(s.quantidade_reservada)                                    AS reservado_total,
         sum(s.quantidade_disponivel) FILTER (WHERE l.permite_venda AND l.ativo) AS saldo_venda,
         jsonb_agg(jsonb_build_object(
                     'local_id', l.id, 'local_nome', l.nome, 'codigo', l.codigo,
                     'permite_venda', l.permite_venda, 'ativo', l.ativo,
                     'quantidade_disponivel', s.quantidade_disponivel,
                     'quantidade_reservada', s.quantidade_reservada)
                   ORDER BY l.ordem, l.nome)
           FILTER (WHERE s.quantidade_disponivel <> 0 OR s.quantidade_reservada > 0) AS por_local
  FROM public.log_saldos_estoque s
  JOIN public.log_locais_estoque l ON l.id = s.local_id
  WHERE s.produto_id = p.id AND s.tenant_id = p.tenant_id
) sl ON true
LEFT JOIN LATERAL (
  SELECT count(*)::integer AS qtd
  FROM public.osr_itens i
  JOIN public.osr_ordens o ON o.id = i.ordem_id
  JOIN public.osr_ativos a ON a.id = i.ativo_id
  LEFT JOIN LATERAL (
    SELECT f.produto_final_id
    FROM public.osr_fichas_tecnicas f
    WHERE f.produto_origem_id = a.produto_id AND f.ativo AND f.tenant_id = a.tenant_id
    ORDER BY f.atualizado_em DESC
    LIMIT 1
  ) ft ON true
  WHERE i.tenant_id = p.tenant_id
    AND i.status IN ('Pendente', 'Em Andamento')
    AND o.status <> 'Cancelada'
    AND a.propriedade_carcaca = 'EMPRESA'
    AND coalesce(ft.produto_final_id, a.produto_id) = p.id
) rc ON true
LEFT JOIN LATERAL (
  SELECT round(avg(v.nota), 2) AS nota_media, count(*)::integer AS qtd
  FROM public.log_produtos_avaliacoes v
  WHERE v.produto_id = p.id
) av ON true
LEFT JOIN LATERAL (
  SELECT sum(GREATEST(it.quantidade_pedida - it.quantidade_recebida, 0)) AS qtd
  FROM public.log_pedidos_compra_itens it
  JOIN public.log_pedidos_compra pc ON pc.id = it.pedido_id
  WHERE it.produto_id = p.id
    AND it.tenant_id = p.tenant_id
    AND pc.status IN ('ENVIADO', 'RECEBIDO_PARCIAL')
) oc ON true;

COMMENT ON VIEW public.vw_log_catalogo_disponibilidade IS
  'Disponibilidade por produto: saldo total, saldo em locais de venda, saldo por local (jsonb, inclui saldo negativo), em recondicionamento (OSR), em compra (a receber dos pedidos ENVIADO/RECEBIDO_PARCIAL), média das avaliações, classificação, caminhos da imagem e o texto legado de modelos.';

REVOKE ALL ON public.vw_log_catalogo_disponibilidade FROM anon;
GRANT SELECT ON public.vw_log_catalogo_disponibilidade TO authenticated;

-- ---------------------------------------------------------------------
-- 6. RPCs do pedido de compra
-- ---------------------------------------------------------------------
-- 6.1 Recalcula o status pelo recebido (uso interno das RPCs)
CREATE OR REPLACE FUNCTION public.fn_log_pedido_compra_recalcular(p_pedido_id uuid)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_status   text;
  v_novo     text;
  v_pend     integer;
  v_receb    integer;
  v_marca    text := current_setting('log.compras_rpc', true);
BEGIN
  SELECT status INTO v_status FROM public.log_pedidos_compra WHERE id = p_pedido_id FOR UPDATE;
  IF v_status NOT IN ('ENVIADO', 'RECEBIDO_PARCIAL') THEN
    RETURN v_status;
  END IF;
  SELECT count(*) FILTER (WHERE quantidade_recebida < quantidade_pedida),
         count(*) FILTER (WHERE quantidade_recebida > 0)
  INTO v_pend, v_receb
  FROM public.log_pedidos_compra_itens WHERE pedido_id = p_pedido_id;

  v_novo := CASE WHEN v_pend = 0 THEN 'CONCLUIDO' WHEN v_receb > 0 THEN 'RECEBIDO_PARCIAL' ELSE 'ENVIADO' END;
  IF v_novo <> v_status THEN
    PERFORM set_config('log.compras_rpc', 'on', true);
    UPDATE public.log_pedidos_compra
    SET status = v_novo,
        concluido_em = CASE WHEN v_novo = 'CONCLUIDO' THEN now() ELSE NULL END
    WHERE id = p_pedido_id;
    PERFORM set_config('log.compras_rpc', coalesce(v_marca, ''), true);
  END IF;
  RETURN v_novo;
END;
$$;

-- 6.2 Cria ou atualiza o rascunho (cabeçalho + itens numa transação).
--   p: { id?, fornecedor_id?, previsao_entrega?, condicao_pagamento?,
--        observacoes?, valor_frete?, itens: [{ produto_id,
--        quantidade_pedida, custo_unitario_previsto, previsao_entrega?,
--        observacao? }] }   itens = conjunto completo do pedido.
CREATE OR REPLACE FUNCTION public.fn_log_pedido_compra_salvar(p_pedido jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  p          jsonb := coalesce(p_pedido, '{}'::jsonb);
  v_tenant   uuid := public.fn_tenant_atual();
  v_id       uuid := nullif(p ->> 'id', '')::uuid;
  v_status   text;
  v_numero   integer;
  v_forn     uuid := nullif(p ->> 'fornecedor_id', '')::uuid;
  v_forn_nm  text;
  v_frete    numeric := coalesce(nullif(p ->> 'valor_frete', '')::numeric, 0);
  v_criado   boolean := false;
  it         jsonb;
  v_prod     record;
  v_qtd      numeric;
  v_custo    numeric;
  v_vistos   uuid[] := ARRAY[]::uuid[];
  v_marca    text := current_setting('log.compras_rpc', true);
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF p ? 'itens' AND jsonb_typeof(p -> 'itens') <> 'array' THEN
    RAISE EXCEPTION 'itens deve ser uma lista.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(coalesce(p -> 'itens', '[]'::jsonb)) > 300 THEN
    RAISE EXCEPTION 'Máximo de 300 itens por pedido.' USING ERRCODE = '22023';
  END IF;
  IF v_frete < 0 THEN
    RAISE EXCEPTION 'O frete não pode ser negativo.' USING ERRCODE = '22023';
  END IF;

  IF v_forn IS NOT NULL THEN
    SELECT coalesce(nullif(btrim(nome_fantasia), ''), razao_social) INTO v_forn_nm
    FROM public.log_fornecedores WHERE id = v_forn AND tenant_id = v_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Fornecedor não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_id IS NOT NULL THEN
    SELECT status, numero_pedido INTO v_status, v_numero
    FROM public.log_pedidos_compra WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pedido de compra não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_status <> 'RASCUNHO' THEN
      RAISE EXCEPTION 'O pedido % está % e não pode ser editado; volte para rascunho antes.', v_numero, v_status USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.log_pedidos_compra SET
      fornecedor_id      = CASE WHEN p ? 'fornecedor_id' THEN v_forn ELSE fornecedor_id END,
      fornecedor_nome    = CASE WHEN p ? 'fornecedor_id' THEN v_forn_nm ELSE fornecedor_nome END,
      previsao_entrega   = CASE WHEN p ? 'previsao_entrega' THEN nullif(p ->> 'previsao_entrega', '')::date ELSE previsao_entrega END,
      condicao_pagamento = CASE WHEN p ? 'condicao_pagamento' THEN nullif(btrim(p ->> 'condicao_pagamento'), '') ELSE condicao_pagamento END,
      observacoes        = CASE WHEN p ? 'observacoes' THEN nullif(btrim(p ->> 'observacoes'), '') ELSE observacoes END,
      valor_frete        = CASE WHEN p ? 'valor_frete' THEN v_frete ELSE valor_frete END
    WHERE id = v_id;
  ELSE
    INSERT INTO public.log_pedidos_compra (tenant_id, fornecedor_id, fornecedor_nome, previsao_entrega,
                                           condicao_pagamento, observacoes, valor_frete, status)
    VALUES (v_tenant, v_forn, v_forn_nm, nullif(p ->> 'previsao_entrega', '')::date,
            nullif(btrim(p ->> 'condicao_pagamento'), ''), nullif(btrim(p ->> 'observacoes'), ''), v_frete, 'RASCUNHO')
    RETURNING id, numero_pedido INTO v_id, v_numero;
    v_criado := true;
  END IF;

  IF p ? 'itens' THEN
    PERFORM set_config('log.compras_rpc', 'on', true);
    DELETE FROM public.log_pedidos_compra_itens WHERE pedido_id = v_id;
    FOR it IN SELECT value FROM jsonb_array_elements(p -> 'itens') LOOP
      SELECT id, nome, unidade_medida, ativo INTO v_prod
      FROM public.log_produtos WHERE id = nullif(it ->> 'produto_id', '')::uuid AND tenant_id = v_tenant;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto do pedido não encontrado nesta empresa.' USING ERRCODE = '42501';
      END IF;
      IF NOT v_prod.ativo THEN
        RAISE EXCEPTION 'O produto "%" está inativo.', v_prod.nome USING ERRCODE = 'P0001';
      END IF;
      IF v_prod.id = ANY (v_vistos) THEN
        RAISE EXCEPTION 'O produto "%" aparece mais de uma vez no pedido; junte as quantidades.', v_prod.nome USING ERRCODE = '22023';
      END IF;
      v_vistos := v_vistos || v_prod.id;
      v_qtd   := nullif(it ->> 'quantidade_pedida', '')::numeric;
      v_custo := coalesce(nullif(it ->> 'custo_unitario_previsto', '')::numeric, 0);
      IF v_qtd IS NULL OR v_qtd <= 0 OR v_qtd <> round(v_qtd, 3) THEN
        RAISE EXCEPTION 'Quantidade inválida para "%".', v_prod.nome USING ERRCODE = '22023';
      END IF;
      IF coalesce(v_prod.unidade_medida, 'un') = 'un' AND v_qtd <> trunc(v_qtd) THEN
        RAISE EXCEPTION '"%" é controlado em unidades inteiras.', v_prod.nome USING ERRCODE = '22023';
      END IF;
      IF v_custo < 0 THEN
        RAISE EXCEPTION 'Custo previsto negativo para "%".', v_prod.nome USING ERRCODE = '22023';
      END IF;
      INSERT INTO public.log_pedidos_compra_itens (tenant_id, pedido_id, produto_id, produto_nome, quantidade_pedida,
                                                   custo_unitario_previsto, previsao_entrega, observacao)
      VALUES (v_tenant, v_id, v_prod.id, v_prod.nome, v_qtd, round(v_custo, 4),
              nullif(it ->> 'previsao_entrega', '')::date, nullif(btrim(it ->> 'observacao'), ''));
    END LOOP;
    PERFORM set_config('log.compras_rpc', coalesce(v_marca, ''), true);
  END IF;

  UPDATE public.log_pedidos_compra pc
  SET valor_total = round(coalesce((SELECT sum(total_item) FROM public.log_pedidos_compra_itens WHERE pedido_id = v_id), 0)
                          + pc.valor_frete, 2)
  WHERE pc.id = v_id;

  RETURN jsonb_build_object('id', v_id, 'numero_pedido', v_numero, 'criado', v_criado);
END;
$$;

-- 6.3 Ações: ENVIAR, VOLTAR_RASCUNHO, CANCELAR, ENCERRAR (saldo não virá)
CREATE OR REPLACE FUNCTION public.fn_log_pedido_compra_acao(p_pedido_id uuid, p_acao text, p_motivo text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_tenant  uuid := public.fn_tenant_atual();
  v_acao    text := upper(btrim(coalesce(p_acao, '')));
  v_ped     public.log_pedidos_compra%ROWTYPE;
  v_itens   integer;
  v_receb   numeric;
  v_novo    text;
  v_motivo  text := nullif(btrim(p_motivo), '');
  v_marca   text := current_setting('log.compras_rpc', true);
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_ped FROM public.log_pedidos_compra WHERE id = p_pedido_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pedido de compra não encontrado nesta empresa.' USING ERRCODE = '42501';
  END IF;
  SELECT count(*), coalesce(sum(quantidade_recebida), 0) INTO v_itens, v_receb
  FROM public.log_pedidos_compra_itens WHERE pedido_id = p_pedido_id;

  IF v_acao = 'ENVIAR' THEN
    IF v_ped.status <> 'RASCUNHO' THEN
      RAISE EXCEPTION 'Só pedidos em rascunho podem ser enviados (pedido % está %).', v_ped.numero_pedido, v_ped.status USING ERRCODE = 'P0001';
    END IF;
    IF v_ped.fornecedor_id IS NULL THEN
      RAISE EXCEPTION 'Escolha o fornecedor antes de enviar o pedido.' USING ERRCODE = 'P0001';
    END IF;
    IF v_itens = 0 THEN
      RAISE EXCEPTION 'O pedido não tem itens.' USING ERRCODE = 'P0001';
    END IF;
    v_novo := 'ENVIADO';
  ELSIF v_acao = 'VOLTAR_RASCUNHO' THEN
    IF v_ped.status <> 'ENVIADO' OR v_receb > 0 THEN
      RAISE EXCEPTION 'Só pedido enviado e sem nenhum recebimento volta para rascunho.' USING ERRCODE = 'P0001';
    END IF;
    v_novo := 'RASCUNHO';
  ELSIF v_acao = 'CANCELAR' THEN
    IF v_ped.status NOT IN ('RASCUNHO', 'ENVIADO', 'RECEBIDO_PARCIAL') THEN
      RAISE EXCEPTION 'O pedido % já está % e não pode ser cancelado.', v_ped.numero_pedido, v_ped.status USING ERRCODE = 'P0001';
    END IF;
    IF v_ped.status <> 'RASCUNHO' AND (v_motivo IS NULL OR length(v_motivo) < 3) THEN
      RAISE EXCEPTION 'Informe o motivo do cancelamento.' USING ERRCODE = '22023';
    END IF;
    v_novo := 'CANCELADO';
  ELSIF v_acao = 'ENCERRAR' THEN
    IF v_ped.status <> 'RECEBIDO_PARCIAL' THEN
      RAISE EXCEPTION 'Só pedido recebido parcialmente pode ser encerrado (o restante não virá).' USING ERRCODE = 'P0001';
    END IF;
    IF v_motivo IS NULL OR length(v_motivo) < 3 THEN
      RAISE EXCEPTION 'Informe o motivo do encerramento.' USING ERRCODE = '22023';
    END IF;
    v_novo := 'CONCLUIDO';
  ELSE
    RAISE EXCEPTION 'Ação inválida: %. Use ENVIAR, VOLTAR_RASCUNHO, CANCELAR ou ENCERRAR.', p_acao USING ERRCODE = '22023';
  END IF;

  PERFORM set_config('log.compras_rpc', 'on', true);
  UPDATE public.log_pedidos_compra SET
    status              = v_novo,
    enviado_em          = CASE WHEN v_novo = 'ENVIADO' THEN now() WHEN v_novo = 'RASCUNHO' THEN NULL ELSE enviado_em END,
    cancelado_em        = CASE WHEN v_novo = 'CANCELADO' THEN now() ELSE cancelado_em END,
    concluido_em        = CASE WHEN v_novo = 'CONCLUIDO' THEN now() ELSE concluido_em END,
    motivo_cancelamento = CASE WHEN v_novo IN ('CANCELADO', 'CONCLUIDO') THEN v_motivo ELSE motivo_cancelamento END
  WHERE id = p_pedido_id;
  PERFORM set_config('log.compras_rpc', coalesce(v_marca, ''), true);

  RETURN jsonb_build_object('id', p_pedido_id, 'numero_pedido', v_ped.numero_pedido,
                            'status_anterior', v_ped.status, 'status', v_novo);
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Entrada de NF atômica
--   p: { documento*, chave_acesso, cfop, data_emissao, tipo_documento,
--        fornecedor_id | fornecedor_texto*, transportadora_id, transportadora,
--        modalidade_frete, valor_frete, valor_icms, valor_icms_st, valor_ipi,
--        valor_pis, valor_cofins, valor_impostos, observacoes,
--        pedido_compra_id, local_id (padrão: local de entrada), centro_custo,
--        permitir_excedente, gravar_codigos_fornecedor,
--        itens*: [{ produto_id*, quantidade* (unidades), custo_unitario,
--                   pedido_compra_item_id, quantidade_embalagem,
--                   fator_conversao, codigo_fornecedor,
--                   descricao_fornecedor, series: [text] }],
--        financeiro: { categoria_id, centro_custo, forma_pagamento,
--                      parcelas: [{ numero, vencimento, valor }] } | null,
--        cte: { numero, chave_acesso, valor_frete } | null }
--   Recebimento acima do pedido sem permitir_excedente: erro com
--   HINT 'permitir_excedente' (a tela pede confirmação e reenvia).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_log_entrada_nf_registrar(p_entrada jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  p            jsonb := coalesce(p_entrada, '{}'::jsonb);
  v_tenant     uuid := public.fn_tenant_atual();
  v_doc        text := nullif(btrim(p ->> 'documento'), '');
  v_chave      text := nullif(regexp_replace(coalesce(p ->> 'chave_acesso', ''), '\s', '', 'g'), '');
  v_forn       uuid := nullif(p ->> 'fornecedor_id', '')::uuid;
  v_forn_txt   text := nullif(btrim(p ->> 'fornecedor_texto'), '');
  v_transp     uuid := nullif(p ->> 'transportadora_id', '')::uuid;
  v_pedido_id  uuid := nullif(p ->> 'pedido_compra_id', '')::uuid;
  v_local      uuid := nullif(p ->> 'local_id', '')::uuid;
  v_local_nm   text;
  v_local_ok   boolean;
  v_excedente  boolean := coalesce(nullif(p ->> 'permitir_excedente', '')::boolean, false);
  v_gravar_cod boolean := coalesce(nullif(p ->> 'gravar_codigos_fornecedor', '')::boolean, false);
  v_centro     text := coalesce(nullif(btrim(p ->> 'centro_custo'), ''), 'Geral');
  v_ped        public.log_pedidos_compra%ROWTYPE;
  v_status_ant text;
  v_status_nv  text;
  v_doc_id     uuid;
  v_seq        integer;
  v_total_prod numeric := 0;
  v_valor_nota numeric;
  it           jsonb;
  v_prod       record;
  v_item_id    uuid;
  v_item_prod  uuid;
  v_item_qped  numeric;
  v_item_qrec  numeric;
  v_qtd        numeric;
  v_custo      numeric;
  v_fator      numeric;
  v_mov        jsonb;
  v_series     text[];
  v_serie      text;
  v_cod        text;
  v_cod_gravados integer := 0;
  v_itens_res  jsonb := '[]'::jsonb;
  v_regular    integer := 0;
  v_negativos  jsonb;
  v_fin        jsonb := p -> 'financeiro';
  v_parc       jsonb;
  v_n_parc     integer := 0;
  v_soma_parc  numeric := 0;
  v_impostos   numeric;
  v_cte        jsonb := p -> 'cte';
  v_modal      text := coalesce(nullif(btrim(p ->> 'modalidade_frete'), ''), '0 - CIF');
  v_usuario_nm text := public.fn_osr_nome_usuario_atual();
  v_marca      text := current_setting('log.compras_rpc', true);
  v_produtos   uuid[] := ARRAY[]::uuid[];
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF v_doc IS NULL THEN
    RAISE EXCEPTION 'Informe o número da NF/documento.' USING ERRCODE = '22023';
  END IF;
  IF v_forn IS NULL AND v_forn_txt IS NULL THEN
    RAISE EXCEPTION 'Informe o fornecedor.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_typeof(p -> 'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'itens') = 0 THEN
    RAISE EXCEPTION 'A entrada precisa de ao menos um item.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p -> 'itens') > 300 THEN
    RAISE EXCEPTION 'Máximo de 300 itens por entrada.' USING ERRCODE = '22023';
  END IF;
  IF v_chave IS NOT NULL AND v_chave !~ '^[0-9]{44}$' THEN
    RAISE EXCEPTION 'A chave de acesso da NF-e deve ter 44 dígitos.' USING ERRCODE = '22023';
  END IF;

  -- Fornecedor e transportadora do tenant
  IF v_forn IS NOT NULL THEN
    SELECT coalesce(v_forn_txt, coalesce(nullif(btrim(nome_fantasia), ''), razao_social)) INTO v_forn_txt
    FROM public.log_fornecedores WHERE id = v_forn AND tenant_id = v_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Fornecedor não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.log_fornecedores WHERE id = v_transp AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Transportadora não encontrada nesta empresa.' USING ERRCODE = '42501';
  END IF;

  -- NF repetida
  IF v_chave IS NOT NULL AND EXISTS (SELECT 1 FROM public.log_documentos_entrada
                                     WHERE tenant_id = v_tenant AND btrim(chave_acesso) = v_chave) THEN
    RAISE EXCEPTION 'Esta NF-e (chave %) já foi lançada.', v_chave USING ERRCODE = 'P0001';
  END IF;
  IF v_forn IS NOT NULL AND EXISTS (SELECT 1 FROM public.log_documentos_entrada
                                    WHERE tenant_id = v_tenant AND fornecedor_id = v_forn AND btrim(documento) = v_doc) THEN
    RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada.', v_doc USING ERRCODE = 'P0001';
  END IF;

  -- Local de entrada (padrão: padrao_entrada)
  IF v_local IS NULL THEN
    SELECT l.id INTO v_local FROM public.log_locais_estoque l
    WHERE l.tenant_id = v_tenant AND l.ativo
    ORDER BY l.padrao_entrada DESC, l.ordem, l.nome LIMIT 1;
  END IF;
  SELECT l.nome, l.ativo INTO v_local_nm, v_local_ok FROM public.log_locais_estoque l
  WHERE l.id = v_local AND l.tenant_id = v_tenant;
  IF NOT FOUND OR NOT v_local_ok THEN
    RAISE EXCEPTION 'Local de entrada inválido ou inativo.' USING ERRCODE = 'P0001';
  END IF;

  -- Pedido de compra
  IF v_pedido_id IS NOT NULL THEN
    SELECT * INTO v_ped FROM public.log_pedidos_compra
    WHERE id = v_pedido_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pedido de compra não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_ped.status NOT IN ('ENVIADO', 'RECEBIDO_PARCIAL') THEN
      RAISE EXCEPTION 'O pedido % está % e não recebe mercadoria.', v_ped.numero_pedido, v_ped.status USING ERRCODE = 'P0001';
    END IF;
    IF v_forn IS NOT NULL AND v_ped.fornecedor_id IS NOT NULL AND v_ped.fornecedor_id <> v_forn THEN
      RAISE EXCEPTION 'A NF é de outro fornecedor que o do pedido %.', v_ped.numero_pedido USING ERRCODE = 'P0001';
    END IF;
    v_status_ant := v_ped.status;
  END IF;

  -- Cabeçalho (valor total calculado após os itens)
  INSERT INTO public.log_documentos_entrada (
    tenant_id, tipo_documento, cfop, chave_acesso, data_emissao, fornecedor_id, fornecedor_texto,
    transportadora_id, transportadora, modalidade_frete, valor_frete, valor_icms, valor_icms_st, valor_ipi,
    valor_pis, valor_cofins, valor_impostos, observacoes, documento, pedido_compra_id, local_id, criado_por
  ) VALUES (
    v_tenant, coalesce(nullif(btrim(p ->> 'tipo_documento'), ''), 'NF-e'), nullif(btrim(p ->> 'cfop'), ''), v_chave,
    nullif(p ->> 'data_emissao', '')::date, v_forn, v_forn_txt,
    v_transp, nullif(btrim(p ->> 'transportadora'), ''), v_modal,
    coalesce(nullif(p ->> 'valor_frete', '')::numeric, 0), coalesce(nullif(p ->> 'valor_icms', '')::numeric, 0),
    coalesce(nullif(p ->> 'valor_icms_st', '')::numeric, 0), coalesce(nullif(p ->> 'valor_ipi', '')::numeric, 0),
    coalesce(nullif(p ->> 'valor_pis', '')::numeric, 0), coalesce(nullif(p ->> 'valor_cofins', '')::numeric, 0),
    coalesce(nullif(p ->> 'valor_impostos', '')::numeric, 0), nullif(btrim(p ->> 'observacoes'), ''),
    v_doc, v_pedido_id, v_local, auth.uid()
  ) RETURNING id, sequencial INTO v_doc_id, v_seq;

  PERFORM set_config('log.compras_rpc', 'on', true);

  FOR it IN SELECT value FROM jsonb_array_elements(p -> 'itens') LOOP
    SELECT id, nome, sku, part_number, unidade_medida, rastreia_serie INTO v_prod
    FROM public.log_produtos WHERE id = nullif(it ->> 'produto_id', '')::uuid AND tenant_id = v_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto da NF não encontrado nesta empresa (vincule todos os itens ao catálogo).' USING ERRCODE = '42501';
    END IF;
    v_qtd   := nullif(it ->> 'quantidade', '')::numeric;
    v_custo := coalesce(nullif(it ->> 'custo_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(it ->> 'fator_conversao', '')::numeric, 1);
    IF v_qtd IS NULL OR v_qtd <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida para "%".', v_prod.nome USING ERRCODE = '22023';
    END IF;
    IF v_custo < 0 OR v_fator <= 0 THEN
      RAISE EXCEPTION 'Custo ou fator de conversão inválido para "%".', v_prod.nome USING ERRCODE = '22023';
    END IF;

    -- Item do pedido
    v_item_id := NULL;
    IF nullif(it ->> 'pedido_compra_item_id', '') IS NOT NULL THEN
      IF v_pedido_id IS NULL THEN
        RAISE EXCEPTION 'Item vinculado a pedido sem o pedido na NF.' USING ERRCODE = '22023';
      END IF;
      SELECT id, produto_id, quantidade_pedida, quantidade_recebida
      INTO v_item_id, v_item_prod, v_item_qped, v_item_qrec
      FROM public.log_pedidos_compra_itens
      WHERE id = (it ->> 'pedido_compra_item_id')::uuid AND pedido_id = v_pedido_id
      FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Item do pedido % não encontrado.', v_ped.numero_pedido USING ERRCODE = '22023';
      END IF;
      IF v_item_prod <> v_prod.id THEN
        RAISE EXCEPTION 'O item do pedido é de outro produto que "%".', v_prod.nome USING ERRCODE = '22023';
      END IF;
      IF v_item_qrec + v_qtd > v_item_qped AND NOT v_excedente THEN
        RAISE EXCEPTION 'Recebendo % de "%" no pedido %, mas faltam só %.', trim_scale(v_qtd), v_prod.nome,
          v_ped.numero_pedido, trim_scale(GREATEST(v_item_qped - v_item_qrec, 0))
          USING ERRCODE = 'P0001', HINT = 'permitir_excedente';
      END IF;
      UPDATE public.log_pedidos_compra_itens
      SET quantidade_recebida = quantidade_recebida + v_qtd
      WHERE id = v_item_id;
    END IF;

    -- Séries
    v_series := ARRAY(SELECT btrim(x) FROM jsonb_array_elements_text(coalesce(it -> 'series', '[]'::jsonb)) x
                      WHERE btrim(x) <> '');
    IF coalesce(v_prod.rastreia_serie, false) THEN
      IF v_qtd <> trunc(v_qtd) OR coalesce(array_length(v_series, 1), 0) <> v_qtd THEN
        RAISE EXCEPTION '"%" controla número de série: informe % série(s).', v_prod.nome, trim_scale(v_qtd) USING ERRCODE = '22023';
      END IF;
      IF (SELECT count(DISTINCT s) FROM unnest(v_series) s) <> array_length(v_series, 1) THEN
        RAISE EXCEPTION 'Há números de série repetidos em "%".', v_prod.nome USING ERRCODE = '22023';
      END IF;
      SELECT s INTO v_serie FROM unnest(v_series) s
      WHERE EXISTS (SELECT 1 FROM public.log_numeros_serie n
                    WHERE n.tenant_id = v_tenant AND n.produto_id = v_prod.id AND n.numero_serie = s AND n.status = 'Em Estoque')
      LIMIT 1;
      IF v_serie IS NOT NULL THEN
        RAISE EXCEPTION 'A série % de "%" já está em estoque.', v_serie, v_prod.nome USING ERRCODE = 'P0001';
      END IF;
    END IF;

    -- Estoque pelo motor (custo médio, último custo, saldo negativo reconciliado)
    v_mov := public.fn_log_movimentar_estoque(
      p_produto_id         => v_prod.id,
      p_tipo               => 'ENTRADA',
      p_quantidade         => v_qtd,
      p_local_destino_id   => v_local,
      p_custo_unitario     => v_custo,
      p_origem_modulo      => 'NF_ENTRADA',
      p_documento_ref      => v_doc,
      p_observacao         => 'Recebido por ' || coalesce(v_usuario_nm, 'usuário'),
      p_documento_id       => v_doc_id,
      p_fornecedor_cliente => v_forn_txt,
      p_centro_custo       => v_centro,
      p_referencia         => CASE WHEN v_pedido_id IS NOT NULL THEN 'OC-' || v_ped.numero_pedido END
    );

    INSERT INTO public.log_documentos_entrada_itens (
      tenant_id, documento_id, produto_id, pedido_compra_item_id, codigo_fornecedor, descricao_fornecedor,
      quantidade_embalagem, fator_conversao, quantidade, custo_unitario, local_id, movimentacao_id,
      saldo_total_anterior, saldo_local_anterior
    ) VALUES (
      v_tenant, v_doc_id, v_prod.id, v_item_id, nullif(btrim(it ->> 'codigo_fornecedor'), ''),
      nullif(btrim(it ->> 'descricao_fornecedor'), ''), nullif(it ->> 'quantidade_embalagem', '')::numeric, v_fator,
      v_qtd, round(v_custo, 4), v_local, (v_mov -> 'movimentacoes' ->> 0)::uuid,
      (v_mov ->> 'estoque_anterior')::numeric, (v_mov -> 'local_destino' ->> 'saldo_anterior')::numeric
    );

    IF array_length(v_series, 1) > 0 AND coalesce(v_prod.rastreia_serie, false) THEN
      INSERT INTO public.log_numeros_serie (tenant_id, produto_id, numero_serie, status, documento_entrada, local_id)
      SELECT v_tenant, v_prod.id, s, 'Em Estoque', v_doc, v_local FROM unnest(v_series) s;
    END IF;

    -- custo_base acompanha a última compra (referência do cadastro)
    IF v_custo > 0 THEN
      UPDATE public.log_produtos SET custo_base = round(v_custo, 4) WHERE id = v_prod.id;
    END IF;

    -- Código do produto no fornecedor -> código alternativo
    v_cod := nullif(btrim(it ->> 'codigo_fornecedor'), '');
    IF v_gravar_cod AND v_cod IS NOT NULL AND length(v_cod) <= 80
       AND lower(v_cod) IS DISTINCT FROM lower(btrim(coalesce(v_prod.sku, '')))
       AND lower(v_cod) IS DISTINCT FROM lower(btrim(coalesce(v_prod.part_number, '')))
       AND NOT EXISTS (SELECT 1 FROM public.log_produtos_codigos_alt c
                       WHERE c.produto_id = v_prod.id AND lower(btrim(c.codigo)) = lower(v_cod)) THEN
      INSERT INTO public.log_produtos_codigos_alt (tenant_id, produto_id, codigo, tipo, fornecedor_id, observacao)
      VALUES (v_tenant, v_prod.id, v_cod, 'CODIGO_FORNECEDOR', v_forn, 'Gravado na entrada da NF ' || v_doc);
      v_cod_gravados := v_cod_gravados + 1;
    END IF;

    v_total_prod := v_total_prod + round(v_qtd * v_custo, 2);
    IF (v_mov ->> 'estoque_anterior')::numeric < 0 THEN
      v_regular := v_regular + 1;
    END IF;
    v_produtos := v_produtos || v_prod.id;

    v_itens_res := v_itens_res || jsonb_build_array(jsonb_build_object(
      'produto_id',            v_prod.id,
      'produto',               v_prod.nome,
      'quantidade',            v_qtd,
      'custo_unitario',        v_custo,
      'saldo_total_anterior',  (v_mov ->> 'estoque_anterior')::numeric,
      'saldo_total_atual',     (v_mov ->> 'estoque_total')::numeric,
      'saldo_local_anterior',  (v_mov -> 'local_destino' ->> 'saldo_anterior')::numeric,
      'regularizou_negativo',  (v_mov ->> 'estoque_anterior')::numeric < 0,
      'custo_medio',           (v_mov ->> 'custo_medio')::numeric,
      'pedido_compra_item_id', v_item_id));
  END LOOP;

  -- Status do pedido pelo que já chegou
  IF v_pedido_id IS NOT NULL THEN
    v_status_nv := public.fn_log_pedido_compra_recalcular(v_pedido_id);
  END IF;

  -- Valor da nota (produtos + frete + IPI + ICMS-ST, como o legado)
  v_valor_nota := v_total_prod + coalesce(nullif(p ->> 'valor_frete', '')::numeric, 0)
                  + coalesce(nullif(p ->> 'valor_ipi', '')::numeric, 0) + coalesce(nullif(p ->> 'valor_icms_st', '')::numeric, 0);
  UPDATE public.log_documentos_entrada SET valor_total = round(v_valor_nota, 2) WHERE id = v_doc_id;

  -- Financeiro: parcelas a pagar (mesma transação)
  IF v_fin IS NOT NULL AND jsonb_typeof(v_fin) = 'object'
     AND jsonb_typeof(v_fin -> 'parcelas') = 'array' AND jsonb_array_length(v_fin -> 'parcelas') > 0 THEN
    v_impostos := coalesce(nullif(p ->> 'valor_icms', '')::numeric, 0) + coalesce(nullif(p ->> 'valor_ipi', '')::numeric, 0)
                + coalesce(nullif(p ->> 'valor_icms_st', '')::numeric, 0) + coalesce(nullif(p ->> 'valor_pis', '')::numeric, 0)
                + coalesce(nullif(p ->> 'valor_cofins', '')::numeric, 0);
    FOR v_parc IN SELECT value FROM jsonb_array_elements(v_fin -> 'parcelas') LOOP
      v_n_parc := v_n_parc + 1;
      IF coalesce(nullif(v_parc ->> 'valor', '')::numeric, 0) <= 0 OR nullif(v_parc ->> 'vencimento', '') IS NULL THEN
        RAISE EXCEPTION 'Parcela % do financeiro sem valor ou vencimento.', v_n_parc USING ERRCODE = '22023';
      END IF;
      v_soma_parc := v_soma_parc + (v_parc ->> 'valor')::numeric;
      INSERT INTO public.fin_lancamentos (
        tipo, descricao, valor, valor_bruto, data_emissao, data_vencimento, status, fornecedor_id, categoria_id,
        documento_origem, observacoes, centro_custo, forma_pagamento, valor_impostos
      ) VALUES (
        'Despesa',
        format('NF/Doc %s (Parc. %s) - %s', v_doc, coalesce(nullif(v_parc ->> 'numero', ''), v_n_parc::text), v_forn_txt),
        (v_parc ->> 'valor')::numeric, (v_parc ->> 'valor')::numeric, nullif(p ->> 'data_emissao', '')::date,
        (v_parc ->> 'vencimento')::date, 'Pendente', v_forn, nullif(v_fin ->> 'categoria_id', '')::uuid,
        v_doc, format('Referência: Lançamento Nr. %s | CFOP/Operação: %s', v_doc, coalesce(nullif(btrim(p ->> 'cfop'), ''), 'N/A')),
        coalesce(nullif(btrim(v_fin ->> 'centro_custo'), ''), v_centro), nullif(btrim(v_fin ->> 'forma_pagamento'), ''),
        CASE WHEN v_n_parc = 1 THEN v_impostos ELSE 0 END
      );
    END LOOP;
  END IF;

  -- CT-e (frete FOB/terceiros)
  IF v_cte IS NOT NULL AND jsonb_typeof(v_cte) = 'object' AND nullif(btrim(v_cte ->> 'numero'), '') IS NOT NULL THEN
    INSERT INTO public.log_ctes (tenant_id, numero_cte, chave_acesso, transportadora_id, documento_entrada_id,
                                 tipo_frete, valor_frete, data_emissao)
    VALUES (v_tenant, btrim(v_cte ->> 'numero'), nullif(btrim(v_cte ->> 'chave_acesso'), ''), v_transp, v_doc_id,
            'Inbound/Compra', coalesce(nullif(v_cte ->> 'valor_frete', '')::numeric, nullif(p ->> 'valor_frete', '')::numeric, 0),
            nullif(p ->> 'data_emissao', '')::date);
  END IF;

  PERFORM set_config('log.compras_rpc', coalesce(v_marca, ''), true);

  -- Locais que continuam negativos (ex.: venda no ShowRoom, NF no 2º Andar)
  SELECT coalesce(jsonb_agg(jsonb_build_object('produto_id', s.produto_id, 'produto', pr.nome,
                                               'local', l.nome, 'saldo', s.quantidade_disponivel)
                            ORDER BY pr.nome, l.ordem), '[]'::jsonb)
  INTO v_negativos
  FROM public.log_saldos_estoque s
  JOIN public.log_locais_estoque l ON l.id = s.local_id
  JOIN public.log_produtos pr ON pr.id = s.produto_id
  WHERE s.tenant_id = v_tenant AND s.produto_id = ANY (v_produtos) AND s.quantidade_disponivel < 0;

  RETURN jsonb_build_object(
    'documento_id',        v_doc_id,
    'sequencial',          v_seq,
    'documento',           v_doc,
    'local',               jsonb_build_object('id', v_local, 'nome', v_local_nm),
    'valor_total',         round(v_valor_nota, 2),
    'itens',               v_itens_res,
    'regularizados',       v_regular,
    'locais_negativos',    v_negativos,
    'codigos_gravados',    v_cod_gravados,
    'parcelas',            v_n_parc,
    'diferenca_financeiro', CASE WHEN v_n_parc > 0 THEN round(v_soma_parc - v_valor_nota, 2) END,
    'pedido',              CASE WHEN v_pedido_id IS NULL THEN NULL ELSE jsonb_build_object(
                             'id', v_pedido_id, 'numero_pedido', v_ped.numero_pedido,
                             'status_anterior', v_status_ant, 'status', v_status_nv) END
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Reposição: negativo, abaixo do mínimo ou no ponto de pedido
--    (saldo projetado = saldo total + em compra)
-- ---------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_log_reposicao_buscar(text, integer, integer, jsonb);
CREATE FUNCTION public.fn_log_reposicao_buscar(
  p_termo   text    DEFAULT NULL,
  p_pagina  integer DEFAULT 1,
  p_tamanho integer DEFAULT 15,
  p_filtros jsonb   DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  produto_id               uuid,
  sku                      text,
  nome                     text,
  part_number              text,
  tipo_item                text,
  unidade_medida           text,
  marca_fabricante_nome    text,
  imagem_thumb_path        text,
  saldo_disponivel_total   numeric,
  qtd_em_compra            numeric,
  qtd_em_recondicionamento integer,
  estoque_minimo           numeric,
  ponto_pedido             numeric,
  saldo_projetado          numeric,
  motivo                   text,
  qtd_sugerida             numeric,
  custo_sugerido           numeric,
  total_registros          bigint
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  WITH base AS (
    SELECT d.*, p.ponto_pedido AS pp, p.custo_base,
           d.saldo_disponivel_total + d.qtd_em_compra AS proj
    FROM public.vw_log_catalogo_disponibilidade d
    JOIN public.log_produtos p ON p.id = d.produto_id
    WHERE d.tenant_id = public.fn_tenant_atual()
      AND d.ativo
  ),
  marcada AS (
    SELECT b.*,
           CASE
             WHEN b.proj < 0 THEN 'NEGATIVO'
             WHEN coalesce(b.estoque_minimo, 0) > 0 AND b.proj < b.estoque_minimo THEN 'ABAIXO_MINIMO'
             WHEN coalesce(b.pp, 0) > 0 AND b.proj <= b.pp THEN 'PONTO_PEDIDO'
           END AS mot
    FROM base b
  ),
  filtrada AS (
    SELECT m.*
    FROM marcada m
    WHERE m.mot IS NOT NULL
      AND (nullif(btrim(p_termo), '') IS NULL
           OR m.nome ILIKE '%' || btrim(p_termo) || '%'
           OR m.sku ILIKE '%' || btrim(p_termo) || '%'
           OR m.part_number ILIKE '%' || btrim(p_termo) || '%')
      AND (nullif(p_filtros ->> 'motivo', '') IS NULL OR m.mot = upper(p_filtros ->> 'motivo'))
      AND (nullif(p_filtros ->> 'tipo_item', '') IS NULL OR m.tipo_item = upper(p_filtros ->> 'tipo_item'))
      AND (nullif(p_filtros ->> 'marca_id', '') IS NULL OR m.marca_fabricante_id = (p_filtros ->> 'marca_id')::uuid)
  )
  SELECT f.produto_id, f.sku, f.nome, f.part_number, f.tipo_item, f.unidade_medida, f.marca_fabricante_nome,
         f.imagem_thumb_path, f.saldo_disponivel_total, f.qtd_em_compra, f.qtd_em_recondicionamento,
         f.estoque_minimo, f.pp, f.proj, f.mot,
         -- Até o maior entre mínimo e ponto de pedido (ou zerar o negativo); ao menos 1
         CASE WHEN coalesce(f.unidade_medida, 'un') = 'un'
              THEN ceil(GREATEST(GREATEST(coalesce(f.estoque_minimo, 0), coalesce(f.pp, 0)) - f.proj, 1))
              ELSE round(GREATEST(GREATEST(coalesce(f.estoque_minimo, 0), coalesce(f.pp, 0)) - f.proj, 0.001), 3)
         END,
         coalesce(nullif(f.ultimo_custo, 0), nullif(f.custo_base, 0), f.custo_medio, 0),
         count(*) OVER ()
  FROM filtrada f
  ORDER BY CASE f.mot WHEN 'NEGATIVO' THEN 1 WHEN 'ABAIXO_MINIMO' THEN 2 ELSE 3 END, f.nome, f.produto_id
  OFFSET (GREATEST(coalesce(p_pagina, 1), 1) - 1) * LEAST(GREATEST(coalesce(p_tamanho, 15), 1), 50)
  LIMIT LEAST(GREATEST(coalesce(p_tamanho, 15), 1), 50);
$$;

COMMENT ON FUNCTION public.fn_log_reposicao_buscar(text, integer, integer, jsonb) IS
  'Assistente de reposição: produtos ativos com saldo projetado (saldo + em compra) negativo, abaixo do mínimo ou no ponto de pedido; sugere quantidade até o maior entre mínimo e ponto de pedido. Filtros: motivo, tipo_item, marca_id. 15 por página (máx. 50).';

-- ---------------------------------------------------------------------
-- 9. Permissões das funções
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_log_compras_rpc_ativo()                       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_pedido_compra_regras()                    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_pedido_compra_itens_regras()              FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_pedido_compra_recalcular(uuid)            FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_pedido_compra_salvar(jsonb)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_pedido_compra_acao(uuid, text, text)      FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_entrada_nf_registrar(jsonb)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_reposicao_buscar(text, integer, integer, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_compras_rpc_ativo()                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_pedido_compra_recalcular(uuid)         TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_pedido_compra_salvar(jsonb)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_pedido_compra_acao(uuid, text, text)   TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_entrada_nf_registrar(jsonb)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_reposicao_buscar(text, integer, integer, jsonb) TO authenticated;

-- ---------------------------------------------------------------------
-- 10. Verificação
-- ---------------------------------------------------------------------
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['log_fornecedores', 'log_pedidos_compra', 'log_pedidos_compra_itens',
                           'log_documentos_entrada', 'log_documentos_entrada_itens', 'log_ctes', 'log_numeros_serie'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || t)::regclass) THEN
      RAISE EXCEPTION 'E4: RLS desligada em %.', t;
    END IF;
    IF has_table_privilege('anon', 'public.' || t, 'SELECT') THEN
      RAISE EXCEPTION 'E4: anon ainda lê %.', t;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = t
               AND column_name = 'tenant_id' AND is_nullable = 'YES') THEN
      RAISE EXCEPTION 'E4: tenant_id aceita nulo em %.', t;
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.log_pedidos_compra
             WHERE status NOT IN ('RASCUNHO', 'ENVIADO', 'RECEBIDO_PARCIAL', 'CONCLUIDO', 'CANCELADO')) THEN
    RAISE EXCEPTION 'E4: há pedidos com status fora do ciclo.';
  END IF;
  IF to_regprocedure('public.fn_log_entrada_nf_registrar(jsonb)') IS NULL
     OR to_regprocedure('public.fn_log_pedido_compra_salvar(jsonb)') IS NULL
     OR to_regprocedure('public.fn_log_pedido_compra_acao(uuid, text, text)') IS NULL
     OR to_regprocedure('public.fn_log_reposicao_buscar(text, integer, integer, jsonb)') IS NULL THEN
    RAISE EXCEPTION 'E4: RPCs ausentes.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
                 AND table_name = 'log_pedidos_compra_itens' AND column_name = 'quantidade_pedida'
                 AND numeric_precision = 12 AND numeric_scale = 3) THEN
    RAISE EXCEPTION 'E4: quantidade_pedida não está em numeric(12,3).';
  END IF;
  RAISE NOTICE 'E4 aplicada. Rode supabase/tests/log_fase2_e4_check.sql.';
END $$;

-- =====================================================================
-- ROLLBACK (manual, revisar antes; NF lançadas pela E4 movimentaram o
-- estoque e não devem ser apagadas: o ledger é imutável):
--
--   DROP FUNCTION IF EXISTS public.fn_log_reposicao_buscar(text, integer, integer, jsonb);
--   DROP FUNCTION IF EXISTS public.fn_log_entrada_nf_registrar(jsonb);
--   DROP FUNCTION IF EXISTS public.fn_log_pedido_compra_acao(uuid, text, text);
--   DROP FUNCTION IF EXISTS public.fn_log_pedido_compra_salvar(jsonb);
--   DROP FUNCTION IF EXISTS public.fn_log_pedido_compra_recalcular(uuid);
--   -- View: reaplicar a seção 4 de 20261223_log_fase1_e3_catalogo_storage.sql
--   --   DEPOIS de renomear as colunas de volta (abaixo).
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_regras ON public.log_pedidos_compra;
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_regras ON public.log_pedidos_compra_itens;
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_auditoria ON public.log_pedidos_compra;
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_auditoria ON public.log_pedidos_compra_itens;
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_tenant_refs ON public.log_pedidos_compra;
--   DROP TRIGGER IF EXISTS trg_log_pedidos_compra_itens_tenant_refs ON public.log_pedidos_compra_itens;
--   DROP TRIGGER IF EXISTS trg_log_documentos_entrada_tenant_refs ON public.log_documentos_entrada;
--   DROP TRIGGER IF EXISTS trg_log_ctes_tenant_refs ON public.log_ctes;
--   DROP TRIGGER IF EXISTS trg_log_numeros_serie_tenant_refs ON public.log_numeros_serie;
--   DROP FUNCTION IF EXISTS public.fn_log_pedido_compra_itens_regras();
--   DROP FUNCTION IF EXISTS public.fn_log_pedido_compra_regras();
--   DROP FUNCTION IF EXISTS public.fn_log_compras_rpc_ativo();
--   -- Itens da NF (só se nenhuma NF da E4 precisar do vínculo):
--   -- DROP TABLE public.log_documentos_entrada_itens;
--   ALTER TABLE public.log_documentos_entrada DROP COLUMN IF EXISTS pedido_compra_id,
--     DROP COLUMN IF EXISTS local_id, DROP COLUMN IF EXISTS criado_por;
--   DROP INDEX IF EXISTS public.log_documentos_entrada_chave_uk;
--   ALTER TABLE public.log_pedidos_compra DROP CONSTRAINT IF EXISTS log_pedidos_compra_status_chk;
--   UPDATE public.log_pedidos_compra SET status = CASE status WHEN 'CONCLUIDO' THEN 'Concluído'
--     WHEN 'CANCELADO' THEN 'Cancelado' ELSE 'Aberto' END;
--   ALTER TABLE public.log_pedidos_compra ALTER COLUMN status SET DEFAULT 'Aberto';
--   -- A CHECK antiga log_pedidos_compra_status_check foi removida (a
--   -- definição sai no NOTICE "E4: removendo CHECK ..."); recriar com ela.
--   ALTER TABLE public.log_pedidos_compra_itens RENAME COLUMN quantidade_pedida TO quantidade;
--   ALTER TABLE public.log_pedidos_compra_itens RENAME COLUMN custo_unitario_previsto TO preco_unitario;
--   ALTER TABLE public.log_pedidos_compra_itens DROP CONSTRAINT IF EXISTS log_pedidos_compra_itens_qtd_chk,
--     DROP COLUMN IF EXISTS quantidade_recebida, DROP COLUMN IF EXISTS previsao_entrega, DROP COLUMN IF EXISTS observacao;
--   -- RLS (volta ao acesso aberto anterior; NÃO recomendado):
--   -- ALTER TABLE public.log_fornecedores DISABLE ROW LEVEL SECURITY; (idem demais tabelas)
--   -- tenant_id pode ficar (não atrapalha o legado).
-- =====================================================================
