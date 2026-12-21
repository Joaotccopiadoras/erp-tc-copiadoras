-- =====================================================================
-- Verificação de 20261222_log_fase1_e0_faxina.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: as funções e views do OSR rodam sobre a OSR-000024 com um
--   admin real, numa transação que termina em ROLLBACK. Resultado em
--   "Messages": tudo começa com "ok".
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura e dados
-- ---------------------------------------------------------------------
WITH o AS (SELECT id, tenant_id FROM public.osr_ordens WHERE numero_osr = 24)
SELECT 'OSR-000024 existe e é a única OSR' AS verificacao,
       (SELECT count(*) FROM o) = 1 AND (SELECT count(*) FROM public.osr_ordens) = 1 AS ok
UNION ALL
SELECT 'OSR-000024 tem itens, todos com ativo',
       count(*) > 0 AND bool_and(a.id IS NOT NULL)
FROM public.osr_itens i LEFT JOIN public.osr_ativos a ON a.id = i.ativo_id
WHERE i.ordem_id IN (SELECT id FROM o)
UNION ALL
SELECT 'todos os itens restantes são da OSR-000024',
       NOT EXISTS (SELECT 1 FROM public.osr_itens WHERE ordem_id NOT IN (SELECT id FROM o))
UNION ALL
SELECT 'todos os ativos restantes passaram pela OSR-000024',
       NOT EXISTS (SELECT 1 FROM public.osr_ativos a
                   WHERE NOT EXISTS (SELECT 1 FROM public.osr_itens i WHERE i.ativo_id = a.id))
UNION ALL
SELECT 'anexos da OSR-000024 íntegros (item da mesma OSR)',
       NOT EXISTS (SELECT 1 FROM public.osr_anexos x
                   LEFT JOIN public.osr_itens i ON i.id = x.item_id
                   WHERE x.ordem_id NOT IN (SELECT id FROM o)
                      OR (x.item_id IS NOT NULL AND i.ordem_id IS DISTINCT FROM x.ordem_id))
UNION ALL
SELECT 'PDFs e apontamentos só da OSR-000024',
       NOT EXISTS (SELECT 1 FROM public.osr_pdf_versoes WHERE ordem_id NOT IN (SELECT id FROM o))
       AND NOT EXISTS (SELECT 1 FROM public.osr_apontamentos_tempo WHERE ordem_id NOT IN (SELECT id FROM o))
UNION ALL
SELECT 'insumos da OSR-000024 com nome guardado e sem produto',
       NOT EXISTS (SELECT 1 FROM public.osr_itens_insumos
                   WHERE produto_id IS NOT NULL OR nullif(btrim(produto_nome), '') IS NULL)
UNION ALL
SELECT 'itens/ativos/requisições sem vínculo com o catálogo',
       NOT EXISTS (SELECT 1 FROM public.osr_itens WHERE produto_final_id IS NOT NULL OR ficha_tecnica_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.osr_ativos WHERE produto_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.osr_bancada_lotes WHERE produto_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.log_requisicoes WHERE produto_id IS NOT NULL)
UNION ALL
SELECT 'requisições restantes ligadas à OSR-000024, com produto em texto',
       NOT EXISTS (SELECT 1 FROM public.log_requisicoes r
                   WHERE nullif(btrim(r.produto_texto), '') IS NULL
                      OR NOT (r.osr_ordem_id IN (SELECT id FROM o)
                              OR r.id IN (SELECT requisicao_id FROM public.osr_ordens WHERE requisicao_id IS NOT NULL)
                              OR r.id IN (SELECT requisicao_id FROM public.osr_bancada_lotes WHERE requisicao_id IS NOT NULL)))
UNION ALL
SELECT 'log_produtos, log_movimentacoes e fichas técnicas vazias',
       NOT EXISTS (SELECT 1 FROM public.log_produtos)
       AND NOT EXISTS (SELECT 1 FROM public.log_movimentacoes)
       AND NOT EXISTS (SELECT 1 FROM public.osr_fichas_tecnicas)
       AND NOT EXISTS (SELECT 1 FROM public.osr_fichas_tecnicas_insumos)
UNION ALL
SELECT 'colunas obsoletas removidas',
       NOT EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public'
           AND (table_name, column_name) IN (
             ('osr_ordens', 'prioridade'),
             ('osr_itens', 'ost_recolhimento_id'), ('osr_itens', 'equipamento_recolhimento_id'),
             ('osr_itens', 'contador_retorno'), ('osr_itens', 'ost_reinstalacao_id'),
             ('osr_itens', 'equipamento_reinstalacao_id'), ('osr_itens', 'contador_saida'),
             ('osr_itens', 'prazo_garantia_dias'), ('osr_itens', 'destino_produto_final'),
             ('osr_parametros', 'garantia_padrao_dias'), ('osr_parametros', 'pct_rendimento_minimo')))
