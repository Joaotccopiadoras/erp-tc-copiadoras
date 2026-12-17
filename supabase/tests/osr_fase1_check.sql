-- =====================================================================
-- Checagens da migration 20261216_osr_fase1
-- Executar manualmente no SQL Editor do Supabase (staging primeiro).
-- Substitua os valores entre <...> por dados reais.
-- Todos os blocos de validação terminam em ROLLBACK: nada é gravado.
-- =====================================================================

-- ---------------------------------------------------------------------
-- SEÇÃO 1 — PRÉ-CHECAGENS (rodar ANTES de aplicar a migration)
-- ---------------------------------------------------------------------

-- 1.1 Funções da migration 20261213 (esperado: 2 linhas)
SELECT proname FROM pg_proc
WHERE proname IN ('fn_tenant_atual', 'fn_is_admin_atual');

-- 1.2 Quantidade de clientes (esperado: <= 9999, limite do código de 4 dígitos)
SELECT count(*) AS total_clientes FROM public.log_clientes;

-- 1.3 Quem acessa rh_colaboradores hoje (após a migration, anon perde acesso)
SELECT grantee, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public' AND table_name = 'rh_colaboradores'
ORDER BY grantee, privilege_type;

-- 1.4 Usuários sem tenant (não conseguirão gravar OSR)
SELECT count(*) AS sem_tenant FROM public.permissoes WHERE tenant_id IS NULL;

-- ---------------------------------------------------------------------
-- SEÇÃO 2 — ESTRUTURA (rodar DEPOIS de aplicar a migration)
-- ---------------------------------------------------------------------

-- 2.1 RLS ligada (esperado: true em todas)
SELECT relname, relrowsecurity
FROM pg_class
WHERE oid IN (
  'public.rh_colaboradores'::regclass, 'public.osr_defeitos'::regclass,
  'public.osr_ativos'::regclass, 'public.osr_ordens'::regclass,
  'public.osr_itens'::regclass, 'public.osr_serie_contadores'::regclass
);

-- 2.2 Policies criadas
SELECT tablename, policyname, cmd, roles
FROM pg_policies
WHERE schemaname = 'public'
  AND (tablename LIKE 'osr_%' OR tablename = 'rh_colaboradores')
ORDER BY tablename, cmd;

-- 2.3 Clientes com código sequencial (esperado: 0 nulos, 0 duplicados)
SELECT count(*) FILTER (WHERE codigo_sequencial IS NULL) AS nulos,
       count(*) - count(DISTINCT codigo_sequencial)      AS duplicados
FROM public.log_clientes;

-- ---------------------------------------------------------------------
-- SEÇÃO 3 — ANON BLOQUEADO
-- ---------------------------------------------------------------------

-- 3.1 esperado: ERRO "permission denied for table rh_colaboradores"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT count(*) FROM public.rh_colaboradores;
ROLLBACK;

-- 3.2 esperado: ERRO "permission denied for table osr_ordens"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT count(*) FROM public.osr_ordens;
ROLLBACK;

