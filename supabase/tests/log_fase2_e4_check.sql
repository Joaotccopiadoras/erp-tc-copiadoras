-- =====================================================================
-- Verificação de 20261223_log_fase2_e4_compras_nf.sql
--   Seção 1: só leitura (cada linha deve sair ok = true).
--   Seção 2: simulação com um administrador real do tenant, dentro de
--            BEGIN ... ROLLBACK e de um subbloco desfeito no fim: nada fica
--            gravado. Sem tabelas temporárias. Resultado em NOTICE; se algo
--            falhar, o bloco termina em erro com a lista.
--   Obs.: as simulações de "em compra" de log_fase1_e2_check.sql usam o
--   status 'Aberto' e as colunas antigas dos itens; depois da E4 esta é a
--   verificação válida para pedidos de compra.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
-- 1.1 Tabelas: RLS, tenant obrigatório, anon bloqueado, 4 políticas
WITH t(tabela, politicas) AS (VALUES
  ('log_fornecedores', 4), ('log_pedidos_compra', 4), ('log_pedidos_compra_itens', 4),
  ('log_documentos_entrada', 4), ('log_documentos_entrada_itens', 2), ('log_ctes', 4), ('log_numeros_serie', 4))
SELECT t.tabela,
       c.relrowsecurity                                                                     AS rls,
       EXISTS (SELECT 1 FROM information_schema.columns i WHERE i.table_schema = 'public' AND i.table_name = t.tabela
               AND i.column_name = 'tenant_id' AND i.is_nullable = 'NO')                    AS tenant_obrigatorio,
       NOT has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE')                AS anon_bloqueado,
       (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = t.tabela) AS politicas,
       (c.relrowsecurity
        AND EXISTS (SELECT 1 FROM information_schema.columns i WHERE i.table_schema = 'public' AND i.table_name = t.tabela
                    AND i.column_name = 'tenant_id' AND i.is_nullable = 'NO')
        AND NOT has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE')
        AND (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = t.tabela) = t.politicas) AS ok
FROM t
JOIN pg_class c ON c.oid = ('public.' || t.tabela)::regclass;

-- 1.2 Funções: existem, SECURITY INVOKER, sem EXECUTE para anon
WITH f(assinatura) AS (VALUES
  ('public.fn_log_pedido_compra_salvar(jsonb)'),
  ('public.fn_log_pedido_compra_acao(uuid,text,text)'),
  ('public.fn_log_pedido_compra_recalcular(uuid)'),
  ('public.fn_log_entrada_nf_registrar(jsonb)'),
  ('public.fn_log_reposicao_buscar(text,integer,integer,jsonb)'))
SELECT f.assinatura,
       (to_regprocedure(f.assinatura) IS NOT NULL
        AND NOT coalesce((SELECT p.prosecdef FROM pg_proc p WHERE p.oid = to_regprocedure(f.assinatura)), true)
        AND NOT coalesce(has_function_privilege('anon', to_regprocedure(f.assinatura), 'EXECUTE'), true)
        AND coalesce(has_function_privilege('authenticated', to_regprocedure(f.assinatura), 'EXECUTE'), false)) AS ok
FROM f;

-- 1.3 Itens avulsos
SELECT 'status dos pedidos só no ciclo novo' AS item,
       NOT EXISTS (SELECT 1 FROM public.log_pedidos_compra
                   WHERE status NOT IN ('RASCUNHO', 'ENVIADO', 'RECEBIDO_PARCIAL', 'CONCLUIDO', 'CANCELADO')) AS ok
UNION ALL
SELECT 'CHECK de status do pedido',
       EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'log_pedidos_compra_status_chk')
UNION ALL
SELECT 'itens: quantidade_pedida e quantidade_recebida numeric(12,3), sem a coluna antiga',
       (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'log_pedidos_compra_itens'
         AND column_name IN ('quantidade_pedida', 'quantidade_recebida') AND numeric_precision = 12 AND numeric_scale = 3) = 2
       AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
                       AND table_name = 'log_pedidos_compra_itens' AND column_name IN ('quantidade', 'preco_unitario'))
UNION ALL
SELECT 'pedidos concluídos no legado com recebido = pedido',
       NOT EXISTS (SELECT 1 FROM public.log_pedidos_compra_itens it JOIN public.log_pedidos_compra pc ON pc.id = it.pedido_id
                   WHERE pc.status = 'CONCLUIDO' AND it.quantidade_recebida < it.quantidade_pedida
                     AND pc.motivo_cancelamento IS NULL)
