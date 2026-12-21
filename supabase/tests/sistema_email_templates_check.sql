-- =====================================================================
-- Verificação de 20261221_sistema_email_templates.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seção 1: somente leitura (esperado: ok = true em todas as linhas).
-- Seção 2: simulação com um admin real (e trechos como service_role, o
--   papel da Edge Function), numa transação que termina em ROLLBACK
--   (nada é gravado, inclusive o modelo de e-mail da empresa). Resultado
--   em "Messages": tudo começa com "ok". O ROLLBACK não devolve o número
--   usado (numero_osr avança).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'sistema_email_templates com RLS' AS verificacao,
       coalesce((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.sistema_email_templates'::regclass), false) AS ok
UNION ALL
SELECT 'anon sem acesso a sistema_email_templates',
       NOT has_table_privilege('anon', 'public.sistema_email_templates', 'SELECT')
       AND NOT has_table_privilege('anon', 'public.sistema_email_templates', 'INSERT')
UNION ALL
SELECT 'policies: leitura da empresa e escrita só de admin', count(*) = 4
       AND bool_and(CASE WHEN cmd = 'SELECT' THEN qual NOT LIKE '%fn_is_admin_atual%'
                         ELSE coalesce(qual, with_check) LIKE '%fn_is_admin_atual%' END)
FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sistema_email_templates'
UNION ALL
SELECT 'UNIQUE (tenant_id, evento)', count(*) = 1
FROM pg_constraint WHERE conname = 'sistema_email_templates_uk' AND contype = 'u'
UNION ALL
SELECT 'trigger trg_sistema_email_templates_carimbar', count(*) = 1
FROM pg_trigger WHERE tgname = 'trg_sistema_email_templates_carimbar' AND NOT tgisinternal
UNION ALL
SELECT 'osr_notificacoes.texto_editado', count(*) = 1
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'osr_notificacoes' AND column_name = 'texto_editado'
UNION ALL
SELECT 'fn_osr_notificacao_criar v1 (5 parâmetros) removida',
       to_regprocedure('public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean)') IS NULL
UNION ALL
SELECT 'authenticated (e não anon) executa ' || f.assinatura,
       has_function_privilege('authenticated', f.assinatura, 'EXECUTE')
       AND NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text)'),
             ('public.fn_osr_preparar_notificacao(uuid)'),
             ('public.fn_email_template_padrao(text)'),
             ('public.fn_email_template_renderizar(text, jsonb)')) AS f(assinatura)
UNION ALL
SELECT 'fn_osr_notificacao_criar continua SECURITY DEFINER',
       (SELECT prosecdef FROM pg_proc
        WHERE oid = 'public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text)'::regprocedure)
UNION ALL
SELECT 'padrão do evento osr_notificar_cliente_email e NULL para evento sem modelo',
       public.fn_email_template_padrao('osr_notificar_cliente_email') ->> 'corpo' LIKE '%{{bloco_descartados}}%'
       AND public.fn_email_template_padrao('evento_inexistente') IS NULL