-- 3.3 esperado: ERRO "permission denied for function fn_osr_gerar_numero_serie"
BEGIN;
  SET LOCAL ROLE anon;
  SELECT public.fn_osr_gerar_numero_serie('OR', gen_random_uuid(), NULL);
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 4 — NÚMERO DE SÉRIE (formato TCOREM0000122601)
-- Usuário do tenant A, com empresas_saas.iniciais_serie = 'TC'.
-- Esperado: bloco termina com NOTICE "OK" (qualquer falha gera ERRO).
-- ---------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  DO $$
  DECLARE
    v_tec      uuid;
    v_tec2     uuid;
    v_cli      uuid;
    v_cod      text;
    v_mmaa     text := to_char(now() AT TIME ZONE 'America/Belem', 'MMYY');
    v_iniciais text;
    n1 text; n2 text; n3 text; n4 text;
    v_ok boolean;
    i int;
  BEGIN
    SELECT iniciais_serie INTO v_iniciais FROM public.empresas_saas WHERE id = public.fn_tenant_atual();
    v_iniciais := coalesce(v_iniciais, 'TC');

    INSERT INTO public.rh_colaboradores (nome, cargo, setor, data_admissao, perfil_operacional, sigla_tecnico)
    VALUES ('Técnico Teste OSR', 'Técnico', 'Laboratório', current_date, 'Técnico', 'QZ')
    RETURNING id INTO v_tec;

    INSERT INTO public.rh_colaboradores (nome, cargo, setor, data_admissao, perfil_operacional)
    VALUES ('Técnico Sem Sigla', 'Técnico', 'Laboratório', current_date, 'Técnico')
    RETURNING id INTO v_tec2;

    INSERT INTO public.log_clientes (razao_social, nome_fantasia)
    VALUES ('Cliente Teste OSR', 'Cliente Teste OSR')
    RETURNING id, lpad(codigo_sequencial::text, 4, '0') INTO v_cli, v_cod;

    -- 4.1 Sem cliente: ...0000...01 e depois ...02
    n1 := public.fn_osr_gerar_numero_serie('OR', v_tec, NULL);
    n2 := public.fn_osr_gerar_numero_serie('OR', v_tec, NULL);
    ASSERT n1 = v_iniciais || 'ORQZ0000' || v_mmaa || '01', 'esperado ' || v_iniciais || 'ORQZ0000' || v_mmaa || '01, veio ' || n1;
    ASSERT n2 = v_iniciais || 'ORQZ0000' || v_mmaa || '02', 'sequência não incrementou: ' || n2;
    ASSERT length(n1) = 16 AND position('-' IN n1) = 0, 'tamanho/separador inválido';
    ASSERT n1 ~ '^[A-Z]{2}(OR|CO)[A-Z]{2}[0-9]{4}(0[1-9]|1[0-2])[0-9]{2}(0[1-9]|[1-9][0-9])$', 'regex não bate';

    -- 4.2 Com cliente: sequência própria por prefixo
    n3 := public.fn_osr_gerar_numero_serie('OR', v_tec, v_cli);
    ASSERT n3 = v_iniciais || 'ORQZ' || v_cod || v_mmaa || '01', 'cliente: ' || n3;

    -- 4.3 Origem CO: sequência própria
    n4 := public.fn_osr_gerar_numero_serie('co', v_tec, NULL);
    ASSERT n4 = v_iniciais || 'COQZ0000' || v_mmaa || '01', 'origem CO: ' || n4;

    -- 4.4 Erros esperados
    v_ok := false;
    BEGIN PERFORM public.fn_osr_gerar_numero_serie('OR', v_tec2, NULL);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Técnico sem sigla%'; END;
    ASSERT v_ok, 'técnico sem sigla deveria falhar';

    v_ok := false;
    BEGIN PERFORM public.fn_osr_gerar_numero_serie('XX', v_tec, NULL);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Origem da carcaça inválida%'; END;
    ASSERT v_ok, 'origem inválida deveria falhar';

    -- 4.5 Limite de 99 por prefixo (já existem 2 em ...ORQZ0000MMAA)
    FOR i IN 3..99 LOOP
      PERFORM public.fn_osr_gerar_numero_serie('OR', v_tec, NULL);
    END LOOP;
    v_ok := false;
    BEGIN PERFORM public.fn_osr_gerar_numero_serie('OR', v_tec, NULL);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Limite de 99%'; END;
    ASSERT v_ok, '100º número deveria falhar';

    -- 4.6 Sigla inválida no cadastro (minúscula / 1 letra)
    v_ok := false;
    BEGIN UPDATE public.rh_colaboradores SET sigla_tecnico = 'q' WHERE id = v_tec2;
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    ASSERT v_ok, 'sigla inválida deveria violar CHECK';

    -- 4.7 Sigla duplicada
    v_ok := false;
    BEGIN UPDATE public.rh_colaboradores SET sigla_tecnico = 'QZ' WHERE id = v_tec2;
    EXCEPTION WHEN unique_violation THEN v_ok := true; END;
    ASSERT v_ok, 'sigla duplicada deveria violar UNIQUE';

    RAISE NOTICE 'OK — nº de série: %, %, %, %', n1, n2, n3, n4;
  END
  $$;
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 5 — CONSTRAINTS DE ATIVO E ITENS
-- ---------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  DO $$
  DECLARE
    v_ativo uuid; v_ordem uuid; v_tec uuid; v_num text; v_ok boolean;
  BEGIN
    INSERT INTO public.rh_colaboradores (nome, cargo, setor, data_admissao, perfil_operacional, sigla_tecnico)
    VALUES ('Técnico Teste OSR 2', 'Técnico', 'Laboratório', current_date, 'Técnico', 'QY')
    RETURNING id INTO v_tec;

    INSERT INTO public.osr_ativos (descricao, origem_carcaca) VALUES ('Toner teste', 'OR') RETURNING id INTO v_ativo;
    INSERT INTO public.osr_ordens (tecnico_id) VALUES (v_tec) RETURNING id INTO v_ordem;
    INSERT INTO public.osr_itens (ordem_id, ativo_id) VALUES (v_ordem, v_ativo);

    -- 5.1 Atribuição grava o número no ativo e não permite repetir
    v_num := public.fn_osr_atribuir_numero_serie(v_ativo, v_tec);
    ASSERT (SELECT numero_serie FROM public.osr_ativos WHERE id = v_ativo) = v_num, 'número não gravado';
    v_ok := false;
    BEGIN PERFORM public.fn_osr_atribuir_numero_serie(v_ativo, v_tec);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Este ativo já possui%'; END;
    ASSERT v_ok, 'segunda atribuição deveria falhar';

    -- 5.2 Nº de série duplicado no mesmo tenant
    v_ok := false;
    BEGIN INSERT INTO public.osr_ativos (descricao, origem_carcaca, numero_serie) VALUES ('Dup', 'OR', v_num);
    EXCEPTION WHEN unique_violation THEN v_ok := true; END;
    ASSERT v_ok, 'duplicado deveria violar UNIQUE';

    -- 5.3 Formato com hífen é rejeitado
    v_ok := false;
    BEGIN INSERT INTO public.osr_ativos (descricao, origem_carcaca, numero_serie) VALUES ('Hífen', 'OR', 'TC-OR-EM-0000-12');
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    ASSERT v_ok, 'formato com hífen deveria violar CHECK';

    -- 5.4 Ativo descartado não entra em nova OSR
    UPDATE public.osr_ativos
      SET status = 'Descartado', data_descarte = now(), motivo_descarte = 'Teste'
      WHERE id = v_ativo;
    INSERT INTO public.osr_ordens (tecnico_id) VALUES (v_tec) RETURNING id INTO v_ordem;
    v_ok := false;
    BEGIN INSERT INTO public.osr_itens (ordem_id, ativo_id) VALUES (v_ordem, v_ativo);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Este ativo foi descartado%'; END;
    ASSERT v_ok, 'ativo descartado deveria ser bloqueado';

    -- 5.5 Reincidência visível na view
    ASSERT (SELECT total_osr FROM public.vw_osr_reincidencia WHERE ativo_id = v_ativo) = 1, 'view de reincidência';

    RAISE NOTICE 'OK — constraints de ativo/itens';
  END
  $$;
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 5B — ABERTURA ATÔMICA (fn_osr_abrir_ordem)
-- ---------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  DO $$
  DECLARE
    v_tec uuid; v_req uuid; v_res jsonb; v_ok boolean;
  BEGIN
    INSERT INTO public.rh_colaboradores (nome, cargo, setor, data_admissao, perfil_operacional, sigla_tecnico)
    VALUES ('Técnico Teste OSR 3', 'Técnico', 'Laboratório', current_date, 'Técnico', 'QX')
    RETURNING id INTO v_tec;

    INSERT INTO public.log_requisicoes (setor_solicitante, colaborador_nome, produto_texto, quantidade, motivo_aplicacao, status)
    VALUES ('Técnico / Assistência', 'Teste', 'Toner X', 2, 'Recondicionamento de Suprimento/Peça', 'Pendente')
    RETURNING id INTO v_req;

    v_res := public.fn_osr_abrir_ordem(
      jsonb_build_object('tecnico_id', v_tec, 'requisicao_id', v_req, 'prioridade', 'Urgente'),
      jsonb_build_array(
        jsonb_build_object('descricao', 'Toner X #1', 'origem_carcaca', 'OR', 'gerar_numero_serie', true),
        jsonb_build_object('descricao', 'Toner X #2', 'origem_carcaca', 'CO', 'gerar_numero_serie', false)
      )
    );

    ASSERT (SELECT count(*) FROM public.osr_itens WHERE ordem_id = (v_res ->> 'id')::uuid) = 2, 'itens';
    ASSERT (SELECT count(*) FROM public.osr_itens i JOIN public.osr_ativos a ON a.id = i.ativo_id
            WHERE i.ordem_id = (v_res ->> 'id')::uuid AND a.numero_serie IS NOT NULL) = 1, 'nº de série só no item 1';
    ASSERT (SELECT status FROM public.log_requisicoes WHERE id = v_req) = 'Encaminhado p/ Recondicionamento', 'requisição encaminhada';
    ASSERT (SELECT origem FROM public.osr_ordens WHERE id = (v_res ->> 'id')::uuid) = 'Requisição', 'origem';

    -- Mesma requisição de novo: deve falhar e não deixar OSR órfã
    v_ok := false;
    BEGIN
      PERFORM public.fn_osr_abrir_ordem(
        jsonb_build_object('tecnico_id', v_tec, 'requisicao_id', v_req),
        jsonb_build_array(jsonb_build_object('descricao', 'Outro', 'origem_carcaca', 'OR')));
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Esta requisição não está mais pendente%'; END;
    ASSERT v_ok, 'requisição já encaminhada deveria falhar';
    ASSERT (SELECT count(*) FROM public.osr_ordens WHERE requisicao_id = v_req) = 1, 'não pode sobrar OSR órfã';

    -- Sem itens
    v_ok := false;
    BEGIN PERFORM public.fn_osr_abrir_ordem('{}'::jsonb, '[]'::jsonb);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Inclua ao menos um item%'; END;
    ASSERT v_ok, 'OSR sem itens deveria falhar';

    RAISE NOTICE 'OK — abertura atômica: %', v_res;
  END
  $$;
