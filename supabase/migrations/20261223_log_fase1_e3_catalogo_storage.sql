-- =====================================================================
-- Logística · Fase 1 · Entrega 3
-- Catálogo: mídias no Storage, migração dos textos legados para os
-- domínios, disponibilidade com classificação e miniatura, busca com
-- filtros combinados e gravação atômica do produto.
--
--   1. Bucket privado log-catalogo (só WebP, 2 MB), pasta raiz = tenant_id:
--        {tenant}/produtos/{produto}/{uuid}.webp e {uuid}_thumb.webp
--        {tenant}/identificacao/{produto}/{uuid}.webp
--      Políticas SELECT/INSERT/DELETE no prefixo do tenant; sem UPDATE e
--      sem anon. Caminhos gravados nas tabelas precisam estar no prefixo
--      do próprio tenant (CHECK).
--   2. Lixeira log_arquivos_remover: gatilhos guardam o caminho antigo ao
--      trocar/remover a imagem do produto ou a foto da nota de
--      identificação (e ao excluir o registro). O front apaga o arquivo e
--      confirma com fn_log_arquivos_confirmar_remocao, que só dá baixa se
--      o objeto já não existir no bucket.
--   3. Textos legados de log_produtos (fabricante, categoria, familia,
--      perfil, ncm, cest) -> log_marcas (fabricante do item),
--      log_categorias, log_familias, log_perfis e log_produtos_fiscal.
--      Só preenche o que está vazio; as colunas texto ficam (leitura do
--      legado) e passam a ser sincronizadas por fn_log_produto_salvar.
--   4. vw_log_catalogo_disponibilidade ganha marca, categoria, família,
--      perfil (id e nome), caminhos da imagem e o texto legado de modelos
--      (colunas no fim). A busca também procura no nome da marca e no texto
--      legado de modelos (produtos antigos sem compatibilidade cadastrada).
--   5. fn_log_catalogo_buscar(p_termo, p_pagina, p_tamanho, p_filtros
--      jsonb): filtros combinados (tipo, condição, marca, categoria,
--      família, perfil, local, com saldo, saldo negativo, em
--      recondicionamento, em compra, ativos/inativos/todos).
--   6. fn_log_produto_salvar(p_produto jsonb): produto + fiscal + máquina
--      + códigos alternativos + modelos compatíveis numa transação.
--      Estoque e custos ficam com o motor (E2).
--
-- Para colar e rodar no SQL Editor do Supabase: sem BEGIN/COMMIT externos,
-- sem TEMP TABLE, sem schema auxiliar; checagens em blocos DO
-- independentes. Pode ser rodada de novo. ANTES: backup.
-- DEPOIS: supabase/tests/log_fase1_e3_check.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Guardas
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_qtd integer;
BEGIN
  IF to_regprocedure('public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean)') IS NULL
     OR to_regclass('public.vw_log_catalogo_disponibilidade') IS NULL
     OR to_regclass('public.log_marcas') IS NULL THEN
    RAISE EXCEPTION 'E3 abortada: aplique antes a E2 (20261222_log_fase1_e2_ledger_atomico.sql).';
  END IF;
  IF to_regclass('storage.buckets') IS NULL OR to_regclass('storage.objects') IS NULL THEN
    RAISE EXCEPTION 'E3 abortada: schema storage do Supabase não encontrado.';
  END IF;

  -- Os textos legados viram nomes de até 80 caracteres nos domínios
  SELECT count(*) INTO v_qtd FROM public.log_produtos
  WHERE length(btrim(coalesce(fabricante, ''))) > 80 OR length(btrim(coalesce(categoria, ''))) > 80
     OR length(btrim(coalesce(familia, ''))) > 80 OR length(btrim(coalesce(perfil, ''))) > 80;
  IF v_qtd > 0 THEN
    RAISE NOTICE 'E3: % produto(s) com fabricante/categoria/família/perfil acima de 80 caracteres: o nome será cortado em 80 no domínio.', v_qtd;
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 1. Storage: bucket privado log-catalogo
-- ---------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('log-catalogo', 'log-catalogo', false, 2097152, ARRAY['image/webp'])
ON CONFLICT (id) DO UPDATE
SET public             = false,
    file_size_limit    = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS log_catalogo_storage_select ON storage.objects;
DROP POLICY IF EXISTS log_catalogo_storage_insert ON storage.objects;
DROP POLICY IF EXISTS log_catalogo_storage_delete ON storage.objects;

CREATE POLICY log_catalogo_storage_select ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'log-catalogo' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);

CREATE POLICY log_catalogo_storage_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'log-catalogo' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);

CREATE POLICY log_catalogo_storage_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'log-catalogo' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);
-- Sem UPDATE (cada versão da imagem tem caminho novo) e sem anon.

-- Caminhos gravados nas tabelas: no prefixo do próprio tenant
DO $$
DECLARE
  r       record;
  v_ruins integer;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('log_produtos',               'log_produtos_imagem_path_chk',       'imagem_path'),
    ('log_produtos',               'log_produtos_imagem_thumb_path_chk', 'imagem_thumb_path'),
    ('log_produtos_identificacao', 'log_produtos_identificacao_foto_chk', 'foto_path')
  ) AS v(tabela, nome, coluna)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = r.nome
                   AND conrelid = format('public.%I', r.tabela)::regclass) THEN
      EXECUTE format('SELECT count(*) FROM public.%I WHERE %I IS NOT NULL AND split_part(%I, ''/'', 1) <> tenant_id::text',
                     r.tabela, r.coluna, r.coluna) INTO v_ruins;
      EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I CHECK (%I IS NULL OR split_part(%I, ''/'', 1) = tenant_id::text)%s',
                     r.tabela, r.nome, r.coluna, r.coluna, CASE WHEN v_ruins > 0 THEN ' NOT VALID' ELSE '' END);
      IF v_ruins > 0 THEN
        RAISE NOTICE 'E3: % linha(s) de %.% fora do prefixo do tenant: CHECK % criado NOT VALID (vale para gravações novas).',
          v_ruins, r.tabela, r.coluna, r.nome;
      END IF;
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 2. Lixeira de mídias (log_arquivos_remover)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.log_arquivos_remover (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid NOT NULL REFERENCES public.empresas_saas(id),
  bucket        text NOT NULL DEFAULT 'log-catalogo',
  storage_path  text NOT NULL,
  origem        text NOT NULL,
  criado_em     timestamptz NOT NULL DEFAULT now(),
  criado_por    text DEFAULT (auth.jwt() ->> 'email'),
  tentativas    integer NOT NULL DEFAULT 0,
  removido_em   timestamptz,
  CONSTRAINT log_arquivos_remover_bucket_chk CHECK (bucket = 'log-catalogo'),
  CONSTRAINT log_arquivos_remover_origem_chk CHECK (origem IN ('log_produtos', 'log_produtos_identificacao')),
  CONSTRAINT log_arquivos_remover_path_chk   CHECK (split_part(storage_path, '/', 1) = tenant_id::text),
  CONSTRAINT log_arquivos_remover_uk         UNIQUE (bucket, storage_path)
);

