-- =====================================================================
-- Verificação de 20261221_osr_fase4_e5_indicadores.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: usuário sem permissão de custos (recusa 42501).
-- Seção 3: simulação com um admin real, numa transação que termina em
--   ROLLBACK (nada é gravado). Resultado em "Messages": tudo começa com
--   "ok". O ROLLBACK não devolve os números usados (numero_osr avança).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'funções de indicadores são SECURITY INVOKER' AS verificacao, count(*) = 8 AS ok
FROM pg_proc
WHERE pronamespace = 'public'::regnamespace AND NOT prosecdef
  AND proname IN ('fn_osr_ind_periodo', 'fn_osr_ind_itens', 'fn_osr_ind_resumo', 'fn_osr_ind_make_or_buy',
                  'fn_osr_ind_defeitos', 'fn_osr_ind_reincidencias', 'fn_osr_ind_tecnicos', 'fn_osr_resumo_executivo')
UNION ALL
SELECT 'fn_osr_ind_periodo exige fn_osr_pode_ver_custos', prosrc LIKE '%fn_osr_pode_ver_custos()%' AND prosrc LIKE '%America/Belem%'
FROM pg_proc WHERE oid = 'public.fn_osr_ind_periodo(date, date)'::regprocedure
UNION ALL
SELECT 'fn_osr_ind_itens filtra por fn_osr_pode_ver_custos', prosrc LIKE '%fn_osr_pode_ver_custos()%'
FROM pg_proc WHERE oid = 'public.fn_osr_ind_itens(timestamptz, timestamptz)'::regprocedure
UNION ALL
SELECT 'reincidência não usa garantia nem contadores',
       prosrc NOT LIKE '%prazo_garantia%' AND prosrc NOT LIKE '%contador_%'
FROM pg_proc WHERE oid = 'public.fn_osr_ind_reincidencias(date, date, text, integer, integer)'::regprocedure
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura, NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_ind_periodo(date, date)'),
             ('public.fn_osr_ind_itens(timestamptz, timestamptz)'),
             ('public.fn_osr_ind_resumo(date, date)'),
             ('public.fn_osr_ind_make_or_buy(date, date, text, integer, integer)'),
             ('public.fn_osr_ind_defeitos(date, date, text, integer, integer)'),
             ('public.fn_osr_ind_reincidencias(date, date, text, integer, integer)'),
             ('public.fn_osr_ind_tecnicos(date, date, text, integer, integer)'),
             ('public.fn_osr_resumo_executivo(date, date)')) AS f(assinatura)
UNION ALL
SELECT 'authenticated com EXECUTE em fn_osr_ind_resumo',
       has_function_privilege('authenticated', 'public.fn_osr_ind_resumo(date, date)', 'EXECUTE');

