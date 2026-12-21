-- =====================================================================
-- Verificação de 20261222_log_fase1_e1_schema_locais.sql
--   Seção 1: só leitura (cada linha deve sair ok = true).
--   Seção 2: simulação com usuários reais do tenant (admin e não admin) e
--            um tenant fictício. Tudo dentro de BEGIN ... ROLLBACK e, por
--            garantia, num subbloco desfeito no fim: nada fica gravado.
--            Resultado em NOTICE; se algo falhar, o bloco termina em erro
--            com a lista das falhas.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
-- 1.1 Tabelas existem, com RLS ligado e sem nenhum privilégio para anon
WITH t(tabela) AS (VALUES
  ('log_produtos'), ('log_movimentacoes'), ('log_requisicoes'), ('log_locais_estoque'),
  ('log_categorias'), ('log_familias'), ('log_perfis'), ('log_marcas'),
  ('log_produtos_codigos_alt'), ('log_modelos_equipamento'), ('log_produto_compatibilidade'),
  ('log_produtos_maquinas'), ('log_produtos_fiscal'), ('log_produtos_avaliacoes'),
  ('log_produtos_identificacao'), ('log_saldos_estoque'), ('log_produto_saldos'))
SELECT t.tabela,
       to_regclass('public.' || t.tabela) IS NOT NULL                                     AS existe,
       coalesce(c.relrowsecurity, false)                                                  AS rls,
       NOT coalesce(has_table_privilege('anon', 'public.' || t.tabela, 'SELECT,INSERT,UPDATE,DELETE'), false) AS anon_bloqueado,
       (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = t.tabela
          AND (p.qual = 'true' AND 'public' = ANY (p.roles)))                              AS politicas_abertas,
       (to_regclass('public.' || t.tabela) IS NOT NULL AND coalesce(c.relrowsecurity, false)
        AND NOT coalesce(has_table_privilege('anon', 'public.' || t.tabela, 'SELECT,INSERT,UPDATE,DELETE'), false)
        AND NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = t.tabela
                        AND 'public' = ANY (p.roles)))                                     AS ok
FROM t
LEFT JOIN pg_class c ON c.oid = to_regclass('public.' || t.tabela)
ORDER BY ok, t.tabela;

-- 1.2 tenant_id obrigatório (log_produto_saldos é legada, sem tenant)
SELECT table_name AS tabela, is_nullable, column_default,
       (is_nullable = 'NO' AND column_default LIKE '%fn_tenant_atual%') AS ok
FROM information_schema.columns
WHERE table_schema = 'public' AND column_name = 'tenant_id'
  AND table_name IN ('log_produtos', 'log_movimentacoes', 'log_requisicoes', 'log_locais_estoque',
                     'log_categorias', 'log_familias', 'log_perfis', 'log_marcas',
                     'log_produtos_codigos_alt', 'log_modelos_equipamento', 'log_produto_compatibilidade',
                     'log_produtos_maquinas', 'log_produtos_fiscal', 'log_produtos_avaliacoes',
                     'log_produtos_identificacao', 'log_saldos_estoque')
ORDER BY ok, tabela;

-- 1.3 Tipos e colunas do saneamento
SELECT 'quantidades numeric(12,3)' AS verificacao,
       (SELECT count(*) FROM information_schema.columns
        WHERE table_schema = 'public' AND data_type = 'numeric' AND numeric_precision = 12 AND numeric_scale = 3
          AND (table_name, column_name) IN (('log_requisicoes', 'quantidade'), ('log_movimentacoes', 'quantidade'),
                                            ('log_produtos', 'estoque_atual'), ('log_produtos', 'estoque_minimo'),
                                            ('log_produtos', 'ponto_pedido'))) = 5 AS ok
UNION ALL
SELECT 'data_atendimento timestamptz',
       (SELECT data_type FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'log_requisicoes' AND column_name = 'data_atendimento')
       = 'timestamp with time zone'
UNION ALL
SELECT 'saem urgencia e valor_unitario',
       NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
                   AND (table_name, column_name) IN (('log_requisicoes', 'urgencia'), ('log_movimentacoes', 'valor_unitario')))
UNION ALL
SELECT 'documento_ref de log_movimentacoes continua',
       EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
               AND table_name = 'log_movimentacoes' AND column_name = 'documento_ref')
