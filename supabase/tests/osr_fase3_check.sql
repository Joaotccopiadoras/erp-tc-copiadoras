-- =====================================================================
-- Checagens da migration 20261217_osr_fase3
-- Executar manualmente no SQL Editor do Supabase (staging primeiro).
-- Substitua os valores entre <...> por dados reais.
-- Todos os blocos de validação terminam em ROLLBACK: nada é gravado.
-- =====================================================================

-- ---------------------------------------------------------------------
-- SEÇÃO 1 — PRÉ-CHECAGENS (rodar ANTES de aplicar a migration)
-- ---------------------------------------------------------------------

-- 1.1 Fase 2 aplicada (esperado: 2 linhas)
SELECT proname FROM pg_proc WHERE proname IN ('fn_osr_cronometro_iniciar', 'fn_osr_cancelar_ordem');

-- 1.2 Colunas legadas usadas pela fase 3 (esperado: 9 linhas)
SELECT table_name, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND (table_name, column_name) IN (
    ('log_requisicoes', 'criado_em'), ('log_requisicoes', 'motivo_aplicacao'),
    ('log_produtos', 'estoque_atual'), ('log_produtos', 'custo_base'), ('log_produtos', 'atualizado_em'),
    ('log_movimentacoes', 'documento_ref'), ('log_movimentacoes', 'usuario_nome'),
    ('log_movimentacoes', 'centro_custo'), ('log_movimentacoes', 'custo_unitario'));

-- ---------------------------------------------------------------------
-- SEÇÃO 2 — ESTRUTURA (rodar DEPOIS de aplicar a migration)
-- ---------------------------------------------------------------------

-- 2.1 RLS ligada nas tabelas novas (esperado: true nas quatro)
SELECT relname, relrowsecurity
FROM pg_class
WHERE oid IN ('public.osr_fichas_tecnicas'::regclass, 'public.osr_fichas_tecnicas_insumos'::regclass,
              'public.osr_bancada_lotes'::regclass, 'public.osr_itens_insumos'::regclass);

-- 2.2 Policies (esperado: 4 por tabela; delete de osr_fichas_tecnicas com fn_is_admin_atual)
SELECT tablename, policyname, cmd, qual
FROM pg_policies
WHERE tablename IN ('osr_fichas_tecnicas', 'osr_fichas_tecnicas_insumos', 'osr_bancada_lotes', 'osr_itens_insumos')
ORDER BY tablename, cmd;

-- 2.3 Grants: anon sem acesso a tabelas e views novas (esperado: 0 linhas)
SELECT table_name, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public' AND grantee = 'anon'
  AND table_name IN ('osr_fichas_tecnicas', 'osr_fichas_tecnicas_insumos', 'osr_bancada_lotes', 'osr_itens_insumos',
                     'vw_osr_custos_itens', 'vw_osr_custos_ordens', 'vw_osr_bancada_lotes',
                     'vw_osr_requisicoes_insumo', 'vw_osr_fichas_busca');

-- 2.4 Finalização agora retorna jsonb (esperado: jsonb)
SELECT pg_get_function_result('public.fn_osr_finalizar_item(uuid,text,integer,text,text,boolean,text)'::regprocedure);

-- ---------------------------------------------------------------------
-- SEÇÃO 3 — ANON BLOQUEADO
-- ---------------------------------------------------------------------

-- 3.1 esperado: ERRO "permission denied for table osr_bancada_lotes"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT count(*) FROM public.osr_bancada_lotes;
ROLLBACK;

