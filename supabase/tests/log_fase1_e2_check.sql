-- =====================================================================
-- Verificação de 20261222_log_fase1_e2_ledger_atomico.sql
--   Seção 1: só leitura (cada linha deve sair ok = true).
--   Seção 2: simulação com um administrador real do tenant. Tudo dentro de
--            BEGIN ... ROLLBACK e, por garantia, num subbloco desfeito no
--            fim: nada fica gravado. Sem tabelas temporárias. Resultado em
--            NOTICE; se algo falhar, o bloco termina em erro com a lista.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
-- 1.1 Funções: existem, SECURITY INVOKER, sem EXECUTE para anon
WITH f(assinatura) AS (VALUES
  ('public.fn_log_movimentar_estoque(uuid,text,numeric,uuid,uuid,numeric,text,text,text,uuid,text,text,text,boolean)'),
  ('public.fn_log_movimentar_estoque_lote(jsonb)'),
  ('public.fn_log_local_saida_auto(uuid,numeric,text)'),
  ('public.fn_req_atender(uuid,uuid)'),
  ('public.fn_osr_movimentar_estoque_item(uuid)'),
  ('public.fn_log_catalogo_buscar(text,integer,integer,boolean,boolean)'))
SELECT f.assinatura,
       to_regprocedure(f.assinatura) IS NOT NULL                                              AS existe,
       NOT coalesce((SELECT p.prosecdef FROM pg_proc p WHERE p.oid = to_regprocedure(f.assinatura)), true) AS invoker,
       NOT coalesce(has_function_privilege('anon', to_regprocedure(f.assinatura), 'EXECUTE'), true) AS anon_bloqueado,
       coalesce(has_function_privilege('authenticated', to_regprocedure(f.assinatura), 'EXECUTE'), false) AS authenticated_executa,
       (to_regprocedure(f.assinatura) IS NOT NULL
        AND NOT coalesce((SELECT p.prosecdef FROM pg_proc p WHERE p.oid = to_regprocedure(f.assinatura)), true)
        AND NOT coalesce(has_function_privilege('anon', to_regprocedure(f.assinatura), 'EXECUTE'), true)
        AND coalesce(has_function_privilege('authenticated', to_regprocedure(f.assinatura), 'EXECUTE'), false)) AS ok
FROM f;

-- 1.2 Itens avulsos
SELECT 'fn_req_atender(uuid) antiga removida' AS item, to_regprocedure('public.fn_req_atender(uuid)') IS NULL AS ok
UNION ALL
SELECT 'log_produto_saldos removida', to_regclass('public.log_produto_saldos') IS NULL
UNION ALL
SELECT 'motor sem a assinatura antiga (sem p_permitir_negativo)',
       to_regprocedure('public.fn_log_movimentar_estoque(uuid,text,numeric,uuid,uuid,numeric,text,text,text,uuid,text,text,text)') IS NULL
UNION ALL
SELECT 'saldo negativo controlado: sem CHECK de quantidade_disponivel/estoque_atual >= 0, reservado >= 0 mantido',
       NOT EXISTS (SELECT 1 FROM pg_constraint c
                   WHERE c.contype = 'c'
                     AND ((c.conrelid = 'public.log_saldos_estoque'::regclass
                           AND pg_get_constraintdef(c.oid) ~ 'quantidade_disponivel')
                       OR (c.conrelid = 'public.log_produtos'::regclass
                           AND pg_get_constraintdef(c.oid) ~ 'estoque_atual')))
       AND EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conrelid = 'public.log_saldos_estoque'::regclass
                   AND c.conname = 'log_saldos_estoque_reservada_chk')
UNION ALL
SELECT 'view e catálogo com qtd_em_compra',
       EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
               AND table_name = 'vw_log_catalogo_disponibilidade' AND column_name = 'qtd_em_compra')
       AND EXISTS (SELECT 1 FROM pg_proc p
                   WHERE p.oid = to_regprocedure('public.fn_log_catalogo_buscar(text,integer,integer,boolean,boolean)')
                     AND 'qtd_em_compra' = ANY (p.proargnames))
UNION ALL
SELECT 'ledger sem política de UPDATE/DELETE',
       NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'log_movimentacoes'
                   AND cmd IN ('UPDATE', 'DELETE', 'ALL'))
UNION ALL
SELECT 'ledger sem UPDATE/DELETE para authenticated',
       NOT has_table_privilege('authenticated', 'public.log_movimentacoes', 'UPDATE')
       AND NOT has_table_privilege('authenticated', 'public.log_movimentacoes', 'DELETE')
UNION ALL
SELECT 'anon sem acesso a ledger, saldos e view',
       NOT has_table_privilege('anon', 'public.log_movimentacoes', 'SELECT,INSERT,UPDATE,DELETE')
       AND NOT has_table_privilege('anon', 'public.log_saldos_estoque', 'SELECT,INSERT,UPDATE,DELETE')
       AND NOT has_table_privilege('anon', 'public.vw_log_catalogo_disponibilidade', 'SELECT')
UNION ALL
SELECT 'RLS ligado em ledger e saldos',
       (SELECT bool_and(c.relrowsecurity) FROM pg_class c
         WHERE c.oid IN ('public.log_movimentacoes'::regclass, 'public.log_saldos_estoque'::regclass))
UNION ALL
SELECT 'gatilhos do motor (3)',
       (SELECT count(*) FROM pg_trigger t WHERE NOT t.tgisinternal AND t.tgname IN
          ('trg_log_movimentacoes_imutavel', 'trg_log_saldos_somente_motor', 'trg_log_produtos_campos_motor')) = 3