UNION ALL
SELECT 'categoria legada opcional',
       (SELECT is_nullable FROM information_schema.columns WHERE table_schema = 'public'
        AND table_name = 'log_produtos' AND column_name = 'categoria') = 'YES'
UNION ALL
SELECT 'saem log_locais e log_saldos', to_regclass('public.log_locais') IS NULL AND to_regclass('public.log_saldos') IS NULL
UNION ALL
SELECT 'colunas novas de log_produtos',
       (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'log_produtos'
          AND column_name IN ('sku', 'part_number', 'ean_gtin', 'nome', 'categoria_id', 'familia_id', 'perfil_id',
                              'marca_fabricante_id', 'condicao', 'tipo_item', 'unidade_medida', 'rendimento_qtd',
                              'rendimento_unidade', 'custo_medio', 'ultimo_custo', 'custo_base', 'preco_venda',
                              'estoque_minimo', 'ponto_pedido', 'imagem_url', 'imagem_path', 'imagem_thumb_path',
                              'publicar_marketplace', 'ativo')) = 24
UNION ALL
SELECT 'FKs de local apontam para log_locais_estoque',
       NOT EXISTS (
         SELECT 1 FROM pg_constraint c
         JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.contype = 'f' AND c.conrelid = 'public.log_movimentacoes'::regclass
           AND a.attname IN ('local_id', 'origem_id', 'destino_id')
           AND c.confrelid <> 'public.log_locais_estoque'::regclass)
       AND (SELECT count(*) FROM pg_constraint c
            JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
            WHERE c.contype = 'f' AND c.conrelid = 'public.log_movimentacoes'::regclass
              AND a.attname IN ('local_id', 'origem_id', 'destino_id')) = 3
UNION ALL
SELECT 'views da OSR recriadas (anon sem acesso)',
       to_regclass('public.vw_osr_requisicoes_insumo') IS NOT NULL AND to_regclass('public.vw_osr_fichas_busca') IS NOT NULL
       AND NOT has_table_privilege('anon', 'public.vw_osr_requisicoes_insumo', 'SELECT')
       AND NOT has_table_privilege('anon', 'public.vw_osr_fichas_busca', 'SELECT')
       AND has_table_privilege('authenticated', 'public.vw_osr_requisicoes_insumo', 'SELECT')
UNION ALL
SELECT 'authenticated não escreve em log_saldos_estoque',
       has_table_privilege('authenticated', 'public.log_saldos_estoque', 'SELECT')
       AND NOT has_table_privilege('authenticated', 'public.log_saldos_estoque', 'INSERT,UPDATE,DELETE')
UNION ALL
SELECT 'triggers de locais (regras, auditoria, trava de exclusão)',
       (SELECT count(*) FROM pg_trigger WHERE tgrelid = 'public.log_locais_estoque'::regclass AND NOT tgisinternal
          AND tgname IN ('trg_log_locais_regras', 'trg_log_locais_auditoria', 'trg_log_locais_bloquear_exclusao')
          AND tgenabled = 'O') = 3
UNION ALL
SELECT 'fn_log_locais_mover sem anon',
       NOT has_function_privilege('anon', 'public.fn_log_locais_mover(uuid, text)', 'EXECUTE')
       AND has_function_privilege('authenticated', 'public.fn_log_locais_mover(uuid, text)', 'EXECUTE')
ORDER BY ok;

-- 1.4 Seed dos 4 locais em cada empresa e padrões únicos
SELECT e.nome_fantasia AS empresa,
       count(*) FILTER (WHERE lower(l.nome) IN ('showroom', lower('Área Técnica'), lower('TC Serviços'), lower('2º Andar'))) AS seeds,
       bool_or(lower(l.nome) = 'showroom' AND l.permite_venda)             AS showroom_venda,
       bool_or(lower(l.nome) = lower('Área Técnica') AND l.padrao_osr)     AS area_tecnica_osr,
       bool_or(lower(l.nome) = lower('2º Andar') AND l.padrao_entrada)     AS segundo_andar_entrada,
       count(*) FILTER (WHERE l.padrao_entrada)                            AS padroes_entrada,
       count(*) FILTER (WHERE l.padrao_osr)                                AS padroes_osr,
       (count(*) FILTER (WHERE lower(l.nome) IN ('showroom', lower('Área Técnica'), lower('TC Serviços'), lower('2º Andar'))) = 4
        AND bool_or(lower(l.nome) = 'showroom' AND l.permite_venda)
        AND count(*) FILTER (WHERE l.padrao_entrada) = 1
        AND count(*) FILTER (WHERE l.padrao_osr) = 1)                      AS ok
