-- =====================================================================
-- Verificação de 20261218_osr_fase4_e3_comprovante_orcamento.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real, numa transação que termina em
--   ROLLBACK (nada é gravado). Resultado em "Messages": tudo começa com
--   "ok". Observação: o ROLLBACK não devolve os números usados no teste
--   (numero_osr e numero_pedido avançam).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'tabela osr_arquivos_remover com RLS' AS verificacao,
       coalesce((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.osr_arquivos_remover'::regclass), false) AS ok
UNION ALL
SELECT 'osr_arquivos_remover: só SELECT para authenticated',
       has_table_privilege('authenticated', 'public.osr_arquivos_remover', 'SELECT')
       AND NOT has_table_privilege('authenticated', 'public.osr_arquivos_remover', 'INSERT')
       AND NOT has_table_privilege('authenticated', 'public.osr_arquivos_remover', 'UPDATE')
       AND NOT has_table_privilege('authenticated', 'public.osr_arquivos_remover', 'DELETE')
UNION ALL
SELECT 'anon sem acesso a osr_arquivos_remover', NOT has_table_privilege('anon', 'public.osr_arquivos_remover', 'SELECT')
UNION ALL
SELECT 'osr_ordens: colunas do comprovante', count(*) = 2
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'osr_ordens'
  AND column_name IN ('pdf_comprovante_url', 'pdf_comprovante_gerado_em')
UNION ALL
SELECT 'com_pedidos_venda.documento_ref', count(*) = 1
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'com_pedidos_venda' AND column_name = 'documento_ref'
UNION ALL
SELECT 'trigger ' || t.tgname, true
FROM pg_trigger t
WHERE t.tgname IN ('trg_osr_anexos_lixeira', 'trg_osr_pdf_versoes_lixeira') AND NOT t.tgisinternal
UNION ALL
SELECT 'fn_osr_arquivos_enfileirar e registrar_resultado são SECURITY DEFINER', count(*) = 2
FROM pg_proc WHERE proname IN ('fn_osr_arquivos_enfileirar', 'fn_osr_arquivos_registrar_resultado') AND prosecdef
UNION ALL
SELECT 'fn_osr_gerar_orcamento e payloads são SECURITY INVOKER', count(*) = 3
FROM pg_proc WHERE proname IN ('fn_osr_gerar_orcamento', 'fn_osr_payload_comprovante', 'fn_osr_payload_pdf') AND NOT prosecdef
UNION ALL
SELECT 'authenticated sem EXECUTE no trigger da lixeira',
       NOT has_function_privilege('authenticated', 'public.fn_osr_arquivos_enfileirar()', 'EXECUTE')
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura, NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_gerar_orcamento(uuid, jsonb, jsonb)'),
             ('public.fn_osr_payload_comprovante(uuid)'),
             ('public.fn_osr_payload_pdf(uuid, text)'),
             ('public.fn_osr_registrar_pdf(uuid, text, text)'),
             ('public.fn_osr_arquivos_registrar_resultado(uuid[], jsonb)')) AS f(assinatura);

-- Informativo: fila da lixeira
SELECT (removido_em IS NOT NULL) AS removido, origem, count(*) AS arquivos
FROM public.osr_arquivos_remover
GROUP BY 1, 2 ORDER BY 1, 2;

-- ---------------------------------------------------------------------
-- 2. Simulação (admin real; tudo desfeito no ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_tenant    uuid := public.fn_tenant_atual();
    v_cliente   uuid;
    v_osr       jsonb;
    v_ordem     uuid;
    v_item_cli  uuid;
    v_item_emp  uuid;
    v_anexo     uuid;
    v_fila      uuid;
    v_res       jsonb;
    v_payload   jsonb;
    v_pedido    uuid;
    v_retencao  integer;
    v_caminho1  text;
    v_n         integer;
    i           integer;
  BEGIN
    SELECT id INTO v_cliente FROM public.log_clientes ORDER BY data_cadastro NULLS LAST, id LIMIT 1;
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'cliente_id', v_cliente, 'observacoes', 'TESTE E3 (rollback)'),
      jsonb_build_array(
        jsonb_build_object('descricao', 'TESTE E3 cliente', 'origem_carcaca', 'CO', 'propriedade_carcaca', 'CLIENTE'),
        jsonb_build_object('descricao', 'TESTE E3 empresa', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA')));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT i2.id INTO v_item_cli FROM public.osr_itens i2 JOIN public.osr_ativos a ON a.id = i2.ativo_id
    WHERE i2.ordem_id = v_ordem AND a.propriedade_carcaca = 'CLIENTE';
    SELECT i2.id INTO v_item_emp FROM public.osr_itens i2 JOIN public.osr_ativos a ON a.id = i2.ativo_id
    WHERE i2.ordem_id = v_ordem AND a.propriedade_carcaca = 'EMPRESA';

    -- 2.1 Comprovante com a OSR aberta: recusa
    BEGIN
      PERFORM public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
      RAISE NOTICE '2.1 FALHOU: gerou comprovante de OSR aberta';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.1 ok: %', SQLERRM;
    END;

    -- 2.2 a 2.5 Orçamento (precisa de um cliente cadastrado)
    IF v_cliente IS NULL THEN
      RAISE NOTICE '2.2 ok: (pulado) nenhum cliente cadastrado em log_clientes';
    ELSE
      BEGIN
        PERFORM public.fn_osr_gerar_orcamento(v_ordem, jsonb_build_array(jsonb_build_object('item_id', v_item_emp, 'valor', 100)));
        RAISE NOTICE '2.2 FALHOU: orçou carcaça da empresa';
      EXCEPTION WHEN raise_exception THEN
        RAISE NOTICE '2.2 ok: %', SQLERRM;
      END;

      BEGIN
        PERFORM public.fn_osr_gerar_orcamento(v_ordem, jsonb_build_array(jsonb_build_object('item_id', v_item_cli, 'valor', 0)));
        RAISE NOTICE '2.3 FALHOU: aceitou valor zero';
      EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE '2.3 ok: %', SQLERRM;
      END;

      v_res := public.fn_osr_gerar_orcamento(
        v_ordem,
        jsonb_build_array(jsonb_build_object('item_id', v_item_cli, 'valor', 350.5)),
        jsonb_build_object('validade_dias', 10, 'condicao_pagamento', 'À vista'));
      v_pedido := (v_res ->> 'pedido_id')::uuid;
      IF (SELECT status = 'Orçamento' AND documento_ref = 'OSR-' || lpad((v_osr ->> 'numero_osr'), 6, '0')
                 AND valor_total = 350.50 AND validade_orcamento = data_emissao + 10
          FROM public.com_pedidos_venda WHERE id = v_pedido)
         AND (SELECT count(*) = 1 AND bool_and(produto_id IS NULL) FROM public.com_pedidos_venda_itens WHERE pedido_id = v_pedido)
         AND (SELECT orcamento_id = v_pedido AND valor_orcado = 350.50 AND status_faturamento = 'A Faturar'
              FROM public.osr_ordens WHERE id = v_ordem) THEN
        RAISE NOTICE '2.4 ok: orçamento % (Origem %) criado, OSR "A Faturar" com R$ 350,50', v_res ->> 'documento', v_res ->> 'documento_ref';
      ELSE
        RAISE NOTICE '2.4 FALHOU: %', v_res;
      END IF;

      BEGIN
        PERFORM public.fn_osr_gerar_orcamento(v_ordem, jsonb_build_array(jsonb_build_object('item_id', v_item_cli, 'valor', 10)));
        RAISE NOTICE '2.5 FALHOU: gerou um segundo orçamento';
      EXCEPTION WHEN raise_exception THEN
        RAISE NOTICE '2.5 ok: %', SQLERRM;
      END;
    END IF;

    -- 2.6 Lixeira: excluir anexo enfileira o arquivo
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type)
    VALUES (v_ordem, NULL, v_tenant || '/' || v_ordem || '/teste-e3-lixeira.jpg', 'lixeira.jpg', 'image/jpeg')
    RETURNING id INTO v_anexo;
    DELETE FROM public.osr_anexos WHERE id = v_anexo;
    SELECT id INTO v_fila FROM public.osr_arquivos_remover
    WHERE storage_path = v_tenant || '/' || v_ordem || '/teste-e3-lixeira.jpg' AND removido_em IS NULL AND origem = 'osr_anexos';
    IF v_fila IS NOT NULL THEN
      RAISE NOTICE '2.6 ok: arquivo do anexo excluído entrou na lixeira';
    ELSE
      RAISE NOTICE '2.6 FALHOU: arquivo não entrou na lixeira';
    END IF;

    -- 2.7 Resultado do esvaziamento
    v_res := public.fn_osr_arquivos_registrar_resultado(ARRAY[v_fila], '[]'::jsonb);
    IF (v_res ->> 'removidos')::integer = 1
       AND (SELECT removido_em IS NOT NULL FROM public.osr_arquivos_remover WHERE id = v_fila) THEN
      RAISE NOTICE '2.7 ok: lixeira marcada como removida';
    ELSE
      RAISE NOTICE '2.7 FALHOU: %', v_res;
    END IF;

    -- 2.8 Usuário não escreve direto na lixeira
    BEGIN
      INSERT INTO public.osr_arquivos_remover (tenant_id, storage_path, origem)
      VALUES (v_tenant, v_tenant || '/qualquer.jpg', 'osr_anexos');
      RAISE NOTICE '2.8 FALHOU: inseriu direto na lixeira';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '2.8 ok: escrita direta na lixeira recusada';
    END;

    -- 2.9 Fotos: 6 laudos visíveis + 1 interno + 1 antes/depois oculto no item do cliente;
    --     1 laudo visível no item da empresa. Condena os dois e conclui a OSR.
    FOR i IN 1..6 LOOP
      INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
      VALUES (v_ordem, v_item_cli, v_tenant || '/' || v_ordem || '/teste-e3-laudo' || i || '.jpg', 'laudo' || i || '.jpg',
              'image/jpeg', 'LAUDO_DESCARTE', true);
    END LOOP;
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem, v_item_cli, v_tenant || '/' || v_ordem || '/teste-e3-interno.jpg', 'interno.jpg', 'image/jpeg', 'INTERNO', false),
           (v_ordem, v_item_cli, v_tenant || '/' || v_ordem || '/teste-e3-oculto.jpg', 'oculto.jpg', 'image/jpeg', 'ANTES_DEPOIS', false),
           (v_ordem, v_item_emp, v_tenant || '/' || v_ordem || '/teste-e3-laudo-emp.jpg', 'laudo-emp.jpg', 'image/jpeg', 'LAUDO_DESCARTE', true);
    PERFORM public.fn_osr_condenar_triagem(v_item_cli, 'Carcaça trincada');
    PERFORM public.fn_osr_condenar_triagem(v_item_emp, 'Engrenagem quebrada');
    UPDATE public.osr_ordens SET status = 'Concluída', data_conclusao = now() WHERE id = v_ordem;

    v_payload := public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
    SELECT count(*) INTO v_n
    FROM jsonb_array_elements(v_payload -> 'itens_descarte') d, jsonb_array_elements(d -> 'fotos') f
    WHERE f ->> 'categoria' = 'INTERNO' OR f ->> 'storage_path' LIKE '%teste-e3-oculto.jpg';
    IF jsonb_array_length(v_payload -> 'itens_descarte') = 2
       AND jsonb_array_length(v_payload -> 'itens_entregues') = 0
       AND (SELECT max(jsonb_array_length(d -> 'fotos')) FROM jsonb_array_elements(v_payload -> 'itens_descarte') d) = 4
       AND (v_payload -> 'totais' ->> 'fotos')::integer = 5
       AND v_n = 0
       AND v_payload -> 'recebimento' ? 'declaracao'
       AND v_payload -> 'destino' ->> 'storage_path' LIKE '%-comprovante_entrega.pdf' THEN
      RAISE NOTICE '2.9 ok: comprovante com 2 descartes, 4 fotos no item (limite), nenhuma interna/oculta';
    ELSE
      RAISE NOTICE '2.9 FALHOU: %', v_payload -> 'totais';
    END IF;

    -- 2.10 Nenhum custo no comprovante
    IF v_payload::text !~* 'custo' THEN
      RAISE NOTICE '2.10 ok: comprovante sem nenhum campo de custo';
    ELSE
      RAISE NOTICE '2.10 FALHOU: o comprovante contém "custo"';
    END IF;

    -- 2.11 Limite total de fotos (osr_parametros.max_fotos_comprovante)
    UPDATE public.osr_parametros SET max_fotos_comprovante = 3 WHERE tenant_id = v_tenant;
    v_payload := public.fn_osr_payload_pdf(v_ordem, 'COMPROVANTE_ENTREGA');
    IF (v_payload -> 'totais' ->> 'fotos')::integer = 3 THEN
      RAISE NOTICE '2.11 ok: limite total de 3 fotos respeitado';
    ELSE
      RAISE NOTICE '2.11 FALHOU: % fotos', v_payload -> 'totais' ->> 'fotos';
    END IF;

    -- 2.12 Registrar o comprovante e a retenção mandando a versão excedente para a lixeira
    SELECT retencao_pdfs INTO v_retencao FROM public.fn_osr_parametros();
    v_caminho1 := v_tenant || '/' || v_ordem || '/pdf/TESTE-E3-v1-comprovante_entrega.pdf';
    PERFORM public.fn_osr_registrar_pdf(v_ordem, 'COMPROVANTE_ENTREGA', v_caminho1);
    FOR i IN 2..(coalesce(v_retencao, 3) + 1) LOOP
      PERFORM public.fn_osr_registrar_pdf(v_ordem, 'COMPROVANTE_ENTREGA',
                                          v_tenant || '/' || v_ordem || '/pdf/TESTE-E3-v' || i || '-comprovante_entrega.pdf');
    END LOOP;
    IF (SELECT pdf_comprovante_url LIKE '%TESTE-E3-v' || (coalesce(v_retencao, 3) + 1) || '-comprovante_entrega.pdf'
               AND pdf_comprovante_gerado_em IS NOT NULL
        FROM public.osr_ordens WHERE id = v_ordem)
       AND EXISTS (SELECT 1 FROM public.osr_arquivos_remover
                   WHERE storage_path = v_caminho1 AND origem = 'osr_pdf_versoes' AND removido_em IS NULL) THEN
      RAISE NOTICE '2.12 ok: comprovante registrado na OSR concluída e versão excedente na lixeira';
    ELSE
      RAISE NOTICE '2.12 FALHOU: comprovante não registrado ou retenção sem lixeira';
    END IF;

    RAISE NOTICE 'Fim da simulação';
  END
  $$;
ROLLBACK;
