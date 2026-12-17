-- =====================================================================
-- Checagens da migration 20261217_osr_fase2
-- Executar manualmente no SQL Editor do Supabase (staging primeiro).
-- Substitua os valores entre <...> por dados reais.
-- Todos os blocos de validação terminam em ROLLBACK: nada é gravado.
-- =====================================================================

-- ---------------------------------------------------------------------
-- SEÇÃO 1 — PRÉ-CHECAGENS (rodar ANTES de aplicar a migration)
-- ---------------------------------------------------------------------

-- 1.1 Funções das fases anteriores (esperado: 3 linhas)
SELECT proname FROM pg_proc
WHERE proname IN ('fn_tenant_atual', 'fn_osr_abrir_ordem', 'fn_osr_finalizar_item');

-- 1.2 OSR canceladas sem motivo (receberão o motivo padrão antes do CHECK)
SELECT count(*) AS canceladas_sem_motivo FROM public.osr_ordens WHERE status = 'Cancelada';

-- 1.3 Bucket já existente? (a migration faz upsert e força privado)
SELECT id, public FROM storage.buckets WHERE id = 'osr-anexos';

-- ---------------------------------------------------------------------
-- SEÇÃO 2 — ESTRUTURA (rodar DEPOIS de aplicar a migration)
-- ---------------------------------------------------------------------

-- 2.1 RLS ligada nas tabelas novas (esperado: true nas duas)
SELECT relname, relrowsecurity
FROM pg_class
WHERE oid IN ('public.osr_apontamentos_tempo'::regclass, 'public.osr_anexos'::regclass);

-- 2.2 Policies das tabelas novas (esperado: 4 em cada) e do Storage (esperado: 3)
SELECT schemaname, tablename, policyname, cmd, roles
FROM pg_policies
WHERE tablename IN ('osr_apontamentos_tempo', 'osr_anexos')
   OR (schemaname = 'storage' AND policyname LIKE 'osr_anexos_storage_%')
ORDER BY schemaname, tablename, cmd;

-- 2.3 Colunas novas (esperado: 6 linhas)
SELECT table_name, column_name, data_type, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND (table_name, column_name) IN (
    ('osr_ordens', 'motivo_cancelamento'), ('osr_ordens', 'cancelado_em'), ('osr_ordens', 'cancelado_por'),
    ('osr_ordens', 'observacoes_tecnicas'), ('osr_itens', 'observacoes_tecnicas'), ('osr_ativos', 'propriedade_carcaca')
  );

-- 2.4 Bucket privado (esperado: public = false, limite 10485760)
SELECT id, public, file_size_limit, allowed_mime_types FROM storage.buckets WHERE id = 'osr-anexos';

-- 2.5 Grants: anon sem acesso às tabelas novas e à view (esperado: 0 linhas)
SELECT table_name, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public' AND grantee = 'anon'
  AND table_name IN ('osr_apontamentos_tempo', 'osr_anexos', 'vw_osr_ordens_busca');

-- ---------------------------------------------------------------------
-- SEÇÃO 3 — ANON BLOQUEADO
-- ---------------------------------------------------------------------

-- 3.1 esperado: ERRO "permission denied for table osr_apontamentos_tempo"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT count(*) FROM public.osr_apontamentos_tempo;
ROLLBACK;

