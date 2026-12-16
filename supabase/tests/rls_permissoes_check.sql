-- =====================================================================
-- Checagens da migration 20261213_rls_permissoes
-- Executar manualmente no SQL Editor do Supabase (staging primeiro).
-- Substitua os e-mails/UUIDs entre <...> por valores reais.
-- =====================================================================

-- ---------------------------------------------------------------------
-- SEÇÃO 1 — PRÉ-CHECAGENS (rodar ANTES de aplicar a migration)
-- ---------------------------------------------------------------------

-- 1.1 Linhas sem tenant_id (esperado: 0; se > 0, fazer backfill antes)
SELECT count(*) AS sem_tenant
FROM public.permissoes
WHERE tenant_id IS NULL;

-- 1.2 Administradores por tenant (esperado: >= 1 para cada tenant)
SELECT tenant_id, count(*) FILTER (WHERE is_admin) AS admins, count(*) AS usuarios
FROM public.permissoes
GROUP BY tenant_id
ORDER BY tenant_id;

-- 1.3 E-mails repetidos entre linhas (podem gerar ambiguidade no casamento)
SELECT lower(coalesce(email_auth, email)) AS login, count(*)
FROM public.permissoes
GROUP BY 1
HAVING count(*) > 1;

-- 1.4 GRANTs atuais da tabela
SELECT grantee, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public' AND table_name = 'permissoes'
ORDER BY grantee, privilege_type;

-- 1.5 Dependências de get_email_by_username (esperado: nenhuma chamada no banco)
SELECT p.proname
FROM pg_proc p
WHERE p.prosrc ILIKE '%get_email_by_username%'
  AND p.proname <> 'get_email_by_username';

-- ---------------------------------------------------------------------
-- SEÇÃO 2 — VALIDAÇÃO (rodar DEPOIS de aplicar a migration)
-- Cada bloco roda em transação e termina com ROLLBACK: nada é gravado.
-- ---------------------------------------------------------------------

-- 2.1 RLS ligada e policies novas presentes
SELECT relrowsecurity AS rls_ligada
FROM pg_class WHERE oid = 'public.permissoes'::regclass;

SELECT policyname, cmd, roles
FROM pg_policies
WHERE schemaname = 'public' AND tablename = 'permissoes';

-- 2.2 Usuário COMUM: não consegue se promover a admin
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_comum>","role":"authenticated"}';

  -- esperado: UPDATE 0
  UPDATE public.permissoes SET is_admin = true
  WHERE lower(email) = lower('<email_usuario_comum>')
     OR lower(email_auth) = lower('<email_usuario_comum>');

  -- esperado: somente linhas do próprio tenant
  SELECT DISTINCT tenant_id FROM public.permissoes;

  -- esperado: DELETE 0
  DELETE FROM public.permissoes WHERE id = '<uuid_outro_usuario>';
ROLLBACK;

-- 2.3 ADMIN: edita usuário do próprio tenant, não enxerga outro tenant
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_admin>","role":"authenticated"}';

  -- esperado: UPDATE 1
  UPDATE public.permissoes SET departamento = departamento
  WHERE id = '<uuid_usuario_mesmo_tenant>';

  -- esperado: UPDATE 0
  UPDATE public.permissoes SET departamento = departamento
  WHERE id = '<uuid_usuario_outro_tenant>';

  -- esperado: ERRO (WITH CHECK) ao tentar mover para outro tenant
  -- UPDATE public.permissoes SET tenant_id = '<uuid_outro_tenant>'
  -- WHERE id = '<uuid_usuario_mesmo_tenant>';
ROLLBACK;

-- 2.4 Auto-cadastro: não pode se inserir como admin
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"teste.rls@sistema.local","role":"authenticated"}';

  -- esperado: ERRO "new row violates row-level security policy"
  INSERT INTO public.permissoes (email, email_auth, nome_usuario, is_admin)
  VALUES ('teste@empresa.com.br', 'teste.rls@sistema.local', 'teste.rls', true);
ROLLBACK;

BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"teste.rls@sistema.local","role":"authenticated"}';

  -- esperado: INSERT 1 (fluxo atual de adicionarUsuario continua funcionando)
  INSERT INTO public.permissoes (email, email_auth, nome_usuario, is_admin, acesso_financeiro, departamento, perfil_operacional)
  VALUES ('teste@empresa.com.br', 'teste.rls@sistema.local', 'teste.rls', false, false, 'Geral', 'Nenhum');
ROLLBACK;

-- 2.5 ANON: sem acesso à tabela nem à função de enumeração
BEGIN;
  SET LOCAL ROLE anon;
  -- esperado: ERRO "permission denied for table permissoes"
  SELECT count(*) FROM public.permissoes;
ROLLBACK;

BEGIN;
  SET LOCAL ROLE anon;
  -- esperado: ERRO "permission denied for function get_email_by_username"
  SELECT public.get_email_by_username('admin');
ROLLBACK;