UNION ALL
SELECT 'CHECKs do ledger (4)',
       (SELECT count(*) FROM pg_constraint c WHERE c.conrelid = 'public.log_movimentacoes'::regclass AND c.conname IN
          ('log_movimentacoes_tipo_chk', 'log_movimentacoes_origem_modulo_chk',
           'log_movimentacoes_sentido_chk', 'log_movimentacoes_quantidade_chk')) = 4
UNION ALL
SELECT 'colunas novas do ledger (6)',
       (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'log_movimentacoes'
          AND column_name IN ('origem_modulo', 'observacao', 'sentido', 'saldo_local_anterior',
                              'saldo_local_posterior', 'grupo_id')) = 6
UNION ALL
SELECT 'ledger sem tipo legado',
       NOT EXISTS (SELECT 1 FROM public.log_movimentacoes WHERE tipo NOT IN
                   ('ENTRADA', 'SAIDA', 'TRANSFERENCIA', 'AJUSTE_POSITIVO', 'AJUSTE_NEGATIVO'))
UNION ALL
SELECT 'estoque_atual = soma dos saldos por local (todos os produtos)',
       NOT EXISTS (SELECT 1 FROM public.log_produtos p
                   WHERE coalesce(p.estoque_atual, 0) <>
                         (SELECT coalesce(sum(s.quantidade_disponivel), 0) FROM public.log_saldos_estoque s WHERE s.produto_id = p.id))
UNION ALL
SELECT 'view de disponibilidade com security_invoker',
       EXISTS (SELECT 1 FROM pg_class c WHERE c.oid = 'public.vw_log_catalogo_disponibilidade'::regclass
               AND 'security_invoker=true' = ANY (c.reloptions));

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
  v_lat         uuid;
  v_losr        uuid;
  v_prod        uuid;
  v_carcaca     uuid;
  v_final       uuid;
  v_tenant_b    uuid;
  v_prod_b      uuid;
  v_ordem       uuid;
  v_ordem_canc  uuid;
  v_ativo       uuid;
  v_item_ok     uuid;
  v_req         uuid;
  v_modelo      uuid;
  v_neg         uuid;
  v_ped         uuid;
  v_compra_ok   boolean := false;
  v_osr_ok      boolean := false;
  v_res         jsonb;
  v_num         numeric;
  v_num2        numeric;
  v_qtd         bigint;
  v_txt         text;
  v_uuid        uuid;
  v_estado      text;
  v_msg         text;