CREATE INDEX IF NOT EXISTS log_arquivos_remover_pendentes_idx
  ON public.log_arquivos_remover (tenant_id, criado_em) WHERE removido_em IS NULL;

COMMENT ON TABLE public.log_arquivos_remover IS
  'Fila de mídias a apagar do bucket log-catalogo. Escrita só por gatilhos; baixa por fn_log_arquivos_confirmar_remocao depois que o front apaga o arquivo.';

ALTER TABLE public.log_arquivos_remover ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS log_arquivos_remover_select ON public.log_arquivos_remover;
CREATE POLICY log_arquivos_remover_select ON public.log_arquivos_remover
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual());
REVOKE ALL ON public.log_arquivos_remover FROM anon;
REVOKE ALL ON public.log_arquivos_remover FROM authenticated;
GRANT SELECT ON public.log_arquivos_remover TO authenticated;

-- Enfileira o caminho antigo (troca, remoção ou exclusão do registro).
-- DEFINER: a fila não aceita escrita direta dos usuários.
CREATE OR REPLACE FUNCTION public.fn_log_arquivos_enfileirar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_antigos text[];
  v_novos   text[] := ARRAY[]::text[];
  v_path    text;
BEGIN
  IF TG_TABLE_NAME = 'log_produtos' THEN
    v_antigos := ARRAY[OLD.imagem_path, OLD.imagem_thumb_path];
    IF TG_OP = 'UPDATE' THEN
      v_novos := ARRAY[NEW.imagem_path, NEW.imagem_thumb_path];
    END IF;
  ELSE
    v_antigos := ARRAY[OLD.foto_path];
    IF TG_OP = 'UPDATE' THEN
      v_novos := ARRAY[NEW.foto_path];
    END IF;
  END IF;

  FOREACH v_path IN ARRAY v_antigos LOOP
    IF v_path IS NOT NULL
       AND NOT (v_path = ANY (array_remove(v_novos, NULL)))
       AND split_part(v_path, '/', 1) = OLD.tenant_id::text THEN
      INSERT INTO public.log_arquivos_remover (tenant_id, storage_path, origem)
      VALUES (OLD.tenant_id, v_path, TG_TABLE_NAME)
      ON CONFLICT (bucket, storage_path) DO NOTHING;
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_log_arquivos_enfileirar() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_log_produtos_midia_lixeira ON public.log_produtos;
CREATE TRIGGER trg_log_produtos_midia_lixeira
  AFTER UPDATE OF imagem_path, imagem_thumb_path OR DELETE ON public.log_produtos
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_arquivos_enfileirar();

DROP TRIGGER IF EXISTS trg_log_identificacao_midia_lixeira ON public.log_produtos_identificacao;
CREATE TRIGGER trg_log_identificacao_midia_lixeira
  AFTER UPDATE OF foto_path OR DELETE ON public.log_produtos_identificacao
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_arquivos_enfileirar();

