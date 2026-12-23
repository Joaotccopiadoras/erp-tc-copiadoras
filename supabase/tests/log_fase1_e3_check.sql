-- =====================================================================
-- Verificação de 20261223_log_fase1_e3_catalogo_storage.sql
--   Seção 1: só leitura (cada linha deve sair ok = true).
--   Seção 2: simulação com um administrador real do tenant. Tudo dentro de
--            BEGIN ... ROLLBACK e, por garantia, num subbloco desfeito no
--            fim: nada fica gravado. Sem tabelas temporárias. Resultado em
--            NOTICE; se algo falhar, o bloco termina em erro com a lista.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Estrutura
-- ---------------------------------------------------------------------
-- 1.1 Funções: existem, segurança esperada, sem EXECUTE para anon
WITH f(assinatura, definer_esperado) AS (VALUES
  ('public.fn_log_catalogo_buscar(text,integer,integer,jsonb)', false),
  ('public.fn_log_produto_salvar(jsonb)', false),
  ('public.fn_log_arquivos_confirmar_remocao(text[])', true))
SELECT f.assinatura,
       to_regprocedure(f.assinatura) IS NOT NULL AS existe,
       (to_regprocedure(f.assinatura) IS NOT NULL
        AND (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = to_regprocedure(f.assinatura)) = f.definer_esperado
        AND NOT has_function_privilege('anon', to_regprocedure(f.assinatura), 'EXECUTE')
        AND has_function_privilege('authenticated', to_regprocedure(f.assinatura), 'EXECUTE')) AS ok
FROM f;

-- 1.2 Itens avulsos
SELECT 'bucket log-catalogo privado, só WebP, até 2 MB' AS item,
       EXISTS (SELECT 1 FROM storage.buckets b WHERE b.id = 'log-catalogo' AND NOT b.public
               AND b.allowed_mime_types = ARRAY['image/webp'] AND b.file_size_limit = 2097152) AS ok
UNION ALL
SELECT 'políticas do bucket: SELECT, INSERT, DELETE só authenticated no prefixo do tenant (sem UPDATE)',
       (SELECT count(*) FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects'
          AND policyname LIKE 'log_catalogo_storage_%' AND roles = '{authenticated}'
          AND coalesce(qual, with_check) LIKE '%fn_tenant_atual()%') = 3
       AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects'
                       AND policyname LIKE 'log_catalogo_storage_%' AND cmd IN ('UPDATE', 'ALL'))
UNION ALL
SELECT 'assinatura antiga de fn_log_catalogo_buscar removida',
       to_regprocedure('public.fn_log_catalogo_buscar(text,integer,integer,boolean,boolean)') IS NULL
