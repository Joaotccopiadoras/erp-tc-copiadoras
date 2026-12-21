-- =====================================================================
-- Verificação de 20261218_osr_fase4_e4_notificacao_eventos.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real (e trechos como service_role, o
--   papel da Edge Function), numa transação que termina em ROLLBACK
--   (nada é gravado). Resultado em "Messages": tudo começa com "ok".
--   Observação: o ROLLBACK não devolve o número usado (numero_osr avança).
--   Eventos reais pendentes podem ser reservados durante o teste; o
--   ROLLBACK devolve todos ao estado anterior.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'tabelas osr_notificacoes e osr_eventos com RLS' AS verificacao,
       (SELECT count(*) FROM pg_class
        WHERE oid IN ('public.osr_notificacoes'::regclass, 'public.osr_eventos'::regclass) AND relrowsecurity) = 2 AS ok
UNION ALL
SELECT 'authenticated só lê ' || t.tabela,
       has_table_privilege('authenticated', t.tabela, 'SELECT')
       AND NOT has_table_privilege('authenticated', t.tabela, 'INSERT')
       AND NOT has_table_privilege('authenticated', t.tabela, 'UPDATE')
       AND NOT has_table_privilege('authenticated', t.tabela, 'DELETE')
FROM (VALUES ('public.osr_notificacoes'), ('public.osr_eventos')) AS t(tabela)
UNION ALL
SELECT 'anon sem acesso a ' || t.tabela, NOT has_table_privilege('anon', t.tabela, 'SELECT')
FROM (VALUES ('public.osr_notificacoes'), ('public.osr_eventos')) AS t(tabela)
UNION ALL
SELECT 'índice único de envio pendente por OSR', count(*) = 1
FROM pg_indexes WHERE schemaname = 'public' AND indexname = 'osr_notificacoes_pendente_uk' AND indexdef LIKE '%UNIQUE%'
UNION ALL
SELECT 'trigger trg_osr_ordens_evento_concluida', count(*) = 1
FROM pg_trigger WHERE tgname = 'trg_osr_ordens_evento_concluida' AND NOT tgisinternal
UNION ALL
SELECT 'fn_osr_notificacao_criar e enfileirar_conclusao são SECURITY DEFINER', count(*) = 2
FROM pg_proc WHERE proname IN ('fn_osr_notificacao_criar', 'fn_osr_eventos_enfileirar_conclusao') AND prosecdef
UNION ALL
SELECT 'preparar, concluir, reservar e resultado são SECURITY INVOKER', count(*) = 4
FROM pg_proc WHERE proname IN ('fn_osr_preparar_notificacao', 'fn_osr_notificacao_concluir',
                               'fn_osr_eventos_reservar', 'fn_osr_eventos_resultado') AND NOT prosecdef
UNION ALL
SELECT 'só service_role executa ' || f.assinatura,
       NOT has_function_privilege('authenticated', f.assinatura, 'EXECUTE')
       AND NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
       AND has_function_privilege('service_role', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_notificacao_concluir(uuid, text, text, text)'),
             ('public.fn_osr_eventos_reservar(integer)'),
             ('public.fn_osr_eventos_resultado(uuid, text, text)')) AS f(assinatura)
UNION ALL
SELECT 'ninguém executa o trigger de eventos',
       NOT has_function_privilege('authenticated', 'public.fn_osr_eventos_enfileirar_conclusao()', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.fn_osr_eventos_enfileirar_conclusao()', 'EXECUTE')
UNION ALL
SELECT 'authenticated (e não anon) executa ' || f.assinatura,
       has_function_privilege('authenticated', f.assinatura, 'EXECUTE')
       AND NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_preparar_notificacao(uuid)'),
             ('public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text)'), -- v2 (20261221_sistema_email_templates)
             ('public.fn_osr_email_valido(text)')) AS f(assinatura)