-- Baixa na lixeira: só o que já não existe no bucket; o que ainda existe
-- conta uma tentativa. Devolve quantos caminhos foram baixados.
CREATE OR REPLACE FUNCTION public.fn_log_arquivos_confirmar_remocao(p_paths text[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant uuid := public.fn_tenant_atual();
  v_qtd    integer;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF p_paths IS NULL OR cardinality(p_paths) = 0 THEN
    RETURN 0;
  END IF;
  IF cardinality(p_paths) > 200 THEN
    RAISE EXCEPTION 'Máximo de 200 caminhos por chamada.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.log_arquivos_remover r
  SET removido_em = now()
  WHERE r.tenant_id = v_tenant
    AND r.storage_path = ANY (p_paths)
    AND r.removido_em IS NULL
    AND NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = r.bucket AND o.name = r.storage_path);
  GET DIAGNOSTICS v_qtd = ROW_COUNT;

  UPDATE public.log_arquivos_remover r
  SET tentativas = r.tentativas + 1
  WHERE r.tenant_id = v_tenant
    AND r.storage_path = ANY (p_paths)
    AND r.removido_em IS NULL;

  RETURN v_qtd;
END;
$$;

COMMENT ON FUNCTION public.fn_log_arquivos_confirmar_remocao(text[]) IS
  'Dá baixa na lixeira de mídias do catálogo (tenant atual) para os caminhos que já não existem no bucket log-catalogo.';

REVOKE ALL ON FUNCTION public.fn_log_arquivos_confirmar_remocao(text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_arquivos_confirmar_remocao(text[]) TO authenticated;

-- ---------------------------------------------------------------------
-- 3. Textos legados -> domínios (só o que está vazio)
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_marcas      integer;
  v_categorias  integer;
  v_familias    integer;
  v_perfis      integer;
  v_fiscal      integer;
  v_ncm_ruim    integer;
  v_pendentes   integer;
BEGIN
  -- 3.1 Fabricante -> log_marcas (papel fabricante do item)
  INSERT INTO public.log_marcas (tenant_id, nome, fabricante_item)
  SELECT DISTINCT ON (p.tenant_id, lower(btrim(left(btrim(p.fabricante), 80))))
         p.tenant_id, btrim(left(btrim(p.fabricante), 80)), true
  FROM public.log_produtos p
  WHERE p.marca_fabricante_id IS NULL AND nullif(btrim(p.fabricante), '') IS NOT NULL
  ORDER BY p.tenant_id, lower(btrim(left(btrim(p.fabricante), 80))), btrim(p.fabricante)
  ON CONFLICT (tenant_id, lower(btrim(nome))) DO UPDATE SET fabricante_item = true;

  UPDATE public.log_produtos p
  SET marca_fabricante_id = m.id
  FROM public.log_marcas m
  WHERE p.marca_fabricante_id IS NULL
    AND nullif(btrim(p.fabricante), '') IS NOT NULL
    AND m.tenant_id = p.tenant_id
    AND lower(btrim(m.nome)) = lower(btrim(left(btrim(p.fabricante), 80)));
  GET DIAGNOSTICS v_marcas = ROW_COUNT;

  -- 3.2 Categoria
  INSERT INTO public.log_categorias (tenant_id, nome)
  SELECT DISTINCT ON (p.tenant_id, lower(btrim(left(btrim(p.categoria), 80))))
         p.tenant_id, btrim(left(btrim(p.categoria), 80))
  FROM public.log_produtos p
  WHERE p.categoria_id IS NULL AND nullif(btrim(p.categoria), '') IS NOT NULL
  ORDER BY p.tenant_id, lower(btrim(left(btrim(p.categoria), 80))), btrim(p.categoria)
  ON CONFLICT (tenant_id, lower(btrim(nome))) DO NOTHING;

  UPDATE public.log_produtos p
  SET categoria_id = c.id
  FROM public.log_categorias c
  WHERE p.categoria_id IS NULL
    AND nullif(btrim(p.categoria), '') IS NOT NULL
    AND c.tenant_id = p.tenant_id
    AND lower(btrim(c.nome)) = lower(btrim(left(btrim(p.categoria), 80)));
  GET DIAGNOSTICS v_categorias = ROW_COUNT;

  -- 3.3 Família
  INSERT INTO public.log_familias (tenant_id, nome)
  SELECT DISTINCT ON (p.tenant_id, lower(btrim(left(btrim(p.familia), 80))))
         p.tenant_id, btrim(left(btrim(p.familia), 80))
  FROM public.log_produtos p
  WHERE p.familia_id IS NULL AND nullif(btrim(p.familia), '') IS NOT NULL
  ORDER BY p.tenant_id, lower(btrim(left(btrim(p.familia), 80))), btrim(p.familia)
  ON CONFLICT (tenant_id, lower(btrim(nome))) DO NOTHING;

  UPDATE public.log_produtos p
  SET familia_id = f.id
  FROM public.log_familias f
  WHERE p.familia_id IS NULL
    AND nullif(btrim(p.familia), '') IS NOT NULL
    AND f.tenant_id = p.tenant_id
    AND lower(btrim(f.nome)) = lower(btrim(left(btrim(p.familia), 80)));
  GET DIAGNOSTICS v_familias = ROW_COUNT;

  -- 3.4 Perfil
  INSERT INTO public.log_perfis (tenant_id, nome)
  SELECT DISTINCT ON (p.tenant_id, lower(btrim(left(btrim(p.perfil), 80))))
         p.tenant_id, btrim(left(btrim(p.perfil), 80))
  FROM public.log_produtos p
  WHERE p.perfil_id IS NULL AND nullif(btrim(p.perfil), '') IS NOT NULL
  ORDER BY p.tenant_id, lower(btrim(left(btrim(p.perfil), 80))), btrim(p.perfil)
  ON CONFLICT (tenant_id, lower(btrim(nome))) DO NOTHING;

  UPDATE public.log_produtos p
  SET perfil_id = pf.id
  FROM public.log_perfis pf
  WHERE p.perfil_id IS NULL
    AND nullif(btrim(p.perfil), '') IS NOT NULL
    AND pf.tenant_id = p.tenant_id
    AND lower(btrim(pf.nome)) = lower(btrim(left(btrim(p.perfil), 80)));
  GET DIAGNOSTICS v_perfis = ROW_COUNT;

  -- 3.5 NCM/CEST -> log_produtos_fiscal (só dígitos no formato certo)
  INSERT INTO public.log_produtos_fiscal (produto_id, tenant_id, ncm, cest)
  SELECT p.id, p.tenant_id,
         CASE WHEN regexp_replace(coalesce(p.ncm, ''), '\D', '', 'g') ~ '^[0-9]{8}$'
              THEN regexp_replace(p.ncm, '\D', '', 'g') END,
         CASE WHEN regexp_replace(coalesce(p.cest, ''), '\D', '', 'g') ~ '^[0-9]{7}$'
              THEN regexp_replace(p.cest, '\D', '', 'g') END
  FROM public.log_produtos p
  WHERE NOT EXISTS (SELECT 1 FROM public.log_produtos_fiscal f WHERE f.produto_id = p.id)
    AND (regexp_replace(coalesce(p.ncm, ''), '\D', '', 'g') ~ '^[0-9]{8}$'
         OR regexp_replace(coalesce(p.cest, ''), '\D', '', 'g') ~ '^[0-9]{7}$');
  GET DIAGNOSTICS v_fiscal = ROW_COUNT;

  SELECT count(*) INTO v_ncm_ruim FROM public.log_produtos p
  WHERE (nullif(btrim(p.ncm), '') IS NOT NULL AND regexp_replace(p.ncm, '\D', '', 'g') !~ '^[0-9]{8}$')
     OR (nullif(btrim(p.cest), '') IS NOT NULL AND regexp_replace(p.cest, '\D', '', 'g') !~ '^[0-9]{7}$');

  -- Conferência: todo texto preenchido ganhou o id do domínio
  SELECT count(*) INTO v_pendentes FROM public.log_produtos p
  WHERE (nullif(btrim(p.fabricante), '') IS NOT NULL AND p.marca_fabricante_id IS NULL)
     OR (nullif(btrim(p.categoria), '') IS NOT NULL AND p.categoria_id IS NULL)
     OR (nullif(btrim(p.familia), '') IS NOT NULL AND p.familia_id IS NULL)
     OR (nullif(btrim(p.perfil), '') IS NOT NULL AND p.perfil_id IS NULL);
  IF v_pendentes > 0 THEN
    RAISE EXCEPTION 'E3 abortada: % produto(s) ficaram com texto legado sem o id do domínio.', v_pendentes;
  END IF;

  RAISE NOTICE 'E3 legado -> domínios: marca em % produto(s), categoria em %, família em %, perfil em %, fiscal criado em %; % produto(s) com NCM/CEST fora do formato (não migrados, revise na ficha).',
    v_marcas, v_categorias, v_familias, v_perfis, v_fiscal, v_ncm_ruim;
END $$;

-- ---------------------------------------------------------------------
-- 4. Disponibilidade com classificação e imagem (colunas novas no fim)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_log_catalogo_disponibilidade
WITH (security_invoker = true)
AS
SELECT
  p.id                                         AS produto_id,
  p.tenant_id,
  p.sku,
  p.nome,
  p.part_number,
  p.tipo_item,
  p.condicao,
  p.unidade_medida,
  p.ativo,
  p.publicar_marketplace,
  p.preco_venda,
  p.custo_medio,
  p.ultimo_custo,
  p.estoque_minimo,
  coalesce(sl.saldo_total, 0)                  AS saldo_disponivel_total,
  coalesce(sl.reservado_total, 0)              AS saldo_reservado_total,
  coalesce(sl.saldo_venda, 0)                  AS saldo_disponivel_venda,
  coalesce(sl.por_local, '[]'::jsonb)          AS saldos_por_local,
  coalesce(rc.qtd, 0)                          AS qtd_em_recondicionamento,
  av.nota_media,
  coalesce(av.qtd, 0)                          AS qtd_avaliacoes,
  coalesce(oc.qtd, 0)                          AS qtd_em_compra,
  p.marca_fabricante_id,
  mf.nome                                      AS marca_fabricante_nome,
  p.categoria_id,
  ct.nome                                      AS categoria_nome,
  p.familia_id,
  fm.nome                                      AS familia_nome,
  p.perfil_id,
  pf.nome                                      AS perfil_nome,
  p.imagem_path,
  p.imagem_thumb_path,
  p.modelo                                     AS modelo_legado
FROM public.log_produtos p
LEFT JOIN public.log_marcas mf     ON mf.id = p.marca_fabricante_id
LEFT JOIN public.log_categorias ct ON ct.id = p.categoria_id
LEFT JOIN public.log_familias fm   ON fm.id = p.familia_id
LEFT JOIN public.log_perfis pf     ON pf.id = p.perfil_id
LEFT JOIN LATERAL (
  SELECT sum(s.quantidade_disponivel)                                   AS saldo_total,
         sum(s.quantidade_reservada)                                    AS reservado_total,
         sum(s.quantidade_disponivel) FILTER (WHERE l.permite_venda AND l.ativo) AS saldo_venda,
         jsonb_agg(jsonb_build_object(
                     'local_id', l.id, 'local_nome', l.nome, 'codigo', l.codigo,
                     'permite_venda', l.permite_venda, 'ativo', l.ativo,
                     'quantidade_disponivel', s.quantidade_disponivel,
                     'quantidade_reservada', s.quantidade_reservada)
                   ORDER BY l.ordem, l.nome)
           FILTER (WHERE s.quantidade_disponivel <> 0 OR s.quantidade_reservada > 0) AS por_local
  FROM public.log_saldos_estoque s
  JOIN public.log_locais_estoque l ON l.id = s.local_id
  WHERE s.produto_id = p.id AND s.tenant_id = p.tenant_id
) sl ON true
LEFT JOIN LATERAL (
  SELECT count(*)::integer AS qtd
  FROM public.osr_itens i
  JOIN public.osr_ordens o ON o.id = i.ordem_id
  JOIN public.osr_ativos a ON a.id = i.ativo_id
  LEFT JOIN LATERAL (
    SELECT f.produto_final_id
    FROM public.osr_fichas_tecnicas f
    WHERE f.produto_origem_id = a.produto_id AND f.ativo AND f.tenant_id = a.tenant_id
    ORDER BY f.atualizado_em DESC
    LIMIT 1
  ) ft ON true
  WHERE i.tenant_id = p.tenant_id
    AND i.status IN ('Pendente', 'Em Andamento')
    AND o.status <> 'Cancelada'
    AND a.propriedade_carcaca = 'EMPRESA'
    AND coalesce(ft.produto_final_id, a.produto_id) = p.id
) rc ON true
LEFT JOIN LATERAL (
  SELECT round(avg(v.nota), 2) AS nota_media, count(*)::integer AS qtd
  FROM public.log_produtos_avaliacoes v
  WHERE v.produto_id = p.id
) av ON true
LEFT JOIN LATERAL (
  SELECT sum(it.quantidade) AS qtd
  FROM public.log_pedidos_compra_itens it
  JOIN public.log_pedidos_compra pc ON pc.id = it.pedido_id
  WHERE it.produto_id = p.id
    AND lower(btrim(coalesce(pc.status, 'Aberto'))) NOT IN
        ('concluído', 'concluido', 'recebido', 'entregue', 'finalizado', 'cancelado', 'cancelada')
) oc ON true;

COMMENT ON VIEW public.vw_log_catalogo_disponibilidade IS
  'Disponibilidade por produto: saldo total, saldo em locais de venda, saldo por local (jsonb, inclui saldo negativo), em recondicionamento (OSR), em compra (pedidos em andamento), média das avaliações, classificação (marca do fabricante, categoria, família, perfil), caminhos da imagem no bucket log-catalogo e o texto legado de modelos (modelo_legado).';

REVOKE ALL ON public.vw_log_catalogo_disponibilidade FROM anon;
GRANT SELECT ON public.vw_log_catalogo_disponibilidade TO authenticated;

CREATE INDEX IF NOT EXISTS log_produtos_tipo_item_idx ON public.log_produtos (tenant_id, tipo_item);
CREATE INDEX IF NOT EXISTS log_produtos_condicao_idx  ON public.log_produtos (tenant_id, condicao);
CREATE INDEX IF NOT EXISTS log_produtos_familia_idx   ON public.log_produtos (familia_id);
CREATE INDEX IF NOT EXISTS log_produtos_perfil_idx    ON public.log_produtos (perfil_id);
CREATE INDEX IF NOT EXISTS log_saldos_estoque_produto_idx ON public.log_saldos_estoque (produto_id, local_id);

-- ---------------------------------------------------------------------
-- 5. Busca do catálogo com filtros combinados
-- ---------------------------------------------------------------------
-- p_filtros (todas as chaves opcionais):
--   tipo_item, condicao        texto ou array de textos
--   marca_id, categoria_id, familia_id, perfil_id, local_id   uuid
--   apenas_com_saldo           saldo > 0 (no local, se local_id)
--   apenas_negativo            algum local negativo (o local, se local_id)
--   em_recondicionamento       qtd_em_recondicionamento > 0
--   em_compra                  qtd_em_compra > 0
--   status                     ATIVOS (padrão), INATIVOS ou TODOS
--   local_id sozinho: produtos com saldo (positivo ou negativo) no local.
DROP FUNCTION IF EXISTS public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean);
DROP FUNCTION IF EXISTS public.fn_log_catalogo_buscar(text, integer, integer, jsonb);

CREATE FUNCTION public.fn_log_catalogo_buscar(
  p_termo    text    DEFAULT NULL,
  p_pagina   integer DEFAULT 1,
  p_tamanho  integer DEFAULT 15,
  p_filtros  jsonb   DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  produto_id                uuid,
  sku                       text,
  nome                      text,
  part_number               text,
  tipo_item                 text,
  condicao                  text,
  unidade_medida            text,
  ativo                     boolean,
  preco_venda               numeric,
  custo_medio               numeric,
  ultimo_custo              numeric,
  estoque_minimo            numeric,
  saldo_disponivel_total    numeric,
  saldo_disponivel_venda    numeric,
  saldos_por_local          jsonb,
  qtd_em_recondicionamento  integer,
  qtd_em_compra             numeric,
  nota_media                numeric,
  qtd_avaliacoes            integer,
  marca_fabricante_id       uuid,
  marca_fabricante_nome     text,
  categoria_id              uuid,
  categoria_nome            text,
  familia_id                uuid,
  familia_nome              text,
  perfil_id                 uuid,
  perfil_nome               text,
  imagem_thumb_path         text,
  modelo_legado             text,
  relevancia                real,
  total_registros           bigint
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, extensions, pg_temp
AS $$
  WITH params AS (
    SELECT nullif(left(btrim(coalesce(p_termo, '')), 100), '')                       AS termo,
           greatest(coalesce(p_pagina, 1), 1)                                         AS pagina,
           least(greatest(coalesce(p_tamanho, 15), 1), 50)                            AS tamanho,
           coalesce(p_filtros, '{}'::jsonb)                                           AS f
  ),
  busca AS (
    SELECT pr.termo, pr.pagina, pr.tamanho,
           '%' || replace(replace(replace(lower(pr.termo), '\', '\\'), '%', '\%'), '_', '\_') || '%' AS padrao,
           CASE jsonb_typeof(pr.f -> 'tipo_item')
             WHEN 'array'  THEN ARRAY(SELECT upper(x) FROM jsonb_array_elements_text(pr.f -> 'tipo_item') x)
             WHEN 'string' THEN ARRAY[upper(pr.f ->> 'tipo_item')]
           END                                                                        AS tipos,
           CASE jsonb_typeof(pr.f -> 'condicao')
             WHEN 'array'  THEN ARRAY(SELECT upper(x) FROM jsonb_array_elements_text(pr.f -> 'condicao') x)
             WHEN 'string' THEN ARRAY[upper(pr.f ->> 'condicao')]
           END                                                                        AS condicoes,
           nullif(pr.f ->> 'marca_id', '')::uuid                                      AS marca_id,
           nullif(pr.f ->> 'categoria_id', '')::uuid                                  AS categoria_id,
           nullif(pr.f ->> 'familia_id', '')::uuid                                    AS familia_id,
           nullif(pr.f ->> 'perfil_id', '')::uuid                                     AS perfil_id,
           nullif(pr.f ->> 'local_id', '')::uuid                                      AS local_id,
           coalesce((pr.f ->> 'apenas_com_saldo')::boolean, false)                    AS com_saldo,
           coalesce((pr.f ->> 'apenas_negativo')::boolean, false)                     AS negativo,
           coalesce((pr.f ->> 'em_recondicionamento')::boolean, false)                AS em_recond,
           coalesce((pr.f ->> 'em_compra')::boolean, false)                           AS em_compra,
           CASE upper(coalesce(pr.f ->> 'status', 'ATIVOS'))
             WHEN 'INATIVOS' THEN 'INATIVOS' WHEN 'TODOS' THEN 'TODOS' ELSE 'ATIVOS'
           END                                                                        AS status
    FROM params pr
  ),
  base AS (
    SELECT d.*,
           CASE WHEN b.termo IS NULL THEN 0::real
                ELSE greatest(
                  CASE WHEN lower(d.sku) = lower(b.termo) OR lower(d.part_number) = lower(b.termo) THEN 1::real ELSE 0::real END,
                  word_similarity(lower(b.termo), lower(d.nome)),
                  similarity(lower(coalesce(d.sku, '')), lower(b.termo)),
                  similarity(lower(coalesce(d.part_number, '')), lower(b.termo)),
                  word_similarity(lower(b.termo), lower(coalesce(d.marca_fabricante_nome, ''))) * 0.8::real,
                  word_similarity(lower(b.termo), lower(coalesce(d.modelo_legado, ''))) * 0.9::real,
                  coalesce((SELECT max(similarity(lower(c.codigo), lower(b.termo)))
                            FROM public.log_produtos_codigos_alt c WHERE c.produto_id = d.produto_id), 0),
                  coalesce((SELECT max(word_similarity(lower(b.termo), lower(m.nome)))
                            FROM public.log_produto_compatibilidade pc
                            JOIN public.log_modelos_equipamento m ON m.id = pc.modelo_id
                            WHERE pc.produto_id = d.produto_id), 0),
                  coalesce((SELECT max(word_similarity(lower(b.termo), lower(n.nota)))
                            FROM public.log_produtos_identificacao n WHERE n.produto_id = d.produto_id), 0) * 0.9::real
                )::real
           END AS relevancia
    FROM public.vw_log_catalogo_disponibilidade d
    CROSS JOIN busca b
    WHERE (b.status = 'TODOS' OR (b.status = 'ATIVOS' AND d.ativo IS NOT FALSE) OR (b.status = 'INATIVOS' AND d.ativo IS FALSE))
      AND (b.tipos IS NULL OR d.tipo_item = ANY (b.tipos))
      AND (b.condicoes IS NULL OR d.condicao = ANY (b.condicoes))
      AND (b.marca_id IS NULL OR d.marca_fabricante_id = b.marca_id)
      AND (b.categoria_id IS NULL OR d.categoria_id = b.categoria_id)
      AND (b.familia_id IS NULL OR d.familia_id = b.familia_id)
      AND (b.perfil_id IS NULL OR d.perfil_id = b.perfil_id)
      AND (b.local_id IS NULL
           OR EXISTS (SELECT 1 FROM public.log_saldos_estoque s
                      WHERE s.produto_id = d.produto_id AND s.local_id = b.local_id AND s.quantidade_disponivel <> 0))
      AND (NOT b.com_saldo
           OR (b.local_id IS NULL AND d.saldo_disponivel_total > 0)
           OR (b.local_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.log_saldos_estoque s
                                                  WHERE s.produto_id = d.produto_id AND s.local_id = b.local_id
                                                    AND s.quantidade_disponivel > 0)))
      AND (NOT b.negativo
           OR EXISTS (SELECT 1 FROM public.log_saldos_estoque s
                      WHERE s.produto_id = d.produto_id AND s.quantidade_disponivel < 0
                        AND (b.local_id IS NULL OR s.local_id = b.local_id)))
      AND (NOT b.em_recond OR d.qtd_em_recondicionamento > 0)
      AND (NOT b.em_compra OR d.qtd_em_compra > 0)
      AND (
        b.termo IS NULL
        OR lower(d.nome) LIKE b.padrao
        OR lower(coalesce(d.sku, '')) LIKE b.padrao
        OR lower(coalesce(d.part_number, '')) LIKE b.padrao
        OR lower(coalesce(d.marca_fabricante_nome, '')) LIKE b.padrao
        OR lower(coalesce(d.modelo_legado, '')) LIKE b.padrao
        OR lower(b.termo) <% lower(d.nome)
        OR EXISTS (SELECT 1 FROM public.log_produtos_codigos_alt c
                   WHERE c.produto_id = d.produto_id
                     AND (lower(c.codigo) LIKE b.padrao OR lower(c.codigo) % lower(b.termo)))
        OR EXISTS (SELECT 1 FROM public.log_produto_compatibilidade pc
                   JOIN public.log_modelos_equipamento m ON m.id = pc.modelo_id
                   WHERE pc.produto_id = d.produto_id
                     AND (lower(m.nome) LIKE b.padrao OR lower(coalesce(m.codigo, '')) LIKE b.padrao
                          OR lower(b.termo) <% lower(m.nome)))
        OR EXISTS (SELECT 1 FROM public.log_produtos_identificacao n
                   WHERE n.produto_id = d.produto_id
                     AND (lower(n.nota) LIKE b.padrao OR lower(b.termo) <% lower(n.nota)))
      )
  )
  SELECT x.produto_id, x.sku, x.nome, x.part_number, x.tipo_item, x.condicao, x.unidade_medida, x.ativo,
         x.preco_venda, x.custo_medio, x.ultimo_custo, x.estoque_minimo,
         x.saldo_disponivel_total, x.saldo_disponivel_venda, x.saldos_por_local,
         x.qtd_em_recondicionamento, x.qtd_em_compra, x.nota_media, x.qtd_avaliacoes,
         x.marca_fabricante_id, x.marca_fabricante_nome, x.categoria_id, x.categoria_nome,
         x.familia_id, x.familia_nome, x.perfil_id, x.perfil_nome, x.imagem_thumb_path,
         x.modelo_legado, x.relevancia,
         count(*) OVER () AS total_registros
  FROM base x
  ORDER BY x.relevancia DESC, x.nome, x.produto_id
  OFFSET (SELECT (b2.pagina - 1) * b2.tamanho FROM busca b2)
  LIMIT (SELECT b3.tamanho FROM busca b3);
$$;

COMMENT ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, jsonb) IS
  'Catálogo com disponibilidade e classificação, paginado no servidor (15 por padrão, máx. 50) com total_registros; busca pg_trgm por nome, SKU, part number, códigos alternativos, modelos compatíveis e notas de identificação; filtros combinados em p_filtros (ver migration E3, seção 5).';

REVOKE ALL ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, jsonb) TO authenticated;

-- ---------------------------------------------------------------------
-- 6. Gravação atômica do produto
-- ---------------------------------------------------------------------
-- p_produto: id (ausente/nulo = novo) e os campos gerais; chave ausente
-- mantém o valor atual. Satélites:
--   fiscal    objeto (grava) | null (apaga) | ausente (não mexe)
--   maquina   objeto (grava) | null (apaga) | ausente (não mexe)
--   codigos_alt  array [{codigo, tipo, fornecedor_id, observacao}] = conjunto completo | ausente
--   modelos      array de uuid = conjunto completo | ausente
-- Estoque, custo médio, último custo e imagem não passam por aqui.
CREATE OR REPLACE FUNCTION public.fn_log_produto_salvar(p_produto jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_tenant   uuid := public.fn_tenant_atual();
  p          jsonb := coalesce(p_produto, '{}'::jsonb);
  v_id       uuid := nullif(p ->> 'id', '')::uuid;
  v_novo     boolean := v_id IS NULL;
  v_atual    public.log_produtos%ROWTYPE;
  v_nome     text;
  v_sku      text;
  v_ean      text;
  v_fiscal   jsonb;
  v_ncm      text;
  v_cest     text;
  v_maq      jsonb;
  c          jsonb;
  v_codigos  text[] := ARRAY[]::text[];
  v_modelos  uuid[];
  v_rest     text;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p) <> 'object' THEN
    RAISE EXCEPTION 'Dados do produto inválidos.' USING ERRCODE = '22023';
  END IF;

  IF NOT v_novo THEN
    SELECT * INTO v_atual FROM public.log_produtos WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Validações com mensagem clara
  v_nome := CASE WHEN p ? 'nome' THEN nullif(btrim(p ->> 'nome'), '') ELSE v_atual.nome END;
  IF v_nome IS NULL THEN
    RAISE EXCEPTION 'Informe o nome do produto.' USING ERRCODE = '22023';
  END IF;
  IF length(v_nome) > 200 THEN
    RAISE EXCEPTION 'O nome do produto pode ter até 200 caracteres.' USING ERRCODE = '22023';
  END IF;
  v_sku := CASE WHEN p ? 'sku' THEN nullif(btrim(p ->> 'sku'), '') ELSE v_atual.sku END;
  v_ean := CASE WHEN p ? 'ean_gtin' THEN nullif(regexp_replace(coalesce(p ->> 'ean_gtin', ''), '\s', '', 'g'), '') ELSE v_atual.ean_gtin END;
  IF v_ean IS NOT NULL AND v_ean !~ '^([0-9]{8}|[0-9]{12,14})$' THEN
    RAISE EXCEPTION 'EAN/GTIN deve ter 8, 12, 13 ou 14 dígitos.' USING ERRCODE = '22023';
  END IF;
  IF p ? 'tipo_item' AND nullif(p ->> 'tipo_item', '') IS NOT NULL
     AND upper(p ->> 'tipo_item') NOT IN ('SUPRIMENTO', 'PECA', 'MAQUINA', 'INSUMO') THEN
    RAISE EXCEPTION 'Tipo de item inválido: %.', p ->> 'tipo_item' USING ERRCODE = '22023';
  END IF;
  IF p ? 'condicao' AND nullif(p ->> 'condicao', '') IS NOT NULL
     AND upper(p ->> 'condicao') NOT IN ('ORIGINAL_NOVO', 'ORIGINAL_RECONDICIONADO', 'COMPATIVEL_NOVO',
                                         'COMPATIVEL_RECONDICIONADO', 'ORIGINAL_USADO', 'COMPATIVEL_USADO') THEN
    RAISE EXCEPTION 'Condição inválida: %.', p ->> 'condicao' USING ERRCODE = '22023';
  END IF;
  IF coalesce(nullif(p ->> 'custo_base', '')::numeric, 0) < 0 OR coalesce(nullif(p ->> 'preco_venda', '')::numeric, 0) < 0
     OR coalesce(nullif(p ->> 'estoque_minimo', '')::numeric, 0) < 0 OR coalesce(nullif(p ->> 'ponto_pedido', '')::numeric, 0) < 0 THEN
    RAISE EXCEPTION 'Custos, preço, estoque mínimo e ponto de pedido não podem ser negativos.' USING ERRCODE = '22023';
  END IF;

  BEGIN
    IF v_novo THEN
      INSERT INTO public.log_produtos (
        tenant_id, nome, sku, part_number, ean_gtin, tipo_item, condicao, unidade_medida,
        rendimento_qtd, rendimento_unidade, categoria_id, familia_id, perfil_id, marca_fabricante_id,
        custo_base, preco_venda, estoque_minimo, ponto_pedido, publicar_marketplace, ativo,
        descricao_longa, rastreia_serie
      ) VALUES (
        v_tenant, v_nome, v_sku, nullif(btrim(p ->> 'part_number'), ''), v_ean,
        upper(nullif(p ->> 'tipo_item', '')), upper(nullif(p ->> 'condicao', '')),
        coalesce(nullif(p ->> 'unidade_medida', ''), 'un'),
        nullif(p ->> 'rendimento_qtd', '')::numeric, nullif(btrim(p ->> 'rendimento_unidade'), ''),
        nullif(p ->> 'categoria_id', '')::uuid, nullif(p ->> 'familia_id', '')::uuid,
        nullif(p ->> 'perfil_id', '')::uuid, nullif(p ->> 'marca_fabricante_id', '')::uuid,
        coalesce(nullif(p ->> 'custo_base', '')::numeric, 0), coalesce(nullif(p ->> 'preco_venda', '')::numeric, 0),
        coalesce(nullif(p ->> 'estoque_minimo', '')::numeric, 0), coalesce(nullif(p ->> 'ponto_pedido', '')::numeric, 0),
        coalesce(nullif(p ->> 'publicar_marketplace', '')::boolean, false), coalesce(nullif(p ->> 'ativo', '')::boolean, true),
        nullif(btrim(p ->> 'descricao_longa'), ''), coalesce(nullif(p ->> 'rastreia_serie', '')::boolean, false)
      )
      RETURNING id INTO v_id;
    ELSE
      UPDATE public.log_produtos SET
        nome                 = v_nome,
        sku                  = v_sku,
        part_number          = CASE WHEN p ? 'part_number' THEN nullif(btrim(p ->> 'part_number'), '') ELSE part_number END,
        ean_gtin             = v_ean,
        tipo_item            = CASE WHEN p ? 'tipo_item' THEN upper(nullif(p ->> 'tipo_item', '')) ELSE tipo_item END,
        condicao             = CASE WHEN p ? 'condicao' THEN upper(nullif(p ->> 'condicao', '')) ELSE condicao END,
        unidade_medida       = CASE WHEN p ? 'unidade_medida' THEN coalesce(nullif(p ->> 'unidade_medida', ''), 'un') ELSE unidade_medida END,
        rendimento_qtd       = CASE WHEN p ? 'rendimento_qtd' THEN nullif(p ->> 'rendimento_qtd', '')::numeric ELSE rendimento_qtd END,
        rendimento_unidade   = CASE WHEN p ? 'rendimento_unidade' THEN nullif(btrim(p ->> 'rendimento_unidade'), '') ELSE rendimento_unidade END,
        categoria_id         = CASE WHEN p ? 'categoria_id' THEN nullif(p ->> 'categoria_id', '')::uuid ELSE categoria_id END,
        familia_id           = CASE WHEN p ? 'familia_id' THEN nullif(p ->> 'familia_id', '')::uuid ELSE familia_id END,
        perfil_id            = CASE WHEN p ? 'perfil_id' THEN nullif(p ->> 'perfil_id', '')::uuid ELSE perfil_id END,
        marca_fabricante_id  = CASE WHEN p ? 'marca_fabricante_id' THEN nullif(p ->> 'marca_fabricante_id', '')::uuid ELSE marca_fabricante_id END,
        custo_base           = CASE WHEN p ? 'custo_base' THEN coalesce(nullif(p ->> 'custo_base', '')::numeric, 0) ELSE custo_base END,
        preco_venda          = CASE WHEN p ? 'preco_venda' THEN coalesce(nullif(p ->> 'preco_venda', '')::numeric, 0) ELSE preco_venda END,
        estoque_minimo       = CASE WHEN p ? 'estoque_minimo' THEN coalesce(nullif(p ->> 'estoque_minimo', '')::numeric, 0) ELSE estoque_minimo END,
        ponto_pedido         = CASE WHEN p ? 'ponto_pedido' THEN coalesce(nullif(p ->> 'ponto_pedido', '')::numeric, 0) ELSE ponto_pedido END,
        publicar_marketplace = CASE WHEN p ? 'publicar_marketplace' THEN coalesce(nullif(p ->> 'publicar_marketplace', '')::boolean, false) ELSE publicar_marketplace END,
        ativo                = CASE WHEN p ? 'ativo' THEN coalesce(nullif(p ->> 'ativo', '')::boolean, true) ELSE ativo END,
        descricao_longa      = CASE WHEN p ? 'descricao_longa' THEN nullif(btrim(p ->> 'descricao_longa'), '') ELSE descricao_longa END,
        rastreia_serie       = CASE WHEN p ? 'rastreia_serie' THEN coalesce(nullif(p ->> 'rastreia_serie', '')::boolean, false) ELSE rastreia_serie END
      WHERE id = v_id;
    END IF;
  EXCEPTION
    WHEN unique_violation THEN
      RAISE EXCEPTION 'Já existe um produto com o SKU "%".', v_sku USING ERRCODE = 'P0001';
    WHEN check_violation THEN
      GET STACKED DIAGNOSTICS v_rest = CONSTRAINT_NAME;
      RAISE EXCEPTION 'Valor inválido no produto (%).', v_rest USING ERRCODE = '22023';
  END;

  -- Fiscal
  IF p ? 'fiscal' THEN
    v_fiscal := p -> 'fiscal';
    IF jsonb_typeof(v_fiscal) = 'null' THEN
      DELETE FROM public.log_produtos_fiscal WHERE produto_id = v_id;
    ELSIF jsonb_typeof(v_fiscal) = 'object' THEN
      v_ncm  := nullif(regexp_replace(coalesce(v_fiscal ->> 'ncm', ''), '\D', '', 'g'), '');
      v_cest := nullif(regexp_replace(coalesce(v_fiscal ->> 'cest', ''), '\D', '', 'g'), '');
      IF v_ncm IS NOT NULL AND v_ncm !~ '^[0-9]{8}$' THEN
        RAISE EXCEPTION 'NCM deve ter 8 dígitos.' USING ERRCODE = '22023';
      END IF;
      IF v_cest IS NOT NULL AND v_cest !~ '^[0-9]{7}$' THEN
        RAISE EXCEPTION 'CEST deve ter 7 dígitos.' USING ERRCODE = '22023';
      END IF;
      IF (v_fiscal ->> 'origem_mercadoria') IS NOT NULL
         AND nullif(v_fiscal ->> 'origem_mercadoria', '')::smallint NOT BETWEEN 0 AND 8 THEN
        RAISE EXCEPTION 'Origem da mercadoria deve estar entre 0 e 8.' USING ERRCODE = '22023';
      END IF;
      INSERT INTO public.log_produtos_fiscal (produto_id, tenant_id, ncm, cest, origem_mercadoria, unidade_tributavel, perfil_tributario)
      VALUES (v_id, v_tenant, v_ncm, v_cest, nullif(v_fiscal ->> 'origem_mercadoria', '')::smallint,
              nullif(btrim(v_fiscal ->> 'unidade_tributavel'), ''), nullif(btrim(v_fiscal ->> 'perfil_tributario'), ''))
      ON CONFLICT (produto_id) DO UPDATE SET
        ncm                = EXCLUDED.ncm,
        cest               = EXCLUDED.cest,
        origem_mercadoria  = EXCLUDED.origem_mercadoria,
        unidade_tributavel = EXCLUDED.unidade_tributavel,
        perfil_tributario  = EXCLUDED.perfil_tributario;
    ELSE
      RAISE EXCEPTION 'Dados fiscais inválidos.' USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Máquina
  IF p ? 'maquina' THEN
    v_maq := p -> 'maquina';
    IF jsonb_typeof(v_maq) = 'null' THEN
      DELETE FROM public.log_produtos_maquinas WHERE produto_id = v_id;
    ELSIF jsonb_typeof(v_maq) = 'object' THEN
      BEGIN
        INSERT INTO public.log_produtos_maquinas (produto_id, tenant_id, ano_lancamento, tamanho_max_midia,
                                                  velocidade_ppm, cor_mono, tipo_equipamento)
        VALUES (v_id, v_tenant, nullif(v_maq ->> 'ano_lancamento', '')::smallint, nullif(btrim(v_maq ->> 'tamanho_max_midia'), ''),
                nullif(v_maq ->> 'velocidade_ppm', '')::integer, upper(nullif(v_maq ->> 'cor_mono', '')),
                upper(nullif(v_maq ->> 'tipo_equipamento', '')))
        ON CONFLICT (produto_id) DO UPDATE SET
          ano_lancamento    = EXCLUDED.ano_lancamento,
          tamanho_max_midia = EXCLUDED.tamanho_max_midia,
          velocidade_ppm    = EXCLUDED.velocidade_ppm,
          cor_mono          = EXCLUDED.cor_mono,
          tipo_equipamento  = EXCLUDED.tipo_equipamento;
      EXCEPTION WHEN check_violation THEN
        RAISE EXCEPTION 'Especificação da máquina inválida (ano 1950-2100, ppm > 0, cor/mono e tipo da lista).' USING ERRCODE = '22023';
      END;
    ELSE
      RAISE EXCEPTION 'Especificação da máquina inválida.' USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Códigos alternativos (conjunto completo)
  IF p ? 'codigos_alt' THEN
    IF jsonb_typeof(p -> 'codigos_alt') <> 'array' THEN
      RAISE EXCEPTION 'Códigos alternativos inválidos.' USING ERRCODE = '22023';
    END IF;
    FOR c IN SELECT value FROM jsonb_array_elements(p -> 'codigos_alt') LOOP
      IF nullif(btrim(c ->> 'codigo'), '') IS NULL THEN
        RAISE EXCEPTION 'Código alternativo vazio.' USING ERRCODE = '22023';
      END IF;
      IF lower(btrim(c ->> 'codigo')) = ANY (v_codigos) THEN
        CONTINUE;  -- repetido na lista: vale o primeiro
      END IF;
      v_codigos := v_codigos || lower(btrim(c ->> 'codigo'));
      BEGIN
        INSERT INTO public.log_produtos_codigos_alt (tenant_id, produto_id, codigo, tipo, fornecedor_id, observacao)
        VALUES (v_tenant, v_id, btrim(c ->> 'codigo'), coalesce(nullif(upper(c ->> 'tipo'), ''), 'PART_NUMBER_EQUIVALENTE'),
                nullif(c ->> 'fornecedor_id', '')::uuid, nullif(btrim(c ->> 'observacao'), ''))
        ON CONFLICT (produto_id, lower(btrim(codigo))) DO UPDATE SET
          codigo        = EXCLUDED.codigo,
          tipo          = EXCLUDED.tipo,
          fornecedor_id = EXCLUDED.fornecedor_id,
          observacao    = EXCLUDED.observacao;
      EXCEPTION WHEN check_violation THEN
        RAISE EXCEPTION 'Código alternativo "%" inválido (até 80 caracteres; tipo PART_NUMBER_EQUIVALENTE, CODIGO_FORNECEDOR ou OUTRO).',
          c ->> 'codigo' USING ERRCODE = '22023';
      END;
    END LOOP;
    DELETE FROM public.log_produtos_codigos_alt
    WHERE produto_id = v_id AND NOT (lower(btrim(codigo)) = ANY (v_codigos));
  END IF;

  -- Modelos compatíveis (conjunto completo)
  IF p ? 'modelos' THEN
    IF jsonb_typeof(p -> 'modelos') <> 'array' THEN
      RAISE EXCEPTION 'Modelos compatíveis inválidos.' USING ERRCODE = '22023';
    END IF;
    v_modelos := ARRAY(SELECT DISTINCT x::uuid FROM jsonb_array_elements_text(p -> 'modelos') x);
    DELETE FROM public.log_produto_compatibilidade
    WHERE produto_id = v_id AND NOT (modelo_id = ANY (v_modelos));
    INSERT INTO public.log_produto_compatibilidade (tenant_id, produto_id, modelo_id)
    SELECT v_tenant, v_id, m FROM unnest(v_modelos) m
    ON CONFLICT (produto_id, modelo_id) DO NOTHING;
  END IF;

  -- Textos legados espelham a classificação (leitura das telas antigas)
  UPDATE public.log_produtos pr SET
    fabricante = (SELECT m.nome FROM public.log_marcas m WHERE m.id = pr.marca_fabricante_id),
    categoria  = (SELECT x.nome FROM public.log_categorias x WHERE x.id = pr.categoria_id),
    familia    = (SELECT x.nome FROM public.log_familias x WHERE x.id = pr.familia_id),
    perfil     = (SELECT x.nome FROM public.log_perfis x WHERE x.id = pr.perfil_id),
    ncm        = CASE WHEN p ? 'fiscal' THEN (SELECT f.ncm FROM public.log_produtos_fiscal f WHERE f.produto_id = pr.id) ELSE pr.ncm END,
    cest       = CASE WHEN p ? 'fiscal' THEN (SELECT f.cest FROM public.log_produtos_fiscal f WHERE f.produto_id = pr.id) ELSE pr.cest END
  WHERE pr.id = v_id;

  RETURN jsonb_build_object('id', v_id, 'criado', v_novo);
END;
$$;

COMMENT ON FUNCTION public.fn_log_produto_salvar(jsonb) IS
  'Cria ou atualiza o produto com fiscal, máquina, códigos alternativos e modelos compatíveis numa transação (INVOKER, RLS do tenant). Estoque, custos e imagem ficam fora. Espelha marca/categoria/família/perfil/NCM/CEST nas colunas texto legadas.';

REVOKE ALL ON FUNCTION public.fn_log_produto_salvar(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_produto_salvar(jsonb) TO authenticated;

-- ---------------------------------------------------------------------
-- 7. Conferência final
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'log-catalogo' AND NOT public) THEN
    RAISE EXCEPTION 'E3: bucket log-catalogo ausente ou público.';
  END IF;
  IF (SELECT count(*) FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects'
      AND policyname LIKE 'log_catalogo_storage_%') <> 3 THEN
    RAISE EXCEPTION 'E3: políticas do bucket log-catalogo incompletas.';
  END IF;
  IF to_regprocedure('public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean)') IS NOT NULL THEN
    RAISE EXCEPTION 'E3: a assinatura antiga de fn_log_catalogo_buscar ainda existe.';
  END IF;
  RAISE NOTICE 'E3 aplicada. Rode supabase/tests/log_fase1_e3_check.sql.';
END $$;

-- =====================================================================
-- ROLLBACK (manual, revisar antes):
--
--   DROP FUNCTION IF EXISTS public.fn_log_produto_salvar(jsonb);
--   DROP FUNCTION IF EXISTS public.fn_log_catalogo_buscar(text, integer, integer, jsonb);
--   -- fn_log_catalogo_buscar(text, integer, integer, boolean, boolean) e a view:
--   --   reaplicar a seção 6 de 20261222_log_fase1_e2_ledger_atomico.sql
--   --   (antes: DROP VIEW public.vw_log_catalogo_disponibilidade, pois a
--   --   versão E2 tem menos colunas).
--   DROP INDEX IF EXISTS public.log_produtos_tipo_item_idx, public.log_produtos_condicao_idx,
--     public.log_produtos_familia_idx, public.log_produtos_perfil_idx, public.log_saldos_estoque_produto_idx;
--   DROP TRIGGER IF EXISTS trg_log_produtos_midia_lixeira ON public.log_produtos;
--   DROP TRIGGER IF EXISTS trg_log_identificacao_midia_lixeira ON public.log_produtos_identificacao;
--   DROP FUNCTION IF EXISTS public.fn_log_arquivos_confirmar_remocao(text[]);
--   DROP FUNCTION IF EXISTS public.fn_log_arquivos_enfileirar();
--   DROP TABLE IF EXISTS public.log_arquivos_remover;
--   ALTER TABLE public.log_produtos DROP CONSTRAINT IF EXISTS log_produtos_imagem_path_chk,
--     DROP CONSTRAINT IF EXISTS log_produtos_imagem_thumb_path_chk;
--   ALTER TABLE public.log_produtos_identificacao DROP CONSTRAINT IF EXISTS log_produtos_identificacao_foto_chk;
--   DROP POLICY IF EXISTS log_catalogo_storage_select ON storage.objects;
--   DROP POLICY IF EXISTS log_catalogo_storage_insert ON storage.objects;
--   DROP POLICY IF EXISTS log_catalogo_storage_delete ON storage.objects;
--   -- (esvazie o bucket pelo painel antes de: DELETE FROM storage.buckets WHERE id = 'log-catalogo';)
--   -- Domínios criados a partir dos textos (seção 3): os textos legados
--   --   continuam nas colunas; para desfazer só os vínculos:
--   -- UPDATE public.log_produtos SET marca_fabricante_id = NULL, categoria_id = NULL,
--   --   familia_id = NULL, perfil_id = NULL;  (e apague os domínios sem uso, se quiser)
-- =====================================================================
