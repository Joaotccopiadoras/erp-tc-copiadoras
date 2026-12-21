-- =====================================================================
-- Migration: 20261222_log_fase1_e1_schema_locais
-- Objetivo : Logística / Fase 1 / Entrega 1 — schema base do Catálogo,
--            RLS multi-tenant e Locais de Estoque.
--
--   0. Guardas: fn_tenant_atual/fn_is_admin_atual existem; há exatamente
--      um tenant em empresas_saas (backfill); nenhuma função cita o que sai.
--   1. pg_trgm e funções de apoio (auditoria, tenant das referências).
--   2. Saneamento de log_produtos, log_movimentacoes e log_requisicoes:
--      tenant_id (backfill), quantidades numeric(12,3), data_atendimento
--      timestamptz, saem log_requisicoes.urgencia (vai para prioridade) e
--      log_movimentacoes.valor_unitario (sem uso). documento_ref fica:
--      fn_req_atender e fn_osr_movimentar_estoque_item gravam a referência
--      secundária nela. estoque_atual continua como saldo global
--      (compatível com fn_req_atender e a OSR) até o motor de movimentação;
--      fn_req_atender passa a baixar quantidades decimais (fração recusada
--      só para unidade "un").
--      As colunas texto legadas de log_produtos (categoria, fabricante,
--      modelo, familia, perfil, ncm, cest...) ficam até a nova tela de
--      Catálogo (E2); categoria deixa de ser obrigatória.
--   3. Locais de Estoque: log_locais_estoque vira a tabela única de locais.
--      As linhas de log_locais entram nela com o mesmo id (nome repetido é
--      unificado), as FKs de movimentações/séries passam a apontar para ela
--      e log_locais sai. log_saldos (sem uso) sai. Seed dos 4 locais,
--      padrão único por tenant, ordem, trava de exclusão com saldo ou
--      movimentação (só inativar) e fn_log_locais_mover.
--   4. Catálogo: categorias, famílias, perfis, marcas (fabricante do item x
--      marca do equipamento), colunas novas em log_produtos, códigos
--      alternativos, modelos + compatibilidade, máquina, fiscal,
--      avaliações, notas de identificação e log_saldos_estoque.
--   5. Índices trigram (busca textual).
--   6. RLS multi-tenant com anon bloqueado em todas as tabelas acima;
--      log_produto_saldos (legada, sem tenant_id) sai do "Acesso total"
--      para authenticated.
--   7. Views da OSR que dependiam dos tipos alterados (recriadas iguais).
--
-- Para colar e rodar no SQL Editor do Supabase (sem BEGIN/COMMIT externos,
-- sem TEMP TABLE). Pode ser rodada de novo (IF [NOT] EXISTS, OR REPLACE,
-- guardas de tipo). ANTES: backup. DEPOIS: supabase/tests/log_fase1_e1_check.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Guardas
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_qtd      integer;
  v_funcoes  text;
BEGIN
  IF to_regprocedure('public.fn_tenant_atual()') IS NULL
     OR to_regprocedure('public.fn_is_admin_atual()') IS NULL THEN
    RAISE EXCEPTION 'E1 abortada: aplique antes 20261213_rls_permissoes.sql (fn_tenant_atual / fn_is_admin_atual).';
  END IF;

  SELECT count(*) INTO v_qtd FROM public.empresas_saas;
  IF v_qtd <> 1 THEN
    RAISE EXCEPTION 'E1 abortada: o backfill de tenant_id espera exatamente uma empresa em empresas_saas e encontrei %.', v_qtd
      USING HINT = 'Com mais de um tenant, defina antes a empresa de cada registro legado de log_produtos, log_movimentacoes, log_requisicoes e log_locais.';
  END IF;

  SELECT string_agg(p.proname, ', ' ORDER BY p.proname) INTO v_funcoes
  FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace
    AND p.prosrc ~ '(\murgencia\M|\mvalor_unitario\M|\mlog_locais\M|\mlog_saldos\M)';
  IF v_funcoes IS NOT NULL THEN
    RAISE EXCEPTION 'E1 abortada: funções ainda citam colunas/tabelas que saem (urgencia, valor_unitario, log_locais, log_saldos): %.', v_funcoes;
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 1. Extensão e funções de apoio
-- ---------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;

-- Auditoria: criado_* imutáveis; atualizado_* a cada alteração
CREATE OR REPLACE FUNCTION public.fn_log_auditoria()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.criado_em  := coalesce(NEW.criado_em, now());
    NEW.criado_por := coalesce(NEW.criado_por, auth.uid());
  ELSE
    NEW.criado_em      := OLD.criado_em;
    NEW.criado_por     := OLD.criado_por;
    NEW.atualizado_em  := now();
    NEW.atualizado_por := auth.uid();
  END IF;
  RETURN NEW;
END;
$$;

-- Referências do mesmo tenant. Argumentos em pares: coluna, tabela.
-- Sob RLS, um id de outro tenant não é visível e cai no mesmo erro.
CREATE OR REPLACE FUNCTION public.fn_log_validar_tenant_refs()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_linha   jsonb := to_jsonb(NEW);
  v_id      uuid;
  v_tenant  uuid;
  i         integer := 0;
BEGIN
  WHILE i < TG_NARGS - 1 LOOP
    v_id := nullif(v_linha ->> TG_ARGV[i], '')::uuid;
    IF v_id IS NOT NULL THEN
      v_tenant := NULL;
      EXECUTE format('SELECT tenant_id FROM public.%I WHERE id = $1', TG_ARGV[i + 1]) INTO v_tenant USING v_id;
      IF v_tenant IS DISTINCT FROM (v_linha ->> 'tenant_id')::uuid THEN
        RAISE EXCEPTION 'Cadastro vinculado não encontrado nesta empresa (%).', TG_ARGV[i] USING ERRCODE = '42501';
      END IF;
    END IF;
    i := i + 2;
  END LOOP;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_log_auditoria()           FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_validar_tenant_refs() FROM PUBLIC, anon;

-- ---------------------------------------------------------------------
-- 2. Saneamento das tabelas legadas
-- ---------------------------------------------------------------------
-- 2.1 tenant_id com backfill (exatamente um tenant: guarda da seção 0)
ALTER TABLE public.log_produtos      ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_movimentacoes ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);
ALTER TABLE public.log_requisicoes   ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.empresas_saas(id);

UPDATE public.log_produtos      SET tenant_id = (SELECT id FROM public.empresas_saas) WHERE tenant_id IS NULL;
UPDATE public.log_movimentacoes SET tenant_id = (SELECT id FROM public.empresas_saas) WHERE tenant_id IS NULL;
UPDATE public.log_requisicoes   SET tenant_id = (SELECT id FROM public.empresas_saas) WHERE tenant_id IS NULL;

ALTER TABLE public.log_produtos      ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_movimentacoes ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.log_requisicoes   ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(), ALTER COLUMN tenant_id SET NOT NULL;

CREATE INDEX IF NOT EXISTS log_produtos_tenant_idx      ON public.log_produtos (tenant_id, nome);
CREATE INDEX IF NOT EXISTS log_movimentacoes_tenant_idx ON public.log_movimentacoes (tenant_id, data_movimentacao DESC);
CREATE INDEX IF NOT EXISTS log_requisicoes_tenant_idx   ON public.log_requisicoes (tenant_id, status, criado_em DESC);