-- 3.2 esperado: ERRO "permission denied for function fn_osr_payload_pdf"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT public.fn_osr_payload_pdf(gen_random_uuid(), 'OPERACIONAL');
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 4 — FLUXO COMPLETO COMO USUÁRIO DO TENANT A (tudo em ROLLBACK)
--   <tecnico_id>        : rh_colaboradores com sigla e valor_hora
--   <produto_carcaca_id>: log_produtos da carcaça (ex.: "Toner X vazio")
--   <produto_final_id>  : log_produtos do recondicionado
--   <produto_insumo_id> : log_produtos do insumo (ex.: "Pó toner 1 kg"), custo_base > 0
--   <email_usuario_tenant_a>: usuário ADMIN ou com acesso_financeiro
-- ---------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  -- 4.1 Ficha técnica: carcaça -> final + 120 g de insumo
  WITH f AS (
    INSERT INTO public.osr_fichas_tecnicas (produto_origem_id, produto_final_id)
    VALUES ('<produto_carcaca_id>', '<produto_final_id>') RETURNING id
  )
  SELECT set_config('osr.ficha_id', f.id::text, true) FROM f;
  INSERT INTO public.osr_fichas_tecnicas_insumos (ficha_id, produto_id, quantidade_prevista, unidade_medida)
  VALUES (current_setting('osr.ficha_id')::uuid, '<produto_insumo_id>', 120, 'g');

  -- 4.2 Segunda ficha ativa para a mesma carcaça (esperado: ERRO de unicidade)
  SAVEPOINT sp_ficha;
  INSERT INTO public.osr_fichas_tecnicas (produto_origem_id, produto_final_id)
  VALUES ('<produto_carcaca_id>', '<produto_final_id>');
  ROLLBACK TO SAVEPOINT sp_ficha;

  -- 4.3 OSR com 2 itens: carcaça EMPRESA e carcaça CLIENTE (mesmo produto)
  SELECT set_config('osr.teste_id', public.fn_osr_abrir_ordem(
    jsonb_build_object('tecnico_id', '<tecnico_id>', 'prioridade', 'Normal'),
    jsonb_build_array(
      jsonb_build_object('produto_id', '<produto_carcaca_id>', 'descricao', 'F3 EMPRESA', 'origem_carcaca', 'OR',
                         'propriedade_carcaca', 'EMPRESA', 'gerar_numero_serie', false),
      jsonb_build_object('produto_id', '<produto_carcaca_id>', 'descricao', 'F3 CLIENTE', 'origem_carcaca', 'OR',
                         'propriedade_carcaca', 'CLIENTE', 'gerar_numero_serie', false)
    )
  ) ->> 'id', true) AS ordem_teste;

  -- 4.4 Requisição de insumo vinculada (esperado: documento_ref OSR-xxxxxx)
  SELECT set_config('osr.req_id', public.fn_osr_requisitar_insumo(
    current_setting('osr.teste_id')::uuid, '<produto_insumo_id>', 1, 'Normal') ->> 'id', true) AS requisicao;

  -- 4.5 Receber antes do atendimento (esperado: ERRO "ainda não foi atendida")
  SAVEPOINT sp_receber;
  SELECT public.fn_osr_bancada_receber(current_setting('osr.req_id')::uuid, 1000, 'g');
  ROLLBACK TO SAVEPOINT sp_receber;

  -- 4.6 Estoquista atende (simulado) e técnico recebe 1 frasco = 1000 g
  UPDATE public.log_requisicoes SET status = 'Atendido', data_atendimento = now()
  WHERE id = current_setting('osr.req_id')::uuid;
  SELECT set_config('osr.lote_id', (public.fn_osr_bancada_receber(current_setting('osr.req_id')::uuid, 1000, 'g')).id::text, true);

  -- esperado: saldo 1000 g; custo_unitario = custo_base / 1000
  SELECT saldo, unidade_medida, custo_total, custo_unitario FROM public.osr_bancada_lotes
  WHERE id = current_setting('osr.lote_id')::uuid;

  -- 4.7 Receber de novo (esperado: ERRO "já foi recebida")
  SAVEPOINT sp_receber2;
  SELECT public.fn_osr_bancada_receber(current_setting('osr.req_id')::uuid, 1000, 'g');
  ROLLBACK TO SAVEPOINT sp_receber2;

  -- 4.8 Consumo em item Pendente (esperado: ERRO "item em andamento")
  SAVEPOINT sp_consumo;
  SELECT public.fn_osr_registrar_consumo(i.id, current_setting('osr.lote_id')::uuid, 10, NULL)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 EMPRESA';
  ROLLBACK TO SAVEPOINT sp_consumo;

  -- 4.9 Inicia o cronômetro dos dois itens
  SELECT public.fn_osr_cronometro_iniciar(i.id) FROM public.osr_itens i
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid;

  -- 4.10 Consumo por quantidade (120 g) e por saldo restante (restam 780 -> usa 100 g)
  SELECT public.fn_osr_registrar_consumo(i.id, current_setting('osr.lote_id')::uuid, 120, NULL)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 EMPRESA';
  SELECT public.fn_osr_registrar_consumo(i.id, current_setting('osr.lote_id')::uuid, NULL, 780)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 EMPRESA';
  -- esperado: saldo 780
  SELECT saldo, status FROM public.osr_bancada_lotes WHERE id = current_setting('osr.lote_id')::uuid;

  -- 4.11 Ambos os campos ou nenhum (esperado: ERRO "quantidade usada OU o saldo restante")
  SAVEPOINT sp_ambos;
  SELECT public.fn_osr_registrar_consumo(i.id, current_setting('osr.lote_id')::uuid, 10, 10)
  FROM public.osr_itens i WHERE i.ordem_id = current_setting('osr.teste_id')::uuid LIMIT 1;
  ROLLBACK TO SAVEPOINT sp_ambos;

  -- 4.12 Saldo insuficiente (esperado: ERRO "Saldo insuficiente no lote")
  SAVEPOINT sp_saldo;
  SELECT public.fn_osr_registrar_consumo(i.id, current_setting('osr.lote_id')::uuid, 5000, NULL)
  FROM public.osr_itens i WHERE i.ordem_id = current_setting('osr.teste_id')::uuid LIMIT 1;
  ROLLBACK TO SAVEPOINT sp_saldo;

  -- 4.13 Estorno do lançamento por saldo restante (esperado: saldo volta a 880)
  SELECT public.fn_osr_estornar_consumo(ii.id) FROM public.osr_itens_insumos ii
  WHERE ii.ordem_id = current_setting('osr.teste_id')::uuid AND ii.modo_lancamento = 'SALDO_RESTANTE';
  SELECT saldo FROM public.osr_bancada_lotes WHERE id = current_setting('osr.lote_id')::uuid;

  -- 4.14 Lançamento não pode ser alterado (esperado: ERRO "estorne e lance novamente")
  SAVEPOINT sp_upd;
  UPDATE public.osr_itens_insumos SET quantidade = 1 WHERE ordem_id = current_setting('osr.teste_id')::uuid;
  ROLLBACK TO SAVEPOINT sp_upd;

  -- 4.15 Saldos ANTES da transformação (anote)
  SELECT id, nome, estoque_atual FROM public.log_produtos WHERE id IN ('<produto_carcaca_id>', '<produto_final_id>');

  -- 4.16 Carcaça sem saldo (esperado: ERRO "Estoque insuficiente da carcaça")
  SAVEPOINT sp_sem_saldo;
  UPDATE public.log_produtos SET estoque_atual = 0 WHERE id = '<produto_carcaca_id>';
  SELECT public.fn_osr_finalizar_item(i.id, 'SUCESSO', 30, 'Recarga teste', NULL, false, NULL)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 EMPRESA';
  ROLLBACK TO SAVEPOINT sp_sem_saldo;

  -- 4.17 Finalizar EMPRESA com saldo (esperado: estoque.movimentado = true; tempo_pelo_cronometro = true)
  UPDATE public.log_produtos SET estoque_atual = greatest(coalesce(estoque_atual, 0), 1) WHERE id = '<produto_carcaca_id>';
  SELECT public.fn_osr_finalizar_item(i.id, 'SUCESSO', 30, 'Recarga teste', NULL, false, NULL)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 EMPRESA';

  -- esperado: carcaça -1, final +1; 2 movimentações com documento OSR-xxxxxx
  SELECT id, nome, estoque_atual FROM public.log_produtos WHERE id IN ('<produto_carcaca_id>', '<produto_final_id>');
  SELECT m.tipo, m.quantidade, m.custo_unitario, m.documento, m.fornecedor_cliente, m.centro_custo
  FROM public.log_movimentacoes m
  WHERE m.documento = (SELECT 'OSR-' || lpad(numero_osr::text, 6, '0') FROM public.osr_ordens
                       WHERE id = current_setting('osr.teste_id')::uuid);

  -- 4.18 Finalizar CLIENTE (esperado: estoque.movimentado = false, motivo "Carcaça do cliente")
  SELECT public.fn_osr_finalizar_item(i.id, 'SUCESSO', 30, 'Recarga teste', NULL, false, NULL)
  FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = current_setting('osr.teste_id')::uuid AND a.descricao = 'F3 CLIENTE';

  -- 4.19 Custos consolidados (real = insumos + mão de obra; oportunidade separada)
  SELECT item_id, tempo_real_min, custo_insumos, custo_mao_obra, custo_real, custo_oportunidade, custo_carcaca
  FROM public.vw_osr_custos_itens WHERE ordem_id = current_setting('osr.teste_id')::uuid;
  SELECT * FROM public.vw_osr_custos_ordens WHERE ordem_id = current_setting('osr.teste_id')::uuid;

  -- 4.20 Payload: OPERACIONAL sem "custos" (esperado: false, false); GERENCIAL com custos (true)
  SELECT
    (public.fn_osr_payload_pdf(current_setting('osr.teste_id')::uuid, 'OPERACIONAL') -> 'totais') ? 'custos' AS op_totais_com_custos,
    (public.fn_osr_payload_pdf(current_setting('osr.teste_id')::uuid, 'OPERACIONAL') -> 'itens' -> 0) ? 'custos' AS op_item_com_custos,
    (public.fn_osr_payload_pdf(current_setting('osr.teste_id')::uuid, 'GERENCIAL') -> 'totais') ? 'custos' AS ger_totais_com_custos;

  -- 4.21 Concluir a OSR e registrar o PDF (permitido em OSR concluída; esperado: versao 1)
  UPDATE public.osr_ordens SET status = 'Concluída', data_conclusao = now()
  WHERE id = current_setting('osr.teste_id')::uuid;
  SELECT public.fn_osr_registrar_pdf(current_setting('osr.teste_id')::uuid, 'OPERACIONAL',
    public.fn_osr_payload_pdf(current_setting('osr.teste_id')::uuid, 'OPERACIONAL') -> 'destino' ->> 'storage_path');

  -- 4.22 Caminho de outro tenant (esperado: ERRO "fora da pasta da empresa")
  SAVEPOINT sp_pdf;
  SELECT public.fn_osr_registrar_pdf(current_setting('osr.teste_id')::uuid, 'OPERACIONAL', gen_random_uuid()::text || '/x.pdf');
  ROLLBACK TO SAVEPOINT sp_pdf;
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 5 — PERMISSÃO DA VIA GERENCIAL
-- ---------------------------------------------------------------------

