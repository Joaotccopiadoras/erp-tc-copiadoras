-- =====================================================================
-- Verificação de 20261221_osr_fase4_sem_garantia.sql e
--               20261221_osr_fase4_e6_requisicoes.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar as duas migrations.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real, numa transação que termina em
--   ROLLBACK (nada é gravado: estoque, movimentações e requisições
--   voltam ao que eram). Resultado em "Messages": tudo começa com "ok".
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'sem garantia padrão no trigger dos itens' AS verificacao,
       prosrc NOT LIKE '%garantia_padrao_dias%' AS ok
FROM pg_proc WHERE oid = 'public.fn_osr_itens_campo_validar()'::regprocedure
UNION ALL
SELECT 'comprovante sem garantia', prosrc NOT LIKE '%prazo_garantia%' AND prosrc LIKE '%entrega_parcial%'
FROM pg_proc WHERE oid = 'public.fn_osr_payload_comprovante(uuid)'::regprocedure
UNION ALL
SELECT 'e-mail sem "garantia até"', prosrc NOT LIKE '%garantia%' AND prosrc LIKE '%fn_email_template_renderizar%'
FROM pg_proc WHERE oid = 'public.fn_osr_preparar_notificacao(uuid)'::regprocedure
UNION ALL
SELECT 'fn_req_* são SECURITY INVOKER', count(*) = 2
FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('fn_req_atender', 'fn_req_alterar_status') AND NOT prosecdef
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura, NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_req_atender(uuid)'), ('public.fn_req_alterar_status(uuid, text, text)')) AS f(assinatura)
UNION ALL
SELECT 'authenticated com EXECUTE em ' || f.assinatura, has_function_privilege('authenticated', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_req_atender(uuid)'), ('public.fn_req_alterar_status(uuid, text, text)')) AS f(assinatura);

-- ---------------------------------------------------------------------
-- 2. Simulação (admin real; tudo desfeito no ROLLBACK)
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
    v_prod    uuid;
    v_nome    text;
    v_req     uuid;
    v_req2    uuid;
    v_req3    uuid;
    v_res     jsonb;
    v_saldo   integer;
    v_movs    integer;
    v_osr     jsonb;
    v_prazo   integer;
  BEGIN
    SELECT id, nome INTO v_prod, v_nome FROM public.log_produtos ORDER BY nome LIMIT 1;
    IF v_prod IS NULL THEN
      RAISE NOTICE '2.0 FALHOU: nenhum produto no catálogo para o teste';
      RETURN;
    END IF;
    UPDATE public.log_produtos SET estoque_atual = 5 WHERE id = v_prod;

    INSERT INTO public.log_requisicoes (setor_solicitante, colaborador_nome, produto_id, produto_texto, quantidade,
                                        motivo_aplicacao, prioridade, status)
    VALUES ('Administrativo / Frota', 'TESTE E6', v_prod, v_nome, 3, 'Uso e Consumo Geral', 'Normal', 'Pendente')
    RETURNING id INTO v_req;

    -- 2.1 Atender: baixa, movimentação e status na mesma transação
    v_res := public.fn_req_atender(v_req);
    SELECT estoque_atual INTO v_saldo FROM public.log_produtos WHERE id = v_prod;
    SELECT count(*) INTO v_movs FROM public.log_movimentacoes
    WHERE id = (v_res ->> 'movimentacao_id')::uuid AND tipo = 'Saída' AND quantidade = 3
      AND documento_id IS NULL AND documento_ref = 'REQ-' || upper(left(v_req::text, 8));
    IF v_saldo = 2 AND v_movs = 1 AND (v_res ->> 'saldo_atual')::integer = 2
       AND (SELECT status = 'Atendido' AND data_atendimento IS NOT NULL FROM public.log_requisicoes WHERE id = v_req) THEN
      RAISE NOTICE '2.1 ok: atendida (saldo 5 → 2, saída registrada em log_movimentacoes)';
    ELSE
      RAISE NOTICE '2.1 FALHOU: saldo %, movimentações %, retorno %', v_saldo, v_movs, v_res;
    END IF;

    -- 2.2 Atender de novo: recusa
    BEGIN
      PERFORM public.fn_req_atender(v_req);
      RAISE NOTICE '2.2 FALHOU: atendeu duas vezes';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.2 ok: %', SQLERRM;
    END;

    -- 2.3 Estoque insuficiente: recusa e nada muda
    INSERT INTO public.log_requisicoes (setor_solicitante, colaborador_nome, produto_id, produto_texto, quantidade,
                                        motivo_aplicacao, prioridade, status)
    VALUES ('Administrativo / Frota', 'TESTE E6', v_prod, v_nome, 10, 'Uso e Consumo Geral', 'Urgente', 'Pendente')
    RETURNING id INTO v_req2;
    BEGIN
      PERFORM public.fn_req_atender(v_req2);
      RAISE NOTICE '2.3 FALHOU: atendeu sem saldo';
    EXCEPTION WHEN raise_exception THEN
      IF (SELECT estoque_atual FROM public.log_produtos WHERE id = v_prod) = 2
         AND (SELECT status FROM public.log_requisicoes WHERE id = v_req2) = 'Pendente' THEN
        RAISE NOTICE '2.3 ok: %', SQLERRM;
      ELSE
        RAISE NOTICE '2.3 FALHOU: estado alterado após a recusa';
      END IF;
    END;

    -- 2.4 Enviar para compras e, quando o material chega, atender
    v_res := public.fn_req_alterar_status(v_req2, 'Enviado p/ Compras', NULL);
    UPDATE public.log_produtos SET estoque_atual = 12 WHERE id = v_prod;
    v_res := public.fn_req_atender(v_req2);
    IF (SELECT estoque_atual FROM public.log_produtos WHERE id = v_prod) = 2
       AND (SELECT status FROM public.log_requisicoes WHERE id = v_req2) = 'Atendido' THEN
      RAISE NOTICE '2.4 ok: enviada p/ compras e atendida depois da chegada';
    ELSE
      RAISE NOTICE '2.4 FALHOU: %', v_res;
    END IF;

    -- 2.5 Negar: motivo obrigatório; com motivo, grava "Negado: ..."
    INSERT INTO public.log_requisicoes (setor_solicitante, colaborador_nome, produto_id, produto_texto, quantidade,
                                        motivo_aplicacao, prioridade, status)
    VALUES ('Comercial / Vendas', 'TESTE E6', NULL, 'Item avulso TESTE', 1.5, 'Brindes / Cortesia', 'Baixa', 'Pendente')
    RETURNING id INTO v_req3;
    BEGIN
      PERFORM public.fn_req_alterar_status(v_req3, 'Negado', 'ab');
      RAISE NOTICE '2.5 FALHOU: negou sem motivo';
    EXCEPTION WHEN invalid_parameter_value THEN
      NULL;
    END;
    -- 2.6 Item avulso (sem catálogo): sem baixa automática
    BEGIN
      PERFORM public.fn_req_atender(v_req3);
      RAISE NOTICE '2.6 FALHOU: atendeu item sem catálogo';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.6 ok: %', SQLERRM;
    END;
    PERFORM public.fn_req_alterar_status(v_req3, 'Negado', 'Fora da política de brindes');
    IF (SELECT status = 'Negado' AND observacoes_atendimento = 'Negado: Fora da política de brindes'
        FROM public.log_requisicoes WHERE id = v_req3) THEN
      RAISE NOTICE '2.5 ok: negação exige motivo e grava "Negado: ..."';
    ELSE
      RAISE NOTICE '2.5 FALHOU: negação não gravada';
    END IF;

    -- 2.7 Status inválido e requisição já decidida
    BEGIN
      PERFORM public.fn_req_alterar_status(v_req3, 'Atendido', NULL);
      RAISE NOTICE '2.7 FALHOU: aceitou status "Atendido" sem baixa';
    EXCEPTION WHEN invalid_parameter_value THEN
      BEGIN
        PERFORM public.fn_req_alterar_status(v_req3, 'Enviado p/ Compras', NULL);
        RAISE NOTICE '2.7 FALHOU: alterou requisição já negada';
      EXCEPTION WHEN raise_exception THEN
        RAISE NOTICE '2.7 ok: status inválido e requisição decidida recusados';
      END;
    END;

    -- 2.8 Quantidade fracionada com produto do catálogo: sem baixa
    UPDATE public.log_requisicoes SET produto_id = v_prod, status = 'Pendente' WHERE id = v_req3;
    BEGIN
      PERFORM public.fn_req_atender(v_req3);
      RAISE NOTICE '2.8 FALHOU: baixou quantidade fracionada';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.8 ok: %', SQLERRM;
    END;

    -- 2.9 Item novo de OSR não recebe garantia padrão
    UPDATE public.osr_parametros SET garantia_padrao_dias = 90 WHERE tenant_id = public.fn_tenant_atual();
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'observacoes', 'TESTE E6 garantia (rollback)'),
      jsonb_build_array(jsonb_build_object('descricao', 'TESTE E6', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA')));
    SELECT prazo_garantia_dias INTO v_prazo FROM public.osr_itens WHERE ordem_id = (v_osr ->> 'id')::uuid;
    IF v_prazo IS NULL THEN
      RAISE NOTICE '2.9 ok: item novo sem prazo de garantia';
    ELSE
      RAISE NOTICE '2.9 FALHOU: prazo_garantia_dias = %', v_prazo;
    END IF;
  END $$;
ROLLBACK;