UNION ALL
SELECT 'entrada de NF com pedido_compra_id e local_id',
       (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'log_documentos_entrada'
         AND column_name IN ('pedido_compra_id', 'local_id', 'tenant_id')) = 3
UNION ALL
SELECT 'itens da NF sem UPDATE/DELETE para authenticated',
       NOT has_table_privilege('authenticated', 'public.log_documentos_entrada_itens', 'UPDATE')
       AND NOT has_table_privilege('authenticated', 'public.log_documentos_entrada_itens', 'DELETE')
UNION ALL
SELECT 'gatilhos de regra do pedido (2)',
       (SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal
         AND tgname IN ('trg_log_pedidos_compra_regras', 'trg_log_pedidos_compra_itens_regras')) = 2
UNION ALL
SELECT 'fornecedores: exclusão só para admin',
       EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'log_fornecedores'
               AND cmd = 'DELETE' AND qual ~ 'fn_is_admin_atual');

-- ---------------------------------------------------------------------
-- 2. Simulação (ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;

DO $$
DECLARE
  v_tenant      uuid;
  v_admin_email text;
  v_admin_uid   text;
  v_oks         text[] := ARRAY[]::text[];
  v_falhas      text[] := ARRAY[]::text[];
  v_inconcl     text[] := ARRAY[]::text[];
  v_l2          uuid;
  v_lentrada    uuid;
  v_forn        uuid;
  v_p1          uuid;
  v_p2          uuid;
  v_ped         uuid;
  v_ped2        uuid;
  v_it1         uuid;
  v_it2         uuid;
  v_doc1        uuid;
  v_tenant_b    uuid;
  v_forn_b      uuid;
  v_prod_b      uuid;
  v_ped_b       uuid;
  v_b_ok        boolean := false;
  v_res         jsonb;
  v_num         numeric;
  v_num2        numeric;
  v_qtd         bigint;
  v_txt         text;
  v_estado      text;
  v_msg         text;
  v_hint        text;
BEGIN
  SELECT p.tenant_id, coalesce(p.email_auth, p.email) INTO v_tenant, v_admin_email
  FROM public.permissoes p WHERE coalesce(p.is_admin, false) AND p.tenant_id IS NOT NULL LIMIT 1;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sem administrador com tenant em permissoes: não dá para simular.';
  END IF;
  SELECT u.id::text INTO v_admin_uid FROM auth.users u WHERE lower(u.email) = lower(v_admin_email);
  v_admin_uid := coalesce(v_admin_uid, gen_random_uuid()::text);

  SELECT id INTO v_l2 FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND codigo = '2_ANDAR' AND ativo;
  SELECT id INTO v_lentrada FROM public.log_locais_estoque
  WHERE tenant_id = v_tenant AND ativo ORDER BY padrao_entrada DESC, ordem, nome LIMIT 1;
  IF v_l2 IS NULL THEN
    RAISE EXCEPTION 'Local 2_ANDAR (seed da E1) precisa existir e estar ativo.';
  END IF;

  BEGIN  -- subbloco: tudo aqui é desfeito no fim (exceção sentinela)

    -- Apoio como superusuário: tenant fictício B com fornecedor, produto e pedido
    BEGIN
      INSERT INTO public.empresas_saas (nome_fantasia) VALUES ('E4 TESTE TENANT B') RETURNING id INTO v_tenant_b;
      INSERT INTO public.log_fornecedores (tenant_id, razao_social) VALUES (v_tenant_b, 'E4 TESTE Fornecedor B')
        RETURNING id INTO v_forn_b;
      INSERT INTO public.log_produtos (tenant_id, nome, sku) VALUES (v_tenant_b, 'E4 TESTE Produto B', 'E4-TESTE-B')
        RETURNING id INTO v_prod_b;
      INSERT INTO public.log_pedidos_compra (tenant_id, fornecedor_id, fornecedor_nome) VALUES (v_tenant_b, v_forn_b, 'E4 TESTE Fornecedor B')
        RETURNING id INTO v_ped_b;
      v_b_ok := true;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('isolamento: não consegui criar o tenant fictício (' || SQLERRM || ')');
    END;

    PERFORM set_config('request.jwt.claims',
      json_build_object('email', v_admin_email, 'role', 'authenticated', 'sub', v_admin_uid)::text, true);
    PERFORM set_config('role', 'authenticated', true);

    -- Cadastros do teste (como o usuário)
    INSERT INTO public.log_fornecedores (razao_social, nome_fantasia) VALUES ('E4 TESTE Fornecedor Ltda', 'E4 TESTE Forn')
      RETURNING id INTO v_forn;
    INSERT INTO public.log_produtos (nome, sku, unidade_medida, tipo_item, condicao, custo_base, estoque_minimo)
    VALUES ('E4TESTE Toner Compra TK-1', 'E4-TESTE-001', 'un', 'SUPRIMENTO', 'COMPATIVEL_NOVO', 0, 20)
    RETURNING id INTO v_p1;
    INSERT INTO public.log_produtos (nome, sku, unidade_medida, tipo_item, condicao, custo_base)
    VALUES ('E4TESTE Toner Negativo TK-2', 'E4-TESTE-002', 'un', 'SUPRIMENTO', 'COMPATIVEL_NOVO', 0)
    RETURNING id INTO v_p2;
    -- P2: entrada 2 @ 10 e venda de 5 antes da NF -> saldo -3
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_p2, p_tipo => 'ENTRADA', p_quantidade => 2,
              p_local_destino_id => v_l2, p_custo_unitario => 10);
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_p2, p_tipo => 'SAIDA', p_quantidade => 5,
              p_local_origem_id => v_l2, p_permitir_negativo => true);

    -- 2.1 Rascunho
    v_res := public.fn_log_pedido_compra_salvar(jsonb_build_object(
      'fornecedor_id', v_forn, 'condicao_pagamento', '28 dias',
      'itens', jsonb_build_array(
        jsonb_build_object('produto_id', v_p1, 'quantidade_pedida', 10, 'custo_unitario_previsto', 5),
        jsonb_build_object('produto_id', v_p2, 'quantidade_pedida', 8, 'custo_unitario_previsto', 20))));
    v_ped := (v_res ->> 'id')::uuid;
    SELECT status, valor_total INTO v_txt, v_num FROM public.log_pedidos_compra WHERE id = v_ped;
    IF v_txt = 'RASCUNHO' AND v_num = 210 AND (v_res ->> 'criado')::boolean THEN
      v_oks := v_oks || '2.1 pedido criado em RASCUNHO, total 210,00';
    ELSE v_falhas := v_falhas || format('2.1 pedido: status %s, total %s (esperado RASCUNHO e 210)', v_txt, v_num); END IF;
    SELECT id INTO v_it1 FROM public.log_pedidos_compra_itens WHERE pedido_id = v_ped AND produto_id = v_p1;
    SELECT id INTO v_it2 FROM public.log_pedidos_compra_itens WHERE pedido_id = v_ped AND produto_id = v_p2;

    SELECT qtd_em_compra INTO v_num FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p1;
    IF v_num = 0 THEN v_oks := v_oks || '2.1 rascunho não conta em compra';
    ELSE v_falhas := v_falhas || format('2.1 rascunho com em compra %s', v_num); END IF;

    BEGIN
      PERFORM public.fn_log_pedido_compra_salvar(jsonb_build_object('itens', jsonb_build_array(
        jsonb_build_object('produto_id', v_p1, 'quantidade_pedida', 1.5, 'custo_unitario_previsto', 5))));
      v_falhas := v_falhas || '2.1 fração aceita em produto "un"';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.1 fração em produto "un" recusada';
    END;
    BEGIN
      UPDATE public.log_pedidos_compra SET status = 'ENVIADO' WHERE id = v_ped;
      v_falhas := v_falhas || '2.1 status alterado direto na tabela';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.1 status direto na tabela recusado';
    END;

    -- 2.2 Enviar
    v_res := public.fn_log_pedido_compra_acao(v_ped, 'ENVIAR');
    SELECT status INTO v_txt FROM public.log_pedidos_compra WHERE id = v_ped;
    IF v_txt = 'ENVIADO' AND (SELECT enviado_em FROM public.log_pedidos_compra WHERE id = v_ped) IS NOT NULL THEN
      v_oks := v_oks || '2.2 RASCUNHO -> ENVIADO';
    ELSE v_falhas := v_falhas || format('2.2 status após enviar: %s', v_txt); END IF;

    SELECT (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p1),
           (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p2)
    INTO v_num, v_num2;
    IF v_num = 10 AND v_num2 = 8 THEN v_oks := v_oks || '2.2 em compra: 10 e 8';
    ELSE v_falhas := v_falhas || format('2.2 em compra %s e %s (esperado 10 e 8)', v_num, v_num2); END IF;
    SELECT b.qtd_em_compra INTO v_num FROM public.fn_log_catalogo_buscar('E4TESTE Toner Compra', 1, 15) b WHERE b.produto_id = v_p1;
    IF v_num = 10 THEN v_oks := v_oks || '2.2 catálogo devolve em compra 10';
    ELSE v_falhas := v_falhas || format('2.2 catálogo: em compra %s', v_num); END IF;

    BEGIN
      PERFORM public.fn_log_pedido_compra_salvar(jsonb_build_object('id', v_ped, 'observacoes', 'x'));
      v_falhas := v_falhas || '2.2 pedido enviado editado';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.2 edição de pedido enviado recusada';
    END;
    BEGIN
      UPDATE public.log_pedidos_compra_itens SET quantidade_recebida = 10 WHERE id = v_it1;
      v_falhas := v_falhas || '2.2 quantidade recebida alterada direto';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.2 quantidade recebida direto recusada';
    END;
    BEGIN
      DELETE FROM public.log_pedidos_compra WHERE id = v_ped;
      v_falhas := v_falhas || '2.2 pedido enviado excluído';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.2 exclusão de pedido enviado recusada';
    END;

    -- 2.3 NF parcial vinculada ao pedido (local padrão, código do fornecedor, financeiro)
    v_res := public.fn_log_entrada_nf_registrar(jsonb_build_object(
      'documento', 'E4TESTE-NF-1', 'fornecedor_id', v_forn, 'data_emissao', '2026-12-20',
      'pedido_compra_id', v_ped, 'gravar_codigos_fornecedor', true, 'valor_frete', 10,
      'itens', jsonb_build_array(
        jsonb_build_object('produto_id', v_p1, 'pedido_compra_item_id', v_it1, 'quantidade', 4, 'custo_unitario', 5),
        jsonb_build_object('produto_id', v_p2, 'pedido_compra_item_id', v_it2, 'quantidade', 5, 'custo_unitario', 20,
                           'codigo_fornecedor', 'E4TESTE-FORN-XYZ', 'quantidade_embalagem', 1, 'fator_conversao', 5)),
      'financeiro', jsonb_build_object('centro_custo', 'Geral', 'parcelas', jsonb_build_array(
        jsonb_build_object('numero', '1', 'vencimento', '2027-01-20', 'valor', 65),
        jsonb_build_object('numero', '2', 'vencimento', '2027-02-20', 'valor', 65)))));
    v_doc1 := (v_res ->> 'documento_id')::uuid;

    IF (v_res -> 'pedido' ->> 'status') = 'RECEBIDO_PARCIAL'
       AND (SELECT status FROM public.log_pedidos_compra WHERE id = v_ped) = 'RECEBIDO_PARCIAL' THEN
      v_oks := v_oks || '2.3 recebimento parcial -> RECEBIDO_PARCIAL';
    ELSE v_falhas := v_falhas || format('2.3 status após NF parcial: %s', v_res -> 'pedido' ->> 'status'); END IF;

    SELECT (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p1),
           (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p2)
    INTO v_num, v_num2;
    IF v_num = 6 AND v_num2 = 3 THEN v_oks := v_oks || '2.3 em compra reduz exatamente: 6 e 3';
    ELSE v_falhas := v_falhas || format('2.3 em compra %s e %s (esperado 6 e 3)', v_num, v_num2); END IF;

    IF (v_res -> 'local' ->> 'id')::uuid = v_lentrada THEN
      v_oks := v_oks || '2.3 sem local informado: entrou no local padrão de entrada';
    ELSE v_falhas := v_falhas || '2.3 entrada fora do local padrão'; END IF;
    IF v_lentrada <> v_l2 THEN
      v_inconcl := v_inconcl || '2.3 o local padrão de entrada não é o 2º Andar (confira o cadastro de locais)';
    END IF;

    -- Saldo negativo regularizado e custo médio
    SELECT estoque_atual, custo_medio INTO v_num, v_num2 FROM public.log_produtos WHERE id = v_p2;
    IF v_num = 2 AND v_num2 = 20 AND (v_res ->> 'regularizados')::integer = 1
       AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'itens') x
                   WHERE (x ->> 'produto_id')::uuid = v_p2 AND (x ->> 'regularizou_negativo')::boolean
                     AND (x ->> 'saldo_total_anterior')::numeric = -3) THEN
      v_oks := v_oks || '2.3 negativo -3 + 5 = 2, custo médio = custo da NF (20,00), 1 regularizado';
    ELSE v_falhas := v_falhas || format('2.3 negativo: estoque %s, custo médio %s, regularizados %s (esperado 2, 20, 1)',
                                        v_num, v_num2, v_res ->> 'regularizados'); END IF;
    SELECT saldo_total_anterior INTO v_num FROM public.log_documentos_entrada_itens WHERE documento_id = v_doc1 AND produto_id = v_p2;
    IF v_num = -3 THEN v_oks := v_oks || '2.3 item da NF guarda o saldo anterior (-3)';
    ELSE v_falhas := v_falhas || format('2.3 item da NF com saldo anterior %s', v_num); END IF;

    SELECT custo_medio INTO v_num FROM public.log_produtos WHERE id = v_p1;
    IF v_num = 5 THEN v_oks := v_oks || '2.3 custo médio do produto zerado = custo da NF (5,00)';
    ELSE v_falhas := v_falhas || format('2.3 custo médio P1 %s (esperado 5)', v_num); END IF;

    -- Código alternativo do fornecedor
    SELECT count(*) INTO v_qtd FROM public.log_produtos_codigos_alt
    WHERE produto_id = v_p2 AND codigo = 'E4TESTE-FORN-XYZ' AND tipo = 'CODIGO_FORNECEDOR' AND fornecedor_id = v_forn;
    IF v_qtd = 1 AND (v_res ->> 'codigos_gravados')::integer = 1 THEN
      v_oks := v_oks || '2.3 código do fornecedor gravado como código alternativo';
    ELSE v_falhas := v_falhas || format('2.3 código alternativo: %s registro(s)', v_qtd); END IF;

    -- Ledger, financeiro e valor
    SELECT count(*) INTO v_qtd FROM public.log_movimentacoes
    WHERE documento_id = v_doc1 AND origem_modulo = 'NF_ENTRADA' AND tipo = 'ENTRADA';
    IF v_qtd = 2 THEN v_oks := v_oks || '2.3 ledger com 2 entradas NF_ENTRADA ligadas à NF';
    ELSE v_falhas := v_falhas || format('2.3 ledger com %s entradas da NF', v_qtd); END IF;
    SELECT count(*), sum(valor) INTO v_qtd, v_num FROM public.fin_lancamentos
    WHERE documento_origem = 'E4TESTE-NF-1' AND fornecedor_id = v_forn AND status = 'Pendente' AND tipo = 'Despesa';
    IF v_qtd = 2 AND v_num = 130 AND (v_res ->> 'valor_total')::numeric = 130 AND (v_res ->> 'diferenca_financeiro')::numeric = 0 THEN
      v_oks := v_oks || '2.3 financeiro: 2 parcelas somando o valor da nota (130,00)';
    ELSE v_falhas := v_falhas || format('2.3 financeiro: %s parcela(s), soma %s, nota %s', v_qtd, v_num, v_res ->> 'valor_total'); END IF;

    -- 2.4 NF repetida e recebimento acima do pedido
    BEGIN
      PERFORM public.fn_log_entrada_nf_registrar(jsonb_build_object(
        'documento', 'E4TESTE-NF-1', 'fornecedor_id', v_forn,
        'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p1, 'quantidade', 1, 'custo_unitario', 5))));
      v_falhas := v_falhas || '2.4 NF repetida aceita';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.4 NF repetida do mesmo fornecedor recusada';
    END;
    BEGIN
      PERFORM public.fn_log_entrada_nf_registrar(jsonb_build_object(
        'documento', 'E4TESTE-NF-X', 'fornecedor_id', v_forn, 'pedido_compra_id', v_ped,
        'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p1, 'pedido_compra_item_id', v_it1,
                                                      'quantidade', 7, 'custo_unitario', 5))));
      v_falhas := v_falhas || '2.4 recebimento acima do pedido aceito sem confirmação';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
      GET STACKED DIAGNOSTICS v_hint = PG_EXCEPTION_HINT;
      IF v_hint = 'permitir_excedente' THEN v_oks := v_oks || '2.4 excedente sem confirmação recusado (aviso controlado)';
      ELSE v_falhas := v_falhas || format('2.4 excedente recusado sem o HINT esperado (%s)', v_hint); END IF;
    END;
    SELECT quantidade_recebida INTO v_num FROM public.log_pedidos_compra_itens WHERE id = v_it1;
    IF v_num = 4 THEN v_oks := v_oks || '2.4 NF recusada não deixou recebimento nem estoque';
    ELSE v_falhas := v_falhas || format('2.4 recebido do item após NF recusada: %s', v_num); END IF;

    -- 2.5 NF final: CONCLUIDO, em compra 0 e custo médio ponderado
    v_res := public.fn_log_entrada_nf_registrar(jsonb_build_object(
      'documento', 'E4TESTE-NF-2', 'fornecedor_id', v_forn, 'pedido_compra_id', v_ped, 'local_id', v_l2,
      'itens', jsonb_build_array(
        jsonb_build_object('produto_id', v_p1, 'pedido_compra_item_id', v_it1, 'quantidade', 6, 'custo_unitario', 6),
        jsonb_build_object('produto_id', v_p2, 'pedido_compra_item_id', v_it2, 'quantidade', 3, 'custo_unitario', 20))));
    IF (SELECT status FROM public.log_pedidos_compra WHERE id = v_ped) = 'CONCLUIDO'
       AND (SELECT concluido_em FROM public.log_pedidos_compra WHERE id = v_ped) IS NOT NULL THEN
      v_oks := v_oks || '2.5 recebimento final -> CONCLUIDO';
    ELSE v_falhas := v_falhas || format('2.5 status após NF final: %s', v_res -> 'pedido' ->> 'status'); END IF;
    SELECT (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p1),
           (SELECT qtd_em_compra FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p2)
    INTO v_num, v_num2;
    IF v_num = 0 AND v_num2 = 0 THEN v_oks := v_oks || '2.5 em compra zerado';
    ELSE v_falhas := v_falhas || format('2.5 em compra %s e %s (esperado 0)', v_num, v_num2); END IF;
    SELECT estoque_atual, custo_medio INTO v_num, v_num2 FROM public.log_produtos WHERE id = v_p1;
    IF v_num = 10 AND v_num2 = 5.6 THEN v_oks := v_oks || '2.5 P1: estoque 10, custo médio (4x5 + 6x6) / 10 = 5,60';
    ELSE v_falhas := v_falhas || format('2.5 P1: estoque %s, custo médio %s (esperado 10 e 5,6)', v_num, v_num2); END IF;
    BEGIN
      PERFORM public.fn_log_entrada_nf_registrar(jsonb_build_object(
        'documento', 'E4TESTE-NF-3', 'fornecedor_id', v_forn, 'pedido_compra_id', v_ped,
        'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p1, 'quantidade', 1, 'custo_unitario', 5))));
      v_falhas := v_falhas || '2.5 pedido concluído recebeu NF';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.5 pedido concluído não recebe mais NF';
    END;

    -- 2.6 Itens da NF imutáveis pelo app
    BEGIN
      UPDATE public.log_documentos_entrada_itens SET quantidade = 99 WHERE documento_id = v_doc1;
      v_falhas := v_falhas || '2.6 item da NF alterado';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.6 item da NF não pode ser alterado';
    END;

    -- 2.7 Cancelamento
    v_res := public.fn_log_pedido_compra_salvar(jsonb_build_object('fornecedor_id', v_forn,
      'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p1, 'quantidade_pedida', 3, 'custo_unitario_previsto', 5))));
    v_ped2 := (v_res ->> 'id')::uuid;
    PERFORM public.fn_log_pedido_compra_acao(v_ped2, 'ENVIAR');
    BEGIN
      PERFORM public.fn_log_pedido_compra_acao(v_ped2, 'CANCELAR');
      v_falhas := v_falhas || '2.7 cancelado sem motivo';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.7 cancelar pedido enviado exige motivo';
    END;
    PERFORM public.fn_log_pedido_compra_acao(v_ped2, 'CANCELAR', 'Fornecedor sem estoque');
    SELECT qtd_em_compra INTO v_num FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_p1;
    IF (SELECT status FROM public.log_pedidos_compra WHERE id = v_ped2) = 'CANCELADO' AND v_num = 0 THEN
      v_oks := v_oks || '2.7 pedido CANCELADO não conta em compra';
    ELSE v_falhas := v_falhas || format('2.7 cancelado: em compra %s', v_num); END IF;

    -- 2.8 Reposição: P1 tem mínimo 20 e saldo 10
    SELECT r.motivo, r.qtd_sugerida INTO v_txt, v_num FROM public.fn_log_reposicao_buscar('E4TESTE Toner Compra', 1, 15) r
    WHERE r.produto_id = v_p1;
    IF v_txt = 'ABAIXO_MINIMO' AND v_num = 10 THEN v_oks := v_oks || '2.8 reposição: P1 abaixo do mínimo, sugere 10';
    ELSE v_falhas := v_falhas || format('2.8 reposição P1: motivo %s, sugerido %s (esperado ABAIXO_MINIMO e 10)', v_txt, v_num); END IF;

    -- 2.9 Isolamento multi-tenant
    IF v_b_ok THEN
      SELECT count(*) INTO v_qtd FROM public.log_fornecedores WHERE id = v_forn_b;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.9 fornecedor de outro tenant invisível';
      ELSE v_falhas := v_falhas || '2.9 fornecedor de outro tenant visível'; END IF;
      SELECT count(*) INTO v_qtd FROM public.log_pedidos_compra WHERE id = v_ped_b;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.9 pedido de outro tenant invisível';
      ELSE v_falhas := v_falhas || '2.9 pedido de outro tenant visível'; END IF;
      BEGIN
        PERFORM public.fn_log_pedido_compra_salvar(jsonb_build_object('fornecedor_id', v_forn_b));
        v_falhas := v_falhas || '2.9 pedido com fornecedor de outro tenant aceito';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.9 fornecedor de outro tenant recusado no pedido';
      END;
      BEGIN
        PERFORM public.fn_log_pedido_compra_acao(v_ped_b, 'CANCELAR', 'teste');
        v_falhas := v_falhas || '2.9 ação em pedido de outro tenant aceita';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.9 ação em pedido de outro tenant recusada';
      END;
      BEGIN
        PERFORM public.fn_log_entrada_nf_registrar(jsonb_build_object(
          'documento', 'E4TESTE-NF-B', 'fornecedor_texto', 'Qualquer',
          'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod_b, 'quantidade', 1, 'custo_unitario', 1))));
        v_falhas := v_falhas || '2.9 NF com produto de outro tenant aceita';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.9 NF com produto de outro tenant recusada';
      END;
      BEGIN
        PERFORM public.fn_log_entrada_nf_registrar(jsonb_build_object(
          'documento', 'E4TESTE-NF-C', 'fornecedor_texto', 'Qualquer', 'pedido_compra_id', v_ped_b,
          'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p1, 'quantidade', 1, 'custo_unitario', 1))));
        v_falhas := v_falhas || '2.9 NF vinculada a pedido de outro tenant aceita';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.9 NF vinculada a pedido de outro tenant recusada';
      END;
    END IF;

    RAISE EXCEPTION USING ERRCODE = 'P0E4T', MESSAGE = 'fim do teste';
  EXCEPTION
    WHEN SQLSTATE 'P0E4T' THEN NULL;  -- desfaz tudo do subbloco
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_estado = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
      v_falhas := v_falhas || format('erro não tratado (%s): %s', v_estado, v_msg);
  END;

  PERFORM set_config('role', 'none', true);

  RAISE NOTICE 'E4 ok (%): %', coalesce(array_length(v_oks, 1), 0), array_to_string(v_oks, ' | ');
  IF array_length(v_inconcl, 1) > 0 THEN
    RAISE NOTICE 'E4 inconclusivo: %', array_to_string(v_inconcl, ' | ');
  END IF;
  IF array_length(v_falhas, 1) > 0 THEN
    RAISE EXCEPTION 'E4 FALHOU (%): %', array_length(v_falhas, 1), array_to_string(v_falhas, ' | ');
  END IF;
END $$;

ROLLBACK;
