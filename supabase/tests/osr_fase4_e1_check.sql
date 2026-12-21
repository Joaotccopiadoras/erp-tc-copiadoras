-- =====================================================================
-- Verificação de 20261218_osr_fase4_e1_seguranca.sql
-- Rodar no SQL Editor do Supabase DEPOIS de aplicar a migration.
-- Seções 1 e 2: somente leitura. Seção 3: simula usuários em transações
-- que terminam em ROLLBACK (nada é gravado). Esperado: ok = true.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
SELECT 'RLS ligada em ' || c.relname AS verificacao, c.relrowsecurity AS ok
FROM pg_class c
WHERE c.oid IN ('public.permissoes'::regclass, 'public.sistema_webhooks'::regclass,
                'public.osr_parametros'::regclass, 'public.osr_pdf_versoes'::regclass)
UNION ALL
SELECT 'permissoes: 4 policies novas e nenhuma "true"',
       count(*) = 4 AND bool_and(coalesce(qual, '') <> 'true' AND coalesce(with_check, '') <> 'true')
FROM pg_policies WHERE schemaname = 'public' AND tablename = 'permissoes'
UNION ALL
SELECT 'sistema_webhooks: 4 policies novas e nenhuma "true"',
       count(*) = 4 AND bool_and(coalesce(qual, '') <> 'true' AND coalesce(with_check, '') <> 'true')
FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sistema_webhooks'
UNION ALL
SELECT 'sistema_webhooks sem tenant_id', count(*) = 0 FROM public.sistema_webhooks WHERE tenant_id IS NULL
UNION ALL
SELECT 'trigger anti-lockout em permissoes', count(*) = 1
FROM pg_trigger WHERE tgname = 'trg_permissoes_protege_privilegios' AND NOT tgisinternal
UNION ALL
SELECT 'cada empresa com ao menos 1 admin', bool_and(admins > 0)
FROM (SELECT tenant_id, count(*) FILTER (WHERE coalesce(is_admin, false)) AS admins
      FROM public.permissoes WHERE tenant_id IS NOT NULL GROUP BY tenant_id) t
UNION ALL
SELECT 'osr_parametros: uma linha por empresa',
       (SELECT count(*) FROM public.osr_parametros) = (SELECT count(*) FROM public.empresas_saas)
UNION ALL
SELECT 'anon sem acesso a ' || t.tabela,
       NOT has_table_privilege('anon', t.tabela, 'SELECT')
FROM (VALUES ('public.permissoes'), ('public.sistema_webhooks'),
             ('public.osr_parametros'), ('public.osr_pdf_versoes')) AS t(tabela)
UNION ALL
SELECT 'anon sem EXECUTE em ' || f.assinatura,
       NOT has_function_privilege('anon', f.assinatura, 'EXECUTE')
FROM (VALUES ('public.fn_osr_registrar_pdf(uuid, text, text)'),
             ('public.fn_osr_pdfs_aplicar_retencao(integer, integer)'),
             ('public.fn_osr_salvar_ficha_tecnica(uuid, jsonb, jsonb)'),
             ('public.fn_osr_parametros()'),
             ('public.fn_is_admin_atual()')) AS f(assinatura);

-- ---------------------------------------------------------------------
-- 2. Informativo (sem ok): usuários pendentes, sem empresa. Um admin
--    os "assume" ao editar em Configurações > Segurança.
-- ---------------------------------------------------------------------
SELECT id, email, email_auth, nome, criado_em
FROM public.permissoes
WHERE tenant_id IS NULL
ORDER BY criado_em;

-- Backfill do histórico de PDFs
SELECT via, count(*) AS versoes, count(*) FILTER (WHERE removido_em IS NULL) AS ativas
FROM public.osr_pdf_versoes GROUP BY via ORDER BY via;

-- ---------------------------------------------------------------------
-- 3. Simulações (trocam o papel para authenticated com o e-mail no JWT)
--    Os blocos usam um admin e um usuário comum reais da mesma empresa.
-- ---------------------------------------------------------------------