-- 2.2 Tipos: as views da OSR que leem essas colunas saem e voltam iguais (seção 7)
DROP VIEW IF EXISTS public.vw_osr_requisicoes_insumo;
DROP VIEW IF EXISTS public.vw_osr_fichas_busca;

ALTER TABLE public.log_produtos
  ALTER COLUMN estoque_atual TYPE numeric(12,3),
  ALTER COLUMN estoque_minimo TYPE numeric(12,3),
  ALTER COLUMN ponto_pedido TYPE numeric(12,3),
  ALTER COLUMN categoria DROP NOT NULL;
ALTER TABLE public.log_movimentacoes ALTER COLUMN quantidade TYPE numeric(12,3);
ALTER TABLE public.log_requisicoes   ALTER COLUMN quantidade TYPE numeric(12,3);

-- data_atendimento: era timestamp sem fuso gravado em UTC (now() do servidor)
DO $$
BEGIN
  IF (SELECT data_type FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'log_requisicoes' AND column_name = 'data_atendimento')
     = 'timestamp without time zone' THEN
    ALTER TABLE public.log_requisicoes
      ALTER COLUMN data_atendimento TYPE timestamptz USING data_atendimento AT TIME ZONE 'UTC';
  END IF;
END $$;

-- 2.3 Colunas duplicadas/obsoletas
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'log_requisicoes' AND column_name = 'urgencia') THEN
    UPDATE public.log_requisicoes
    SET prioridade = urgencia
    WHERE nullif(btrim(prioridade), '') IS NULL AND nullif(btrim(urgencia), '') IS NOT NULL;
  END IF;
END $$;

ALTER TABLE public.log_requisicoes   DROP COLUMN IF EXISTS urgencia;
ALTER TABLE public.log_movimentacoes DROP COLUMN IF EXISTS valor_unitario;

COMMENT ON COLUMN public.log_movimentacoes.documento_ref IS
  'Referência secundária do documento (REQ-xxxx na requisição; nº de série do ativo na OSR).';
COMMENT ON COLUMN public.log_produtos.estoque_atual IS
  'Saldo global (cache) usado pela OSR e por Requisições; o saldo por local fica em log_saldos_estoque.';

-- ---------------------------------------------------------------------
-- 3. Locais de Estoque
-- ---------------------------------------------------------------------
-- 3.1 Colunas
ALTER TABLE public.log_locais_estoque
  ADD COLUMN IF NOT EXISTS tenant_id      uuid REFERENCES public.empresas_saas(id),
  ADD COLUMN IF NOT EXISTS codigo         text,
  ADD COLUMN IF NOT EXISTS descricao      text,
  ADD COLUMN IF NOT EXISTS permite_venda  boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS padrao_entrada boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS padrao_osr     boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS ativo          boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS ordem          integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS criado_em      timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS criado_por     uuid DEFAULT auth.uid(),
  ADD COLUMN IF NOT EXISTS atualizado_em  timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS atualizado_por uuid;

UPDATE public.log_locais_estoque SET tenant_id = (SELECT id FROM public.empresas_saas) WHERE tenant_id IS NULL;

-- tipo (sem uso no front) vai para a descrição antes de sair
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'log_locais_estoque' AND column_name = 'tipo') THEN
    UPDATE public.log_locais_estoque
    SET descricao = coalesce(nullif(btrim(descricao), ''), 'Tipo: ' || btrim(tipo))
    WHERE nullif(btrim(tipo), '') IS NOT NULL;
    ALTER TABLE public.log_locais_estoque DROP COLUMN tipo;
  END IF;
END $$;

-- 3.2 Regras: ordem automática, padrão único, local inativo não é padrão
CREATE OR REPLACE FUNCTION public.fn_log_locais_regras()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.nome   := btrim(NEW.nome);
  NEW.codigo := nullif(upper(btrim(NEW.codigo)), '');

  IF TG_OP = 'INSERT' AND coalesce(NEW.ordem, 0) <= 0 THEN
    SELECT coalesce(max(l.ordem), 0) + 10 INTO NEW.ordem
    FROM public.log_locais_estoque l WHERE l.tenant_id = NEW.tenant_id;
  END IF;

  IF NOT NEW.ativo AND (NEW.padrao_entrada OR NEW.padrao_osr) THEN
    RAISE EXCEPTION 'Defina outro local como padrão antes de inativar "%".', NEW.nome USING ERRCODE = 'P0001';
  END IF;

  IF NEW.padrao_entrada AND (TG_OP = 'INSERT' OR NOT OLD.padrao_entrada) THEN
    UPDATE public.log_locais_estoque SET padrao_entrada = false
    WHERE tenant_id = NEW.tenant_id AND id <> NEW.id AND padrao_entrada;
  END IF;
  IF NEW.padrao_osr AND (TG_OP = 'INSERT' OR NOT OLD.padrao_osr) THEN
    UPDATE public.log_locais_estoque SET padrao_osr = false
    WHERE tenant_id = NEW.tenant_id AND id <> NEW.id AND padrao_osr;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_locais_regras ON public.log_locais_estoque;
CREATE TRIGGER trg_log_locais_regras
  BEFORE INSERT OR UPDATE ON public.log_locais_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_locais_regras();

DROP TRIGGER IF EXISTS trg_log_locais_auditoria ON public.log_locais_estoque;
CREATE TRIGGER trg_log_locais_auditoria
  BEFORE INSERT OR UPDATE ON public.log_locais_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria();

-- Linhas antigas (ordem 0) ganham ordem alfabética
UPDATE public.log_locais_estoque l
SET ordem = r.n
FROM (SELECT id, (row_number() OVER (PARTITION BY tenant_id ORDER BY nome, id) * 10)::integer AS n
      FROM public.log_locais_estoque) r
WHERE l.id = r.id AND l.ordem = 0;

-- 3.3 Consolidação: log_locais -> log_locais_estoque (mesmo id; nome repetido
--     é unificado), FKs repontadas, log_saldos e log_locais saem
DROP TABLE IF EXISTS public.log_saldos;

DO $$
DECLARE
  v_tenant  uuid := (SELECT id FROM public.empresas_saas);
  v_refs    text[][];
  v_alvo    uuid;
  f         record;
  r         record;
  i         integer;
