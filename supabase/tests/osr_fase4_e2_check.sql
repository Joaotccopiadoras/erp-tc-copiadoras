-- =====================================================================
-- Verificação de 20261218_osr_fase4_e2_ost_garantia.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real, numa transação que termina em
--   ROLLBACK (nada é gravado). Resultado em "Messages": tudo começa com
--   "ok". Observação: o ROLLBACK não devolve o número da OSR de teste
--   (a sequência de numero_osr avança 1 ou 2 números).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'osr_anexos: categoria e exibir_para_cliente' AS verificacao,
       count(*) = 2 AS ok
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'osr_anexos'
  AND column_name IN ('categoria', 'exibir_para_cliente')
UNION ALL
SELECT 'osr_itens: 9 colunas novas', count(*) = 9
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'osr_itens'
  AND column_name IN ('ost_recolhimento_id', 'equipamento_recolhimento_id', 'contador_retorno',
                      'ost_reinstalacao_id', 'equipamento_reinstalacao_id', 'contador_saida',
                      'prazo_garantia_dias', 'destino_produto_final', 'condenado_triagem')
UNION ALL
SELECT 'constraint ' || c.conname, true
FROM pg_constraint c
WHERE c.conname IN ('osr_anexos_categoria_chk', 'osr_anexos_exibir_cliente_chk', 'osr_itens_contadores_chk',
                    'osr_itens_garantia_chk', 'osr_itens_destino_chk', 'osr_itens_condenado_chk',
                    'osr_ordens_origem_chk', 'osr_ordens_ost_chk')
UNION ALL
SELECT 'origem aceita OST', pg_get_constraintdef(c.oid) LIKE '%OST%'
FROM pg_constraint c WHERE c.conname = 'osr_ordens_origem_chk'
UNION ALL
SELECT 'trigger ' || t.tgname, true
FROM pg_trigger t
WHERE t.tgname IN ('trg_osr_itens_campo_validar', 'trg_osr_anexos_validar') AND NOT t.tgisinternal
UNION ALL
SELECT 'view ' || c.relname || ' com security_invoker',
       coalesce(c.reloptions::text LIKE '%security_invoker=true%', false)
FROM pg_class c
WHERE c.oid IN ('public.vw_osr_passagens_ativo'::regclass, 'public.vw_osr_vinculos_ost'::regclass)
UNION ALL
SELECT 'anon sem acesso a ' || t.objeto, NOT has_table_privilege('anon', t.objeto, 'SELECT')
FROM (VALUES ('public.vw_osr_passagens_ativo'), ('public.vw_osr_vinculos_ost')) AS t(objeto)
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura, NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_condenar_triagem(uuid, text)'),
             ('public.fn_osr_abrir_ordem(jsonb, jsonb)')) AS f(assinatura)
UNION ALL
SELECT 'anexos existentes: nenhum visível ao cliente (padrão INTERNO)',
       count(*) FILTER (WHERE exibir_para_cliente) = 0
FROM public.osr_anexos;

-- Informativo: passagens já classificadas
SELECT classificacao, count(*) AS passagens
FROM public.vw_osr_passagens_ativo
GROUP BY classificacao ORDER BY classificacao NULLS FIRST;