UNION ALL
SELECT 'lixeira: RLS ligado, só SELECT para authenticated, nada para anon',
       (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.log_arquivos_remover'::regclass)
       AND has_table_privilege('authenticated', 'public.log_arquivos_remover', 'SELECT')
       AND NOT has_table_privilege('authenticated', 'public.log_arquivos_remover', 'INSERT,UPDATE,DELETE')
       AND NOT has_table_privilege('anon', 'public.log_arquivos_remover', 'SELECT,INSERT,UPDATE,DELETE')
UNION ALL
SELECT 'gatilhos da lixeira (2)',
       (SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal
          AND tgname IN ('trg_log_produtos_midia_lixeira', 'trg_log_identificacao_midia_lixeira')) = 2
UNION ALL
SELECT 'CHECKs de caminho no prefixo do tenant (3)',
       (SELECT count(*) FROM pg_constraint WHERE conname IN
          ('log_produtos_imagem_path_chk', 'log_produtos_imagem_thumb_path_chk', 'log_produtos_identificacao_foto_chk')) = 3
UNION ALL
SELECT 'legado migrado: todo fabricante/categoria/família/perfil preenchido tem o id do domínio',
       NOT EXISTS (SELECT 1 FROM public.log_produtos p
                   WHERE (nullif(btrim(p.fabricante), '') IS NOT NULL AND p.marca_fabricante_id IS NULL)
                      OR (nullif(btrim(p.categoria), '') IS NOT NULL AND p.categoria_id IS NULL)
                      OR (nullif(btrim(p.familia), '') IS NOT NULL AND p.familia_id IS NULL)
                      OR (nullif(btrim(p.perfil), '') IS NOT NULL AND p.perfil_id IS NULL))
UNION ALL
SELECT 'legado migrado: NCM válido do produto está em log_produtos_fiscal',
       NOT EXISTS (SELECT 1 FROM public.log_produtos p
                   WHERE regexp_replace(coalesce(p.ncm, ''), '\D', '', 'g') ~ '^[0-9]{8}$'
                     AND NOT EXISTS (SELECT 1 FROM public.log_produtos_fiscal f WHERE f.produto_id = p.id))
UNION ALL
SELECT 'view com classificação e imagem (colunas novas)',
       (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public'
          AND table_name = 'vw_log_catalogo_disponibilidade'
          AND column_name IN ('marca_fabricante_id', 'marca_fabricante_nome', 'categoria_id', 'categoria_nome',
                              'familia_id', 'familia_nome', 'perfil_id', 'perfil_nome', 'imagem_path', 'imagem_thumb_path')) = 10
UNION ALL
SELECT 'view segue com security_invoker',
       EXISTS (SELECT 1 FROM pg_class c WHERE c.oid = 'public.vw_log_catalogo_disponibilidade'::regclass
               AND 'security_invoker=true' = ANY (c.reloptions));

-- ---------------------------------------------------------------------
-- 2. Simulação (ROLLBACK)
-- ---------------------------------------------------------------------
BEGIN;

DO $$
DECLARE
  v_tenant      uuid;
  v_admin_email text;
  v_admin_uid   text;
  v_oks         text[] := ARRAY[]::text[];
  v_falhas      text[] := ARRAY[]::text[];
  v_inconcl     text[] := ARRAY[]::text[];
  v_l2          uuid;
  v_lat         uuid;
  v_tenant_b    uuid;
  v_prod_b      uuid;
  v_marca       uuid;
  v_marca2      uuid;
  v_cat         uuid;
  v_fam         uuid;
  v_perf        uuid;
  v_mod1        uuid;
  v_mod2        uuid;
  v_p1          uuid;
  v_p2          uuid;
  v_p3          uuid;
  v_p4          uuid;
  v_nota        uuid;
  v_ped         uuid;
  v_ordem       uuid;
  v_ativo       uuid;
  v_res         jsonb;
  v_num         numeric;
  v_qtd         bigint;
  v_txt         text;
  v_path        text;
  v_estado      text;
  v_msg         text;
BEGIN
  SELECT p.tenant_id, coalesce(p.email_auth, p.email) INTO v_tenant, v_admin_email
  FROM public.permissoes p WHERE coalesce(p.is_admin, false) AND p.tenant_id IS NOT NULL LIMIT 1;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sem administrador com tenant em permissoes: não dá para simular.';
  END IF;
  SELECT u.id::text INTO v_admin_uid FROM auth.users u WHERE lower(u.email) = lower(v_admin_email);
  v_admin_uid := coalesce(v_admin_uid, gen_random_uuid()::text);

  SELECT id INTO v_l2  FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND codigo = '2_ANDAR' AND ativo;
  SELECT id INTO v_lat FROM public.log_locais_estoque WHERE tenant_id = v_tenant AND codigo = 'AREA_TECNICA' AND ativo;
  IF v_l2 IS NULL OR v_lat IS NULL THEN
    RAISE EXCEPTION 'Locais 2_ANDAR e AREA_TECNICA (seed da E1) precisam existir e estar ativos.';
  END IF;

  BEGIN  -- subbloco: tudo aqui é desfeito no fim (exceção sentinela)

    -- Apoio como superusuário: tenant fictício B com um produto
    BEGIN
      INSERT INTO public.empresas_saas (nome_fantasia) VALUES ('E3 TESTE TENANT B') RETURNING id INTO v_tenant_b;
      INSERT INTO public.log_produtos (tenant_id, nome, sku, tipo_item) VALUES (v_tenant_b, 'E3TESTE Produto B', 'E3-TESTE-B', 'PECA')
        RETURNING id INTO v_prod_b;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('isolamento: não consegui criar o tenant fictício (' || SQLERRM || ')');
    END;

    PERFORM set_config('request.jwt.claims',
      json_build_object('email', v_admin_email, 'role', 'authenticated', 'sub', v_admin_uid)::text, true);
    PERFORM set_config('role', 'authenticated', true);

    -- Domínios do teste
    INSERT INTO public.log_marcas (nome, fabricante_item) VALUES ('E3TESTE Marca Katunix', true) RETURNING id INTO v_marca;
    INSERT INTO public.log_marcas (nome, fabricante_item) VALUES ('E3TESTE Marca Chinox', true) RETURNING id INTO v_marca2;
    INSERT INTO public.log_marcas (nome, marca_equipamento) VALUES ('E3TESTE Ricox', true);
    INSERT INTO public.log_categorias (nome) VALUES ('E3TESTE Toners') RETURNING id INTO v_cat;
    INSERT INTO public.log_familias (nome, categoria_id) VALUES ('E3TESTE Família MP', v_cat) RETURNING id INTO v_fam;
    INSERT INTO public.log_perfis (nome) VALUES ('E3TESTE Perfil Alto Volume') RETURNING id INTO v_perf;
    INSERT INTO public.log_modelos_equipamento (nome, codigo) VALUES ('E3TESTE Ricox MP 3055', 'MP3055') RETURNING id INTO v_mod1;
    INSERT INTO public.log_modelos_equipamento (nome) VALUES ('E3TESTE Ricox MP 4055') RETURNING id INTO v_mod2;

    -- 2.1 fn_log_produto_salvar: criação completa
    v_res := public.fn_log_produto_salvar(jsonb_build_object(
      'nome', 'E3TESTE Toner MP 3055 preto', 'sku', 'E3-TESTE-001', 'part_number', 'E3PN3055',
      'ean_gtin', '7891234567895', 'tipo_item', 'suprimento', 'condicao', 'COMPATIVEL_NOVO',
      'unidade_medida', 'un', 'rendimento_qtd', 24000, 'rendimento_unidade', 'páginas',
      'marca_fabricante_id', v_marca, 'categoria_id', v_cat, 'familia_id', v_fam, 'perfil_id', v_perf,
      'custo_base', 80, 'preco_venda', 150, 'estoque_minimo', 2, 'ponto_pedido', 4,
      'estoque_atual', 999, 'custo_medio', 999,
      'fiscal', jsonb_build_object('ncm', '8443.99.33', 'cest', '21.064.00', 'origem_mercadoria', 0),
      'codigos_alt', jsonb_build_array(jsonb_build_object('codigo', 'E3ALT-842024'),
                                       jsonb_build_object('codigo', 'e3alt-842024'),
                                       jsonb_build_object('codigo', 'E3FORN-77', 'tipo', 'CODIGO_FORNECEDOR')),
      'modelos', jsonb_build_array(v_mod1, v_mod2)));
    v_p1 := (v_res ->> 'id')::uuid;
    IF (v_res ->> 'criado')::boolean
       AND (SELECT count(*) FROM public.log_produtos p WHERE p.id = v_p1 AND p.tipo_item = 'SUPRIMENTO'
              AND p.marca_fabricante_id = v_marca AND coalesce(p.estoque_atual, 0) = 0 AND p.custo_medio = 0
              AND p.fabricante = 'E3TESTE Marca Katunix' AND p.categoria = 'E3TESTE Toners'
              AND p.familia = 'E3TESTE Família MP' AND p.perfil = 'E3TESTE Perfil Alto Volume'
              AND p.ncm = '84439933' AND p.cest = '2106400') = 1 THEN
      v_oks := v_oks || '2.1 produto criado com classificação, textos legados espelhados e estoque/custo ignorados';
    ELSE v_falhas := v_falhas || format('2.1 criação: %s', v_res); END IF;
    IF (SELECT count(*) FROM public.log_produtos_fiscal WHERE produto_id = v_p1 AND ncm = '84439933' AND cest = '2106400') = 1
       AND (SELECT count(*) FROM public.log_produtos_codigos_alt WHERE produto_id = v_p1) = 2
       AND (SELECT count(*) FROM public.log_produto_compatibilidade WHERE produto_id = v_p1) = 2 THEN
      v_oks := v_oks || '2.1 fiscal (NCM/CEST só dígitos), 2 códigos (repetido ignorado) e 2 modelos gravados';
    ELSE v_falhas := v_falhas || '2.1 satélites da criação não conferem'; END IF;

    -- 2.2 Atualização: troca conjuntos, apaga fiscal, chave ausente mantém valor
    v_res := public.fn_log_produto_salvar(jsonb_build_object(
      'id', v_p1, 'nome', 'E3TESTE Toner MP 3055 preto 24K',
      'fiscal', NULL,
      'codigos_alt', jsonb_build_array(jsonb_build_object('codigo', 'E3FORN-77', 'tipo', 'CODIGO_FORNECEDOR'),
                                       jsonb_build_object('codigo', 'E3ALT-NOVO')),
      'modelos', jsonb_build_array(v_mod2)));
    IF NOT (v_res ->> 'criado')::boolean
       AND (SELECT nome FROM public.log_produtos WHERE id = v_p1) = 'E3TESTE Toner MP 3055 preto 24K'
       AND (SELECT preco_venda FROM public.log_produtos WHERE id = v_p1) = 150
       AND NOT EXISTS (SELECT 1 FROM public.log_produtos_fiscal WHERE produto_id = v_p1)
       AND (SELECT ncm FROM public.log_produtos WHERE id = v_p1) IS NULL
       AND (SELECT array_agg(codigo ORDER BY codigo) FROM public.log_produtos_codigos_alt WHERE produto_id = v_p1)
           = ARRAY['E3ALT-NOVO', 'E3FORN-77']
       AND (SELECT array_agg(modelo_id) FROM public.log_produto_compatibilidade WHERE produto_id = v_p1) = ARRAY[v_mod2] THEN
      v_oks := v_oks || '2.2 atualização: nome trocado, preço mantido, fiscal apagado, códigos e modelos substituídos';
    ELSE v_falhas := v_falhas || '2.2 atualização parcial não confere'; END IF;

    -- 2.3 Recusas com mensagem clara
    BEGIN
      PERFORM public.fn_log_produto_salvar(jsonb_build_object('nome', 'E3TESTE duplicado', 'sku', 'e3-teste-001'));
      v_falhas := v_falhas || '2.3 SKU repetido ACEITO';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
      IF SQLERRM ILIKE '%SKU%' THEN v_oks := v_oks || '2.3 SKU repetido recusado (sem diferenciar maiúsculas)';
      ELSE v_falhas := v_falhas || ('2.3 SKU: ' || SQLERRM); END IF;
    END;
    BEGIN
      PERFORM public.fn_log_produto_salvar(jsonb_build_object('nome', 'E3TESTE NCM ruim', 'fiscal', jsonb_build_object('ncm', '1234')));
      v_falhas := v_falhas || '2.3 NCM inválido ACEITO';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.3 NCM com menos de 8 dígitos recusado';
    END;
    BEGIN
      PERFORM public.fn_log_produto_salvar(jsonb_build_object('nome', 'E3TESTE EAN ruim', 'ean_gtin', '123'));
      v_falhas := v_falhas || '2.3 EAN inválido ACEITO';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.3 EAN/GTIN inválido recusado';
    END;
    BEGIN
      PERFORM public.fn_log_produto_salvar(jsonb_build_object('nome', '  '));
      v_falhas := v_falhas || '2.3 produto sem nome ACEITO';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.3 produto sem nome recusado';
    END;
    BEGIN
      PERFORM public.fn_log_produto_salvar(jsonb_build_object('nome', 'E3TESTE máquina ruim', 'tipo_item', 'MAQUINA',
                'maquina', jsonb_build_object('velocidade_ppm', 0)));
      v_falhas := v_falhas || '2.3 máquina com ppm 0 ACEITA';
    EXCEPTION WHEN SQLSTATE '22023' THEN v_oks := v_oks || '2.3 especificação de máquina inválida recusada';
    END;
    IF v_prod_b IS NOT NULL THEN
      BEGIN
        PERFORM public.fn_log_produto_salvar(jsonb_build_object('id', v_prod_b, 'nome', 'invasão'));
        v_falhas := v_falhas || '2.3 editou produto de OUTRO tenant';
      EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.3 produto de outro tenant recusado';
      END;
    END IF;

    -- 2.4 Massa para os filtros da busca
    v_p2 := (public.fn_log_produto_salvar(jsonb_build_object(
      'nome', 'E3TESTE Cilindro MP 3055', 'sku', 'E3-TESTE-002', 'tipo_item', 'PECA',
      'condicao', 'ORIGINAL_RECONDICIONADO', 'marca_fabricante_id', v_marca2, 'categoria_id', v_cat,
      'maquina', NULL)) ->> 'id')::uuid;
    v_p3 := (public.fn_log_produto_salvar(jsonb_build_object(
      'nome', 'E3TESTE Multifuncional Ricox MP 3055', 'sku', 'E3-TESTE-003', 'tipo_item', 'MAQUINA',
      'condicao', 'ORIGINAL_USADO', 'maquina', jsonb_build_object('ano_lancamento', 2016, 'velocidade_ppm', 30,
      'cor_mono', 'mono', 'tipo_equipamento', 'multifuncional', 'tamanho_max_midia', 'A3'))) ->> 'id')::uuid;
    v_p4 := (public.fn_log_produto_salvar(jsonb_build_object(
      'nome', 'E3TESTE Insumo inativo', 'sku', 'E3-TESTE-004', 'tipo_item', 'INSUMO', 'ativo', false)) ->> 'id')::uuid;
    IF (SELECT count(*) FROM public.log_produtos_maquinas WHERE produto_id = v_p3 AND cor_mono = 'MONO'
          AND tipo_equipamento = 'MULTIFUNCIONAL' AND velocidade_ppm = 30) = 1 THEN
      v_oks := v_oks || '2.4 especificação da máquina gravada (cor/mono e tipo normalizados)';
    ELSE v_falhas := v_falhas || '2.4 especificação da máquina não gravada'; END IF;

    -- Saldos: p1 +5 no 2º Andar; p2 -2 na Área Técnica (venda antes da NF)
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_p1, p_tipo => 'ENTRADA', p_quantidade => 5,
              p_local_destino_id => v_l2, p_custo_unitario => 80, p_origem_modulo => 'NF_ENTRADA');
    PERFORM public.fn_log_movimentar_estoque(p_produto_id => v_p2, p_tipo => 'SAIDA', p_quantidade => 2,
              p_local_origem_id => v_lat, p_origem_modulo => 'VENDA', p_permitir_negativo => true);

    -- Em compra (p3) e em recondicionamento (p2), montados como superusuário
    PERFORM set_config('role', 'none', true);
    BEGIN
      INSERT INTO public.log_pedidos_compra (fornecedor_nome, status) VALUES ('E3 TESTE Fornecedor', 'Aberto') RETURNING id INTO v_ped;
      INSERT INTO public.log_pedidos_compra_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
      VALUES (v_ped, v_p3, 'E3TESTE Multifuncional', 1, 5000, 5000);
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('em compra: pedido de teste não montado (' || SQLERRM || ')');
    END;
    BEGIN
      INSERT INTO public.osr_ordens (tenant_id, status) VALUES (v_tenant, 'Pendente') RETURNING id INTO v_ordem;
      INSERT INTO public.osr_ativos (tenant_id, produto_id, origem_carcaca, propriedade_carcaca)
      VALUES (v_tenant, v_p2, 'OR', 'EMPRESA') RETURNING id INTO v_ativo;
      INSERT INTO public.osr_itens (tenant_id, ordem_id, ativo_id, status) VALUES (v_tenant, v_ordem, v_ativo, 'Pendente');
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('em recondicionamento: OSR de teste não montada (' || SQLERRM || ')');
    END;
    PERFORM set_config('role', 'authenticated', true);

    -- 2.5 Filtros (termo comum 'E3TESTE' para isolar a massa do teste)
    -- Cada filtro, comparando os ids obtidos (só da massa do teste) com os esperados
    DECLARE
      r        record;
      v_obtido uuid[];
      v_esper  uuid[];
    BEGIN
      FOR r IN SELECT * FROM (VALUES
        ('tipo SUPRIMENTO',               jsonb_build_object('tipo_item', 'SUPRIMENTO'),                       ARRAY[v_p1]),
        ('tipos PECA e MAQUINA (array)',  jsonb_build_object('tipo_item', jsonb_build_array('PECA', 'MAQUINA')), ARRAY[v_p2, v_p3]),
        ('condição ORIGINAL_USADO',       jsonb_build_object('condicao', 'ORIGINAL_USADO'),                    ARRAY[v_p3]),
        ('marca Katunix',                 jsonb_build_object('marca_id', v_marca),                             ARRAY[v_p1]),
        ('categoria Toners',              jsonb_build_object('categoria_id', v_cat),                           ARRAY[v_p1, v_p2]),
        ('família MP',                    jsonb_build_object('familia_id', v_fam),                             ARRAY[v_p1]),
        ('perfil Alto Volume',            jsonb_build_object('perfil_id', v_perf),                             ARRAY[v_p1]),
        ('local 2º Andar',                jsonb_build_object('local_id', v_l2),                                ARRAY[v_p1]),
        ('local Área Técnica',            jsonb_build_object('local_id', v_lat),                               ARRAY[v_p2]),
        ('apenas com saldo',              jsonb_build_object('apenas_com_saldo', true),                        ARRAY[v_p1]),
        ('com saldo na Área Técnica',     jsonb_build_object('apenas_com_saldo', true, 'local_id', v_lat),     ARRAY[]::uuid[]),
        ('apenas negativo',               jsonb_build_object('apenas_negativo', true),                         ARRAY[v_p2]),
        ('em compra',                     jsonb_build_object('em_compra', true),                               ARRAY[v_p3]),
        ('em recondicionamento',          jsonb_build_object('em_recondicionamento', true),                    ARRAY[v_p2]),
        ('ativos (padrão)',               '{}'::jsonb,                                                         ARRAY[v_p1, v_p2, v_p3]),
        ('inativos',                      jsonb_build_object('status', 'INATIVOS'),                            ARRAY[v_p4]),
        ('todos',                         jsonb_build_object('status', 'todos'),                               ARRAY[v_p1, v_p2, v_p3, v_p4]),
        ('combinado categoria + negativo', jsonb_build_object('categoria_id', v_cat, 'apenas_negativo', true), ARRAY[v_p2])
      ) AS t(nome, filtro, esperado)
      LOOP
        SELECT coalesce(array_agg(b.produto_id ORDER BY b.produto_id), ARRAY[]::uuid[]) INTO v_obtido
        FROM public.fn_log_catalogo_buscar('E3TESTE', 1, 50, r.filtro) b
        WHERE b.produto_id IN (v_p1, v_p2, v_p3, v_p4);
        SELECT coalesce(array_agg(x ORDER BY x), ARRAY[]::uuid[]) INTO v_esper FROM unnest(r.esperado) x;
        IF v_obtido = v_esper THEN
          v_oks := v_oks || format('2.5 filtro %s', r.nome);
        ELSIF r.nome IN ('em compra', 'em recondicionamento') AND array_length(v_inconcl, 1) > 0 THEN
          v_inconcl := v_inconcl || format('2.5 filtro %s sem massa', r.nome);
        ELSE
          v_falhas := v_falhas || format('2.5 filtro %s: obtido %s, esperado %s', r.nome, cardinality(v_obtido), cardinality(v_esper));
        END IF;
      END LOOP;
    END;

    -- Colunas novas no retorno e busca por modelo/código alternativo
    SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar('E3ALT-NOVO', 1, 15) b
    WHERE b.produto_id = v_p1 AND b.marca_fabricante_nome = 'E3TESTE Marca Katunix' AND b.categoria_nome = 'E3TESTE Toners'
      AND b.familia_nome = 'E3TESTE Família MP' AND b.perfil_nome = 'E3TESTE Perfil Alto Volume' AND b.saldo_disponivel_total = 5;
    IF v_qtd = 1 THEN v_oks := v_oks || '2.5 busca por código alternativo devolve marca, categoria, família, perfil e saldo';
    ELSE v_falhas := v_falhas || '2.5 busca por código alternativo sem as colunas de classificação'; END IF;
    SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar('MP 4055', 1, 15) b WHERE b.produto_id = v_p1;
    IF v_qtd = 1 THEN v_oks := v_oks || '2.5 busca por modelo compatível encontra o toner';
    ELSE v_falhas := v_falhas || '2.5 busca por modelo compatível não encontrou'; END IF;
    SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar('Katunix', 1, 15) b WHERE b.produto_id = v_p1;
    IF v_qtd = 1 THEN v_oks := v_oks || '2.5 busca pelo nome da marca do fabricante encontra o produto';
    ELSE v_falhas := v_falhas || '2.5 busca pela marca não encontrou'; END IF;
    PERFORM set_config('role', 'none', true);  -- texto legado de modelos (sem passar pela RPC)
    UPDATE public.log_produtos SET modelo = 'E3TESTE Zeta Z7700 / Z7800' WHERE id = v_p2;
    PERFORM set_config('role', 'authenticated', true);
    SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar('Z7800', 1, 15) b WHERE b.produto_id = v_p2 AND b.modelo_legado LIKE '%Z7800%';
    IF v_qtd = 1 THEN v_oks := v_oks || '2.5 busca pelo texto legado de modelos encontra o produto antigo';
    ELSE v_falhas := v_falhas || '2.5 busca pelo texto legado de modelos não encontrou'; END IF;
    SELECT count(*), max(b.total_registros) INTO v_qtd, v_num FROM public.fn_log_catalogo_buscar('E3TESTE', 1, 2) b;
    IF v_qtd = 2 AND v_num >= 3 THEN v_oks := v_oks || format('2.5 paginação: 2 na página, total %s', v_num);
    ELSE v_falhas := v_falhas || format('2.5 paginação: %s linhas, total %s', v_qtd, v_num); END IF;
    IF v_prod_b IS NOT NULL THEN
      SELECT count(*) INTO v_qtd FROM public.fn_log_catalogo_buscar('E3TESTE Produto B', 1, 15, '{"status":"TODOS"}') b
      WHERE b.produto_id = v_prod_b;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.5 produto de outro tenant invisível na busca';
      ELSE v_falhas := v_falhas || '2.5 produto de outro tenant VISÍVEL na busca'; END IF;
    END IF;

    -- 2.6 Mídias: caminho no prefixo do tenant e lixeira
    v_path := v_tenant::text || '/produtos/' || v_p1::text || '/e3teste-a.webp';
    UPDATE public.log_produtos
    SET imagem_path = v_path, imagem_thumb_path = replace(v_path, '.webp', '_thumb.webp')
    WHERE id = v_p1;
    IF NOT EXISTS (SELECT 1 FROM public.log_arquivos_remover WHERE storage_path LIKE '%e3teste-a%') THEN
      v_oks := v_oks || '2.6 primeira imagem não vai para a lixeira';
    ELSE v_falhas := v_falhas || '2.6 primeira imagem foi para a lixeira'; END IF;

    UPDATE public.log_produtos
    SET imagem_path = replace(v_path, 'e3teste-a', 'e3teste-b'),
        imagem_thumb_path = replace(v_path, 'e3teste-a.webp', 'e3teste-b_thumb.webp')
    WHERE id = v_p1;
    SELECT count(*) INTO v_qtd FROM public.log_arquivos_remover
    WHERE storage_path IN (v_path, replace(v_path, '.webp', '_thumb.webp')) AND origem = 'log_produtos' AND removido_em IS NULL;
    IF v_qtd = 2 THEN v_oks := v_oks || '2.6 troca de imagem: imagem e miniatura antigas na lixeira';
    ELSE v_falhas := v_falhas || format('2.6 troca de imagem enfileirou %s caminho(s)', v_qtd); END IF;

    UPDATE public.log_produtos SET imagem_path = NULL, imagem_thumb_path = NULL WHERE id = v_p1;
    SELECT count(*) INTO v_qtd FROM public.log_arquivos_remover WHERE storage_path LIKE '%e3teste-b%' AND removido_em IS NULL;
    IF v_qtd = 2 THEN v_oks := v_oks || '2.6 remoção da imagem: os 2 arquivos na lixeira';
    ELSE v_falhas := v_falhas || format('2.6 remoção da imagem enfileirou %s caminho(s)', v_qtd); END IF;

    BEGIN
      UPDATE public.log_produtos SET imagem_path = coalesce(v_tenant_b, gen_random_uuid())::text || '/produtos/x/y.webp' WHERE id = v_p1;
      v_falhas := v_falhas || '2.6 caminho de imagem fora do prefixo do tenant ACEITO';
    EXCEPTION WHEN check_violation THEN v_oks := v_oks || '2.6 caminho de imagem de outro tenant recusado';
    END;

    INSERT INTO public.log_produtos_identificacao (produto_id, nota, foto_path)
    VALUES (v_p1, 'E3TESTE engrenagem de 59 dentes = cilindro D203', v_tenant::text || '/identificacao/' || v_p1::text || '/e3teste-n.webp')
    RETURNING id INTO v_nota;
    DELETE FROM public.log_produtos_identificacao WHERE id = v_nota;
    SELECT count(*) INTO v_qtd FROM public.log_arquivos_remover
    WHERE storage_path LIKE '%e3teste-n.webp' AND origem = 'log_produtos_identificacao';
    IF v_qtd = 1 THEN v_oks := v_oks || '2.6 exclusão da nota de identificação: foto na lixeira';
    ELSE v_falhas := v_falhas || '2.6 foto da nota excluída não foi para a lixeira'; END IF;

    SELECT public.fn_log_arquivos_confirmar_remocao(ARRAY[v_path, replace(v_path, '.webp', '_thumb.webp')]) INTO v_qtd;
    IF v_qtd = 2 AND NOT EXISTS (SELECT 1 FROM public.log_arquivos_remover
                                 WHERE storage_path IN (v_path, replace(v_path, '.webp', '_thumb.webp')) AND removido_em IS NULL) THEN
      v_oks := v_oks || '2.6 baixa na lixeira dos arquivos que já não existem no bucket';
    ELSE v_falhas := v_falhas || format('2.6 baixa na lixeira: %s', v_qtd); END IF;

    BEGIN
      INSERT INTO public.log_arquivos_remover (tenant_id, storage_path, origem) VALUES (v_tenant, v_tenant::text || '/x.webp', 'log_produtos');
      v_falhas := v_falhas || '2.6 escrita direta na lixeira ACEITA';
    EXCEPTION WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.6 escrita direta na lixeira recusada';
    END;

    -- 2.7 Storage: inserção no prefixo do próprio tenant e recusa em outro
    BEGIN
      INSERT INTO storage.objects (bucket_id, name, owner)
      VALUES ('log-catalogo', v_tenant::text || '/produtos/' || v_p1::text || '/e3teste-storage.webp', v_admin_uid::uuid);
      v_oks := v_oks || '2.7 objeto aceito no prefixo do próprio tenant';
      SELECT public.fn_log_arquivos_confirmar_remocao(ARRAY[v_tenant::text || '/produtos/' || v_p1::text || '/e3teste-storage.webp']) INTO v_qtd;
      IF v_qtd = 0 THEN v_oks := v_oks || '2.7 lixeira não dá baixa em arquivo que ainda existe';
      ELSE v_falhas := v_falhas || '2.7 lixeira deu baixa em arquivo que ainda existe'; END IF;
    EXCEPTION WHEN OTHERS THEN
      v_inconcl := v_inconcl || ('storage: inserção direta em storage.objects indisponível (' || SQLERRM || ')');
    END;
    BEGIN
      INSERT INTO storage.objects (bucket_id, name, owner)
      VALUES ('log-catalogo', gen_random_uuid()::text || '/produtos/x/e3teste.webp', v_admin_uid::uuid);
      v_falhas := v_falhas || '2.7 objeto aceito no prefixo de OUTRO tenant';
    EXCEPTION
      WHEN SQLSTATE '42501' THEN v_oks := v_oks || '2.7 objeto em prefixo de outro tenant recusado (RLS)';
      WHEN OTHERS THEN v_inconcl := v_inconcl || ('storage: recusa por prefixo não verificada (' || SQLERRM || ')');
    END;

    RAISE EXCEPTION USING ERRCODE = 'P0E3T', MESSAGE = 'fim do teste';
  EXCEPTION
    WHEN SQLSTATE 'P0E3T' THEN NULL;  -- desfaz tudo do subbloco
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_estado = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
      v_falhas := v_falhas || format('erro não tratado (%s): %s', v_estado, v_msg);
  END;

  PERFORM set_config('role', 'none', true);

  RAISE NOTICE 'E3 ok (%): %', coalesce(array_length(v_oks, 1), 0), array_to_string(v_oks, ' | ');
  IF array_length(v_inconcl, 1) > 0 THEN
    RAISE NOTICE 'E3 inconclusivo: %', array_to_string(v_inconcl, ' | ');
  END IF;
  IF array_length(v_falhas, 1) > 0 THEN
    RAISE EXCEPTION 'E3 FALHOU (%): %', array_length(v_falhas, 1), array_to_string(v_falhas, ' | ');
  END IF;
END $$;

ROLLBACK;