BEGIN
  IF to_regclass('public.log_locais') IS NULL THEN
    RETURN;
  END IF;

  -- FKs que apontam para log_locais
  v_refs := ARRAY[]::text[][];
  FOR f IN
    SELECT c.conname, cl.relname AS tabela, a.attname AS coluna
    FROM pg_constraint c
    JOIN pg_class cl    ON cl.oid = c.conrelid
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE c.contype = 'f' AND c.confrelid = 'public.log_locais'::regclass
      AND cl.relnamespace = 'public'::regnamespace
  LOOP
    EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', f.tabela, f.conname);
    v_refs := v_refs || ARRAY[ARRAY[f.tabela::text, f.coluna::text]];
  END LOOP;

  -- Cada local antigo: mesmo id ou mesmo nome; senão entra com o mesmo id
  FOR r IN SELECT id, btrim(nome) AS nome, criado_em FROM public.log_locais ORDER BY criado_em NULLS LAST, id LOOP
    SELECT l.id INTO v_alvo
    FROM public.log_locais_estoque l
    WHERE l.id = r.id OR (l.tenant_id = v_tenant AND lower(btrim(l.nome)) = lower(r.nome))
    ORDER BY (l.id = r.id) DESC
    LIMIT 1;

    IF v_alvo IS NULL THEN
      INSERT INTO public.log_locais_estoque (id, tenant_id, nome, criado_em)
      VALUES (r.id, v_tenant, r.nome, coalesce(r.criado_em, now()));
    ELSIF v_alvo <> r.id THEN
      FOR i IN 1 .. coalesce(array_length(v_refs, 1), 0) LOOP
        EXECUTE format('UPDATE public.%I SET %I = $1 WHERE %I = $2', v_refs[i][1], v_refs[i][2], v_refs[i][2])
          USING v_alvo, r.id;
      END LOOP;
    END IF;
  END LOOP;

  FOR i IN 1 .. coalesce(array_length(v_refs, 1), 0) LOOP
    EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (%I) REFERENCES public.log_locais_estoque(id)',
                   v_refs[i][1], v_refs[i][1] || '_' || v_refs[i][2] || '_fkey', v_refs[i][2]);
  END LOOP;

  DROP TABLE public.log_locais;
END $$;

-- Nomes repetidos que já existiam em log_locais_estoque ganham sufixo
UPDATE public.log_locais_estoque l
SET nome = l.nome || ' (' || r.n || ')'
FROM (SELECT id, row_number() OVER (PARTITION BY tenant_id, lower(btrim(nome)) ORDER BY criado_em, id) AS n
      FROM public.log_locais_estoque) r
WHERE l.id = r.id AND r.n > 1;

ALTER TABLE public.log_locais_estoque
  ALTER COLUMN tenant_id SET DEFAULT public.fn_tenant_atual(),
  ALTER COLUMN tenant_id SET NOT NULL,
  DROP CONSTRAINT IF EXISTS log_locais_estoque_nome_chk,
  ADD CONSTRAINT log_locais_estoque_nome_chk CHECK (length(btrim(nome)) BETWEEN 1 AND 80),
  DROP CONSTRAINT IF EXISTS log_locais_estoque_codigo_chk,
  ADD CONSTRAINT log_locais_estoque_codigo_chk CHECK (codigo IS NULL OR codigo ~ '^[A-Z0-9_-]{1,30}$'),
  DROP CONSTRAINT IF EXISTS log_locais_estoque_padrao_ativo_chk,
  ADD CONSTRAINT log_locais_estoque_padrao_ativo_chk CHECK (ativo OR NOT (padrao_entrada OR padrao_osr));

CREATE UNIQUE INDEX IF NOT EXISTS log_locais_estoque_nome_uk
  ON public.log_locais_estoque (tenant_id, lower(btrim(nome)));
CREATE UNIQUE INDEX IF NOT EXISTS log_locais_estoque_codigo_uk
  ON public.log_locais_estoque (tenant_id, codigo) WHERE codigo IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS log_locais_estoque_padrao_entrada_uk
  ON public.log_locais_estoque (tenant_id) WHERE padrao_entrada;
CREATE UNIQUE INDEX IF NOT EXISTS log_locais_estoque_padrao_osr_uk
  ON public.log_locais_estoque (tenant_id) WHERE padrao_osr;
CREATE INDEX IF NOT EXISTS log_locais_estoque_ordem_idx
  ON public.log_locais_estoque (tenant_id, ordem, nome);

COMMENT ON TABLE public.log_locais_estoque IS
  'Locais de estoque por empresa (Configurações). Com saldo ou movimentação não pode ser excluído: só inativado.';

-- 3.4 Seed dos 4 locais em cada empresa (sem duplicar nome; padrões só
--     onde a empresa ainda não tem um)
INSERT INTO public.log_locais_estoque (tenant_id, nome, codigo, descricao)
SELECT e.id, s.nome, s.codigo, s.descricao
FROM public.empresas_saas e
CROSS JOIN (VALUES
  (1, 'ShowRoom',     'SHOWROOM',     'Produtos expostos e disponíveis para venda.'),
  (2, 'Área Técnica', 'AREA_TECNICA', 'Bancada e recondicionamento (OSR).'),
  (3, 'TC Serviços',  'TC_SERVICOS',  NULL),
  (4, '2º Andar',     '2_ANDAR',      'Recebimento de mercadorias.')
) AS s(seq, nome, codigo, descricao)
WHERE NOT EXISTS (SELECT 1 FROM public.log_locais_estoque l
                  WHERE l.tenant_id = e.id AND lower(btrim(l.nome)) = lower(s.nome))
  AND NOT EXISTS (SELECT 1 FROM public.log_locais_estoque l
                  WHERE l.tenant_id = e.id AND l.codigo = s.codigo)
ORDER BY e.id, s.seq;

UPDATE public.log_locais_estoque l SET permite_venda = true
WHERE lower(btrim(l.nome)) = 'showroom' AND l.ativo
  AND NOT EXISTS (SELECT 1 FROM public.log_locais_estoque x WHERE x.tenant_id = l.tenant_id AND x.permite_venda);

UPDATE public.log_locais_estoque l SET padrao_osr = true
WHERE lower(btrim(l.nome)) = lower('Área Técnica') AND l.ativo
  AND NOT EXISTS (SELECT 1 FROM public.log_locais_estoque x WHERE x.tenant_id = l.tenant_id AND x.padrao_osr);

UPDATE public.log_locais_estoque l SET padrao_entrada = true
WHERE lower(btrim(l.nome)) = lower('2º Andar') AND l.ativo
  AND NOT EXISTS (SELECT 1 FROM public.log_locais_estoque x WHERE x.tenant_id = l.tenant_id AND x.padrao_entrada);

-- ---------------------------------------------------------------------
-- 4. Catálogo
-- ---------------------------------------------------------------------
-- 4.1 Domínios
CREATE TABLE IF NOT EXISTS public.log_categorias (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  nome           text NOT NULL CHECK (length(btrim(nome)) BETWEEN 1 AND 80),
  descricao      text,
  ativo          boolean NOT NULL DEFAULT true,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid
);

CREATE TABLE IF NOT EXISTS public.log_familias (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  categoria_id   uuid REFERENCES public.log_categorias(id),
  nome           text NOT NULL CHECK (length(btrim(nome)) BETWEEN 1 AND 80),
  descricao      text,
  ativo          boolean NOT NULL DEFAULT true,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid
);

CREATE TABLE IF NOT EXISTS public.log_perfis (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  nome           text NOT NULL CHECK (length(btrim(nome)) BETWEEN 1 AND 80),
  descricao      text,
  ativo          boolean NOT NULL DEFAULT true,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid
);

-- Uma tabela de marcas com dois papéis: fabricante do suprimento/peça
-- (Katun, Chinamate, Original...) e marca do equipamento (Ricoh, Kyocera...).
-- A mesma marca pode ter os dois papéis sem cadastro duplicado.
CREATE TABLE IF NOT EXISTS public.log_marcas (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id          uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  nome               text NOT NULL CHECK (length(btrim(nome)) BETWEEN 1 AND 80),
  fabricante_item    boolean NOT NULL DEFAULT false,
  marca_equipamento  boolean NOT NULL DEFAULT false,
  site               text,
  ativo              boolean NOT NULL DEFAULT true,
  criado_em          timestamptz NOT NULL DEFAULT now(),
  criado_por         uuid DEFAULT auth.uid(),
  atualizado_em      timestamptz NOT NULL DEFAULT now(),
  atualizado_por     uuid,
  CONSTRAINT log_marcas_papel_chk CHECK (fabricante_item OR marca_equipamento)
);