-- ---------------------------------------------------------------------
-- 2. Usuário sem permissão de custos: recusa (e a base volta vazia)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims',
                    json_build_object('email', 'sem.permissao@teste.invalid', 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_qtd integer;
  BEGIN
    BEGIN
      PERFORM public.fn_osr_ind_resumo(NULL, NULL);
      RAISE NOTICE '2.1 FALHOU: resumo liberado sem permissão';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '2.1 ok: %', SQLERRM;
    END;
    BEGIN
      PERFORM public.fn_osr_resumo_executivo(NULL, NULL);
      RAISE NOTICE '2.2 FALHOU: resumo executivo liberado sem permissão';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '2.2 ok: resumo executivo recusado';
    END;
    SELECT count(*) INTO v_qtd FROM public.fn_osr_ind_itens(now() - interval '10 years', now() + interval '1 day');
    IF v_qtd = 0 THEN
      RAISE NOTICE '2.3 ok: base de itens vazia sem permissão';
    ELSE
      RAISE NOTICE '2.3 FALHOU: % itens visíveis sem permissão', v_qtd;
    END IF;
  END $$;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 3. Simulação (admin real; tudo desfeito no ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_tenant  uuid := public.fn_tenant_atual();
    v_hoje    date := (now() AT TIME ZONE 'America/Belem')::date;
    v_antes   jsonb;
    v_depois  jsonb;
    v_def_a   bigint;
    v_def_d   bigint;
    v_exec    jsonb;
    v_osr     jsonb;
    v_ordem   uuid;
    v_itens   uuid[];
    v_total   bigint;
    v_linhas  integer;
  BEGIN
    -- 3.1 Período inválido e acima de 2 anos
    BEGIN
      PERFORM public.fn_osr_ind_resumo(v_hoje, v_hoje - 1);
      RAISE NOTICE '3.1 FALHOU: aceitou início depois do fim';
    EXCEPTION WHEN invalid_parameter_value THEN
      BEGIN
        PERFORM public.fn_osr_ind_resumo(v_hoje - 800, v_hoje);
        RAISE NOTICE '3.1 FALHOU: aceitou período acima de 2 anos';
      EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE '3.1 ok: períodos inválidos recusados';
      END;
    END;

    -- 3.2 Padrão = mês atual (America/Belem)
    v_antes := public.fn_osr_ind_resumo(NULL, NULL);
    IF (v_antes -> 'periodo' ->> 'inicio')::date = date_trunc('month', v_hoje)::date
       AND (v_antes -> 'periodo' ->> 'fim')::date = v_hoje THEN
      RAISE NOTICE '3.2 ok: período padrão % a %', v_antes -> 'periodo' ->> 'inicio_formatado', v_antes -> 'periodo' ->> 'fim_formatado';
    ELSE
      RAISE NOTICE '3.2 FALHOU: %', v_antes -> 'periodo';
    END IF;

    -- 3.3 Coerência: finalizados = concluídos + descartados
    IF (v_antes -> 'volume' ->> 'itens_finalizados')::integer
       = (v_antes -> 'volume' ->> 'itens_concluidos')::integer + (v_antes -> 'volume' ->> 'itens_descartados')::integer
       AND v_antes ? 'oportunidade' AND v_antes ? 'perda_descarte' THEN
      RAISE NOTICE '3.3 ok: volume coerente e oportunidade em bloco separado';
    ELSE
      RAISE NOTICE '3.3 FALHOU: %', v_antes -> 'volume';
    END IF;

    SELECT coalesce(max(ocorrencias), 0) INTO v_def_a
    FROM public.fn_osr_ind_defeitos(v_hoje, v_hoje, 'Sem defeito catalogado', 0, 15);

    -- Cenário: OSR com 2 itens; 1 condenado na triagem hoje
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'observacoes', 'TESTE E5 indicadores (rollback)'),
      jsonb_build_array(
        jsonb_build_object('descricao', 'TESTE E5 1', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA'),
        jsonb_build_object('descricao', 'TESTE E5 2', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA')));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT array_agg(id ORDER BY criado_em, id) INTO v_itens FROM public.osr_itens WHERE ordem_id = v_ordem;
    UPDATE public.osr_ordens SET status = 'Em Andamento' WHERE id = v_ordem;
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem, v_itens[1], v_tenant || '/' || v_ordem || '/teste-e5-laudo.jpg', 'laudo.jpg', 'image/jpeg', 'LAUDO_DESCARTE', false);
    PERFORM public.fn_osr_condenar_triagem(v_itens[1], 'Carcaça trincada');

    -- 3.4 O descarte entra no período de hoje
    v_antes  := public.fn_osr_ind_resumo(v_hoje, v_hoje);
    SELECT coalesce(max(ocorrencias), 0) INTO v_def_d
    FROM public.fn_osr_ind_defeitos(v_hoje, v_hoje, 'Sem defeito catalogado', 0, 15);
    IF (v_antes -> 'volume' ->> 'itens_descartados')::integer >= 1
       AND (v_antes -> 'volume' ->> 'condenados_triagem')::integer >= 1
       AND v_def_d = v_def_a + 1 THEN
      RAISE NOTICE '3.4 ok: descarte contado (descartados %, condenados %, defeito sem catálogo % → %)',
        v_antes -> 'volume' ->> 'itens_descartados', v_antes -> 'volume' ->> 'condenados_triagem', v_def_a, v_def_d;
    ELSE
      RAISE NOTICE '3.4 FALHOU: % | defeitos % → %', v_antes -> 'volume', v_def_a, v_def_d;
    END IF;

    -- 3.5 O item pendente não entra; OSR cancelada sai da base
    PERFORM public.fn_osr_cancelar_ordem(v_ordem, 'TESTE E5 cancelamento');
    v_depois := public.fn_osr_ind_resumo(v_hoje, v_hoje);
    IF (v_depois -> 'volume' ->> 'itens_descartados')::integer = (v_antes -> 'volume' ->> 'itens_descartados')::integer - 1 THEN
      RAISE NOTICE '3.5 ok: OSR cancelada fora dos indicadores';
    ELSE
      RAISE NOTICE '3.5 FALHOU: antes % depois %', v_antes -> 'volume', v_depois -> 'volume';
    END IF;

    -- 3.6 Paginação: no máximo 15 por padrão, até 100, total_count estável
    SELECT count(*), coalesce(max(total_count), 0) INTO v_linhas, v_total
    FROM public.fn_osr_ind_tecnicos(v_hoje - 365, v_hoje);
    IF v_linhas <= 15 AND v_linhas = least(v_total, 15)
       AND (SELECT count(*) FROM public.fn_osr_ind_tecnicos(v_hoje - 365, v_hoje, NULL, 0, 1000)) = least(v_total, 100) THEN
      RAISE NOTICE '3.6 ok: técnicos com % linhas de % (limite 15 / máx. 100)', v_linhas, v_total;
    ELSE
      RAISE NOTICE '3.6 FALHOU: % linhas, total %', v_linhas, v_total;
    END IF;

    -- 3.7 Make or buy: alertas antes dos demais
    IF NOT EXISTS (
      SELECT 1 FROM (
        SELECT alerta, lag(alerta) OVER (ORDER BY ord) AS anterior
        FROM (SELECT m.alerta, row_number() OVER () AS ord
              FROM public.fn_osr_ind_make_or_buy(v_hoje - 365, v_hoje, NULL, 0, 100) m) x
      ) y WHERE alerta AND NOT anterior) THEN
      RAISE NOTICE '3.7 ok: make or buy com alertas primeiro';
    ELSE
      RAISE NOTICE '3.7 FALHOU: alerta depois de item sem alerta';
    END IF;

    -- 3.8 Reincidências: só ativos com 2+ passagens
    IF NOT EXISTS (SELECT 1 FROM public.fn_osr_ind_reincidencias(v_hoje - 365, v_hoje, NULL, 0, 100) WHERE passagens_total < 2) THEN
      RAISE NOTICE '3.8 ok: reincidências com 2+ passagens (% ativos no último ano)',
        (SELECT coalesce(max(total_count), 0) FROM public.fn_osr_ind_reincidencias(v_hoje - 365, v_hoje, NULL, 0, 1));
    ELSE
      RAISE NOTICE '3.8 FALHOU: ativo com menos de 2 passagens';
    END IF;

    -- 3.9 Resumo executivo: chaves, listas com até 10 e sem ids internos
    v_exec := public.fn_osr_resumo_executivo(v_hoje - 90, v_hoje);
    IF v_exec ?& ARRAY['gerado_em', 'resumo', 'make_or_buy_alertas', 'defeitos', 'reincidencias', 'tecnicos']
       AND jsonb_array_length(v_exec -> 'defeitos') <= 10
       AND jsonb_array_length(v_exec -> 'tecnicos') <= 10
       AND jsonb_array_length(v_exec -> 'reincidencias') <= 10
       AND v_exec::text NOT LIKE '%total_count%' THEN
      RAISE NOTICE '3.9 ok: resumo executivo consolidado (% bytes)', length(v_exec::text);
    ELSE
      RAISE NOTICE '3.9 FALHOU: %', left(v_exec::text, 300);
    END IF;
  END $$;
ROLLBACK;