FROM public.empresas_saas e
LEFT JOIN public.log_locais_estoque l ON l.tenant_id = e.id
GROUP BY e.id, e.nome_fantasia
ORDER BY ok, empresa;

-- 1.5 pg_trgm e índices GIN trigram
SELECT 'pg_trgm instalada' AS verificacao, EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm') AS ok
UNION ALL
SELECT 'índice ' || i.indice,
       EXISTS (SELECT 1 FROM pg_indexes x WHERE x.schemaname = 'public' AND x.indexname = i.indice
               AND x.indexdef ILIKE '%USING gin%gin_trgm_ops%')
FROM (VALUES ('log_produtos_nome_trgm'), ('log_produtos_sku_trgm'), ('log_produtos_part_number_trgm'),
             ('log_produtos_codigos_alt_trgm'), ('log_modelos_equipamento_nome_trgm'),
             ('log_produtos_identificacao_nota_trgm')) AS i(indice)
ORDER BY ok;

-- ---------------------------------------------------------------------
-- 2. Simulação (ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;

DO $$
DECLARE
  v_tenant       uuid;
  v_admin_email  text;
  v_admin_uid    text;
  v_comum_email  text;
  v_comum_uid    text;
  v_trgm         text;
  v_oks          text[] := ARRAY[]::text[];
  v_falhas       text[] := ARRAY[]::text[];
  v_inconcl      text[] := ARRAY[]::text[];
  v_prod         uuid;
  v_prod_b       uuid;
  v_tenant_b     uuid;
  v_local        uuid;
  v_local2       uuid;
  v_local_livre  uuid;
  v_req          uuid;
  v_qtd          bigint;
  v_num          numeric;
  v_ord_a        integer;
  v_ord_b        integer;
  v_res          jsonb;
  v_estado       text;
  v_msg          text;
BEGIN
  -- Usuários reais do tenant
  SELECT p.tenant_id, coalesce(p.email_auth, p.email) INTO v_tenant, v_admin_email
  FROM public.permissoes p WHERE coalesce(p.is_admin, false) AND p.tenant_id IS NOT NULL LIMIT 1;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sem administrador com tenant em permissoes: não dá para simular.';
  END IF;
  SELECT coalesce(p.email_auth, p.email) INTO v_comum_email
  FROM public.permissoes p WHERE NOT coalesce(p.is_admin, false) AND p.tenant_id = v_tenant LIMIT 1;
  SELECT u.id::text INTO v_admin_uid FROM auth.users u WHERE lower(u.email) = lower(v_admin_email);
  SELECT u.id::text INTO v_comum_uid FROM auth.users u WHERE lower(u.email) = lower(v_comum_email);
  v_admin_uid := coalesce(v_admin_uid, gen_random_uuid()::text);
  v_comum_uid := coalesce(v_comum_uid, gen_random_uuid()::text);

  SELECT n.nspname INTO v_trgm FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace WHERE e.extname = 'pg_trgm';

  BEGIN  -- subbloco: tudo aqui é desfeito no fim (exceção sentinela)

    -- Dados de apoio como superusuário: tenant fictício B com um produto
    BEGIN
      INSERT INTO public.empresas_saas (nome_fantasia) VALUES ('E1 TESTE TENANT B') RETURNING id INTO v_tenant_b;
      INSERT INTO public.log_produtos (tenant_id, nome, sku) VALUES (v_tenant_b, 'E1 TESTE Produto do tenant B', 'E1-TESTE-B')
        RETURNING id INTO v_prod_b;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('isolamento: não consegui criar o tenant fictício (' || SQLERRM || ')');
    END;

    -- ===================== ADMIN =====================
    PERFORM set_config('request.jwt.claims',
      json_build_object('email', v_admin_email, 'role', 'authenticated', 'sub', v_admin_uid)::text, true);
    PERFORM set_config('role', 'authenticated', true);

    -- 2.1 Locais visíveis (seed) e isolamento
    SELECT count(*) INTO v_qtd FROM public.log_locais_estoque;
    IF v_qtd >= 4 THEN v_oks := v_oks || format('2.1 admin vê %s locais', v_qtd);
    ELSE v_falhas := v_falhas || format('2.1 admin vê só %s locais', v_qtd); END IF;

    IF v_prod_b IS NOT NULL THEN
      SELECT count(*) INTO v_qtd FROM public.log_produtos WHERE id = v_prod_b;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.1 produto de outro tenant invisível';
      ELSE v_falhas := v_falhas || '2.1 produto de outro tenant VISÍVEL'; END IF;
    END IF;

    -- 2.2 Produto do catálogo (tenant por padrão) e constraints
    INSERT INTO public.log_produtos (nome, sku, part_number, tipo_item, condicao, unidade_medida, estoque_atual, custo_base)
    VALUES ('E1 TESTE Toner Katun TK-1175 preto', 'E1-TESTE-001', 'TK1175', 'SUPRIMENTO', 'COMPATIVEL_NOVO', 'g', 10, 2)
    RETURNING id INTO v_prod;
    IF (SELECT tenant_id FROM public.log_produtos WHERE id = v_prod) = v_tenant THEN
      v_oks := v_oks || '2.2 tenant_id preenchido pelo padrão';
    ELSE v_falhas := v_falhas || '2.2 tenant_id do produto errado'; END IF;

    BEGIN
      INSERT INTO public.log_produtos (nome, condicao) VALUES ('E1 TESTE condição inválida', 'NOVO');
      v_falhas := v_falhas || '2.2 condição inválida ACEITA';
    EXCEPTION WHEN check_violation THEN v_oks := v_oks || '2.2 condição inválida recusada';
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.2 condição: erro inesperado ' || SQLSTATE);
    END;

    BEGIN
      INSERT INTO public.log_produtos_avaliacoes (produto_id, nota) VALUES (v_prod, 6);
      v_falhas := v_falhas || '2.2 nota 6 ACEITA';
    EXCEPTION WHEN check_violation THEN v_oks := v_oks || '2.2 nota fora de 1..5 recusada';
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.2 nota: erro inesperado ' || SQLSTATE);
    END;

    BEGIN
      INSERT INTO public.log_produtos_avaliacoes (produto_id, nota, aspecto, comentario, recomendado)
      VALUES (v_prod, 4, 'Rendimento', 'Rendeu 95% do original.', true);
      v_oks := v_oks || '2.2 avaliação nota 4 aceita';
    EXCEPTION WHEN OTHERS THEN v_falhas := v_falhas || ('2.2 avaliação válida recusada: ' || SQLERRM);
    END;

    -- Referência a produto de outro tenant
    IF v_prod_b IS NOT NULL THEN
      BEGIN
        INSERT INTO public.log_produtos_codigos_alt (produto_id, codigo) VALUES (v_prod_b, 'E1-INVASAO');
        v_falhas := v_falhas || '2.2 código alternativo em produto de outro tenant ACEITO';
      EXCEPTION WHEN insufficient_privilege THEN v_oks := v_oks || '2.2 referência a outro tenant recusada';
        WHEN OTHERS THEN v_falhas := v_falhas || ('2.2 outro tenant: erro inesperado ' || SQLSTATE);
      END;
    END IF;

    -- 2.3 Busca trigram (código alternativo, modelo e nota de identificação)
    INSERT INTO public.log_marcas (nome, marca_equipamento) VALUES ('E1 TESTE Kyocera', true);
    INSERT INTO public.log_produtos_codigos_alt (produto_id, codigo, tipo) VALUES (v_prod, 'TK-1175-KATUN', 'CODIGO_FORNECEDOR');
    INSERT INTO public.log_modelos_equipamento (marca_id, nome)
      SELECT id, 'E1 TESTE Ecosys M2040dn' FROM public.log_marcas WHERE nome = 'E1 TESTE Kyocera';
    INSERT INTO public.log_produto_compatibilidade (produto_id, modelo_id)
      SELECT v_prod, id FROM public.log_modelos_equipamento WHERE nome = 'E1 TESTE Ecosys M2040dn';
    INSERT INTO public.log_produtos_identificacao (produto_id, nota)
      VALUES (v_prod, 'E1 TESTE chip com etiqueta azul; engrenagem 59 dentes');

    EXECUTE format('SELECT count(*) FROM public.log_produtos WHERE %I.similarity(nome, $1) > 0.3', v_trgm)
      INTO v_qtd USING 'E1 TESTE toner katun tk1175';
    IF v_qtd >= 1 THEN v_oks := v_oks || '2.3 similarity encontra o produto com grafia diferente';
    ELSE v_falhas := v_falhas || '2.3 similarity não encontrou o produto'; END IF;

    -- word similarity (<%): trecho curto dentro de uma nota longa
    EXECUTE format('SELECT count(*) FROM public.log_produtos_identificacao WHERE $1 OPERATOR(%I.<%%) nota', v_trgm)
      INTO v_qtd USING 'engrenagen 59 dentes';
    IF v_qtd >= 1 THEN v_oks := v_oks || '2.3 operador <% acha a nota de identificação mesmo com erro de digitação';
    ELSE v_falhas := v_falhas || '2.3 operador <% não encontrou a nota'; END IF;

    SELECT count(*) INTO v_qtd FROM public.log_produtos_codigos_alt WHERE codigo ILIKE '%1175-kat%';
    SELECT v_qtd + count(*) INTO v_qtd FROM public.log_modelos_equipamento WHERE nome ILIKE '%m2040%';
    IF v_qtd >= 2 THEN v_oks := v_oks || '2.3 ILIKE em código alternativo e modelo';
    ELSE v_falhas := v_falhas || '2.3 ILIKE não encontrou código/modelo'; END IF;

    -- 2.4 fn_req_atender com quantidade decimal (insumo em g)
    INSERT INTO public.log_requisicoes (setor_solicitante, produto_id, produto_texto, quantidade, status, prioridade, colaborador_nome)
    VALUES ('Teste', v_prod, 'E1 TESTE Toner', 2.5, 'Pendente', 'Normal', 'E1 TESTE')
    RETURNING id INTO v_req;
    BEGIN
      v_res := public.fn_req_atender(v_req);
      SELECT estoque_atual INTO v_num FROM public.log_produtos WHERE id = v_prod;
      SELECT count(*) INTO v_qtd FROM public.log_movimentacoes
      WHERE produto_id = v_prod AND quantidade = 2.5 AND tenant_id = v_tenant AND documento_id IS NULL;
      IF v_num = 7.5 AND v_qtd = 1 THEN v_oks := v_oks || '2.4 fn_req_atender baixou 2,5 g (saldo 7,5) e gravou a movimentação no tenant';
      ELSE v_falhas := v_falhas || format('2.4 fn_req_atender: saldo %s, movimentações %s', v_num, v_qtd); END IF;
    EXCEPTION WHEN OTHERS THEN v_falhas := v_falhas || ('2.4 fn_req_atender falhou: ' || SQLERRM);
    END;

    UPDATE public.log_produtos SET unidade_medida = 'un' WHERE id = v_prod;
    INSERT INTO public.log_requisicoes (setor_solicitante, produto_id, produto_texto, quantidade, status, prioridade, colaborador_nome)
    VALUES ('Teste', v_prod, 'E1 TESTE Toner', 1.5, 'Pendente', 'Normal', 'E1 TESTE')
    RETURNING id INTO v_req;
    BEGIN
      v_res := public.fn_req_atender(v_req);
      v_falhas := v_falhas || '2.4 fração ACEITA em produto "un"';
    EXCEPTION WHEN raise_exception THEN v_oks := v_oks || '2.4 fração recusada em produto "un"';
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.4 fração "un": erro inesperado ' || SQLSTATE);
    END;

    -- 2.5 Locais: criar, padrão único, trava de exclusão, inativação, mover
    INSERT INTO public.log_locais_estoque (nome, codigo) VALUES ('E1 TESTE Local A', 'E1_TESTE_A') RETURNING id INTO v_local;
    INSERT INTO public.log_locais_estoque (nome) VALUES ('E1 TESTE Local livre') RETURNING id INTO v_local_livre;
    v_oks := v_oks || '2.5 admin cria local';

    UPDATE public.log_locais_estoque SET padrao_entrada = true WHERE id = v_local;
    SELECT count(*) INTO v_qtd FROM public.log_locais_estoque WHERE padrao_entrada;
    IF v_qtd = 1 AND (SELECT padrao_entrada FROM public.log_locais_estoque WHERE id = v_local) THEN
      v_oks := v_oks || '2.5 novo padrão de entrada desmarca o anterior';
    ELSE v_falhas := v_falhas || format('2.5 %s padrões de entrada', v_qtd); END IF;

    BEGIN
      UPDATE public.log_locais_estoque SET ativo = false WHERE id = v_local;
      v_falhas := v_falhas || '2.5 local padrão INATIVADO';
    EXCEPTION WHEN raise_exception THEN v_oks := v_oks || '2.5 local padrão não pode ser inativado';
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 inativar padrão: erro inesperado ' || SQLSTATE);
    END;

    -- outro local volta a ser o padrão (para o teste de saldo abaixo)
    UPDATE public.log_locais_estoque SET padrao_entrada = true WHERE id = v_local_livre;

    -- Saldo: só o motor escreve (authenticated não tem INSERT)
    BEGIN
      INSERT INTO public.log_saldos_estoque (produto_id, local_id, quantidade_disponivel) VALUES (v_prod, v_local, 5);
      v_falhas := v_falhas || '2.5 authenticated GRAVOU saldo direto';
    EXCEPTION WHEN insufficient_privilege THEN v_oks := v_oks || '2.5 authenticated não grava saldo direto';
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 saldo direto: erro inesperado ' || SQLSTATE);
    END;

    PERFORM set_config('role', 'none', true);
    INSERT INTO public.log_saldos_estoque (tenant_id, produto_id, local_id, quantidade_disponivel) VALUES (v_tenant, v_prod, v_local, 5);
    PERFORM set_config('role', 'authenticated', true);

    BEGIN
      DELETE FROM public.log_locais_estoque WHERE id = v_local;
      v_falhas := v_falhas || '2.5 local COM SALDO excluído';
    EXCEPTION WHEN raise_exception THEN
      GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
      IF v_msg ILIKE '%saldo%' THEN v_oks := v_oks || '2.5 local com saldo não pode ser excluído';
      ELSE v_falhas := v_falhas || ('2.5 trava de saldo com mensagem inesperada: ' || v_msg); END IF;
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 excluir com saldo: erro inesperado ' || SQLSTATE);
    END;

    -- Saldo zerado, mas com movimentação no local
    PERFORM set_config('role', 'none', true);
    UPDATE public.log_saldos_estoque SET quantidade_disponivel = 0 WHERE local_id = v_local;
    PERFORM set_config('role', 'authenticated', true);
    INSERT INTO public.log_movimentacoes (produto_id, tipo, quantidade, local_id, documento)
    VALUES (v_prod, 'Entrada', 1, v_local, 'E1 TESTE');

    BEGIN
      DELETE FROM public.log_locais_estoque WHERE id = v_local;
      v_falhas := v_falhas || '2.5 local COM MOVIMENTAÇÃO excluído';
    EXCEPTION WHEN raise_exception THEN
      GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
      IF v_msg ILIKE '%movimenta%' THEN v_oks := v_oks || '2.5 local com movimentação não pode ser excluído';
      ELSE v_falhas := v_falhas || ('2.5 trava de movimentação com mensagem inesperada: ' || v_msg); END IF;
      WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 excluir com movimentação: erro inesperado ' || SQLSTATE);
    END;

    BEGIN
      UPDATE public.log_locais_estoque SET ativo = false WHERE id = v_local;
      IF NOT (SELECT ativo FROM public.log_locais_estoque WHERE id = v_local) THEN
        v_oks := v_oks || '2.5 local com histórico pode ser inativado';
      ELSE v_falhas := v_falhas || '2.5 inativação não gravou'; END IF;
    EXCEPTION WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 inativar com histórico: ' || SQLERRM);
    END;

    -- Mover: o último local sobe uma posição
    INSERT INTO public.log_locais_estoque (nome) VALUES ('E1 TESTE Local B') RETURNING id INTO v_local2;
    PERFORM public.fn_log_locais_mover(v_local2, 'CIMA');
    SELECT ordem INTO v_ord_a FROM public.log_locais_estoque WHERE id = v_local2;
    SELECT max(ordem) INTO v_ord_b FROM public.log_locais_estoque WHERE id <> v_local2;
    IF v_ord_a < v_ord_b THEN v_oks := v_oks || '2.5 fn_log_locais_mover sobe o local';
    ELSE v_falhas := v_falhas || format('2.5 mover: ordem %s (maior das outras %s)', v_ord_a, v_ord_b); END IF;

    -- Local sem nada vinculado pode ser excluído
    BEGIN
      DELETE FROM public.log_locais_estoque WHERE id = v_local2;
      GET DIAGNOSTICS v_qtd = ROW_COUNT;
      IF v_qtd = 1 THEN v_oks := v_oks || '2.5 local sem vínculos pode ser excluído';
      ELSE v_falhas := v_falhas || '2.5 local sem vínculos não foi excluído'; END IF;
    EXCEPTION WHEN OTHERS THEN v_falhas := v_falhas || ('2.5 excluir sem vínculos: ' || SQLERRM);
    END;

    -- ===================== NÃO ADMIN =====================
    IF v_comum_email IS NULL THEN
      v_inconcl := v_inconcl || '2.6 não há usuário não admin no tenant para simular';
    ELSE
      PERFORM set_config('request.jwt.claims',
        json_build_object('email', v_comum_email, 'role', 'authenticated', 'sub', v_comum_uid)::text, true);

      SELECT count(*) INTO v_qtd FROM public.log_locais_estoque;
      IF v_qtd >= 4 THEN v_oks := v_oks || '2.6 não admin lê os locais';
      ELSE v_falhas := v_falhas || '2.6 não admin não lê os locais'; END IF;

      BEGIN
        INSERT INTO public.log_locais_estoque (nome) VALUES ('E1 TESTE Local de não admin');
        v_falhas := v_falhas || '2.6 não admin CRIOU local';
      EXCEPTION WHEN insufficient_privilege THEN v_oks := v_oks || '2.6 não admin não cria local';
        WHEN OTHERS THEN v_falhas := v_falhas || ('2.6 criar local: erro inesperado ' || SQLSTATE);
      END;

      UPDATE public.log_locais_estoque SET nome = 'E1 TESTE invadido' WHERE id = v_local;
      GET DIAGNOSTICS v_qtd = ROW_COUNT;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.6 não admin não edita local';
      ELSE v_falhas := v_falhas || '2.6 não admin EDITOU local'; END IF;

      BEGIN
        PERFORM public.fn_log_locais_mover(v_local, 'BAIXO');
        v_falhas := v_falhas || '2.6 não admin REORDENOU';
      EXCEPTION WHEN insufficient_privilege THEN v_oks := v_oks || '2.6 não admin não reordena';
        WHEN OTHERS THEN v_falhas := v_falhas || ('2.6 reordenar: erro inesperado ' || SQLSTATE);
      END;

      BEGIN
        INSERT INTO public.log_produtos_identificacao (produto_id, nota) VALUES (v_prod, 'E1 TESTE nota do técnico');
        v_oks := v_oks || '2.6 não admin registra nota de identificação';
      EXCEPTION WHEN OTHERS THEN v_falhas := v_falhas || ('2.6 nota de identificação: ' || SQLERRM);
      END;

      DELETE FROM public.log_produtos_avaliacoes WHERE produto_id = v_prod;
      GET DIAGNOSTICS v_qtd = ROW_COUNT;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.6 não admin não apaga avaliação de outro autor';
      ELSE v_falhas := v_falhas || '2.6 não admin APAGOU avaliação alheia'; END IF;

      DELETE FROM public.log_produtos WHERE id = v_prod;
      GET DIAGNOSTICS v_qtd = ROW_COUNT;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.6 não admin não exclui produto';
      ELSE v_falhas := v_falhas || '2.6 não admin EXCLUIU produto'; END IF;
    END IF;

    RAISE EXCEPTION USING ERRCODE = 'P0E1T', MESSAGE = 'fim do teste';
  EXCEPTION
    WHEN SQLSTATE 'P0E1T' THEN NULL;  -- desfaz tudo do subbloco
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_estado = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
      v_falhas := v_falhas || format('erro não tratado (%s): %s', v_estado, v_msg);
  END;

  PERFORM set_config('role', 'none', true);

  RAISE NOTICE 'E1 ok (%): %', coalesce(array_length(v_oks, 1), 0), array_to_string(v_oks, ' | ');
  IF array_length(v_inconcl, 1) > 0 THEN
    RAISE NOTICE 'E1 inconclusivo: %', array_to_string(v_inconcl, ' | ');
  END IF;
  IF array_length(v_falhas, 1) > 0 THEN
    RAISE EXCEPTION 'E1 FALHOU (%): %', array_length(v_falhas, 1), array_to_string(v_falhas, ' | ');
  END IF;
END $$;

ROLLBACK;