-- ---------------------------------------------------------------------
-- 2. Simulação (admin real; tudo desfeito no ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  DO $$
  DECLARE
    v_osr      jsonb;
    v_ordem    uuid;
    v_item     uuid;
    v_ativo    uuid;
    v_anexo    uuid;
    v_ost      uuid;
    v_status   text;
    v_mo       numeric;
    v_cond     boolean;
    v_origem   text;
    v_recolh   uuid;
  BEGIN
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'observacoes', 'TESTE E2 (rollback)'),
      jsonb_build_array(
        jsonb_build_object('descricao', 'TESTE E2 empresa', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'EMPRESA',
                           'cliente_origem_id', NULL),
        jsonb_build_object('descricao', 'TESTE E2 cliente', 'origem_carcaca', 'CO', 'propriedade_carcaca', 'CLIENTE',
                           'cliente_origem_id', NULL)));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT id, ativo_id INTO v_item, v_ativo FROM public.osr_itens WHERE ordem_id = v_ordem ORDER BY criado_em, id LIMIT 1;

    -- 2.1 Condenar sem laudo: recusa
    BEGIN
      PERFORM public.fn_osr_condenar_triagem(v_item, 'Carcaça trincada');
      RAISE NOTICE '2.1 FALHOU: condenou sem laudo';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.1 ok: %', SQLERRM;
    END;

    -- 2.2 Laudo sem item: recusa
    BEGIN
      INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, categoria)
      VALUES (v_ordem, NULL, public.fn_tenant_atual() || '/' || v_ordem || '/teste-sem-item.jpg', 'x.jpg', 'LAUDO_DESCARTE');
      RAISE NOTICE '2.2 FALHOU: aceitou laudo sem item';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '2.2 ok: %', SQLERRM;
    END;

    -- 2.3 INTERNO visível ao cliente: recusa (CHECK)
    BEGIN
      INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, categoria, exibir_para_cliente)
      VALUES (v_ordem, v_item, public.fn_tenant_atual() || '/' || v_ordem || '/teste-interno.jpg', 'x.jpg', 'INTERNO', true);
      RAISE NOTICE '2.3 FALHOU: anexo interno visível ao cliente';
    EXCEPTION WHEN check_violation THEN
      RAISE NOTICE '2.3 ok: anexo interno não pode aparecer para o cliente';
    END;

    -- 2.4 Reinstalação e destino em item não concluído: recusa
    BEGIN
      UPDATE public.osr_itens SET contador_saida = 1000 WHERE id = v_item;
      RAISE NOTICE '2.4a FALHOU: reinstalação em item pendente';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.4a ok: %', SQLERRM;
    END;
    BEGIN
      UPDATE public.osr_itens SET destino_produto_final = 'LOCACAO_CAMPO' WHERE id = v_item;
      RAISE NOTICE '2.4b FALHOU: destino em item pendente';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.4b ok: %', SQLERRM;
    END;

    -- 2.5 Com laudo: condena sem cobrar mão de obra
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, categoria)
    VALUES (v_ordem, v_item, public.fn_tenant_atual() || '/' || v_ordem || '/teste-laudo.jpg', 'laudo.jpg', 'LAUDO_DESCARTE')
    RETURNING id INTO v_anexo;
    PERFORM public.fn_osr_condenar_triagem(v_item, 'Carcaça trincada');
    SELECT status, custo_mao_obra, condenado_triagem INTO v_status, v_mo, v_cond FROM public.osr_itens WHERE id = v_item;
    IF v_status = 'Descartado' AND v_mo = 0 AND v_cond
       AND (SELECT status FROM public.osr_ativos WHERE id = v_ativo) = 'Descartado' THEN
      RAISE NOTICE '2.5 ok: item e ativo descartados, mão de obra R$ 0,00';
    ELSE
      RAISE NOTICE '2.5 FALHOU: status %, mão de obra %, condenado %', v_status, v_mo, v_cond;
    END IF;

    -- 2.6 O laudo do item condenado não pode ser apagado
    BEGIN
      DELETE FROM public.osr_anexos WHERE id = v_anexo;
      RAISE NOTICE '2.6 FALHOU: apagou o laudo do item condenado';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.6 ok: %', SQLERRM;
    END;

    -- 2.7 Passagem aparece na view
    IF EXISTS (SELECT 1 FROM public.vw_osr_passagens_ativo WHERE item_id = v_item AND condenado_triagem) THEN
      RAISE NOTICE '2.7 ok: passagem do item condenado na vw_osr_passagens_ativo';
    ELSE
      RAISE NOTICE '2.7 FALHOU: passagem não encontrada na view';
    END IF;

    -- 2.8 Abertura a partir de uma OST (se houver alguma)
    SELECT id INTO v_ost FROM public.srv_ordens_servico ORDER BY data_abertura DESC NULLS LAST LIMIT 1;
    IF v_ost IS NULL THEN
      RAISE NOTICE '2.8 ok: (pulado) nenhuma OST cadastrada';
    ELSE
      v_osr := public.fn_osr_abrir_ordem(
        jsonb_build_object('ost_id', v_ost, 'observacoes', 'TESTE E2 OST (rollback)'),
        jsonb_build_array(jsonb_build_object('descricao', 'TESTE E2 OST', 'origem_carcaca', 'CO',
                                             'propriedade_carcaca', 'CLIENTE')));
      SELECT o.origem, i.ost_recolhimento_id INTO v_origem, v_recolh
      FROM public.osr_ordens o JOIN public.osr_itens i ON i.ordem_id = o.id
      WHERE o.id = (v_osr ->> 'id')::uuid LIMIT 1;
      IF v_origem = 'OST' AND v_recolh = v_ost
         AND EXISTS (SELECT 1 FROM public.vw_osr_vinculos_ost WHERE ost_id = v_ost AND ordem_id = (v_osr ->> 'id')::uuid) THEN
        RAISE NOTICE '2.8 ok: origem OST, item recolhido na OST e vínculo na vw_osr_vinculos_ost';
      ELSE
        RAISE NOTICE '2.8 FALHOU: origem %, recolhimento %', v_origem, v_recolh;
      END IF;
      BEGIN
        PERFORM public.fn_osr_abrir_ordem(
          jsonb_build_object('ost_id', v_ost, 'requisicao_id', gen_random_uuid()),
          jsonb_build_array(jsonb_build_object('descricao', 'x', 'origem_carcaca', 'CO')));
        RAISE NOTICE '2.8b FALHOU: aceitou requisição e OST juntas';
      EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE '2.8b ok: %', SQLERRM;
      END;
    END IF;

    RAISE NOTICE 'Fim da simulação';
  END
  $$;
ROLLBACK;
