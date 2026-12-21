-- =====================================================================
-- Migration: 20261221_osr_fase4_e6_requisicoes
-- Objetivo : Fase 4 / Entrega 6: decisões do estoquista na tela de
--            Requisições Internas passam a ser atômicas no servidor.
--   fn_req_atender(p_req_id)
--     Na mesma transação: trava a requisição e o produto (FOR UPDATE),
--     valida status, catálogo, quantidade inteira e saldo, baixa
--     log_produtos.estoque_atual (nunca negativo), registra a saída em
--     log_movimentacoes e marca a requisição como "Atendido".
--     Aceita requisição "Pendente" ou "Enviado p/ Compras" (o material
--     comprado chegou e é entregue).
--   fn_req_alterar_status(p_req_id, p_status, p_motivo)
--     "Enviado p/ Compras" ou "Negado" (motivo obrigatório, mín. 5
--     caracteres), somente a partir de "Pendente".
--   Requisição vinculada a uma OSR (documento_ref OSR-xxxxxx) só pode ser
--   decidida por usuário da mesma empresa da OSR (RLS de osr_ordens).
--   Ambas SECURITY INVOKER; EXECUTE só para authenticated (anon bloqueado).
--
--   Observação: o legado gravava a movimentação com a coluna inexistente
--   "observacoes" e ignorava o erro (a saída não era registrada). Aqui a
--   saída usa as colunas reais de log_movimentacoes.
--   Risco registrado (inalterado): log_requisicoes, log_produtos e
--   log_movimentacoes ainda não têm tenant_id/RLS por empresa.
--
-- Idempotente. DEPOIS: supabase/tests/osr_fase4_e6_check.sql.
-- =====================================================================
BEGIN;

-- Pré-requisitos (colunas legadas usadas, conforme supabase/schema.json)
DO $$
BEGIN
  IF (SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public'
        AND (table_name, column_name) IN (
          ('log_requisicoes', 'status'), ('log_requisicoes', 'data_atendimento'),
          ('log_requisicoes', 'observacoes_atendimento'), ('log_requisicoes', 'osr_ordem_id'),
          ('log_requisicoes', 'documento_ref'), ('log_produtos', 'estoque_atual'),
          ('log_movimentacoes', 'documento_ref'), ('log_movimentacoes', 'centro_custo'),
          ('log_movimentacoes', 'usuario_nome'))) <> 9 THEN
    RAISE EXCEPTION 'Estrutura legada divergente do schema.json (log_requisicoes/log_produtos/log_movimentacoes). Revise antes de aplicar.';
  END IF;
  IF to_regprocedure('public.fn_osr_nome_usuario_atual()') IS NULL THEN
    RAISE EXCEPTION 'Pré-requisito ausente: aplique antes 20261217_osr_fase3.sql.';
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. Atender (entregar e baixar do estoque)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_req_atender(p_req_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_req     public.log_requisicoes%ROWTYPE;
  v_nome    text;
  v_saldo   integer;
  v_custo   numeric;
  v_qtd     integer;
  v_doc     text;
  v_mov     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão expirada: entre novamente.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req FROM public.log_requisicoes WHERE id = p_req_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Requisição não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_req.status IS DISTINCT FROM 'Pendente' AND v_req.status IS DISTINCT FROM 'Enviado p/ Compras' THEN
    RAISE EXCEPTION 'A requisição já foi decidida (status: %).', coalesce(v_req.status, '—') USING ERRCODE = 'P0001';
  END IF;
  IF v_req.osr_ordem_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.osr_ordens o WHERE o.id = v_req.osr_ordem_id) THEN
    RAISE EXCEPTION 'Requisição vinculada a uma OSR de outra empresa.' USING ERRCODE = '42501';
  END IF;
  IF v_req.produto_id IS NULL THEN
    RAISE EXCEPTION 'Item não cadastrado no catálogo: não há baixa automática. Cadastre o produto ou envie para compras.'
      USING ERRCODE = 'P0001';
  END IF;
  IF v_req.quantidade IS NULL OR v_req.quantidade <= 0 THEN
    RAISE EXCEPTION 'Quantidade inválida na requisição.' USING ERRCODE = '22023';
  END IF;
  IF v_req.quantidade <> trunc(v_req.quantidade) THEN
    RAISE EXCEPTION 'Quantidade fracionada (%) não pode ser baixada do estoque, que é controlado em unidades inteiras.',
      v_req.quantidade USING ERRCODE = 'P0001';
  END IF;
  v_qtd := v_req.quantidade::integer;

  -- Trava o produto e confere o saldo antes de baixar
  SELECT p.nome, coalesce(p.estoque_atual, 0), coalesce(p.custo_base, 0)
    INTO v_nome, v_saldo, v_custo
  FROM public.log_produtos p WHERE p.id = v_req.produto_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto da requisição não encontrado no catálogo.' USING ERRCODE = '22023';
  END IF;
  IF v_saldo < v_qtd THEN
    RAISE EXCEPTION 'Estoque insuficiente de "%": saldo %, pedido %. Envie para compras.', v_nome, v_saldo, v_qtd
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.log_produtos
  SET estoque_atual = coalesce(estoque_atual, 0) - v_qtd,
      atualizado_em = now()
  WHERE id = v_req.produto_id;

  v_doc := coalesce(nullif(btrim(v_req.documento_ref), ''), 'REQ-' || upper(left(v_req.id::text, 8)));

  INSERT INTO public.log_movimentacoes (
    produto_id, tipo, quantidade, custo_unitario, documento, documento_ref, documento_id,
    fornecedor_cliente, centro_custo, usuario_id, usuario, usuario_nome
  ) VALUES (
    v_req.produto_id, 'Saída', v_qtd, v_custo, v_doc, 'REQ-' || upper(left(v_req.id::text, 8)), v_req.id,
    'Consumo interno' || coalesce(' - ' || nullif(btrim(v_req.setor_solicitante), ''), ''),
    coalesce(nullif(btrim(v_req.motivo_aplicacao), ''), 'Requisição interna'),
    auth.uid(), auth.jwt() ->> 'email', public.fn_osr_nome_usuario_atual()
  )
  RETURNING id INTO v_mov;

  UPDATE public.log_requisicoes
  SET status                  = 'Atendido',
      data_atendimento        = now(),
      observacoes_atendimento = 'Material entregue e baixado do estoque.'
  WHERE id = p_req_id;

  RETURN jsonb_build_object(
    'id',              p_req_id,
    'status',          'Atendido',
    'produto',         v_nome,
    'quantidade',      v_qtd,
    'saldo_anterior',  v_saldo,
    'saldo_atual',     v_saldo - v_qtd,
    'movimentacao_id', v_mov,
    'documento',       v_doc
  );