-- 3.2 esperado: ERRO "permission denied for function fn_osr_cancelar_ordem"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT public.fn_osr_cancelar_ordem(gen_random_uuid(), 'teste anon');
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 4 — FLUXO COMPLETO COMO USUÁRIO DO TENANT A (tudo em ROLLBACK)
--   <tecnico_id>: rh_colaboradores com sigla cadastrada
-- ---------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  -- 4.1 Abertura com propriedade da carcaça (esperado: {id, numero_osr})
  -- O id da OSR de teste fica numa variável da transação (osr.teste_id)
  SELECT set_config('osr.teste_id', public.fn_osr_abrir_ordem(
    jsonb_build_object('tecnico_id', '<tecnico_id>', 'prioridade', 'Normal'),
    jsonb_build_array(
      jsonb_build_object('descricao', 'Toner teste F2 A', 'origem_carcaca', 'OR', 'propriedade_carcaca', 'CLIENTE',
                         'cliente_origem_id', null, 'gerar_numero_serie', false),
      jsonb_build_object('descricao', 'Toner teste F2 B', 'origem_carcaca', 'CO', 'gerar_numero_serie', false)
    )
  ) ->> 'id', true) AS ordem_teste;

  -- esperado: CLIENTE e EMPRESA (padrão)
  SELECT a.descricao, a.propriedade_carcaca
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid ORDER BY a.descricao;

  -- 4.2 Adicionar item (esperado: 1)
  SELECT public.fn_osr_adicionar_itens(current_setting('osr.teste_id')::uuid,
    jsonb_build_array(jsonb_build_object('descricao', 'Toner teste F2 C', 'origem_carcaca', 'OR')));

  -- 4.3 Remover item pendente (esperado: sucesso; ativo fica 'Disponível')
  SELECT public.fn_osr_remover_item(i.id)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'Toner teste F2 C';

  -- 4.4 Cronômetro: iniciar duas vezes devolve o MESMO apontamento (idempotente)
  SELECT public.fn_osr_cronometro_iniciar(i.id) AS primeiro, public.fn_osr_cronometro_iniciar(i.id) AS segundo
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'Toner teste F2 A';

  -- 4.5 Item com apontamento não pode ser removido (esperado: ERRO "já tem tempo apontado")
  SAVEPOINT sp_remover;
  SELECT public.fn_osr_remover_item(i.id)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'Toner teste F2 A';
  ROLLBACK TO SAVEPOINT sp_remover;

  -- 4.6 Cancelamento sem motivo (esperado: ERRO "mínimo de 5 caracteres")
  SAVEPOINT sp_cancel;
  SELECT public.fn_osr_cancelar_ordem(current_setting('osr.teste_id')::uuid, 'abc');
  ROLLBACK TO SAVEPOINT sp_cancel;

  -- 4.7 Cancelamento válido (esperado: ativos_liberados = 2)
  SELECT public.fn_osr_cancelar_ordem(current_setting('osr.teste_id')::uuid, 'Teste automatizado da fase 2');

  -- esperado: 0 cronômetros abertos; ativos 'Disponível'
  SELECT count(*) FILTER (WHERE pausado_em IS NULL) AS abertos FROM public.osr_apontamentos_tempo
  WHERE ordem_id = current_setting('osr.teste_id')::uuid;
  SELECT a.descricao, a.status
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid;

  -- 4.8 OSR cancelada não aceita edição (esperado: ERRO "não pode mais ser editada")
  SAVEPOINT sp_edit;
  UPDATE public.osr_ordens SET prioridade = 'Urgente' WHERE id = current_setting('osr.teste_id')::uuid;
  ROLLBACK TO SAVEPOINT sp_edit;

  -- 4.9 ... mas aceita observações técnicas (esperado: UPDATE 1)
  UPDATE public.osr_ordens SET observacoes_tecnicas = 'nota pós-cancelamento' WHERE id = current_setting('osr.teste_id')::uuid;

  -- 4.10 Busca da grade (esperado: 1 linha)
  SELECT numero_osr, status, total_itens FROM public.vw_osr_ordens_busca
  WHERE id = current_setting('osr.teste_id')::uuid AND texto_busca ILIKE '%osr-%';
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 5 — ISOLAMENTO ENTRE TENANTS
-- ---------------------------------------------------------------------

-- 5.1 Usuário do tenant B não enxerga OSR/apontamentos/anexos do tenant A
--     (esperado: 0 nas três contagens, com <ordem_id_tenant_a> real)
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT
    (SELECT count(*) FROM public.vw_osr_ordens_busca     WHERE id       = '<ordem_id_tenant_a>') AS ordens,
    (SELECT count(*) FROM public.osr_apontamentos_tempo  WHERE ordem_id = '<ordem_id_tenant_a>') AS apontamentos,
    (SELECT count(*) FROM public.osr_anexos              WHERE ordem_id = '<ordem_id_tenant_a>') AS anexos;
ROLLBACK;

-- 5.2 Cancelar OSR de outro tenant (esperado: ERRO "OSR não encontrada.")
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT public.fn_osr_cancelar_ordem('<ordem_id_tenant_a>', 'tentativa entre tenants');
ROLLBACK;