UNION ALL
SELECT 'fn_osr_email_valido aceita e recusa os casos esperados',
       public.fn_osr_email_valido('cliente@empresa.com.br')
       AND public.fn_osr_email_valido('nome.sobrenome+osr@x.io')
       AND NOT public.fn_osr_email_valido('cliente@empresa')
       AND NOT public.fn_osr_email_valido('cliente empresa@x.com')
       AND NOT public.fn_osr_email_valido('a@x.com; b@y.com')
       AND NOT coalesce(public.fn_osr_email_valido(NULL), false);

-- Informativo: fila de eventos e envios
SELECT 'osr_eventos' AS tabela, status, count(*) FROM public.osr_eventos GROUP BY status
UNION ALL
SELECT 'osr_notificacoes', status_envio, count(*) FROM public.osr_notificacoes GROUP BY status_envio
ORDER BY 1, 2;

-- ---------------------------------------------------------------------
-- 2. Simulação (admin real; tudo desfeito no ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  -- 2.x Como usuário (authenticated)
  DO $$
  DECLARE
    v_tenant  uuid := public.fn_tenant_atual();
    v_cliente uuid;
    v_osr     jsonb;
    v_ordem   uuid;
    v_item    uuid;
    v_prep    jsonb;
    v_res     jsonb;
  BEGIN
    SELECT id INTO v_cliente FROM public.log_clientes ORDER BY data_cadastro NULLS LAST, id LIMIT 1;
    IF v_cliente IS NULL THEN
      RAISE NOTICE '2.0 ok: (pulado) nenhum cliente cadastrado em log_clientes';
      RETURN;
    END IF;
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'cliente_id', v_cliente, 'observacoes', 'TESTE E4 (rollback)'),
      jsonb_build_array(jsonb_build_object('descricao', 'TESTE E4 cliente', 'origem_carcaca', 'CO', 'propriedade_carcaca', 'CLIENTE')));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT id INTO v_item FROM public.osr_itens WHERE ordem_id = v_ordem;

    -- 2.1 Prévia com a OSR aberta: bloqueada
    v_prep := public.fn_osr_preparar_notificacao(v_ordem);
    IF NOT (v_prep ->> 'pode_enviar')::boolean AND v_prep ->> 'bloqueio' ILIKE '%concluída%' THEN
      RAISE NOTICE '2.1 ok: prévia bloqueada com a OSR aberta (%)', v_prep ->> 'bloqueio';
    ELSE
      RAISE NOTICE '2.1 FALHOU: %', v_prep ->> 'bloqueio';
    END IF;

    -- 2.2 Envio com a OSR aberta: recusa
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-e4.com.br');
      RAISE NOTICE '2.2 FALHOU: criou notificação de OSR aberta';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.2 ok: %', SQLERRM;
    END;

    -- Condena o item (laudo + triagem) e conclui a OSR
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem, v_item, v_tenant || '/' || v_ordem || '/teste-e4-laudo.jpg', 'laudo.jpg', 'image/jpeg', 'LAUDO_DESCARTE', true);
    PERFORM public.fn_osr_condenar_triagem(v_item, 'Carcaça trincada');
    UPDATE public.osr_ordens SET status = 'Concluída', data_conclusao = now() WHERE id = v_ordem;

    -- 2.3 Conclusão gera o evento osr_concluida (admin lê a fila)
    IF (SELECT count(*) = 1 AND bool_and(status = 'PENDENTE')
        FROM public.osr_eventos WHERE ordem_id = v_ordem AND evento = 'osr_concluida') THEN
      RAISE NOTICE '2.3 ok: evento osr_concluida na fila';
    ELSE
      RAISE NOTICE '2.3 FALHOU: evento não enfileirado';
    END IF;

    -- 2.4 Prévia da OSR concluída: texto pt-BR com o descarte, sem custos
    v_prep := public.fn_osr_preparar_notificacao(v_ordem);
    IF (v_prep ->> 'pode_enviar')::boolean
       AND v_prep ->> 'texto' LIKE '%' || (v_prep -> 'ordem' ->> 'numero') || '%'
       AND v_prep ->> 'texto' LIKE '%motivo: Condenado na triagem: Carcaça trincada%'
       AND v_prep ->> 'texto_com_comprovante' LIKE '%comprovante de entrega%'
       AND v_prep ->> 'texto' NOT LIKE '%comprovante de entrega%'
       AND jsonb_array_length(v_prep -> 'resumo' -> 'descartados') = 1
       AND NOT (v_prep -> 'comprovante' ->> 'disponivel')::boolean
       AND NOT (v_prep ->> 'exige_motivo')::boolean
       AND v_prep::text !~* 'custo|R\$' THEN
      RAISE NOTICE '2.4 ok: prévia pronta (e-mail sugerido: %)', coalesce(v_prep ->> 'email_sugerido', 'nenhum no CRM');
    ELSE
      RAISE NOTICE '2.4 FALHOU: %', v_prep;
    END IF;

    -- 2.5 E-mail inválido
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@sem-dominio');
      RAISE NOTICE '2.5 FALHOU: aceitou e-mail inválido';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '2.5 ok: %', SQLERRM;
    END;

    -- 2.6 Incluir comprovante que ainda não foi gerado
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-e4.com.br', true);
      RAISE NOTICE '2.6 FALHOU: incluiu comprovante inexistente';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.6 ok: %', SQLERRM;
    END;

    -- 2.7 Envio criado como PENDENTE, com o payload do n8n
    v_res := public.fn_osr_notificacao_criar(v_ordem, '  Cliente@Teste-E4.com.br ');
    IF v_res ->> 'evento' = 'osr_notificar_cliente_email'
       AND v_res ->> 'destinatario' = 'cliente@teste-e4.com.br'
       AND NOT (v_res ->> 'reenvio')::boolean
       AND v_res::text !~* 'custo'
       AND (SELECT status_envio = 'PENDENTE' AND tenant_id = v_tenant AND enviado_por IS NOT NULL
            FROM public.osr_notificacoes WHERE id = (v_res ->> 'notificacao_id')::uuid) THEN
      RAISE NOTICE '2.7 ok: notificação PENDENTE para %', v_res ->> 'destinatario';
    ELSE
      RAISE NOTICE '2.7 FALHOU: %', v_res;
    END IF;

    -- 2.8 Clique duplo: segundo envio com um pendente
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-e4.com.br');
      RAISE NOTICE '2.8 FALHOU: criou dois envios pendentes';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '2.8 ok: %', SQLERRM;
    END;

    -- 2.9 Usuário não escreve direto no histórico
    BEGIN
      INSERT INTO public.osr_notificacoes (ordem_id, email_destinatario, assunto, texto)
      VALUES (v_ordem, 'x@teste-e4.com.br', 'x', 'x');
      RAISE NOTICE '2.9 FALHOU: inseriu direto em osr_notificacoes';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '2.9 ok: escrita direta recusada';
    END;

    -- 2.10 Usuário não confirma o próprio envio
    BEGIN
      PERFORM public.fn_osr_notificacao_concluir((v_res ->> 'notificacao_id')::uuid, 'ENVIADO');
      RAISE NOTICE '2.10 FALHOU: usuário marcou o envio como ENVIADO';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '2.10 ok: só a Edge Function (service_role) confirma o envio';
    END;
  END
  $$;

  -- 3.x Como a Edge Function (service_role)
  RESET ROLE;
  SET LOCAL ROLE service_role;
  DO $$
  DECLARE
    v_ordem   uuid;
    v_notif   uuid;
    v_evento  uuid;
    v_lote    jsonb;
    v_ev      jsonb;
  BEGIN
    SELECT id INTO v_ordem FROM public.osr_ordens WHERE observacoes = 'TESTE E4 (rollback)' ORDER BY criado_em DESC LIMIT 1;
    IF v_ordem IS NULL THEN
      RAISE NOTICE '3.0 ok: (pulado) sem OSR de teste';
      RETURN;
    END IF;
    SELECT id INTO v_notif FROM public.osr_notificacoes WHERE ordem_id = v_ordem AND status_envio = 'PENDENTE';

    -- 3.1 Confirmação do envio
    PERFORM public.fn_osr_notificacao_concluir(v_notif, 'enviado', 'msg-teste-e4');
    IF (SELECT status_envio = 'ENVIADO' AND enviado_em IS NOT NULL AND mensagem_id = 'msg-teste-e4'
        FROM public.osr_notificacoes WHERE id = v_notif) THEN
      RAISE NOTICE '3.1 ok: envio confirmado como ENVIADO';
    ELSE
      RAISE NOTICE '3.1 FALHOU: status não atualizado';
    END IF;

    -- 3.2 Envio já finalizado não muda de novo
    BEGIN
      PERFORM public.fn_osr_notificacao_concluir(v_notif, 'FALHA', NULL, 'x');
      RAISE NOTICE '3.2 FALHOU: alterou um envio finalizado';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '3.2 ok: %', SQLERRM;
    END;

    -- 3.3 Reserva da fila: o evento da OSR de teste vem com payload enxuto
    v_lote := public.fn_osr_eventos_reservar(100);
    SELECT e INTO v_ev FROM jsonb_array_elements(v_lote) e WHERE e -> 'payload' ->> 'ordem_id' = v_ordem::text;
    v_evento := (v_ev ->> 'id')::uuid;
    IF v_ev IS NOT NULL
       AND v_ev -> 'payload' ->> 'evento' = 'osr_concluida'
       AND (v_ev -> 'payload' -> 'totais' ->> 'itens_descarte')::integer = 1
       AND v_ev::text !~* 'custo'
       AND (SELECT status = 'PROCESSANDO' AND tentativas = 1 FROM public.osr_eventos WHERE id = v_evento) THEN
      RAISE NOTICE '3.3 ok: evento reservado (% no lote; URL do gatilho: %)',
        jsonb_array_length(v_lote), coalesce(v_ev ->> 'url', 'nenhuma, usa o secret de fallback');
    ELSE
      RAISE NOTICE '3.3 FALHOU: %', v_ev;
    END IF;

    -- 3.4 Falha na entrega: nova tentativa agendada
    PERFORM public.fn_osr_eventos_resultado(v_evento, 'FALHA', 'HTTP 500 (teste)');
    IF (SELECT status = 'FALHA' AND proxima_tentativa_em > now() AND ultimo_erro LIKE 'HTTP 500%'
        FROM public.osr_eventos WHERE id = v_evento) THEN
      RAISE NOTICE '3.4 ok: falha registrada e nova tentativa agendada';
    ELSE
      RAISE NOTICE '3.4 FALHOU: retentativa não agendada';
    END IF;

    -- 3.5 Evento em espera não volta no lote seguinte
    v_lote := public.fn_osr_eventos_reservar(100);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_lote) e WHERE (e ->> 'id')::uuid = v_evento) THEN
      RAISE NOTICE '3.5 ok: evento em espera fora do lote';
    ELSE
      RAISE NOTICE '3.5 FALHOU: evento reservado antes da hora';
    END IF;

    -- 3.6 Resultado de evento não reservado: recusa
    BEGIN
      PERFORM public.fn_osr_eventos_resultado(v_evento, 'ENVIADO');
      RAISE NOTICE '3.6 FALHOU: aceitou resultado de evento não reservado';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '3.6 ok: %', SQLERRM;
    END;
  END
  $$;

  -- 4.x Reenvio (authenticated)
  RESET ROLE;
  SET LOCAL ROLE authenticated;
  DO $$
  DECLARE
    v_ordem uuid;
    v_prep  jsonb;
    v_res   jsonb;
  BEGIN
    SELECT id INTO v_ordem FROM public.osr_ordens WHERE observacoes = 'TESTE E4 (rollback)' ORDER BY criado_em DESC LIMIT 1;
    IF v_ordem IS NULL THEN
      RAISE NOTICE '4.0 ok: (pulado) sem OSR de teste';
      RETURN;
    END IF;

    -- 4.1 Depois de ENVIADO a prévia pede motivo
    v_prep := public.fn_osr_preparar_notificacao(v_ordem);
    IF (v_prep ->> 'exige_motivo')::boolean AND NOT (v_prep ->> 'pendente')::boolean AND (v_prep ->> 'total_envios')::integer = 1 THEN
      RAISE NOTICE '4.1 ok: reenvio exige motivo';
    ELSE
      RAISE NOTICE '4.1 FALHOU: %', v_prep;
    END IF;

    -- 4.2 Reenvio sem motivo: recusa
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-e4.com.br', false, 'ok');
      RAISE NOTICE '4.2 FALHOU: reenviou sem motivo';
    EXCEPTION WHEN raise_exception THEN
      RAISE NOTICE '4.2 ok: %', SQLERRM;
    END;

    -- 4.3 Reenvio com motivo
    v_res := public.fn_osr_notificacao_criar(v_ordem, 'outro@teste-e4.com.br', false, 'Cliente pediu novo envio');
    IF (v_res ->> 'reenvio')::boolean AND v_res ->> 'reenvio_motivo' = 'Cliente pediu novo envio' THEN
      RAISE NOTICE '4.3 ok: reenvio criado com motivo';
    ELSE
      RAISE NOTICE '4.3 FALHOU: %', v_res;
    END IF;
  END
  $$;

  -- 5. Envio sem resposta (envelhece o pendente como service_role)
  RESET ROLE;
  SET LOCAL ROLE service_role;
  UPDATE public.osr_notificacoes n SET criado_em = now() - interval '11 minutes'
  FROM public.osr_ordens o
  WHERE o.id = n.ordem_id AND o.observacoes = 'TESTE E4 (rollback)' AND n.status_envio = 'PENDENTE';

  RESET ROLE;
  SET LOCAL ROLE authenticated;
  DO $$
  DECLARE
    v_ordem uuid;
    v_prep  jsonb;
  BEGIN
    SELECT id INTO v_ordem FROM public.osr_ordens WHERE observacoes = 'TESTE E4 (rollback)' ORDER BY criado_em DESC LIMIT 1;
    IF v_ordem IS NULL THEN
      RAISE NOTICE '5.0 ok: (pulado) sem OSR de teste';
      RETURN;
    END IF;

    -- 5.1 Pendente antigo não bloqueia a prévia
    v_prep := public.fn_osr_preparar_notificacao(v_ordem);
    IF NOT (v_prep ->> 'pendente')::boolean AND (v_prep ->> 'pode_enviar')::boolean THEN
      RAISE NOTICE '5.1 ok: pendente sem resposta não bloqueia a OSR';
    ELSE
      RAISE NOTICE '5.1 FALHOU: %', v_prep ->> 'bloqueio';
    END IF;

    -- 5.2 Novo envio marca o antigo como FALHA (tempo esgotado)
    PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-e4.com.br', false, 'Sem resposta do envio anterior');
    IF (SELECT count(*) FILTER (WHERE status_envio = 'FALHA' AND erro LIKE '%tempo esgotado%') = 1
               AND count(*) FILTER (WHERE status_envio = 'PENDENTE') = 1
        FROM public.osr_notificacoes WHERE ordem_id = v_ordem) THEN
      RAISE NOTICE '5.2 ok: envio antigo marcado como FALHA e novo pendente criado';
    ELSE
      RAISE NOTICE '5.2 FALHOU: pendente antigo não foi encerrado';
    END IF;

    RAISE NOTICE 'Fim da simulação';
  END
  $$;
ROLLBACK;