END;
$$;

COMMENT ON FUNCTION public.fn_req_atender(uuid) IS
  'Atende a requisição (Pendente ou Enviado p/ Compras): trava requisição e produto, valida saldo, baixa log_produtos, registra a saída em log_movimentacoes e marca "Atendido", tudo na mesma transação.';

-- ---------------------------------------------------------------------
-- 2. Enviar para compras / negar
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_req_alterar_status(p_req_id uuid, p_status text, p_motivo text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_req    public.log_requisicoes%ROWTYPE;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_obs    text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão expirada: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('Enviado p/ Compras', 'Negado') THEN
    RAISE EXCEPTION 'Status inválido: use "Enviado p/ Compras" ou "Negado" (para entregar, use o atendimento).'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_req FROM public.log_requisicoes WHERE id = p_req_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Requisição não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_req.status IS DISTINCT FROM 'Pendente' THEN
    RAISE EXCEPTION 'Somente requisição pendente pode ser enviada para compras ou negada (status: %).',
      coalesce(v_req.status, '—') USING ERRCODE = 'P0001';
  END IF;
  IF v_req.osr_ordem_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.osr_ordens o WHERE o.id = v_req.osr_ordem_id) THEN
    RAISE EXCEPTION 'Requisição vinculada a uma OSR de outra empresa.' USING ERRCODE = '42501';
  END IF;

  IF p_status = 'Negado' THEN
    IF v_motivo IS NULL OR length(v_motivo) < 5 THEN
      RAISE EXCEPTION 'Informe o motivo da negação (mínimo de 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF length(v_motivo) > 500 THEN
      RAISE EXCEPTION 'Motivo muito longo (máximo de 500 caracteres).' USING ERRCODE = '22023';
    END IF;
    v_obs := 'Negado: ' || v_motivo;
  ELSE
    v_obs := concat_ws(' ', 'Aguardando processo de compra.', CASE WHEN v_motivo IS NOT NULL THEN 'Obs.: ' || left(v_motivo, 500) END);
  END IF;

  UPDATE public.log_requisicoes
  SET status                  = p_status,
      data_atendimento        = now(),
      observacoes_atendimento = v_obs
  WHERE id = p_req_id;

  RETURN jsonb_build_object('id', p_req_id, 'status', p_status, 'observacoes_atendimento', v_obs);
END;
$$;

COMMENT ON FUNCTION public.fn_req_alterar_status(uuid, text, text) IS
  'Requisição pendente -> "Enviado p/ Compras" (observação opcional) ou "Negado" (motivo obrigatório, mín. 5 caracteres).';

-- ---------------------------------------------------------------------
-- 3. Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_req_atender(uuid)                     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_req_alterar_status(uuid, text, text)  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_req_atender(uuid)                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_req_alterar_status(uuid, text, text) TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (executar manualmente, se necessário; nenhum dado é afetado):
-- BEGIN;
--   DROP FUNCTION IF EXISTS public.fn_req_alterar_status(uuid, text, text);
--   DROP FUNCTION IF EXISTS public.fn_req_atender(uuid);
-- COMMIT;
-- (A tela antiga de Requisições volta a funcionar apenas com o front
--  anterior, que fazia as alterações direto nas tabelas.)
-- =====================================================================
