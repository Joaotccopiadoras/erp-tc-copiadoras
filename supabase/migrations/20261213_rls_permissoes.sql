-- =====================================================================
-- Migration: 20261213_rls_permissoes
-- Objetivo : Habilitar e endurecer a RLS da tabela public.permissoes.
--
-- Problema corrigido:
--   * permissoes estava com RLS DESLIGADA (as policies existentes não
--     tinham efeito) e, mesmo ligadas, permitiam a qualquer usuário
--     autenticado fazer UPDATE is_admin = true (escalonamento de
--     privilégio) e ler usuários de todos os tenants.
--   * get_email_by_username (SECURITY DEFINER) era executável por anon,
--     permitindo enumerar e-mails a partir do nome de usuário.
--
-- ANTES DE APLICAR: rode supabase/tests/rls_permissoes_check.sql (seção 1)
-- e confirme que não há linhas com tenant_id nulo e que cada tenant tem
-- ao menos um administrador.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1. Funções auxiliares (SECURITY DEFINER para evitar recursão de RLS)
--    Casam o e-mail do JWT com permissoes.email OU permissoes.email_auth,
--    mesma regra usada hoje no frontend.
-- ---------------------------------------------------------------------
  CREATE OR REPLACE FUNCTION public.fn_tenant_atual()
  RETURNS uuid
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path = public
  AS $$
    SELECT p.tenant_id
    FROM public.permissoes p
    WHERE lower(p.email)      = lower(auth.jwt() ->> 'email')
      OR lower(p.email_auth) = lower(auth.jwt() ->> 'email')
    ORDER BY p.is_admin DESC NULLS LAST
    LIMIT 1;
  $$;

  CREATE OR REPLACE FUNCTION public.fn_is_admin_atual()
  RETURNS boolean
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path = public
  AS $$
    SELECT COALESCE((
      SELECT p.is_admin
      FROM public.permissoes p
      WHERE lower(p.email)      = lower(auth.jwt() ->> 'email')
        OR lower(p.email_auth) = lower(auth.jwt() ->> 'email')
      ORDER BY p.is_admin DESC NULLS LAST
      LIMIT 1
    ), false);
  $$;

  REVOKE ALL ON FUNCTION public.fn_tenant_atual()   FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION public.fn_is_admin_atual() FROM PUBLIC, anon;
  GRANT EXECUTE ON FUNCTION public.fn_tenant_atual()   TO authenticated;
  GRANT EXECUTE ON FUNCTION public.fn_is_admin_atual() TO authenticated;

-- ---------------------------------------------------------------------
-- 2. Remove as policies permissivas atuais
-- ---------------------------------------------------------------------
DROP POLICY IF EXISTS "Permitir atualização para logados"           ON public.permissoes;
DROP POLICY IF EXISTS "Acesso total a permissoes para autenticados" ON public.permissoes;
DROP POLICY IF EXISTS "Permitir deleção para logados"               ON public.permissoes;
DROP POLICY IF EXISTS "Permitir inserção para logados"              ON public.permissoes;
DROP POLICY IF EXISTS "Permitir leitura para logados"               ON public.permissoes;

-- ---------------------------------------------------------------------
-- 3. Liga a RLS
-- ---------------------------------------------------------------------
ALTER TABLE public.permissoes ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------
-- 4. Novas policies (somente authenticated)
-- ---------------------------------------------------------------------

-- Leitura: a própria linha ou linhas do mesmo tenant
CREATE POLICY permissoes_select_proprio_tenant
  ON public.permissoes
  FOR SELECT
  TO authenticated
  USING (
    lower(email)      = lower(auth.jwt() ->> 'email')
    OR lower(email_auth) = lower(auth.jwt() ->> 'email')
    OR tenant_id = public.fn_tenant_atual()
  );

-- Atualização: apenas administrador do mesmo tenant
-- (WITH CHECK impede mover o usuário para outro tenant)
CREATE POLICY permissoes_update_admin_tenant
  ON public.permissoes
  FOR UPDATE
  TO authenticated
  USING (
    public.fn_is_admin_atual()
    AND tenant_id = public.fn_tenant_atual()
  )
  WITH CHECK (
    public.fn_is_admin_atual()
    AND tenant_id = public.fn_tenant_atual()
  );

-- Exclusão: apenas administrador do mesmo tenant
CREATE POLICY permissoes_delete_admin_tenant
  ON public.permissoes
  FOR DELETE
  TO authenticated
  USING (
    public.fn_is_admin_atual()
    AND tenant_id = public.fn_tenant_atual()
  );

-- Inserção:
--   a) administrador cadastrando usuário no próprio tenant; ou
--   b) auto-cadastro do usuário recém-criado (fluxo atual de
--      adicionarUsuario após auth.signUp), SEM nenhum privilégio.
CREATE POLICY permissoes_insert_admin_ou_autocadastro
  ON public.permissoes
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (
      public.fn_is_admin_atual()
      AND tenant_id = public.fn_tenant_atual()
    )
    OR (
      lower(email_auth) = lower(auth.jwt() ->> 'email')
      AND COALESCE(is_admin, false)           = false
      AND COALESCE(acesso_financeiro, false)  = false
      AND COALESCE(pode_editar_os, false)     = false
      AND COALESCE(pode_ver_dp_global, false) = false
    )
  );

-- ---------------------------------------------------------------------
-- 5. Remove qualquer acesso anônimo à tabela
-- ---------------------------------------------------------------------
REVOKE ALL ON public.permissoes FROM anon;

-- ---------------------------------------------------------------------
-- 6. Fecha a enumeração de e-mails (login já é por e-mail real)
-- ---------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.get_email_by_username(text) FROM PUBLIC, anon;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência):
--   BEGIN;
--   DROP POLICY IF EXISTS permissoes_select_proprio_tenant         ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_update_admin_tenant           ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_delete_admin_tenant           ON public.permissoes;
--   DROP POLICY IF EXISTS permissoes_insert_admin_ou_autocadastro  ON public.permissoes;
--   ALTER TABLE public.permissoes DISABLE ROW LEVEL SECURITY;
--   GRANT EXECUTE ON FUNCTION public.get_email_by_username(text) TO anon;
--   COMMIT;
-- =====================================================================