UNION ALL
SELECT 'renderização: troca variáveis, mantém desconhecidas e remove linhas vazias sobrando',
       public.fn_email_template_renderizar(E'Olá {{a}} {{x}}\n\n{{vazio}}\n\n\nFim', '{"a": "Ana", "vazio": ""}')
       = E'Olá Ana {{x}}\n\nFim';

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
    v_cliente uuid;
    v_osr     jsonb;
    v_ordem   uuid;
    v_item    uuid;
    v_prep    jsonb;
    v_res     jsonb;
  BEGIN
    -- 2.1 Admin grava o modelo da empresa (o carimbo vem do trigger)
    DELETE FROM public.sistema_email_templates WHERE evento = 'osr_notificar_cliente_email';
    INSERT INTO public.sistema_email_templates (evento, assunto_template, corpo_template)
    VALUES ('osr_notificar_cliente_email', 'Aviso {{ordem_numero}} - {{empresa_nome}}',
            E'Prezado {{cliente_nome}},\n\n{{ordem_numero}} pronta em {{data_conclusao}}.\n\n'
            || E'{{bloco_entregues}}\n\n{{bloco_descartados}}\n\n{{linha_comprovante}}\n\n{{desconhecida}}');
    IF (SELECT tenant_id = v_tenant AND atualizado_por IS NOT NULL
        FROM public.sistema_email_templates WHERE evento = 'osr_notificar_cliente_email') THEN
      RAISE NOTICE '2.1 ok: modelo gravado pela empresa do admin, com atualizado_por';
    ELSE
      RAISE NOTICE '2.1 FALHOU: tenant ou carimbo incorretos';
    END IF;

    -- 2.2 Um modelo por empresa e evento
    BEGIN
      INSERT INTO public.sistema_email_templates (evento, assunto_template, corpo_template)
      VALUES ('osr_notificar_cliente_email', 'x', 'x');
      RAISE NOTICE '2.2 FALHOU: aceitou dois modelos para o mesmo evento';
    EXCEPTION WHEN unique_violation THEN
      RAISE NOTICE '2.2 ok: modelo duplicado recusado';
    END;

    -- 2.3 Assunto com quebra de linha
    BEGIN
      UPDATE public.sistema_email_templates SET assunto_template = E'Linha 1\nLinha 2'
      WHERE evento = 'osr_notificar_cliente_email';
      RAISE NOTICE '2.3 FALHOU: aceitou assunto com quebra de linha';
    EXCEPTION WHEN check_violation THEN
      RAISE NOTICE '2.3 ok: assunto em uma linha só';
    END;

    SELECT id INTO v_cliente FROM public.log_clientes ORDER BY data_cadastro NULLS LAST, id LIMIT 1;
    IF v_cliente IS NULL THEN
      RAISE NOTICE '2.4 ok: (pulado) nenhum cliente cadastrado em log_clientes';
      RETURN;
    END IF;
    v_osr := public.fn_osr_abrir_ordem(
      jsonb_build_object('prioridade', 'Normal', 'cliente_id', v_cliente, 'observacoes', 'TESTE TEMPLATES (rollback)'),
      jsonb_build_array(jsonb_build_object('descricao', 'TESTE templates', 'origem_carcaca', 'CO', 'propriedade_carcaca', 'CLIENTE')));
    v_ordem := (v_osr ->> 'id')::uuid;
    SELECT id INTO v_item FROM public.osr_itens WHERE ordem_id = v_ordem;
    INSERT INTO public.osr_anexos (ordem_id, item_id, storage_path, nome_arquivo, mime_type, categoria, exibir_para_cliente)
    VALUES (v_ordem, v_item, v_tenant || '/' || v_ordem || '/teste-templates-laudo.jpg', 'laudo.jpg', 'image/jpeg', 'LAUDO_DESCARTE', true);
    PERFORM public.fn_osr_condenar_triagem(v_item, 'Carcaça trincada');
    UPDATE public.osr_ordens SET status = 'Concluída', data_conclusao = now() WHERE id = v_ordem;

    -- 2.4 Prévia com o modelo da empresa
    v_prep := public.fn_osr_preparar_notificacao(v_ordem);
    IF (v_prep ->> 'template_personalizado')::boolean
       AND v_prep ->> 'assunto' = 'Aviso ' || (v_prep -> 'ordem' ->> 'numero') || ' - ' || (v_prep ->> 'empresa')
       AND v_prep ->> 'texto' LIKE 'Prezado %'
       AND v_prep ->> 'texto' LIKE '%motivo: Condenado na triagem: Carcaça trincada%'
       AND v_prep ->> 'texto' LIKE '%{{desconhecida}}%'
       AND v_prep ->> 'texto' NOT LIKE '%{{%entregues}}%'
       AND v_prep ->> 'texto' NOT LIKE '%comprovante de entrega%'
       AND v_prep ->> 'texto_com_comprovante' LIKE '%comprovante de entrega%'
       AND v_prep ->> 'texto' !~ E'\n\n\n' THEN
      RAISE NOTICE '2.4 ok: prévia renderizada com o modelo da empresa (variável desconhecida mantida)';
    ELSE
      RAISE NOTICE '2.4 FALHOU: %', v_prep;
    END IF;

    -- 2.5 Assunto editado acima do limite
    BEGIN
      PERFORM public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-tpl.com.br', false, NULL, false, repeat('A', 201));
      RAISE NOTICE '2.5 FALHOU: aceitou assunto com 201 caracteres';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '2.5 ok: %', SQLERRM;
    END;

    -- 2.6 Envio sem edição: grava o texto renderizado, texto_editado = false
    v_res := public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-tpl.com.br');
    IF NOT (v_res ->> 'texto_editado')::boolean
       AND (SELECT assunto = v_prep ->> 'assunto' AND texto = v_prep ->> 'texto' AND NOT texto_editado
            FROM public.osr_notificacoes WHERE id = (v_res ->> 'notificacao_id')::uuid) THEN
      RAISE NOTICE '2.6 ok: envio sem edição grava o texto do modelo';
    ELSE
      RAISE NOTICE '2.6 FALHOU: %', v_res;
    END IF;
  END
  $$;

  -- 3. A Edge Function (service_role) registra a falha do primeiro envio
  RESET ROLE;
  SET LOCAL ROLE service_role;
  SELECT public.fn_osr_notificacao_concluir(n.id, 'FALHA', NULL, 'Teste de modelo de e-mail')
  FROM public.osr_notificacoes n JOIN public.osr_ordens o ON o.id = n.ordem_id
  WHERE o.observacoes = 'TESTE TEMPLATES (rollback)' AND n.status_envio = 'PENDENTE';

  RESET ROLE;
  SET LOCAL ROLE authenticated;
  DO $$
  DECLARE
    v_ordem uuid;
    v_res   jsonb;
    v_prep  jsonb;
  BEGIN
    SELECT id INTO v_ordem FROM public.osr_ordens WHERE observacoes = 'TESTE TEMPLATES (rollback)' ORDER BY criado_em DESC LIMIT 1;
    IF v_ordem IS NULL THEN
      RAISE NOTICE '4.0 ok: (pulado) sem OSR de teste';
    ELSE
      -- 4.1 Envio com a prévia editada: o histórico guarda exatamente o enviado
      v_res := public.fn_osr_notificacao_criar(v_ordem, 'cliente@teste-tpl.com.br', false, NULL, false,
                                               '  Assunto   editado ', E'Texto editado\r\nsegunda linha  ');
      IF (v_res ->> 'texto_editado')::boolean
         AND v_res ->> 'assunto' = 'Assunto editado'
         AND v_res ->> 'texto_base' = E'Texto editado\nsegunda linha'
         AND (SELECT assunto = 'Assunto editado' AND texto = E'Texto editado\nsegunda linha' AND texto_editado
              FROM public.osr_notificacoes WHERE id = (v_res ->> 'notificacao_id')::uuid) THEN
        RAISE NOTICE '4.1 ok: texto editado enviado e gravado no histórico';
      ELSE
        RAISE NOTICE '4.1 FALHOU: %', v_res;
      END IF;
    END IF;

    -- 4.2 "Restaurar padrão" (apaga o modelo): volta ao texto padrão
    DELETE FROM public.sistema_email_templates WHERE evento = 'osr_notificar_cliente_email';
    IF v_ordem IS NOT NULL THEN
      v_prep := public.fn_osr_preparar_notificacao(v_ordem);
      IF NOT (v_prep ->> 'template_personalizado')::boolean AND v_prep ->> 'texto' LIKE 'Olá, %' THEN
        RAISE NOTICE '4.2 ok: sem modelo da empresa, vale o texto padrão';
      ELSE
        RAISE NOTICE '4.2 FALHOU: %', v_prep ->> 'texto';
      END IF;
    END IF;
  END
  $$;

  -- 5. Usuário que não é admin não grava modelo (pulado se não houver)
  RESET ROLE;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(p.email_auth, p.email), 'role', 'authenticated')::text, true)
  FROM public.permissoes p
  WHERE NOT coalesce(p.is_admin, false)
    AND p.tenant_id = (SELECT tenant_id FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1)
  LIMIT 1;
  SET LOCAL ROLE authenticated;
  DO $$
  BEGIN
    IF public.fn_is_admin_atual() THEN
      RAISE NOTICE '5.1 ok: (pulado) nenhum usuário não admin nesta empresa';
      RETURN;
    END IF;
    BEGIN
      INSERT INTO public.sistema_email_templates (evento, assunto_template, corpo_template)
      VALUES ('osr_notificar_cliente_email', 'x', 'x');
      RAISE NOTICE '5.1 FALHOU: usuário comum gravou modelo de e-mail';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE '5.1 ok: só administrador grava o modelo';
    END;
    RAISE NOTICE 'Fim da simulação';
  END
  $$;
ROLLBACK;