CREATE UNIQUE INDEX IF NOT EXISTS log_categorias_nome_uk ON public.log_categorias (tenant_id, lower(btrim(nome)));
CREATE UNIQUE INDEX IF NOT EXISTS log_familias_nome_uk   ON public.log_familias (tenant_id, lower(btrim(nome)));
CREATE UNIQUE INDEX IF NOT EXISTS log_perfis_nome_uk     ON public.log_perfis (tenant_id, lower(btrim(nome)));
CREATE UNIQUE INDEX IF NOT EXISTS log_marcas_nome_uk     ON public.log_marcas (tenant_id, lower(btrim(nome)));

-- 4.2 Produto (colunas novas; as texto legadas ficam até a E2)
ALTER TABLE public.log_produtos
  ADD COLUMN IF NOT EXISTS part_number          text,
  ADD COLUMN IF NOT EXISTS ean_gtin             text,
  ADD COLUMN IF NOT EXISTS categoria_id         uuid REFERENCES public.log_categorias(id),
  ADD COLUMN IF NOT EXISTS familia_id           uuid REFERENCES public.log_familias(id),
  ADD COLUMN IF NOT EXISTS perfil_id            uuid REFERENCES public.log_perfis(id),
  ADD COLUMN IF NOT EXISTS marca_fabricante_id  uuid REFERENCES public.log_marcas(id),
  ADD COLUMN IF NOT EXISTS tipo_item            text,
  ADD COLUMN IF NOT EXISTS unidade_medida       text NOT NULL DEFAULT 'un',
  ADD COLUMN IF NOT EXISTS rendimento_qtd       numeric(14,2),
  ADD COLUMN IF NOT EXISTS rendimento_unidade   text,
  ADD COLUMN IF NOT EXISTS custo_medio          numeric(14,4) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS ultimo_custo         numeric(14,4) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS imagem_path          text,
  ADD COLUMN IF NOT EXISTS imagem_thumb_path    text,
  ADD COLUMN IF NOT EXISTS publicar_marketplace boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS ativo                boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS criado_por           uuid DEFAULT auth.uid(),
  ADD COLUMN IF NOT EXISTS atualizado_por       uuid;

-- Condição: valores do formulário legado passam aos códigos
UPDATE public.log_produtos SET condicao = CASE btrim(condicao)
    WHEN 'Original Novo'             THEN 'ORIGINAL_NOVO'
    WHEN 'Nova'                      THEN 'ORIGINAL_NOVO'
    WHEN 'Original Recondicionado'   THEN 'ORIGINAL_RECONDICIONADO'
    WHEN 'Recondicionada'            THEN 'ORIGINAL_RECONDICIONADO'
    WHEN 'Compatível Novo'           THEN 'COMPATIVEL_NOVO'
    WHEN 'Compatível Recondicionado' THEN 'COMPATIVEL_RECONDICIONADO'
    WHEN ''                          THEN NULL
    ELSE condicao END
WHERE condicao IS NOT NULL
  AND condicao NOT IN ('ORIGINAL_NOVO', 'ORIGINAL_RECONDICIONADO', 'COMPATIVEL_NOVO',
                       'COMPATIVEL_RECONDICIONADO', 'ORIGINAL_USADO', 'COMPATIVEL_USADO');

ALTER TABLE public.log_produtos
  DROP CONSTRAINT IF EXISTS log_produtos_condicao_chk,
  ADD CONSTRAINT log_produtos_condicao_chk CHECK (condicao IS NULL OR condicao IN (
    'ORIGINAL_NOVO', 'ORIGINAL_RECONDICIONADO', 'COMPATIVEL_NOVO',
    'COMPATIVEL_RECONDICIONADO', 'ORIGINAL_USADO', 'COMPATIVEL_USADO')),
  DROP CONSTRAINT IF EXISTS log_produtos_tipo_item_chk,
  ADD CONSTRAINT log_produtos_tipo_item_chk CHECK (tipo_item IS NULL OR tipo_item IN ('SUPRIMENTO', 'PECA', 'MAQUINA', 'INSUMO')),
  DROP CONSTRAINT IF EXISTS log_produtos_unidade_chk,
  ADD CONSTRAINT log_produtos_unidade_chk CHECK (unidade_medida IN ('un', 'g', 'kg', 'ml', 'l', 'm', 'cx', 'pct', 'par', 'kit', 'rolo')),
  DROP CONSTRAINT IF EXISTS log_produtos_rendimento_chk,
  ADD CONSTRAINT log_produtos_rendimento_chk CHECK (
    (rendimento_qtd IS NULL AND rendimento_unidade IS NULL)
    OR (rendimento_qtd > 0 AND rendimento_unidade IN ('PAGINAS', 'DIGITALIZACOES', 'METROS', 'USOS'))),
  DROP CONSTRAINT IF EXISTS log_produtos_custos_chk,
  ADD CONSTRAINT log_produtos_custos_chk CHECK (custo_medio >= 0 AND ultimo_custo >= 0),
  DROP CONSTRAINT IF EXISTS log_produtos_estoque_param_chk,
  ADD CONSTRAINT log_produtos_estoque_param_chk CHECK (coalesce(estoque_minimo, 0) >= 0 AND coalesce(ponto_pedido, 0) >= 0),
  DROP CONSTRAINT IF EXISTS log_produtos_ean_chk,
  ADD CONSTRAINT log_produtos_ean_chk CHECK (ean_gtin IS NULL OR ean_gtin ~ '^([0-9]{8}|[0-9]{12,14})$');

CREATE UNIQUE INDEX IF NOT EXISTS log_produtos_sku_uk
  ON public.log_produtos (tenant_id, lower(btrim(sku))) WHERE nullif(btrim(sku), '') IS NOT NULL;
CREATE INDEX IF NOT EXISTS log_produtos_categoria_idx ON public.log_produtos (categoria_id);
CREATE INDEX IF NOT EXISTS log_produtos_marca_idx     ON public.log_produtos (marca_fabricante_id);

DROP TRIGGER IF EXISTS trg_log_produtos_tenant_refs ON public.log_produtos;
CREATE TRIGGER trg_log_produtos_tenant_refs
  BEFORE INSERT OR UPDATE OF tenant_id, categoria_id, familia_id, perfil_id, marca_fabricante_id ON public.log_produtos
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs(
    'categoria_id', 'log_categorias', 'familia_id', 'log_familias',
    'perfil_id', 'log_perfis', 'marca_fabricante_id', 'log_marcas');

-- 4.3 Satélites
CREATE TABLE IF NOT EXISTS public.log_produtos_codigos_alt (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id     uuid NOT NULL REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  codigo         text NOT NULL CHECK (length(btrim(codigo)) BETWEEN 1 AND 80),
  tipo           text NOT NULL DEFAULT 'PART_NUMBER_EQUIVALENTE'
                 CHECK (tipo IN ('PART_NUMBER_EQUIVALENTE', 'CODIGO_FORNECEDOR', 'OUTRO')),
  fornecedor_id  uuid REFERENCES public.log_fornecedores(id),
  observacao     text,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid
);
CREATE UNIQUE INDEX IF NOT EXISTS log_produtos_codigos_alt_uk
  ON public.log_produtos_codigos_alt (produto_id, lower(btrim(codigo)));