-- 3.1 Usuário COMUM não se promove a admin e não cadastra webhook
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE NOT coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;

  WITH upd AS (
    UPDATE public.permissoes SET is_admin = true
    WHERE lower(coalesce(email_auth, email)) = lower(auth.jwt() ->> 'email')
    RETURNING 1)
  SELECT '3.1 comum não se promove (0 linhas)' AS verificacao, count(*) = 0 AS ok FROM upd;

  WITH upd AS (UPDATE public.sistema_webhooks SET url = 'https://atacante.example/x' RETURNING 1)
  SELECT '3.1 comum não altera webhooks (0 linhas)', count(*) = 0 FROM upd;

  SELECT '3.1 comum não vê custos', NOT public.fn_osr_pode_ver_custos()
  WHERE NOT EXISTS (SELECT 1 FROM public.permissoes
                    WHERE lower(coalesce(email_auth, email)) = lower(auth.jwt() ->> 'email') AND acesso_financeiro);
ROLLBACK;

-- 3.2 Admin não altera os próprios privilégios (espera o erro do trigger)
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;
  DO $$
  BEGIN
    UPDATE public.permissoes SET acesso_financeiro = NOT coalesce(acesso_financeiro, false)
    WHERE lower(coalesce(email_auth, email)) = lower(auth.jwt() ->> 'email');
    RAISE NOTICE '3.2 FALHOU: o admin alterou os próprios privilégios';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '3.2 ok: %', SQLERRM;
  END
  $$;
ROLLBACK;

-- 3.3 O último admin não pode ser removido (como superusuário: só o trigger atua)
BEGIN;
  DO $$
  DECLARE
    v_tenant uuid;
  BEGIN
    SELECT tenant_id INTO v_tenant FROM public.permissoes
    WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
    -- rebaixa todos menos um, depois tenta o último
    UPDATE public.permissoes SET is_admin = false
    WHERE tenant_id = v_tenant AND coalesce(is_admin, false)
      AND id <> (SELECT id FROM public.permissoes WHERE tenant_id = v_tenant AND coalesce(is_admin, false) LIMIT 1);
    UPDATE public.permissoes SET is_admin = false WHERE tenant_id = v_tenant AND coalesce(is_admin, false);
    RAISE NOTICE '3.3 FALHOU: a empresa ficou sem administrador';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '3.3 ok: %', SQLERRM;
  END
  $$;
ROLLBACK;

-- 3.4 Ficha técnica: validações da RPC (espera os erros, nada gravado)
BEGIN;
  SELECT set_config('request.jwt.claims', json_build_object('email', coalesce(email_auth, email), 'role', 'authenticated')::text, true)
  FROM public.permissoes WHERE coalesce(is_admin, false) AND tenant_id IS NOT NULL LIMIT 1;
  SET LOCAL ROLE authenticated;
  DO $$
  DECLARE
    v_prod uuid;
  BEGIN
    SELECT id INTO v_prod FROM public.log_produtos LIMIT 1;
    BEGIN
      PERFORM public.fn_osr_salvar_ficha_tecnica(NULL,
        jsonb_build_object('produto_origem_id', v_prod, 'produto_final_id', v_prod), '[]'::jsonb);
      RAISE NOTICE '3.4a FALHOU: aceitou carcaça = produto final';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '3.4a ok: %', SQLERRM;
    END;
    BEGIN
      PERFORM public.fn_osr_salvar_ficha_tecnica(NULL,
        jsonb_build_object('produto_origem_id', v_prod, 'produto_final_id', gen_random_uuid()),
        jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade_prevista', 0)));
      RAISE NOTICE '3.4b FALHOU: aceitou quantidade zero';
    EXCEPTION WHEN invalid_parameter_value THEN
      RAISE NOTICE '3.4b ok: %', SQLERRM;
    END;
  END
  $$;
ROLLBACK;
-- Os resultados de 3.2 a 3.4 aparecem em "Messages"/"Notices": todos devem começar com "ok".