UNION ALL
SELECT 'colunas de nome guardado criadas',
       (SELECT count(*) FROM information_schema.columns
        WHERE table_schema = 'public'
          AND (table_name, column_name) IN (('osr_itens_insumos', 'produto_nome'), ('osr_itens', 'produto_final_nome'))) = 2
UNION ALL
SELECT 'srv_recond_*, vw_osr_passagens_ativo e trigger de campo removidos',
       to_regclass('public.srv_recond_fichas') IS NULL AND to_regclass('public.srv_recond_insumos') IS NULL
       AND to_regclass('public.srv_recond_os') IS NULL AND to_regclass('public.srv_recond_vazios') IS NULL
       AND to_regclass('public.vw_osr_passagens_ativo') IS NULL
       AND to_regprocedure('public.fn_osr_itens_campo_validar()') IS NULL
       AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_osr_itens_campo_validar')
UNION ALL
SELECT 'nenhuma função cita o que foi removido',
       NOT EXISTS (
         SELECT 1 FROM pg_proc p
         WHERE p.pronamespace = 'public'::regnamespace
           AND (p.prosrc ~ '(ost_recolhimento_id|equipamento_recolhimento_id|contador_retorno|ost_reinstalacao_id|equipamento_reinstalacao_id|contador_saida|prazo_garantia_dias|destino_produto_final|garantia_padrao_dias|pct_rendimento_minimo|vw_osr_passagens_ativo|srv_recond_)'
                OR p.prosrc ~ '(\mo\.prioridade\M|v_o\.prioridade|osr_ordens\s*\([^)]*\mprioridade\M)'))
UNION ALL
SELECT 'fn_req_atender grava documento_id NULL',
       prosrc LIKE '%''REQ-'' || upper(left(v_req.id::text, 8)), NULL,%'
FROM pg_proc WHERE oid = 'public.fn_req_atender(uuid)'::regprocedure
UNION ALL
SELECT 'triggers de bloqueio religados',
       count(*) = 4 AND bool_and(tgenabled = 'O')
FROM pg_trigger
WHERE tgname IN ('trg_osr_ordens_bloqueia_finalizada', 'trg_osr_itens_bloqueia_finalizada',
                 'trg_osr_anexos_validar', 'trg_osr_itens_insumos_sync')
UNION ALL
SELECT 'views do OSR: anon sem acesso, authenticated com SELECT em ' || v.nome,
       NOT has_table_privilege('anon', v.nome, 'SELECT') AND has_table_privilege('authenticated', v.nome, 'SELECT')
FROM (VALUES ('public.vw_osr_ordens_busca'), ('public.vw_osr_vinculos_ost')) AS v(nome)
UNION ALL
SELECT 'views do OSR são security_invoker: ' || c.relname,
       coalesce('security_invoker=true' = ANY (c.reloptions), false)
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('vw_osr_ordens_busca', 'vw_osr_vinculos_ost')
UNION ALL
SELECT 'RLS ligado nas tabelas do OSR',
       bool_and(c.relrowsecurity)
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace
  AND c.relname IN ('osr_ordens', 'osr_itens', 'osr_ativos', 'osr_itens_insumos', 'osr_bancada_lotes',
                    'osr_anexos', 'osr_pdf_versoes', 'osr_apontamentos_tempo', 'osr_parametros');

-- Informativo: arquivos das OSRs apagadas aguardando remoção no Storage
SELECT origem, count(*) AS pendentes
FROM public.osr_arquivos_remover
WHERE removido_em IS NULL
GROUP BY origem;