CREATE TABLE IF NOT EXISTS public.log_modelos_equipamento (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  marca_id          uuid REFERENCES public.log_marcas(id),
  nome              text NOT NULL CHECK (length(btrim(nome)) BETWEEN 1 AND 120),
  codigo            text,
  ativo             boolean NOT NULL DEFAULT true,
  criado_em         timestamptz NOT NULL DEFAULT now(),
  criado_por        uuid DEFAULT auth.uid(),
  atualizado_em     timestamptz NOT NULL DEFAULT now(),
  atualizado_por    uuid
);
CREATE UNIQUE INDEX IF NOT EXISTS log_modelos_equipamento_uk
  ON public.log_modelos_equipamento (tenant_id, coalesce(marca_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(nome)));

CREATE TABLE IF NOT EXISTS public.log_produto_compatibilidade (
  tenant_id   uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id  uuid NOT NULL REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  modelo_id   uuid NOT NULL REFERENCES public.log_modelos_equipamento(id) ON DELETE CASCADE,
  observacao  text,
  criado_em   timestamptz NOT NULL DEFAULT now(),
  criado_por  uuid DEFAULT auth.uid(),
  PRIMARY KEY (produto_id, modelo_id)
);
CREATE INDEX IF NOT EXISTS log_produto_compatibilidade_modelo_idx ON public.log_produto_compatibilidade (modelo_id);

CREATE TABLE IF NOT EXISTS public.log_produtos_maquinas (
  produto_id         uuid PRIMARY KEY REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  tenant_id          uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ano_lancamento     smallint CHECK (ano_lancamento BETWEEN 1950 AND 2100),
  tamanho_max_midia  text,
  velocidade_ppm     integer CHECK (velocidade_ppm > 0),
  cor_mono           text CHECK (cor_mono IN ('COR', 'MONO')),
  tipo_equipamento   text CHECK (tipo_equipamento IN ('MULTIFUNCIONAL', 'IMPRESSORA', 'COPIADORA', 'PLOTTER', 'SCANNER', 'PRODUCAO', 'OUTRO')),
  criado_em          timestamptz NOT NULL DEFAULT now(),
  criado_por         uuid DEFAULT auth.uid(),
  atualizado_em      timestamptz NOT NULL DEFAULT now(),
  atualizado_por     uuid
);

CREATE TABLE IF NOT EXISTS public.log_produtos_fiscal (
  produto_id          uuid PRIMARY KEY REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  tenant_id           uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ncm                 text CHECK (ncm ~ '^[0-9]{8}$'),
  cest                text CHECK (cest ~ '^[0-9]{7}$'),
  origem_mercadoria   smallint CHECK (origem_mercadoria BETWEEN 0 AND 8),
  unidade_tributavel  text,
  perfil_tributario   text,
  criado_em           timestamptz NOT NULL DEFAULT now(),
  criado_por          uuid DEFAULT auth.uid(),
  atualizado_em       timestamptz NOT NULL DEFAULT now(),
  atualizado_por      uuid
);

CREATE TABLE IF NOT EXISTS public.log_produtos_avaliacoes (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id     uuid NOT NULL REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  nota           smallint NOT NULL,
  aspecto        text,
  lote           text,
  comentario     text,
  recomendado    boolean,
  osr_item_id    uuid REFERENCES public.osr_itens(id) ON DELETE SET NULL,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid,
  CONSTRAINT log_produtos_avaliacoes_nota_chk CHECK (nota BETWEEN 1 AND 5)
);
CREATE INDEX IF NOT EXISTS log_produtos_avaliacoes_produto_idx ON public.log_produtos_avaliacoes (produto_id, criado_em DESC);

CREATE TABLE IF NOT EXISTS public.log_produtos_identificacao (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id     uuid NOT NULL REFERENCES public.log_produtos(id) ON DELETE CASCADE,
  nota           text NOT NULL CHECK (length(btrim(nota)) BETWEEN 3 AND 2000),
  foto_path      text,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     uuid DEFAULT auth.uid(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid
);
CREATE INDEX IF NOT EXISTS log_produtos_identificacao_produto_idx ON public.log_produtos_identificacao (produto_id);

-- 4.4 Saldo por local (escrita só pelo motor de movimentação, E2)
CREATE TABLE IF NOT EXISTS public.log_saldos_estoque (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id             uuid NOT NULL REFERENCES public.log_produtos(id),
  local_id               uuid NOT NULL REFERENCES public.log_locais_estoque(id) ON DELETE CASCADE,
  quantidade_disponivel  numeric(12,3) NOT NULL DEFAULT 0,
  quantidade_reservada   numeric(12,3) NOT NULL DEFAULT 0,
  atualizado_em          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT log_saldos_estoque_uk UNIQUE (tenant_id, produto_id, local_id),
  CONSTRAINT log_saldos_estoque_qtd_chk CHECK (quantidade_disponivel >= 0 AND quantidade_reservada >= 0)
);
CREATE INDEX IF NOT EXISTS log_saldos_estoque_local_idx ON public.log_saldos_estoque (local_id);
-- (ON DELETE CASCADE no local só alcança saldos zerados: a trava 4.6 barra antes)

-- 4.5 Auditoria e tenant das referências nas tabelas novas
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['log_categorias', 'log_familias', 'log_perfis', 'log_marcas',
                           'log_produtos_codigos_alt', 'log_modelos_equipamento', 'log_produtos_maquinas',
                           'log_produtos_fiscal', 'log_produtos_avaliacoes', 'log_produtos_identificacao']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', 'trg_' || t || '_auditoria', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria()',
                   'trg_' || t || '_auditoria', t);
  END LOOP;
END $$;

DROP TRIGGER IF EXISTS trg_log_produtos_auditoria ON public.log_produtos;
CREATE TRIGGER trg_log_produtos_auditoria
  BEFORE INSERT OR UPDATE ON public.log_produtos
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_auditoria();

DROP TRIGGER IF EXISTS trg_log_familias_tenant_refs ON public.log_familias;
CREATE TRIGGER trg_log_familias_tenant_refs BEFORE INSERT OR UPDATE ON public.log_familias
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('categoria_id', 'log_categorias');

DROP TRIGGER IF EXISTS trg_log_modelos_tenant_refs ON public.log_modelos_equipamento;
CREATE TRIGGER trg_log_modelos_tenant_refs BEFORE INSERT OR UPDATE ON public.log_modelos_equipamento
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('marca_id', 'log_marcas');

DROP TRIGGER IF EXISTS trg_log_compat_tenant_refs ON public.log_produto_compatibilidade;
CREATE TRIGGER trg_log_compat_tenant_refs BEFORE INSERT OR UPDATE ON public.log_produto_compatibilidade
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('produto_id', 'log_produtos', 'modelo_id', 'log_modelos_equipamento');

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['log_produtos_codigos_alt', 'log_produtos_maquinas', 'log_produtos_fiscal',
                           'log_produtos_avaliacoes', 'log_produtos_identificacao']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', 'trg_' || t || '_tenant_refs', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs(%L, %L)',
                   'trg_' || t || '_tenant_refs', t, 'produto_id', 'log_produtos');
  END LOOP;
