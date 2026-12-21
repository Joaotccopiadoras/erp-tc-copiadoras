-- =====================================================================
-- Verificação de 20261220_osr_fase4_e3_comprovante_parcial.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- (osr_fase4_e3_check.sql continua válido: o item 2.1 dele agora recusa
--  por "nenhum item concluído ou descartado".)
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real, numa transação que termina em
--   ROLLBACK (nada é gravado). Resultado em "Messages": tudo começa com
--   "ok". O ROLLBACK não devolve os números usados (numero_osr avança).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'fn_osr_payload_comprovante sem a trava de OSR concluída e com entrega_parcial' AS verificacao,
       prosrc LIKE '%entrega_parcial%'
       AND prosrc NOT LIKE '%só pode ser gerado com a OSR concluída%' AS ok
FROM pg_proc WHERE oid = 'public.fn_osr_payload_comprovante(uuid)'::regprocedure
UNION ALL
SELECT 'fn_osr_registrar_pdf sem a trava de OSR concluída',
       prosrc NOT LIKE '%só pode ser gerado com a OSR concluída%'
       AND prosrc LIKE '%pelo menos 1 item concluído ou descartado%'
FROM pg_proc WHERE oid = 'public.fn_osr_registrar_pdf(uuid, text, text)'::regprocedure
UNION ALL
SELECT 'payloads continuam SECURITY INVOKER', count(*) = 3
FROM pg_proc WHERE proname IN ('fn_osr_payload_comprovante', 'fn_osr_payload_pdf', 'fn_osr_registrar_pdf') AND NOT prosecdef
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura, NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_payload_comprovante(uuid)'),
             ('public.fn_osr_payload_pdf(uuid, text)'),
             ('public.fn_osr_registrar_pdf(uuid, text, text)')) AS f(assinatura);