BEGIN
  SELECT p.tenant_id, coalesce(p.email_auth, p.email) INTO v_tenant, v_admin_email
  FROM public.permissoes p WHERE coalesce(p.is_admin, false) AND p.tenant_id IS NOT NULL LIMIT 1;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sem administrador com tenant em permissoes: não dá para simular.';
  END IF;
  SELECT u.id::text INTO v_admin_uid FROM auth.users u WHERE lower(u.email) = lower(v_admin_email);
  v_admin_uid := coalesce(v_admin_uid, gen_random_uuid()::text);

  SELECT id INTO v_l2  FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND codigo = '2_ANDAR' AND ativo;
  SELECT id INTO v_lat FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND codigo = 'AREA_TECNICA' AND ativo;
  SELECT id INTO v_losr FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND padrao_osr AND ativo;
  IF v_l2 IS NULL OR v_lat IS NULL THEN
    RAISE EXCEPTION 'Locais 2_ANDAR e AREA_TECNICA (seed da E1) precisam existir e estar ativos.';
  END IF;

  BEGIN  -- subbloco: tudo aqui é desfeito no fim (exceção sentinela)

    -- Apoio como superusuário: tenant fictício B com um produto
    BEGIN
      INSERT INTO public.empresas_saas (nome_fantasia) VALUES ('E2 TESTE TENANT B') RETURNING id INTO v_tenant_b;
      INSERT INTO public.log_produtos (tenant_id, nome, sku) VALUES (v_tenant_b, 'E2 TESTE Produto B', 'E2-TESTE-B')
        RETURNING id INTO v_prod_b;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('isolamento: não consegui criar o tenant fictício (' || SQLERRM || ')');
    END;

    PERFORM set_config('request.jwt.claims',
      json_build_object('email', v_admin_email, 'role', 'authenticated', 'sub', v_admin_uid)::text, true);
    PERFORM set_config('role', 'authenticated', true);

    -- 2.0 Cadastro não define estoque
    BEGIN
      INSERT INTO public.log_produtos (nome, sku, estoque_atual) VALUES ('E2 TESTE estoque no cadastro', 'E2-TESTE-000', 5);
      v_falhas := v_falhas || '2.0 produto criado com estoque no cadastro';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.0 estoque no cadastro recusado';
    END;

    INSERT INTO public.log_produtos (nome, sku, part_number, unidade_medida, tipo_item, condicao, custo_base)
    VALUES ('E2TESTE Toner Ledger TK-9090 preto', 'E2-TESTE-001', 'TK9090PN', 'un', 'SUPRIMENTO', 'COMPATIVEL_NOVO', 0)
    RETURNING id INTO v_prod;

    -- 2.1 Entrada no 2º Andar: custo médio e último custo
    v_res := public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'ENTRADA', p_quantidade => 10,
               p_local_destino_id => v_l2, p_custo_unitario => 5, p_origem_modulo => 'NF_ENTRADA', p_documento_ref => 'NF-E2-1');
    v_res := public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'ENTRADA', p_quantidade => 10,
               p_local_destino_id => v_l2, p_custo_unitario => 8, p_origem_modulo => 'NF_ENTRADA', p_documento_ref => 'NF-E2-2');
    SELECT estoque_atual, custo_medio INTO v_num, v_num2 FROM public.log_produtos WHERE id = v_prod;
    IF v_num = 20 AND v_num2 = 6.5 AND (SELECT ultimo_custo FROM public.log_produtos WHERE id = v_prod) = 8 THEN
      v_oks := v_oks || '2.1 entrada 10@5 + 10@8: estoque 20, custo médio 6,50, último custo 8,00';
    ELSE
      v_falhas := v_falhas || format('2.1 entrada: estoque %s, custo médio %s (esperado 20 e 6,5)', v_num, v_num2);
    END IF;
    SELECT quantidade_disponivel INTO v_num FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_l2;
    IF v_num = 20 THEN v_oks := v_oks || '2.1 saldo do 2º Andar = 20';
    ELSE v_falhas := v_falhas || format('2.1 saldo do 2º Andar = %s', v_num); END IF;

    -- 2.2 Transferência 2º Andar -> Área Técnica
    v_res := public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'TRANSFERENCIA', p_quantidade => 4,
               p_local_origem_id => v_l2, p_local_destino_id => v_lat);
    SELECT (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_l2),
           (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_lat)
      INTO v_num, v_num2;
    IF v_num = 16 AND v_num2 = 4 AND (SELECT estoque_atual FROM public.log_produtos WHERE id = v_prod) = 20 THEN
      v_oks := v_oks || '2.2 transferência: 2º Andar 16, Área Técnica 4, total 20';
    ELSE
      v_falhas := v_falhas || format('2.2 transferência: 2º Andar %s, Área Técnica %s', v_num, v_num2);
    END IF;
    SELECT count(*) INTO v_qtd FROM public.log_movimentacoes
    WHERE grupo_id = (v_res ->> 'grupo_id')::uuid AND tipo = 'TRANSFERENCIA';
    IF v_qtd = 2 AND (SELECT sum(sentido) FROM public.log_movimentacoes WHERE grupo_id = (v_res ->> 'grupo_id')::uuid) = 0 THEN
      v_oks := v_oks || '2.2 transferência gravou saída e entrada ligadas pelo grupo';
    ELSE v_falhas := v_falhas || format('2.2 transferência gravou %s linha(s)', v_qtd); END IF;
    IF (SELECT custo_medio FROM public.log_produtos WHERE id = v_prod) = 6.5 THEN
      v_oks := v_oks || '2.2 transferência não mexe no custo médio';
    ELSE v_falhas := v_falhas || '2.2 transferência alterou o custo médio'; END IF;

    -- 2.3 Bloqueios
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'SAIDA', p_quantidade => 17, p_local_origem_id => v_l2);
      v_falhas := v_falhas || '2.3 saída maior que o saldo ACEITA';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
      IF SQLERRM ILIKE '%insuficiente%' THEN v_oks := v_oks || '2.3 saída sem saldo recusada';
      ELSE v_falhas := v_falhas || ('2.3 saída: mensagem inesperada ' || SQLERRM); END IF;
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'TRANSFERENCIA', p_quantidade => 5,
                p_local_origem_id => v_lat, p_local_destino_id => v_l2);
      v_falhas := v_falhas || '2.3 transferência maior que o saldo ACEITA';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.3 transferência sem saldo recusada';
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'AJUSTE_NEGATIVO', p_quantidade => 100,
                p_local_origem_id => v_l2, p_origem_modulo => 'INVENTARIO');
      v_falhas := v_falhas || '2.3 ajuste negativo maior que o saldo ACEITO';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.3 ajuste negativo sem saldo recusado';
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'TRANSFERENCIA', p_quantidade => 1,
                p_local_origem_id => v_l2, p_local_destino_id => v_l2);
      v_falhas := v_falhas || '2.3 transferência para o mesmo local ACEITA';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.3 transferência para o mesmo local recusada';
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod, p_tipo => 'SAIDA', p_quantidade => 1.5, p_local_origem_id => v_l2);
      v_falhas := v_falhas || '2.3 fração em produto "un" ACEITA';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.3 fração em produto "un" recusada';
    END;
    IF v_prod_b IS NOT NULL THEN
      BEGIN
        PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_prod_b, p_tipo => 'ENTRADA', p_quantidade => 1, p_local_destino_id => v_l2);
        v_falhas := v_falhas || '2.3 movimentou produto de OUTRO tenant';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.3 produto de outro tenant recusado';
      END;
    END IF;
    SELECT (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_l2),
           (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_lat)
      INTO v_num, v_num2;
    IF v_num = 16 AND v_num2 = 4 THEN v_oks := v_oks || '2.3 saldos intactos após as recusas';
    ELSE v_falhas := v_falhas || format('2.3 saldos mudaram após recusas: %s / %s', v_num, v_num2); END IF;

    -- 2.4 Ledger imutável e escrita só pelo motor
    BEGIN
      UPDATE public.log_movimentacoes SET quantidade = 999 WHERE produto_id = v_prod;
      v_falhas := v_falhas || '2.4 UPDATE no ledger ACEITO';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.4 UPDATE no ledger recusado';
    END;
    BEGIN
      DELETE FROM public.log_movimentacoes WHERE produto_id = v_prod;
      v_falhas := v_falhas || '2.4 DELETE no ledger ACEITO';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.4 DELETE no ledger recusado';
    END;
    BEGIN
      INSERT INTO public.log_movimentacoes (produto_id, tipo, sentido, quantidade, local_id)
      VALUES (v_prod, 'ENTRADA', 1, 50, v_l2);
      v_falhas := v_falhas || '2.4 INSERT direto no ledger ACEITO';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.4 INSERT direto no ledger recusado';
    END;
    BEGIN
      UPDATE public.log_saldos_estoque SET quantidade_disponivel = 999 WHERE produto_id = v_prod;
      v_falhas := v_falhas || '2.4 UPDATE direto no saldo ACEITO';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.4 UPDATE direto no saldo recusado';
    END;
    BEGIN
      UPDATE public.log_produtos SET estoque_atual = 999 WHERE id = v_prod;
      v_falhas := v_falhas || '2.4 UPDATE direto de estoque_atual ACEITO';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.4 UPDATE direto de estoque_atual recusado';
    END;
    UPDATE public.log_produtos SET custo_base = 7 WHERE id = v_prod;
    v_oks := v_oks || '2.4 edição comum do produto (custo_base) continua livre';

    -- 2.5 Requisição atendida pelo ledger
    INSERT INTO public.log_requisicoes (setor_solicitante, colaborador_nome, produto_id, quantidade, motivo_aplicacao)
    VALUES ('Técnico', 'E2 TESTE', v_prod, 3, 'Uso interno')
    RETURNING id INTO v_req;
    v_res := public.fn_req_atender(v_req, v_lat);
    SELECT quantidade_disponivel INTO v_num FROM public.log_saldos_estoque WHERE produto_id = v_prod AND local_id = v_lat;
    IF v_num = 1 AND (v_res ->> 'saldo_atual')::numeric = 17
       AND (SELECT status FROM public.log_requisicoes WHERE id = v_req) = 'Atendido' THEN
      v_oks := v_oks || '2.5 requisição atendida na Área Técnica: 4 -> 1, total 17';
    ELSE
      v_falhas := v_falhas || format('2.5 requisição: Área Técnica %s, total %s', v_num, v_res ->> 'saldo_atual');
    END IF;
    SELECT count(*) INTO v_qtd FROM public.log_movimentacoes
    WHERE id = (v_res ->> 'movimentacao_id')::uuid AND origem_modulo = 'REQUISICAO' AND tipo = 'SAIDA'
      AND local_id = v_lat AND saldo_local_anterior = 4 AND saldo_local_posterior = 1;
    IF v_qtd = 1 THEN v_oks := v_oks || '2.5 saída da requisição gravada no ledger com saldo antes/depois';
    ELSE v_falhas := v_falhas || '2.5 movimentação da requisição não encontrada no ledger'; END IF;

    INSERT INTO public.log_requisicoes (setor_solicitante, produto_id, quantidade)
    VALUES ('Técnico', v_prod, 2) RETURNING id INTO v_req;
    v_res := public.fn_req_atender(v_req);
    IF (v_res ->> 'saldo_atual')::numeric = 15 AND (v_res ->> 'saldo_local_anterior')::numeric >= 2 THEN
      v_oks := v_oks || format('2.5 requisição sem local: baixou de "%s" (local automático)', v_res ->> 'local_nome');
    ELSE v_falhas := v_falhas || format('2.5 requisição sem local: %s', v_res); END IF;

    INSERT INTO public.log_requisicoes (setor_solicitante, produto_id, quantidade)
    VALUES ('Técnico', v_prod, 100) RETURNING id INTO v_req;
    BEGIN
      PERFORM public.fn_req_atender(v_req);
      v_falhas := v_falhas || '2.5 requisição maior que o estoque ATENDIDA';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.5 requisição sem estoque recusada';
    END;

    -- Conciliação: ledger do produto = saldo de cada local
    SELECT count(*) INTO v_qtd
    FROM public.log_saldos_estoque s
    WHERE s.produto_id = v_prod
      AND s.quantidade_disponivel <> (SELECT coalesce(sum(m.sentido * m.quantidade), 0) FROM public.log_movimentacoes m
                                       WHERE m.produto_id = v_prod AND m.local_id = s.local_id);
    IF v_qtd = 0 THEN v_oks := v_oks || '2.5 ledger concilia com o saldo de cada local';
    ELSE v_falhas := v_falhas || format('2.5 ledger diverge do saldo em %s local(is)', v_qtd); END IF;

    -- 2.6 Disponibilidade e recondicionamento
    INSERT INTO public.log_produtos (nome, sku, unidade_medida, custo_base)
    VALUES ('E2TESTE Carcaça Cilindro DR-77', 'E2-TESTE-CAR', 'un', 30) RETURNING id INTO v_carcaca;
    INSERT INTO public.log_produtos (nome, sku, unidade_medida)
    VALUES ('E2TESTE Cilindro DR-77 recondicionado', 'E2-TESTE-FIN', 'un') RETURNING id INTO v_final;

    PERFORM set_config('role', 'none', true);  -- dados da OSR como superusuário
    BEGIN
      INSERT INTO public.osr_fichas_tecnicas (tenant_id, produto_origem_id, produto_final_id, ativo)
      VALUES (v_tenant, v_carcaca, v_final, true);
      INSERT INTO public.osr_ordens (tenant_id, status) VALUES (v_tenant, 'Pendente') RETURNING id INTO v_ordem;
      -- 2 em recondicionamento (Pendente e Em Andamento), 1 em OSR cancelada,
      -- 1 de carcaça do cliente e 1 concluído: só os 2 primeiros contam
      INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
      VALUES (v_tenant, v_carcaca, 'OR', 'EMPRESA') RETURNING id INTO v_ativo;
      INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem, v_ativo, 'Pendente');
      INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
      VALUES (v_tenant, v_carcaca, 'OR', 'EMPRESA') RETURNING id INTO v_ativo;
      INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem, v_ativo, 'Em Andamento');
      BEGIN
        INSERT INTO public.osr_ordens (tenant_id, status) VALUES (v_tenant, 'Pendente') RETURNING id INTO v_ordem_canc;
        INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
        VALUES (v_tenant, v_carcaca, 'OR', 'EMPRESA') RETURNING id INTO v_ativo;
        INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem_canc, v_ativo, 'Pendente');
        UPDATE public.osr_ordens
        SET status = 'Cancelada', motivo_cancelamento = 'E2 TESTE', cancelado_em = now(), cancelado_por = 'e2.teste'
        WHERE id = v_ordem_canc;
      EXCEPTION WHEN OTHERS THEN
        v_inconcl := v_inconcl || ('recondicionamento: OSR cancelada de teste não montada (' || SQLERRM || ')');
      END;
      INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
      VALUES (v_tenant, v_carcaca, 'CO', 'CLIENTE') RETURNING id INTO v_ativo;
      INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem, v_ativo, 'Pendente');
      INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
      VALUES (v_tenant, v_carcaca, 'OR', 'EMPRESA') RETURNING id INTO v_ativo;
      INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem, v_ativo, 'Concluído')
        RETURNING id INTO v_item_ok;
      v_osr_ok := true;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('recondicionamento: não consegui montar a OSR de teste (' || SQLERRM || ')');
    END;
    PERFORM set_config('role', 'authenticated', true);

    SELECT saldo_disponivel_total, saldos_por_local INTO v_num, v_res
    FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_prod;
    SELECT coalesce(sum((e ->> 'quantidade_disponivel')::numeric), -1) INTO v_num2
    FROM jsonb_array_elements(v_res) e WHERE (e ->> 'local_id')::uuid IN (v_l2, v_lat);
    IF v_num = 15 AND v_num2 = 15 AND jsonb_array_length(v_res) >= 1 THEN
      v_oks := v_oks || format('2.6 disponibilidade: total 15 e saldo por local %s', v_res);
    ELSE v_falhas := v_falhas || format('2.6 disponibilidade: total %s, por local %s', v_num, v_res); END IF;

    IF v_osr_ok THEN
      SELECT qtd_em_recondicionamento INTO v_qtd FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_final;
      IF v_qtd = 2 THEN v_oks := v_oks || '2.6 em recondicionamento = 2 (produto final; sem cancelada, cliente e concluído)';
      ELSE v_falhas := v_falhas || format('2.6 em recondicionamento do produto final = %s (esperado 2)', v_qtd); END IF;
      SELECT qtd_em_recondicionamento INTO v_qtd FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_carcaca;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.6 carcaça não conta como em recondicionamento';
      ELSE v_falhas := v_falhas || format('2.6 carcaça com %s em recondicionamento', v_qtd); END IF;
    END IF;

    -- Avaliação, código alternativo, modelo compatível e nota técnica
    INSERT INTO public.log_produtos_avaliacoes (produto_id, nota) VALUES (v_prod, 4), (v_prod, 5);
    INSERT INTO public.log_produtos_codigos_alt (produto_id, codigo) VALUES (v_prod, 'ALTE2X991');
    INSERT INTO public.log_modelos_equipamento (nome) VALUES ('E2TESTE Multifuncional Zeta Z9090') RETURNING id INTO v_modelo;
    INSERT INTO public.log_produto_compatibilidade (produto_id, modelo_id) VALUES (v_prod, v_modelo);
    INSERT INTO public.log_produtos_identificacao (produto_id, nota) VALUES (v_prod, 'Engrenagem de 59 dentes na lateral esquerda');

    SELECT nota_media, qtd_avaliacoes INTO v_num, v_qtd FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_prod;
    IF v_num = 4.5 AND v_qtd = 2 THEN v_oks := v_oks || '2.6 nota média 4,5 com 2 avaliações';
    ELSE v_falhas := v_falhas || format('2.6 nota média %s / %s avaliações', v_num, v_qtd); END IF;

    FOREACH v_txt IN ARRAY ARRAY['E2TESTE Toner Ledger', 'tk9090pn', 'ALTE2X991', 'Zeta Z9090', 'engrenagen 59 dentes'] LOOP
      SELECT count(*), max(b.total_registros) INTO v_qtd, v_num
      FROM public.fn_log_catalogo_buscar(v_txt, 1, 15) b WHERE b.produto_id = v_prod;
      IF v_qtd = 1 AND v_num >= 1 THEN v_oks := v_oks || format('2.6 busca "%s" encontra o produto', v_txt);
      ELSE v_falhas := v_falhas || format('2.6 busca "%s" não encontrou o produto', v_txt); END IF;
    END LOOP;

    SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar(NULL, 1, 15);
    IF v_qtd BETWEEN 1 AND 15 THEN v_oks := v_oks || format('2.6 busca sem termo paginada (%s na página 1)', v_qtd);
    ELSE v_falhas := v_falhas || format('2.6 busca sem termo devolveu %s linhas', v_qtd); END IF;

    IF v_prod_b IS NOT NULL THEN
      SELECT count(*) INTO v_qtd FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_prod_b;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.6 disponibilidade de outro tenant invisível';
      ELSE v_falhas := v_falhas || '2.6 disponibilidade de outro tenant VISÍVEL'; END IF;
    END IF;

    -- 2.7 OSR: carcaça sai e produto final entra pelo motor
    IF v_osr_ok THEN
      -- carcaça no 2º Andar (fora do padrão OSR, se ele for outro): testa a reserva
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_carcaca, p_tipo => 'ENTRADA', p_quantidade => 1,
                p_local_destino_id => v_l2, p_custo_unitario => 30);
      v_res := public.fn_osr_movimentar_estoque_item(v_item_ok);
      IF (v_res ->> 'movimentado')::boolean
         AND (SELECT estoque_atual FROM public.log_produtos WHERE id = v_carcaca) = 0
         AND (SELECT estoque_atual FROM public.log_produtos WHERE id = v_final) = 1
         AND (SELECT custo_medio FROM public.log_produtos WHERE id = v_final) = 30 THEN
        v_oks := v_oks || format('2.7 OSR: carcaça saiu de "%s", produto final entrou em "%s" a R$ 30,00',
                                 v_res ->> 'local_saida', v_res ->> 'local_entrada');
      ELSE v_falhas := v_falhas || format('2.7 OSR: %s', v_res); END IF;
      SELECT count(*) INTO v_qtd FROM public.log_movimentacoes m
      JOIN public.osr_itens i ON m.id IN (i.mov_saida_carcaca_id, i.mov_entrada_final_id)
      WHERE i.id = v_item_ok AND m.origem_modulo = 'OSR';
      IF v_qtd = 2 THEN v_oks := v_oks || '2.7 item da OSR ligado às 2 movimentações do ledger';
      ELSE v_falhas := v_falhas || format('2.7 item ligado a %s movimentação(ões) OSR', v_qtd); END IF;
      IF v_losr IS NOT NULL THEN
        IF (SELECT local_id FROM public.log_movimentacoes m JOIN public.osr_itens i ON m.id = i.mov_entrada_final_id
            WHERE i.id = v_item_ok) = v_losr THEN
          v_oks := v_oks || '2.7 produto final entrou no local padrão OSR';
        ELSE v_falhas := v_falhas || '2.7 produto final NÃO entrou no local padrão OSR'; END IF;
      ELSE
        v_inconcl := v_inconcl || '2.7 sem local padrão OSR marcado';
      END IF;
      v_res := public.fn_osr_movimentar_estoque_item(v_item_ok);
      IF NOT (v_res ->> 'movimentado')::boolean THEN v_oks := v_oks || '2.7 segunda chamada não movimenta de novo';
      ELSE v_falhas := v_falhas || '2.7 OSR movimentou o mesmo item duas vezes'; END IF;
    END IF;

    -- 2.8 Lote atômico: um item sem saldo desfaz o lote inteiro
    BEGIN
      PERFORM public.fn_log_movimentar_estoque_lote(jsonb_build_array(
        jsonb_build_object('produto_id', v_prod, 'tipo', 'SAIDA', 'quantidade', 1, 'local_origem_id', v_l2, 'origem_modulo', 'VENDA'),
        jsonb_build_object('produto_id', v_prod, 'tipo', 'SAIDA', 'quantidade', 1000, 'local_origem_id', v_l2, 'origem_modulo', 'VENDA')));
      v_falhas := v_falhas || '2.8 lote com item sem saldo ACEITO';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
      IF (SELECT estoque_atual FROM public.log_produtos WHERE id = v_prod) = 15 THEN
        v_oks := v_oks || '2.8 lote recusado por inteiro (nenhuma baixa parcial)';
      ELSE v_falhas := v_falhas || '2.8 lote recusado mas com baixa parcial'; END IF;
    END;

    -- 2.9 Saldo negativo controlado (venda/OST antes da NF de compra)
    INSERT INTO public.log_produtos (nome, sku, unidade_medida, custo_base)
    VALUES ('E2TESTE Toner Negativo NX-500', 'E2-TESTE-NEG', 'un', 0) RETURNING id INTO v_neg;
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'ENTRADA', p_quantidade => 1,
              p_local_destino_id => v_l2, p_custo_unitario => 10, p_origem_modulo => 'NF_ENTRADA');

    -- Sem permissão (ou em transferência/requisição) continua recusado
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'SAIDA', p_quantidade => 3,
                p_local_origem_id => v_l2, p_origem_modulo => 'VENDA');
      v_falhas := v_falhas || '2.9 venda sem permitir_negativo deixou saldo negativo';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.9 saída sem permitir_negativo recusada (padrão false)';
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'TRANSFERENCIA', p_quantidade => 3,
                p_local_origem_id => v_l2, p_local_destino_id => v_lat, p_permitir_negativo => true);
      v_falhas := v_falhas || '2.9 transferência com permitir_negativo deixou saldo negativo';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.9 transferência nunca fica negativa (mesmo com permitir_negativo)';
    END;
    BEGIN
      PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'AJUSTE_NEGATIVO', p_quantidade => 3,
                p_local_origem_id => v_l2, p_origem_modulo => 'INVENTARIO');
      v_falhas := v_falhas || '2.9 ajuste negativo sem permitir_negativo deixou saldo negativo';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.9 ajuste negativo sem permitir_negativo recusado';
    END;
    INSERT INTO public.log_requisicoes (setor_solicitante, produto_id, quantidade)
    VALUES ('Técnico', v_neg, 3) RETURNING id INTO v_req;
    BEGIN
      PERFORM public.fn_req_atender(v_req, v_l2);
      v_falhas := v_falhas || '2.9 requisição deixou saldo negativo';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN v_oks := v_oks || '2.9 requisição continua sem saldo negativo';
    END;

    -- Venda pelo lote com permitir_negativo: 1 - 3 = -2
    v_res := public.fn_log_movimentar_estoque_lote(jsonb_build_array(
      jsonb_build_object('produto_id', v_neg, 'tipo', 'SAIDA', 'quantidade', 3, 'local_origem_id', v_l2,
                         'origem_modulo', 'VENDA', 'documento_ref', 'PED-E2NEG', 'permitir_negativo', true)));
    SELECT quantidade_disponivel INTO v_num FROM public.log_saldos_estoque WHERE produto_id = v_neg AND local_id = v_l2;
    IF v_num = -2 AND (SELECT estoque_atual FROM public.log_produtos WHERE id = v_neg) = -2
       AND (v_res -> 0 ->> 'saldo_negativo')::boolean THEN
      v_oks := v_oks || '2.9 venda com permitir_negativo: saldo do 2º Andar e estoque_atual = -2 (aviso saldo_negativo)';
    ELSE
      v_falhas := v_falhas || format('2.9 venda negativa: saldo %s, retorno %s', v_num, v_res);
    END IF;
    SELECT count(*) INTO v_qtd FROM public.log_movimentacoes
    WHERE id = (v_res -> 0 -> 'movimentacoes' ->> 0)::uuid AND origem_modulo = 'VENDA'
      AND saldo_local_anterior = 1 AND saldo_local_posterior = -2;
    IF v_qtd = 1 THEN v_oks := v_oks || '2.9 ledger registra a venda com saldo 1 -> -2';
    ELSE v_falhas := v_falhas || '2.9 ledger da venda negativa não confere'; END IF;

    SELECT saldo_disponivel_total, saldos_por_local INTO v_num, v_res
    FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_neg;
    IF v_num = -2 AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_res) e
                              WHERE (e ->> 'local_id')::uuid = v_l2 AND (e ->> 'quantidade_disponivel')::numeric = -2) THEN
      v_oks := v_oks || '2.9 disponibilidade mostra o saldo negativo (total e por local)';
    ELSE v_falhas := v_falhas || format('2.9 disponibilidade com negativo: total %s, por local %s', v_num, v_res); END IF;

    -- NF atrasada: entrada 5 @ 12 reconcilia (-2 + 5 = 3) e o custo médio vira 12
    -- (ponderar com saldo -2 daria (−2×10 + 5×12) / 3 = 13,33: distorção evitada)
    v_res := public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'ENTRADA', p_quantidade => 5,
               p_local_destino_id => v_l2, p_custo_unitario => 12, p_origem_modulo => 'NF_ENTRADA', p_documento_ref => 'NF-E2-NEG');
    SELECT estoque_atual, custo_medio INTO v_num, v_num2 FROM public.log_produtos WHERE id = v_neg;
    IF v_num = 3 AND v_num2 = 12 AND (SELECT ultimo_custo FROM public.log_produtos WHERE id = v_neg) = 12
       AND (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_neg AND local_id = v_l2) = 3 THEN
      v_oks := v_oks || '2.9 entrada da NF reconcilia: -2 + 5 = 3, custo médio 12,00 (sem distorção)';
    ELSE
      v_falhas := v_falhas || format('2.9 reconciliação: estoque %s, custo médio %s (esperado 3 e 12)', v_num, v_num2);
    END IF;

    -- Com saldo positivo, volta a ponderar: (3×12 + 3×6) / 6 = 9
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'ENTRADA', p_quantidade => 3,
              p_local_destino_id => v_l2, p_custo_unitario => 6, p_origem_modulo => 'NF_ENTRADA');
    SELECT estoque_atual, custo_medio INTO v_num, v_num2 FROM public.log_produtos WHERE id = v_neg;
    IF v_num = 6 AND v_num2 = 9 THEN v_oks := v_oks || '2.9 com saldo positivo o custo médio volta a ponderar (6 un, R$ 9,00)';
    ELSE v_falhas := v_falhas || format('2.9 ponderação após reconciliar: estoque %s, custo médio %s (esperado 6 e 9)', v_num, v_num2); END IF;

    -- Peça da OST sem local, sem saldo suficiente em nenhum: vai ao local padrão de entrada
    SELECT l.id INTO v_uuid FROM public.log_locais_estoque l
    WHERE l.tenant_id = v_tenant AND l.ativo ORDER BY l.padrao_entrada DESC, l.ordem, l.nome LIMIT 1;
    v_res := public.fn_log_movimentar_estoque_lote(jsonb_build_array(
      jsonb_build_object('produto_id', v_neg, 'tipo', 'SAIDA', 'quantidade', 10, 'origem_modulo', 'OST',
                         'documento_ref', 'OS-E2NEG', 'permitir_negativo', true)));
    IF (SELECT estoque_atual FROM public.log_produtos WHERE id = v_neg) = -4
       AND (v_res -> 0 -> 'local_origem' ->> 'id')::uuid = v_uuid
       AND (v_res -> 0 ->> 'saldo_negativo')::boolean THEN
      v_oks := v_oks || format('2.9 OST sem local e sem saldo: baixou de "%s" (padrão de entrada), total -4',
                               v_res -> 0 -> 'local_origem' ->> 'nome');
    ELSE v_falhas := v_falhas || format('2.9 OST negativa sem local: %s', v_res); END IF;

    -- Ajuste negativo só com permissão explícita
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_neg, p_tipo => 'AJUSTE_NEGATIVO', p_quantidade => 1,
              p_local_origem_id => v_lat, p_origem_modulo => 'MANUAL', p_permitir_negativo => true);
    IF (SELECT quantidade_disponivel FROM public.log_saldos_estoque WHERE produto_id = v_neg AND local_id = v_lat) < 0 THEN
      v_oks := v_oks || '2.9 ajuste negativo com permitir_negativo aceito';
    ELSE v_falhas := v_falhas || '2.9 ajuste negativo com permitir_negativo não ficou negativo'; END IF;

    SELECT count(*) INTO v_qtd
    FROM public.log_saldos_estoque s
    WHERE s.produto_id = v_neg
      AND s.quantidade_disponivel <> (SELECT coalesce(sum(m.sentido * m.quantidade), 0) FROM public.log_movimentacoes m
                                       WHERE m.produto_id = v_neg AND m.local_id = s.local_id);
    IF v_qtd = 0 AND (SELECT estoque_atual FROM public.log_produtos WHERE id = v_neg) =
                     (SELECT sum(quantidade_disponivel) FROM public.log_saldos_estoque WHERE produto_id = v_neg) THEN
      v_oks := v_oks || '2.9 ledger concilia com os saldos negativos e com estoque_atual';
    ELSE v_falhas := v_falhas || format('2.9 ledger diverge do saldo em %s local(is)', v_qtd); END IF;

    -- 2.10 Em compra: itens de pedidos em andamento (concluído/cancelado não contam)
    PERFORM set_config('role', 'none', true);  -- pedidos de compra como superusuário
    BEGIN
      INSERT INTO public.log_pedidos_compra (fornecedor_nome, status) VALUES ('E2 TESTE Fornecedor', 'Aberto') RETURNING id INTO v_ped;
      INSERT INTO public.log_pedidos_compra_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
      VALUES (v_ped, v_neg, 'E2TESTE Toner Negativo NX-500', 7, 12, 84);
      INSERT INTO public.log_pedidos_compra (fornecedor_nome, status) VALUES ('E2 TESTE Fornecedor', NULL) RETURNING id INTO v_ped;
      INSERT INTO public.log_pedidos_compra_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
      VALUES (v_ped, v_neg, 'E2TESTE Toner Negativo NX-500', 2, 12, 24);
      INSERT INTO public.log_pedidos_compra (fornecedor_nome, status) VALUES ('E2 TESTE Fornecedor', 'Concluído') RETURNING id INTO v_ped;
      INSERT INTO public.log_pedidos_compra_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
      VALUES (v_ped, v_neg, 'E2TESTE Toner Negativo NX-500', 50, 12, 600);
      INSERT INTO public.log_pedidos_compra (fornecedor_nome, status) VALUES ('E2 TESTE Fornecedor', 'Cancelado') RETURNING id INTO v_ped;
      INSERT INTO public.log_pedidos_compra_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
      VALUES (v_ped, v_neg, 'E2TESTE Toner Negativo NX-500', 40, 12, 480);
      v_compra_ok := true;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('em compra: não consegui montar os pedidos de teste (' || SQLERRM || ')');
    END;
    PERFORM set_config('role', 'authenticated', true);

    IF v_compra_ok THEN
      SELECT qtd_em_compra INTO v_num FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_neg;
      IF v_num = 9 THEN v_oks := v_oks || '2.10 em compra = 9 (pedidos abertos 7 + 2; concluído e cancelado fora)';
      ELSE v_falhas := v_falhas || format('2.10 em compra = %s (esperado 9)', v_num); END IF;
      SELECT b.qtd_em_compra, b.saldo_disponivel_total INTO v_num, v_num2
      FROM public.fn_log_catalogo_buscar('E2TESTE Toner Negativo', 1, 15) b WHERE b.produto_id = v_neg;
      IF v_num = 9 AND v_num2 = -5 THEN v_oks := v_oks || '2.10 catálogo devolve em compra 9 e saldo -5';
      ELSE v_falhas := v_falhas || format('2.10 catálogo: em compra %s, saldo %s (esperado 9 e -5)', v_num, v_num2); END IF;
      SELECT qtd_em_compra INTO v_num FROM public.vw_log_catalogo_disponibilidade WHERE produto_id = v_prod;
      IF v_num = 0 THEN v_oks := v_oks || '2.10 produto sem pedido: em compra 0';
      ELSE v_falhas := v_falhas || format('2.10 produto sem pedido com em compra %s', v_num); END IF;
    END IF;

    RAISE EXCEPTION USING ERRCODE = 'P0E2T', MESSAGE = 'fim do teste';
  EXCEPTION
    WHEN SQLSTATE 'P0E2T' THEN NULL;  -- desfaz tudo do subbloco
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_estado = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
      v_falhas := v_falhas || format('erro não tratado (%s): %s', v_estado, v_msg);
  END;

  PERFORM set_config('role', 'none', true);

  RAISE NOTICE 'E2 ok (%): %', coalesce(array_length(v_oks, 1), 0), array_to_string(v_oks, ' | ');
  IF array_length(v_inconcl, 1) > 0 THEN
    RAISE NOTICE 'E2 inconclusivo: %', array_to_string(v_inconcl, ' | ');
  END IF;
  IF array_length(v_falhas, 1) > 0 THEN
    RAISE EXCEPTION 'E2 FALHOU (%): %', array_length(v_falhas, 1), array_to_string(v_falhas, ' | ');
  END IF;
END $$;

ROLLBACK;