END $$;

DROP TRIGGER IF EXISTS trg_log_saldos_tenant_refs ON public.log_saldos_estoque;
CREATE TRIGGER trg_log_saldos_tenant_refs BEFORE INSERT OR UPDATE ON public.log_saldos_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_validar_tenant_refs('produto_id', 'log_produtos', 'local_id', 'log_locais_estoque');

-- 4.6 Trava de exclusão de local: com saldo ou com qualquer registro
--     vinculado (movimentações, séries...) só pode ser inativado
CREATE OR REPLACE FUNCTION public.fn_log_locais_bloquear_exclusao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  f         record;
  v_existe  boolean;
BEGIN
  IF EXISTS (SELECT 1 FROM public.log_saldos_estoque s
             WHERE s.local_id = OLD.id AND (s.quantidade_disponivel > 0 OR s.quantidade_reservada > 0))
     OR EXISTS (SELECT 1 FROM public.log_produto_saldos s
                WHERE s.local_id = OLD.id AND coalesce(s.quantidade, 0) <> 0) THEN
    RAISE EXCEPTION 'O local "%" tem saldo em estoque e não pode ser excluído. Inative-o.', OLD.nome
      USING ERRCODE = 'P0001';
  END IF;

  FOR f IN
    SELECT cl.relname AS tabela, a.attname AS coluna
    FROM pg_constraint c
    JOIN pg_class cl    ON cl.oid = c.conrelid
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE c.contype = 'f' AND c.confrelid = 'public.log_locais_estoque'::regclass
      AND cl.relnamespace = 'public'::regnamespace
      AND cl.relname NOT IN ('log_saldos_estoque', 'log_produto_saldos')
  LOOP
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I WHERE %I = $1)', f.tabela, f.coluna) INTO v_existe USING OLD.id;
    IF v_existe THEN
      RAISE EXCEPTION 'O local "%" tem movimentações ou registros vinculados (%) e não pode ser excluído. Inative-o.', OLD.nome, f.tabela
        USING ERRCODE = 'P0001';
    END IF;
  END LOOP;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_locais_bloquear_exclusao ON public.log_locais_estoque;
CREATE TRIGGER trg_log_locais_bloquear_exclusao
  BEFORE DELETE ON public.log_locais_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_locais_bloquear_exclusao();

-- 4.7 Reordenar (admin; atômico; renumera de 10 em 10 e troca com o vizinho)
CREATE OR REPLACE FUNCTION public.fn_log_locais_mover(p_id uuid, p_direcao text)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_tenant   uuid := public.fn_tenant_atual();
  v_ordem    integer;
  v_viz_id   uuid;
  v_viz_ord  integer;
BEGIN
  IF NOT public.fn_is_admin_atual() THEN
    RAISE EXCEPTION 'Apenas administradores reordenam os locais de estoque.' USING ERRCODE = '42501';
  END IF;
  IF p_direcao NOT IN ('CIMA', 'BAIXO') THEN
    RAISE EXCEPTION 'Direção inválida: use CIMA ou BAIXO.' USING ERRCODE = '22023';
  END IF;

  PERFORM 1 FROM public.log_locais_estoque WHERE tenant_id = v_tenant FOR UPDATE;

  UPDATE public.log_locais_estoque l
  SET ordem = r.n
  FROM (SELECT id, (row_number() OVER (ORDER BY ordem, nome, id) * 10)::integer AS n
        FROM public.log_locais_estoque WHERE tenant_id = v_tenant) r
  WHERE l.id = r.id AND l.ordem <> r.n;

  SELECT ordem INTO v_ordem FROM public.log_locais_estoque WHERE id = p_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Local de estoque não encontrado.' USING ERRCODE = '22023';
  END IF;

  IF p_direcao = 'CIMA' THEN
    SELECT id, ordem INTO v_viz_id, v_viz_ord FROM public.log_locais_estoque
    WHERE tenant_id = v_tenant AND ordem < v_ordem ORDER BY ordem DESC LIMIT 1;
  ELSE
    SELECT id, ordem INTO v_viz_id, v_viz_ord FROM public.log_locais_estoque
    WHERE tenant_id = v_tenant AND ordem > v_ordem ORDER BY ordem ASC LIMIT 1;
  END IF;

  IF v_viz_id IS NOT NULL THEN
    UPDATE public.log_locais_estoque SET ordem = v_viz_ord WHERE id = p_id;
    UPDATE public.log_locais_estoque SET ordem = v_ordem   WHERE id = v_viz_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_log_locais_mover(uuid, text)        FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_locais_mover(uuid, text)     TO authenticated;
REVOKE ALL ON FUNCTION public.fn_log_locais_regras()                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_locais_bloquear_exclusao()      FROM PUBLIC, anon;