ROLLBACK;

-- ---------------------------------------------------------------------
-- SEÇÃO 6 — ISOLAMENTO ENTRE TENANTS
-- Rode 6.1 e 6.2 separadamente.
-- ---------------------------------------------------------------------

-- 6.1 Usuário do tenant B: não vê OSR do tenant A
--     esperado: 0 linhas com tenant_id diferente do próprio
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT count(*) AS linhas_de_outro_tenant
  FROM public.osr_ordens WHERE tenant_id <> public.fn_tenant_atual();
  -- esperado: UPDATE 0
  UPDATE public.osr_ordens SET observacoes = observacoes WHERE id = '<uuid_osr_tenant_a>';
ROLLBACK;

-- 6.2 Usuário do tenant B não consegue gravar linha com tenant A
--     esperado: ERRO "new row violates row-level security policy"
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  INSERT INTO public.osr_defeitos (tenant_id, descricao) VALUES ('<uuid_tenant_a>', 'Invasão');
ROLLBACK;

-- 6.3 Tenant B gera sua própria sequência a partir de 01
--     esperado: número terminado em 01 (com sigla de um técnico real)
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_b>","role":"authenticated"}';
  SELECT public.fn_osr_gerar_numero_serie('OR', '<uuid_tecnico_com_sigla>', NULL);