-- ---------------------------------------------------------------------
-- 2. Simulação (admin real; tudo desfeito no ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_tenant  uuid := public.fn_tenant_atual();
    v_osr     jsonb;
    v_ordem   uuid;
    v_ordem2  uuid;
    v_itens   uuid[];
    v_item    uuid;
    v_payload jsonb;
    v_fotos   text;
    i         integer;
  BEGIN
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'observacoes', 'TESTE E3 parcial (rollback)'),
      jsonb_build_array(
        jsonb_build_object('descricao', 'TESTE parcial 1', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA'),
        jsonb_build_object('descricao', 'TESTE parcial 2', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA'),
        jsonb_build_object('descricao', 'TESTE parcial 3', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA')));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT array_agg(id ORDER BY criado_em, id) INTO v_itens FROM public.osr_itens WHERE ordem_id = v_ordem;
    UPDATE public.osr_ordens SET status = 'Em Andamento' WHERE id = v_ordem;

    -- 2.1 Nenhum item concluído ou descartado: recusa
    BEGIN
      PERFORM public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
      RAISE NOTICE '2.1 FALHOU: gerou comprovante sem item pronto';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.1 ok: %', SQLERRM;
    END;

    -- 2.2 Registrar o comprovante na mesma situação: recusa
    BEGIN
      PERFORM public.fn_osr_registrar_pdf(v_ordem, 'COMPROVANTE_ENTREGA',
                                          v_tenant || '/' || v_ordem || '/pdf/TESTE-PARCIAL-v0-comprovante_entrega.pdf');
      RAISE NOTICE '2.2 FALHOU: registrou comprovante sem item pronto';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.2 ok: %', SQLERRM;
    END;

    -- Fotos visíveis: laudo do item 1, foto do item 2 (ainda pendente) e uma geral da OSR
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem, v_itens[1], v_tenant || '/' || v_ordem || '/teste-parcial-laudo1.jpg', 'laudo1.jpg', 'image/jpeg', 'LAUDO_DESCARTE', true),
           (v_ordem, v_itens[2], v_tenant || '/' || v_ordem || '/teste-parcial-pendente.jpg', 'pendente.jpg', 'image/jpeg', 'ANTES_DEPOIS', true),
           (v_ordem, NULL,       v_tenant || '/' || v_ordem || '/teste-parcial-geral.jpg', 'geral.jpg', 'image/jpeg', 'ANTES_DEPOIS', true);
    PERFORM public.fn_osr_condenar_triagem(v_itens[1], 'Carcaça trincada');

    -- 2.3 OSR Em Andamento com 1 item descartado: comprovante parcial
    v_payload := public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
    SELECT string_agg(f ->> 'storage_path', ',') INTO v_fotos
    FROM (SELECT jsonb_array_elements(d -> 'fotos') f FROM jsonb_array_elements(v_payload -> 'itens_descarte') d
          UNION ALL SELECT jsonb_array_elements(v_payload -> 'fotos_gerais')) x;
    IF (v_payload ->> 'entrega_parcial')::boolean
       AND jsonb_array_length(v_payload -> 'itens_descarte') = 1
       AND jsonb_array_length(v_payload -> 'itens_entregues') = 0
       AND (v_payload -> 'totais' ->> 'itens_pendentes')::integer = 2
       AND (v_payload -> 'totais' ->> 'fotos')::integer = 2
       AND v_fotos LIKE '%teste-parcial-laudo1.jpg%'
       AND v_fotos LIKE '%teste-parcial-geral.jpg%'
       AND v_fotos NOT LIKE '%teste-parcial-pendente.jpg%'
       AND v_payload -> 'recebimento' ->> 'declaracao' LIKE 'ENTREGA PARCIAL.%'
       AND v_payload::text !~* 'custo' THEN
      RAISE NOTICE '2.3 ok: comprovante parcial com 1 descarte, 2 itens pendentes de fora e sem a foto do item pendente';
    ELSE
      RAISE NOTICE '2.3 FALHOU: % | fotos: %', v_payload -> 'totais', v_fotos;
    END IF;

    -- 2.4 Registrar o comprovante parcial com a OSR Em Andamento
    PERFORM public.fn_osr_registrar_pdf(v_ordem, 'COMPROVANTE_ENTREGA',
                                        v_tenant || '/' || v_ordem || '/pdf/TESTE-PARCIAL-v1-comprovante_entrega.pdf');
    IF (SELECT status = 'Em Andamento' AND pdf_comprovante_url LIKE '%TESTE-PARCIAL-v1-comprovante_entrega.pdf'
        FROM public.osr_ordens WHERE id = v_ordem) THEN
      RAISE NOTICE '2.4 ok: comprovante parcial registrado com a OSR em andamento';
    ELSE
      RAISE NOTICE '2.4 FALHOU: comprovante parcial não registrado';
    END IF;

    -- 2.5 Todos os itens prontos e OSR Concluída: entrega_parcial = false
    FOR i IN 2..3 LOOP
      INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
      VALUES (v_ordem, v_itens[i], v_tenant || '/' || v_ordem || '/teste-parcial-laudo' || i || '.jpg', 'laudo.jpg',
              'image/jpeg', 'LAUDO_DESCARTE', false);
      PERFORM public.fn_osr_condenar_triagem(v_itens[i], 'Engrenagem quebrada');
    END LOOP;
    UPDATE public.osr_ordens SET status = 'Concluída', data_conclusao = now() WHERE id = v_ordem;
    v_payload := public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
    IF NOT (v_payload ->> 'entrega_parcial')::boolean
       AND (v_payload -> 'totais' ->> 'itens_pendentes')::integer = 0
       AND jsonb_array_length(v_payload -> 'itens_descarte') = 3
       AND v_payload -> 'recebimento' ->> 'declaracao' NOT LIKE 'ENTREGA PARCIAL%' THEN
      RAISE NOTICE '2.5 ok: OSR concluída gera comprovante completo (entrega_parcial = false)';
    ELSE
      RAISE NOTICE '2.5 FALHOU: %', v_payload -> 'totais';
    END IF;

    -- 2.6 OSR Cancelada (mesmo com item descartado): recusa
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'observacoes', 'TESTE E3 parcial cancelada (rollback)'),
      jsonb_build_array(jsonb_build_object('descricao', 'TESTE parcial cancelada', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA')));
    v_ordem2 := (v_osr ->> 'id')::uuid;
    SELECT id INTO v_item FROM public.osr_itens WHERE ordem_id = v_ordem2;
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem2, v_item, v_tenant || '/' || v_ordem2 || '/teste-parcial-cancelada.jpg', 'laudo.jpg', 'image/jpeg', 'LAUDO_DESCARTE', true);
    PERFORM public.fn_osr_condenar_triagem(v_item, 'Carcaça trincada');
    PERFORM public.fn_osr_cancelar_ordem(v_ordem2, 'Teste de comprovante parcial');
    BEGIN
      PERFORM public.fn_osr_payload_pdf(v_ordem2, 'COMPROVANTE_ENTREGA');
      RAISE NOTICE '2.6 FALHOU: gerou comprovante de OSR cancelada';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.6 ok: %', SQLERRM;
    END;

    RAISE NOTICE 'Fim da simulação';
  END
  $$;
ROLLBACK;