-- 4.8 fn_req_atender com quantidades decimais (mesmo contrato da E0):
--     saldo e quantidade em numeric; fração recusada só para unidade "un"
CREATE OR REPLACE FUNCTION public.fn_req_atender(p_req_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_req     public.log_requisicoes%ROWTYPE;
  v_nome    text;
  v_saldo   numeric;
  v_custo   numeric;
  v_qtd     numeric;
  v_unidade text;
  v_doc     text;
  v_mov     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão expirada: entre novamente.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req FROM public.log_requisicoes WHERE id = p_req_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Requisição não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_req.status IS DISTINCT FROM 'Pendente' AND v_req.status IS DISTINCT FROM 'Enviado p/ Compras' THEN
    RAISE EXCEPTION 'A requisição já foi decidida (status: %).', coalesce(v_req.status, '—') USING ERRCODE = 'P0001';
  END IF;
  IF v_req.osr_ordem_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.osr_ordens o WHERE o.id = v_req.osr_ordem_id) THEN
    RAISE EXCEPTION 'Requisição vinculada a uma OSR de outra empresa.' USING ERRCODE = '42501';
  END IF;
  IF v_req.produto_id IS NULL THEN
    RAISE EXCEPTION 'Item não cadastrado no catálogo: não há baixa automática. Cadastre o produto ou envie para compras.'
      USING ERRCODE = 'P0001';
  END IF;
  IF v_req.quantidade IS NULL OR v_req.quantidade <= 0 THEN
    RAISE EXCEPTION 'Quantidade inválida na requisição.' USING ERRCODE = '22023';
  END IF;
  v_qtd := v_req.quantidade;

  -- Trava o produto e confere o saldo antes de baixar
  SELECT p.nome, coalesce(p.estoque_atual, 0), coalesce(p.custo_base, 0), p.unidade_medida
    INTO v_nome, v_saldo, v_custo, v_unidade
  FROM public.log_produtos p WHERE p.id = v_req.produto_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto da requisição não encontrado no catálogo.' USING ERRCODE = '22023';
  END IF;
  -- Fração só para insumos medidos em g, kg, ml, l...; "un" continua inteiro
  IF v_unidade = 'un' AND v_qtd <> trunc(v_qtd) THEN
    RAISE EXCEPTION 'Quantidade fracionada (%) não se aplica a "%", controlado em unidades inteiras.', v_qtd, v_nome
      USING ERRCODE = 'P0001';
  END IF;
  IF v_saldo < v_qtd THEN
    RAISE EXCEPTION 'Estoque insuficiente de "%": saldo %, pedido %. Envie para compras.', v_nome, v_saldo, v_qtd
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.log_produtos
  SET estoque_atual = coalesce(estoque_atual, 0) - v_qtd,
      atualizado_em = now()
  WHERE id = v_req.produto_id;

  v_doc := coalesce(nullif(btrim(v_req.documento_ref), ''), 'REQ-' || upper(left(v_req.id::text, 8)));

  INSERT INTO public.log_movimentacoes (
    produto_id, tipo, quantidade, custo_unitario, documento, documento_ref, documento_id,
    fornecedor_cliente, centro_custo, usuario_id, usuario, usuario_nome
  ) VALUES (
    v_req.produto_id, 'Saída', v_qtd, v_custo, v_doc, 'REQ-' || upper(left(v_req.id::text, 8)), NULL,
    'Consumo interno' || coalesce(' - ' || nullif(btrim(v_req.setor_solicitante), ''), ''),
    coalesce(nullif(btrim(v_req.motivo_aplicacao), ''), 'Requisição interna'),
    auth.uid(), auth.jwt() ->> 'email', public.fn_osr_nome_usuario_atual()
  )
  RETURNING id INTO v_mov;

  UPDATE public.log_requisicoes
  SET status                  = 'Atendido',
      data_atendimento        = now(),
      observacoes_atendimento = 'Material entregue e baixado do estoque.'
  WHERE id = p_req_id;

  RETURN jsonb_build_object(
    'id',              p_req_id,
    'status',          'Atendido',
    'produto',         v_nome,
    'quantidade',      v_qtd,
    'saldo_anterior',  v_saldo,
    'saldo_atual',     v_saldo - v_qtd,
    'movimentacao_id', v_mov,
    'documento',       v_doc
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Busca textual (trigram) no schema da extensão
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_esquema text;
  r         record;
BEGIN
  SELECT n.nspname INTO v_esquema
  FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
  WHERE e.extname = 'pg_trgm';

  FOR r IN SELECT * FROM (VALUES
    ('log_produtos_nome_trgm',              'log_produtos',               'nome'),
    ('log_produtos_sku_trgm',               'log_produtos',               'sku'),
    ('log_produtos_part_number_trgm',       'log_produtos',               'part_number'),
    ('log_produtos_codigos_alt_trgm',       'log_produtos_codigos_alt',   'codigo'),
    ('log_modelos_equipamento_nome_trgm',   'log_modelos_equipamento',    'nome'),
    ('log_produtos_identificacao_nota_trgm','log_produtos_identificacao', 'nota')
  ) AS v(indice, tabela, coluna)
  LOOP
    EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON public.%I USING gin (%I %I.gin_trgm_ops)',
                   r.indice, r.tabela, r.coluna, v_esquema);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 6. RLS multi-tenant (anon bloqueado)
-- ---------------------------------------------------------------------
DO $$
DECLARE
  -- tabela, quem exclui (TENANT | ADMIN)
  v_regras text[][] := ARRAY[
    ARRAY['log_produtos',                'ADMIN'],
    ARRAY['log_requisicoes',             'ADMIN'],
    -- Entradas (legado) apaga e regrava as movimentações do documento ao editar;
    -- endurece quando o motor de movimentação chegar (E2)
    ARRAY['log_movimentacoes',           'TENANT'],
    ARRAY['log_categorias',              'ADMIN'],
    ARRAY['log_familias',                'ADMIN'],
    ARRAY['log_perfis',                  'ADMIN'],
    ARRAY['log_marcas',                  'ADMIN'],
    ARRAY['log_modelos_equipamento',     'ADMIN'],
    ARRAY['log_produtos_codigos_alt',    'TENANT'],
    ARRAY['log_produto_compatibilidade', 'TENANT'],
    ARRAY['log_produtos_maquinas',       'TENANT'],
    ARRAY['log_produtos_fiscal',         'TENANT']];
  v_todas text[] := ARRAY['log_produtos', 'log_requisicoes', 'log_movimentacoes', 'log_categorias', 'log_familias',
                          'log_perfis', 'log_marcas', 'log_modelos_equipamento', 'log_produtos_codigos_alt',
                          'log_produto_compatibilidade', 'log_produtos_maquinas', 'log_produtos_fiscal',
                          'log_produtos_avaliacoes', 'log_produtos_identificacao', 'log_locais_estoque',
                          'log_saldos_estoque', 'log_produto_saldos'];
  t    text;
  p    record;
  i    integer;
  v_del text;
BEGIN
  -- Políticas antigas (inclusive "Acesso total") saem
  FOR p IN SELECT tablename, policyname FROM pg_policies
           WHERE schemaname = 'public' AND tablename = ANY (v_todas)
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, p.tablename);
  END LOOP;

  FOREACH t IN ARRAY v_todas LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
  END LOOP;

  FOR i IN 1 .. array_length(v_regras, 1) LOOP
    t := v_regras[i][1];
    v_del := CASE v_regras[i][2] WHEN 'ADMIN' THEN 'tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual()'
                                 ELSE 'tenant_id = public.fn_tenant_atual()' END;
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())', t || '_select_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual())', t || '_insert_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual())', t || '_update_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)', t || '_delete_tenant', t, v_del);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;

  -- Avaliações e notas de identificação: todos do tenant leem e escrevem;
  -- editar/excluir só o autor ou um admin
  FOREACH t IN ARRAY ARRAY['log_produtos_avaliacoes', 'log_produtos_identificacao'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())', t || '_select_tenant', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual() AND criado_por = auth.uid())', t || '_insert_autor', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual() AND (criado_por = auth.uid() OR public.fn_is_admin_atual())) WITH CHECK (tenant_id = public.fn_tenant_atual())', t || '_update_autor', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (tenant_id = public.fn_tenant_atual() AND (criado_por = auth.uid() OR public.fn_is_admin_atual()))', t || '_delete_autor', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;

  -- Locais: leitura no tenant; cadastro só admin
  CREATE POLICY log_locais_estoque_select_tenant ON public.log_locais_estoque
    FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
  CREATE POLICY log_locais_estoque_insert_admin ON public.log_locais_estoque
    FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual());
  CREATE POLICY log_locais_estoque_update_admin ON public.log_locais_estoque
    FOR UPDATE TO authenticated
    USING (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual())
    WITH CHECK (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual());
  CREATE POLICY log_locais_estoque_delete_admin ON public.log_locais_estoque
    FOR DELETE TO authenticated USING (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual());
  GRANT SELECT, INSERT, UPDATE, DELETE ON public.log_locais_estoque TO authenticated;

  -- Saldo por local: leitura no tenant; escrita só pelo motor (E2)
  CREATE POLICY log_saldos_estoque_select_tenant ON public.log_saldos_estoque
    FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
  REVOKE INSERT, UPDATE, DELETE ON public.log_saldos_estoque FROM authenticated;
  GRANT SELECT ON public.log_saldos_estoque TO authenticated;

  -- Legada sem tenant_id (lista/extrato/inventário antigos) até a E2
  CREATE POLICY log_produto_saldos_authenticated ON public.log_produto_saldos
    FOR ALL TO authenticated USING (true) WITH CHECK (true);
  GRANT SELECT, INSERT, UPDATE, DELETE ON public.log_produto_saldos TO authenticated;