ROLLBACK;

-- =====================================================================
-- SEÇÃO 7 — COMPLEMENTO (20261216_osr_fase1_complemento)
-- Rodar DEPOIS de aplicar a migration complementar.
-- =====================================================================

-- 7.1 Estrutura (esperado: 4 linhas)
SELECT table_name, column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND ((table_name = 'osr_ativos' AND column_name IN ('tipo_item', 'sem_condicoes_novo_recond', 'motivo_sem_condicoes'))
    OR (table_name = 'osr_itens'  AND column_name = 'primeiro_recondicionamento'))
ORDER BY table_name, column_name;

-- 7.2 registrar_auditoria com search_path fixo (esperado: {search_path=public})
SELECT proconfig FROM pg_proc WHERE proname = 'registrar_auditoria';

-- 7.3 Regras de negócio (esperado: NOTICE "OK — complemento")
BEGIN;
  SET LOCAL ROLE authenticated;
  SET LOCAL request.jwt.claims = '{"email":"<email_usuario_tenant_a>","role":"authenticated"}';

  DO $$
  DECLARE
    v_tec   uuid;
    v_cli_h uuid;  -- cliente do cabeçalho
    v_cli_i uuid;  -- cliente informado no item
    v_res   jsonb;
    v_ordem uuid;
    v_a1 uuid; v_a2 uuid; v_a3 uuid;
    v_i1 uuid; v_i3 uuid;
    v_ok boolean;
    v_logs int;
  BEGIN
    INSERT INTO public.rh_colaboradores (nome, cargo, setor, data_admissao, perfil_operacional, sigla_tecnico, valor_hora, valor_hora_oportunidade)
    VALUES ('Técnico Teste Compl.', 'Técnico', 'Laboratório', current_date, 'Técnico', 'QW', 30, 60)
    RETURNING id INTO v_tec;

    INSERT INTO public.log_clientes (razao_social) VALUES ('Cliente Cabeçalho') RETURNING id INTO v_cli_h;
    INSERT INTO public.log_clientes (razao_social) VALUES ('Cliente Item')      RETURNING id INTO v_cli_i;

    -- Item 1: chave cliente_origem_id ausente → herda cabeçalho; Peça; primeiro = SIM
    -- Item 2: cliente explícito do item
    -- Item 3: cliente explícito NULL → interno/TC (0000), mesmo com cabeçalho preenchido
    v_res := public.fn_osr_abrir_ordem(
      jsonb_build_object('cliente_id', v_cli_h, 'tecnico_id', v_tec),
      jsonb_build_array(
        jsonb_build_object('descricao', 'Peça A', 'tipo_item', 'Peça', 'origem_carcaca', 'OR', 'primeiro_recondicionamento', 'SIM', 'gerar_numero_serie', true),
        jsonb_build_object('descricao', 'Toner B', 'origem_carcaca', 'CO', 'cliente_origem_id', v_cli_i, 'primeiro_recondicionamento', 'INDEFINIDO'),
        jsonb_build_object('descricao', 'Toner C', 'origem_carcaca', 'OR', 'cliente_origem_id', NULL, 'gerar_numero_serie', true)
      )
    );
    v_ordem := (v_res ->> 'id')::uuid;

    SELECT a.id INTO v_a1 FROM public.osr_ativos a JOIN public.osr_itens i ON i.ativo_id = a.id WHERE i.ordem_id = v_ordem AND a.descricao = 'Peça A';
    SELECT a.id INTO v_a2 FROM public.osr_ativos a JOIN public.osr_itens i ON i.ativo_id = a.id WHERE i.ordem_id = v_ordem AND a.descricao = 'Toner B';
    SELECT a.id INTO v_a3 FROM public.osr_ativos a JOIN public.osr_itens i ON i.ativo_id = a.id WHERE i.ordem_id = v_ordem AND a.descricao = 'Toner C';

    -- 1. tipo_item
    ASSERT (SELECT tipo_item FROM public.osr_ativos WHERE id = v_a1) = 'Peça', 'tipo_item Peça';
    ASSERT (SELECT tipo_item FROM public.osr_ativos WHERE id = v_a2) = 'Suprimento', 'tipo_item padrão Suprimento';
    v_ok := false;
    BEGIN UPDATE public.osr_ativos SET tipo_item = 'Outro' WHERE id = v_a1;
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    ASSERT v_ok, 'tipo_item inválido deveria violar CHECK';

    -- 3. cliente de origem por item
    ASSERT (SELECT cliente_origem_id FROM public.osr_ativos WHERE id = v_a1) = v_cli_h, 'item 1 herda cabeçalho';
    ASSERT (SELECT cliente_origem_id FROM public.osr_ativos WHERE id = v_a2) = v_cli_i, 'item 2 cliente próprio';
    ASSERT (SELECT cliente_origem_id FROM public.osr_ativos WHERE id = v_a3) IS NULL, 'item 3 interno/TC';
    ASSERT substr((SELECT numero_serie FROM public.osr_ativos WHERE id = v_a3), 7, 4) = '0000', 'nº de série do item 3 com 0000';
    ASSERT substr((SELECT numero_serie FROM public.osr_ativos WHERE id = v_a1), 7, 4)
         = (SELECT lpad(codigo_sequencial::text, 4, '0') FROM public.log_clientes WHERE id = v_cli_h), 'nº de série do item 1 com cliente do cabeçalho';

    -- 2. primeiro recondicionamento gravado
    ASSERT (SELECT primeiro_recondicionamento FROM public.osr_itens WHERE ativo_id = v_a1) = 'SIM', 'primeiro SIM';
    ASSERT (SELECT primeiro_recondicionamento FROM public.osr_itens WHERE ativo_id = v_a2) = 'INDEFINIDO', 'primeiro INDEFINIDO';

    -- 4. finalização: item 1 deu certo mas sem condições; item 3 não deu certo
    SELECT id INTO v_i1 FROM public.osr_itens WHERE ativo_id = v_a1;
    SELECT id INTO v_i3 FROM public.osr_itens WHERE ativo_id = v_a3;
    UPDATE public.osr_itens SET status = 'Em Andamento', data_inicio = now() WHERE id IN (v_i1, v_i3);

    v_ok := false;
    BEGIN PERFORM public.fn_osr_finalizar_item(v_i1, 'SUCESSO', 30, 'Troca de engrenagem', NULL, true, NULL);
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Informe por que a carcaça%'; END;
    ASSERT v_ok, 'sem condições exige motivo';

    PERFORM public.fn_osr_finalizar_item(v_i1, 'SUCESSO', 30, 'Troca de engrenagem', 'OK', true, 'Trincas na estrutura');
    ASSERT (SELECT status FROM public.osr_itens WHERE id = v_i1) = 'Concluído', 'item 1 concluído';
    ASSERT (SELECT custo_mao_obra FROM public.osr_itens WHERE id = v_i1) = 15.00, 'custo M.O. 30 min x R$30/h';
    ASSERT (SELECT custo_oportunidade FROM public.osr_itens WHERE id = v_i1) = 30.00, 'custo oportunidade 30 min x R$60/h';
    ASSERT (SELECT status = 'Disponível' AND sem_condicoes_novo_recond FROM public.osr_ativos WHERE id = v_a1), 'ativo 1 disponível e sem condições';

    PERFORM public.fn_osr_finalizar_item(v_i3, 'FALHA', 20, NULL, 'Cilindro sem recuperação', false, 'Carcaça trincada');
    ASSERT (SELECT status FROM public.osr_itens WHERE id = v_i3) = 'Descartado', 'item 3 descartado';
    ASSERT (SELECT status FROM public.osr_ativos WHERE id = v_a3) = 'Descartado', 'ativo 3 descartado para reciclagem';

    -- Bloqueios em nova OSR
    v_ok := false;
    BEGIN
      PERFORM public.fn_osr_abrir_ordem(jsonb_build_object('tecnico_id', v_tec), jsonb_build_array(jsonb_build_object('ativo_id', v_a1)));
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Esta carcaça foi marcada sem condições%'; END;
    ASSERT v_ok, 'sem condições deveria bloquear nova OSR';

    v_ok := false;
    BEGIN
      PERFORM public.fn_osr_abrir_ordem(jsonb_build_object('tecnico_id', v_tec), jsonb_build_array(jsonb_build_object('ativo_id', v_a3)));
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'Este ativo foi descartado para reciclagem%'; END;
    ASSERT v_ok, 'descartado deveria bloquear nova OSR';

    -- 2. reincidência: ativo existente força 'NÃO' mesmo se o item pedir 'SIM'
    v_res := public.fn_osr_abrir_ordem(
      jsonb_build_object('tecnico_id', v_tec),
      jsonb_build_array(jsonb_build_object('ativo_id', v_a2, 'primeiro_recondicionamento', 'SIM')));
    ASSERT (SELECT primeiro_recondicionamento FROM public.osr_itens
            WHERE ativo_id = v_a2 AND ordem_id = (v_res ->> 'id')::uuid) = 'NÃO', 'reincidente forçado para NÃO';
    ASSERT (SELECT total_osr FROM public.vw_osr_reincidencia WHERE ativo_id = v_a2) = 2, 'view: 2 OSR';
    ASSERT (SELECT recondicionamentos_concluidos FROM public.vw_osr_reincidencia WHERE ativo_id = v_a1) = 1, 'view: 1 concluído';

    -- 5. auditoria trata DELETE (OLD) sem erro
    SELECT count(*) INTO v_logs FROM public.sistema_logs WHERE tabela = 'osr_itens' AND acao = 'DELETE';
    DELETE FROM public.osr_itens WHERE ordem_id = (v_res ->> 'id')::uuid;
    ASSERT (SELECT count(*) FROM public.sistema_logs WHERE tabela = 'osr_itens' AND acao = 'DELETE') > v_logs
        OR NOT EXISTS (SELECT 1 FROM public.sistema_logs LIMIT 1),  -- RLS de sistema_logs pode ocultar a leitura
      'DELETE auditado';

    RAISE NOTICE 'OK — complemento';
  END
  $$;
ROLLBACK;