-- ---------------------------------------------------------------------
-- 2. Funções e views do OSR sobre a OSR-000024 (admin real; ROLLBACK)
--    Erro de regra de negócio (P0001/22023) conta como ok: a função
--    rodou e só recusou pelo estado da OSR. Coluna ou tabela inexistente
--    (42703/42P01) é falha da faxina.
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims',
                    json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated',
                                      'sub', coalesce((SELECT u.id::text FROM auth.users u
                                                       WHERE lower(u.email) = lower(coalesce(p.email_auth, p.email))),
                                                      gen_random_uuid()::text))::text, true)
  FROM public.permissoes p WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_ordem    uuid;
    v_status   text;
    v_res      jsonb;
    v_qtd      bigint;
    v_insumos  bigint;
    v_nomes    bigint;
    v_rotulo   text;
    v_passo    text;
  BEGIN
    SELECT id, status INTO v_ordem, v_status FROM public.osr_ordens WHERE numero_osr = 24;
    IF v_ordem IS NULL THEN
      RAISE NOTICE '2.0 FALHOU: OSR-000024 não visível para o admin (RLS/tenant)';
      RETURN;
    END IF;
    RAISE NOTICE '2.0 ok: OSR-000024 visível (status %)', v_status;

    -- 2.1 Vias Operacional e Gerencial
    FOREACH v_rotulo IN ARRAY ARRAY['OPERACIONAL', 'GERENCIAL'] LOOP
      BEGIN
        v_res := public.fn_osr_payload_pdf(v_ordem, v_rotulo);
        SELECT count(*) INTO v_qtd FROM public.osr_itens WHERE ordem_id = v_ordem;
        SELECT count(DISTINCT (coalesce(produto_nome, ''), unidade_medida, item_id)) INTO v_insumos
        FROM public.osr_itens_insumos WHERE ordem_id = v_ordem;
        SELECT coalesce(sum(jsonb_array_length(i -> 'insumos')), 0) INTO v_nomes
        FROM jsonb_array_elements(v_res -> 'itens') i;
        IF v_res -> 'ordem' ? 'prioridade' THEN
          RAISE NOTICE '2.1 FALHOU: via % ainda traz prioridade', v_rotulo;
        ELSIF jsonb_array_length(v_res -> 'itens') <> v_qtd THEN
          RAISE NOTICE '2.1 FALHOU: via % com % itens (esperado %)', v_rotulo, jsonb_array_length(v_res -> 'itens'), v_qtd;
        ELSIF v_nomes <> v_insumos THEN
          RAISE NOTICE '2.1 FALHOU: via % com % insumos agrupados (esperado %)', v_rotulo, v_nomes, v_insumos;
        ELSE
          RAISE NOTICE '2.1 ok: via % com % itens e % insumo(s) pelo nome guardado', v_rotulo, v_qtd, v_nomes;
        END IF;
      EXCEPTION WHEN undefined_column OR undefined_table OR undefined_function THEN
        RAISE NOTICE '2.1 FALHOU: via % quebrou (%: %)', v_rotulo, SQLSTATE, SQLERRM;
      END;
    END LOOP;

    -- 2.2 Comprovante, notificação e indicadores
    FOREACH v_passo IN ARRAY ARRAY['comprovante', 'notificacao', 'indicadores', 'executivo'] LOOP
      BEGIN
        CASE v_passo
          WHEN 'comprovante' THEN v_res := public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
          WHEN 'notificacao' THEN v_res := public.fn_osr_preparar_notificacao(v_ordem);
          WHEN 'indicadores' THEN v_res := public.fn_osr_ind_resumo(NULL, NULL);
          ELSE                    v_res := public.fn_osr_resumo_executivo(NULL, NULL);
        END CASE;
        RAISE NOTICE '2.2 ok: % gerado', v_passo;
      EXCEPTION
        WHEN undefined_column OR undefined_table OR undefined_function THEN
          RAISE NOTICE '2.2 FALHOU: % quebrou (%: %)', v_passo, SQLSTATE, SQLERRM;
        WHEN raise_exception OR invalid_parameter_value THEN
          RAISE NOTICE '2.2 ok: % rodou e recusou pela regra de negócio (%)', v_passo, SQLERRM;
      END;
    END LOOP;

    -- 2.3 Demais listas do OSR
    BEGIN
      SELECT count(*) INTO v_qtd FROM public.vw_osr_ordens_busca WHERE id = v_ordem;
      PERFORM 1 FROM public.vw_osr_vinculos_ost LIMIT 1;
      PERFORM 1 FROM public.vw_osr_custos_ordens WHERE ordem_id = v_ordem;
      PERFORM 1 FROM public.vw_osr_custos_itens LIMIT 1;
      PERFORM 1 FROM public.vw_osr_reincidencia LIMIT 1;
      PERFORM 1 FROM public.vw_osr_bancada_lotes LIMIT 1;
      PERFORM 1 FROM public.vw_osr_requisicoes_insumo LIMIT 1;
      PERFORM 1 FROM public.vw_osr_fichas_busca LIMIT 1;
      PERFORM public.fn_osr_parametros();
      IF v_qtd = 1 THEN
        RAISE NOTICE '2.3 ok: views do OSR e fn_osr_parametros respondem; OSR-000024 na busca';
      ELSE
        RAISE NOTICE '2.3 FALHOU: OSR-000024 fora de vw_osr_ordens_busca';
      END IF;
    EXCEPTION WHEN undefined_column OR undefined_table OR undefined_function THEN
      RAISE NOTICE '2.3 FALHOU: %: %', SQLSTATE, SQLERRM;
    END;

    -- 2.4 OSR finalizada continua bloqueada (trigger religado)
    IF v_status IN ('Concluída', 'Cancelada') THEN
      BEGIN
        UPDATE public.osr_itens SET laudo = coalesce(laudo, '') || ' (teste E0)' WHERE ordem_id = v_ordem;
        GET DIAGNOSTICS v_qtd = ROW_COUNT;
        IF v_qtd = 0 THEN
          RAISE NOTICE '2.4 inconclusivo: o RLS não deixou o admin editar os itens';
        ELSE
          RAISE NOTICE '2.4 FALHOU: item de OSR % aceitou edição', lower(v_status);
        END IF;
      EXCEPTION WHEN raise_exception THEN
        RAISE NOTICE '2.4 ok: OSR % continua bloqueada para edição', lower(v_status);
      END;
    ELSE
      RAISE NOTICE '2.4 ok: OSR-000024 está % (bloqueio só vale para finalizada)', v_status;
    END IF;
  END $$;
ROLLBACK;