END $$;

-- ---------------------------------------------------------------------
-- 7. Views da OSR (iguais à Fase 3; recriadas pelos tipos novos)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_requisicoes_insumo
WITH (security_invoker = true)
AS
SELECT
  r.id,
  r.osr_ordem_id,
  r.documento_ref,
  r.produto_id,
  r.produto_texto,
  r.quantidade,
  r.prioridade,
  r.status,
  r.colaborador_nome,
  r.setor_solicitante,
  r.criado_em,
  r.data_atendimento,
  r.observacoes_atendimento,
  o.numero_osr,
  l.id                      AS lote_id,
  (l.id IS NOT NULL)        AS recebido,
  lower(concat_ws(' ', r.produto_texto, r.documento_ref, r.colaborador_nome)) AS texto_busca
FROM public.log_requisicoes r
LEFT JOIN public.osr_ordens o        ON o.id = r.osr_ordem_id
LEFT JOIN public.osr_bancada_lotes l ON l.requisicao_id = r.id
WHERE r.motivo_aplicacao = 'Insumo p/ Recondicionamento'
  AND (r.osr_ordem_id IS NULL OR o.id IS NOT NULL);

CREATE OR REPLACE VIEW public.vw_osr_fichas_busca
WITH (security_invoker = true)
AS
SELECT
  f.id,
  f.tenant_id,
  f.produto_origem_id,
  f.produto_final_id,
  f.tempo_padrao_min,
  f.ativo,
  f.observacoes,
  f.atualizado_em,
  po.nome   AS origem_nome,
  po.sku    AS origem_sku,
  coalesce(po.estoque_atual, 0) AS origem_estoque,
  pf.nome   AS final_nome,
  pf.sku    AS final_sku,
  coalesce(pf.estoque_atual, 0) AS final_estoque,
  (SELECT count(*)::integer FROM public.osr_fichas_tecnicas_insumos fi WHERE fi.ficha_id = f.id) AS total_insumos,
  lower(concat_ws(' ', po.nome, po.sku, po.modelo, pf.nome, pf.sku, pf.modelo)) AS texto_busca
FROM public.osr_fichas_tecnicas f
JOIN public.log_produtos po ON po.id = f.produto_origem_id
JOIN public.log_produtos pf ON pf.id = f.produto_final_id;

REVOKE ALL ON public.vw_osr_requisicoes_insumo FROM anon;
REVOKE ALL ON public.vw_osr_fichas_busca       FROM anon;
GRANT SELECT ON public.vw_osr_requisicoes_insumo TO authenticated;
GRANT SELECT ON public.vw_osr_fichas_busca       TO authenticated;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência; faça backup antes)
--   Dados: log_locais é recriada a partir de log_locais_estoque (mesmos
--   ids); urgencia/valor_unitario/tipo e log_saldos voltam só pelo backup.
--
--   -- 7/6. Views e RLS
--   --   reaplique a seção 6.6 de 20261217_osr_fase3.sql (as duas views);
--   DROP POLICY IF EXISTS log_produto_saldos_authenticated ON public.log_produto_saldos;
--   CREATE POLICY "Acesso total Saldos" ON public.log_produto_saldos FOR ALL USING (true);
--   --   para log_produtos/log_requisicoes: DROP das políticas *_tenant e
--   --   ALTER TABLE ... DISABLE ROW LEVEL SECURITY (estado anterior);
--   --   log_movimentacoes: CREATE POLICY "Acesso total Movimentacoes" ... USING (true).
--   -- 5/4. Catálogo
--   DROP TABLE IF EXISTS public.log_saldos_estoque, public.log_produtos_identificacao,
--     public.log_produtos_avaliacoes, public.log_produtos_fiscal, public.log_produtos_maquinas,
--     public.log_produto_compatibilidade, public.log_modelos_equipamento,
--     public.log_produtos_codigos_alt;
--   ALTER TABLE public.log_produtos
--     DROP COLUMN IF EXISTS part_number, DROP COLUMN IF EXISTS ean_gtin,
--     DROP COLUMN IF EXISTS categoria_id, DROP COLUMN IF EXISTS familia_id,
--     DROP COLUMN IF EXISTS perfil_id, DROP COLUMN IF EXISTS marca_fabricante_id,
--     DROP COLUMN IF EXISTS tipo_item, DROP COLUMN IF EXISTS unidade_medida,
--     DROP COLUMN IF EXISTS rendimento_qtd, DROP COLUMN IF EXISTS rendimento_unidade,
--     DROP COLUMN IF EXISTS custo_medio, DROP COLUMN IF EXISTS ultimo_custo,
--     DROP COLUMN IF EXISTS imagem_path, DROP COLUMN IF EXISTS imagem_thumb_path,
--     DROP COLUMN IF EXISTS publicar_marketplace, DROP COLUMN IF EXISTS ativo,
--     DROP COLUMN IF EXISTS criado_por, DROP COLUMN IF EXISTS atualizado_por,
--     DROP CONSTRAINT IF EXISTS log_produtos_condicao_chk;
--   DROP TRIGGER IF EXISTS trg_log_produtos_tenant_refs ON public.log_produtos;
--   DROP TRIGGER IF EXISTS trg_log_produtos_auditoria ON public.log_produtos;
--   DROP TABLE IF EXISTS public.log_marcas, public.log_perfis, public.log_familias, public.log_categorias;
--   -- 3. Locais
--   CREATE TABLE public.log_locais (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
--     nome text NOT NULL, criado_em timestamptz DEFAULT now());
--   INSERT INTO public.log_locais (id, nome, criado_em)
--     SELECT id, nome, criado_em FROM public.log_locais_estoque;
--   --   repontar as FKs de log_movimentacoes (local_id, origem_id, destino_id),
--   --   log_series e log_numeros_serie para log_locais;
--   DROP FUNCTION IF EXISTS public.fn_log_locais_mover(uuid, text);
--   DROP TRIGGER IF EXISTS trg_log_locais_bloquear_exclusao ON public.log_locais_estoque;
--   DROP TRIGGER IF EXISTS trg_log_locais_regras ON public.log_locais_estoque;
--   DROP TRIGGER IF EXISTS trg_log_locais_auditoria ON public.log_locais_estoque;
--   -- 4.8 fn_req_atender: reaplique a seção 3.5 de 20261222_log_fase1_e0_faxina.sql
--   -- 2. Tipos e colunas
--   ALTER TABLE public.log_requisicoes ADD COLUMN IF NOT EXISTS urgencia text;
--   ALTER TABLE public.log_movimentacoes ADD COLUMN IF NOT EXISTS valor_unitario numeric;
--   ALTER TABLE public.log_requisicoes
--     ALTER COLUMN data_atendimento TYPE timestamp USING data_atendimento AT TIME ZONE 'UTC';
--   --   (as colunas numeric(12,3) e tenant_id podem ficar: são compatíveis)
--   DROP FUNCTION IF EXISTS public.fn_log_locais_bloquear_exclusao(), public.fn_log_locais_regras(),
--     public.fn_log_validar_tenant_refs(), public.fn_log_auditoria();
-- =====================================================================