-- 5.1 Usuário SEM admin e SEM acesso_financeiro (esperado: false e ERRO na Via Gerencial)
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a_sem_financeiro>","role":"authenticated"}';
  SELECT public.fn_osr_pode_ver_custos();
  SELECT public.fn_osr_payload_pdf('<ordem_id_tenant_a>', 'GERENCIAL');
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 6 — ISOLAMENTO ENTRE TENANTS
-- ---------------------------------------------------------------------

-- 6.1 Tenant B não enxerga fichas/lotes/consumos/custos do tenant A (esperado: 0 em tudo)
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT
    (SELECT count(*) FROM public.osr_fichas_tecnicas WHERE tenant_id = '<tenant_a_id>')    AS fichas,
    (SELECT count(*) FROM public.osr_bancada_lotes   WHERE tenant_id = '<tenant_a_id>')    AS lotes,
    (SELECT count(*) FROM public.osr_itens_insumos   WHERE tenant_id = '<tenant_a_id>')    AS consumos,
    (SELECT count(*) FROM public.vw_osr_custos_ordens WHERE ordem_id = '<ordem_id_tenant_a>') AS custos,
    (SELECT count(*) FROM public.vw_osr_requisicoes_insumo WHERE osr_ordem_id = '<ordem_id_tenant_a>') AS requisicoes;
ROLLBACK;

-- 6.2 Consumir lote do tenant A a partir do tenant B (esperado: ERRO "Lote da bancada não encontrado.")
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT public.fn_osr_registrar_consumo('<item_id_tenant_b_em_andamento>', '<lote_id_tenant_a>', 1, NULL);
ROLLBACK;

-- 6.3 Payload de OSR do tenant A (esperado: ERRO "OSR não encontrada.")
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT public.fn_osr_payload_pdf('<ordem_id_tenant_a>', 'OPERACIONAL');
ROLLBACK;
