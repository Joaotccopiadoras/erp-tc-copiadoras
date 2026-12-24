-- =====================================================================
-- Logística · Fase 2 · Entrega 4C
-- fn_log_entrada_nf_registrar: opção de gravar o código do fornecedor
-- POR ITEM (itens[].gravar_codigo boolean). Sem a chave no item, vale a
-- opção global gravar_codigos_fornecedor (comportamento da E4A).
-- Única mudança em relação a 20261223_log_fase2_e4_compras_nf.sql (seção 7):
-- a condição que grava em log_produtos_codigos_alt.
--
-- Para colar e rodar no SQL Editor do Supabase. Pode ser rodada de novo.
-- ROLLBACK: reaplicar a seção 7 de 20261223_log_fase2_e4_compras_nf.sql
-- (CREATE OR REPLACE da mesma assinatura; permissões são mantidas).
-- =====================================================================

DO $$
BEGIN
  IF to_regprocedure('public.fn_log_entrada_nf_registrar(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'E4C abortada: aplique antes 20261223_log_fase2_e4_compras_nf.sql.';
  END IF;
END $$;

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
    -- Por item: gravar_codigo (boolean); ausente = opção global da nota
    IF coalesce(nullif(it ->> 'gravar_codigo', '')::boolean, v_gravar_cod) AND v_cod IS NOT NULL AND length(v_cod) <= 80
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

REVOKE ALL ON FUNCTION public.fn_log_entrada_nf_registrar(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_entrada_nf_registrar(jsonb) TO authenticated;

DO $$
BEGIN
  IF position('gravar_codigo' IN pg_get_functiondef('public.fn_log_entrada_nf_registrar(jsonb)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'E4C: fn_log_entrada_nf_registrar sem a opção por item.';
  END IF;
  RAISE NOTICE 'E4C aplicada: gravar_codigo por item disponível.';
END $$;
