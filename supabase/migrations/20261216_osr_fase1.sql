-- =====================================================================
-- Migration: 20261216_osr_fase1
-- Objetivo : Fase 1 do submódulo de Recondicionamento (OSR) em
--            Assistência Técnica.
--
--   1. empresas_saas.iniciais_serie      (prefixo do nº de série, padrão 'TC')
--   2. log_clientes.codigo_sequencial    (4 dígitos; 0000 = sem cliente)
--   3. rh_colaboradores                  (sigla_tecnico, valor_hora_oportunidade
--                                          + RLS básica: só authenticated)
--   4. osr_defeitos, osr_ativos, osr_ordens, osr_itens, osr_serie_contadores
--   5. fn_osr_gerar_numero_serie / fn_osr_atribuir_numero_serie /
--      fn_osr_abrir_ordem (abertura atômica)
--   6. Triggers (atualizado_em, validação de itens, auditoria)
--   7. vw_osr_reincidencia
--   8. RLS multi-tenant nas tabelas OSR (bloqueando anon)
--
-- Formato oficial do nº de série (16 caracteres, sem separadores):
--   [EMPRESA 2][ORIGEM OR|CO][SIGLA TÉCNICO 2][CÓD. CLIENTE 4][MMAA 4][SEQ 2]
--   Ex.: TCOREM0000122601
--   OR = carcaça Original · CO = carcaça Compatível
--   SEQ é contada por prefixo de 14 caracteres (01..99).
--
-- PRÉ-REQUISITO: migration 20261213_rls_permissoes.sql aplicada
--   (fn_tenant_atual / fn_is_admin_atual). A guarda abaixo aborta se faltar.
--
-- ANTES DE APLICAR: rode supabase/tests/osr_fase1_check.sql (seção 1).
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 0. Guarda de pré-requisitos
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regprocedure('public.fn_tenant_atual()') IS NULL
     OR to_regprocedure('public.fn_is_admin_atual()') IS NULL THEN
    RAISE EXCEPTION 'Pré-requisito ausente: aplique antes a migration 20261213_rls_permissoes.sql (funções fn_tenant_atual / fn_is_admin_atual).';
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. empresas_saas.iniciais_serie
-- ---------------------------------------------------------------------
ALTER TABLE public.empresas_saas
  ADD COLUMN IF NOT EXISTS iniciais_serie char(2) NOT NULL DEFAULT 'TC';

ALTER TABLE public.empresas_saas
  ADD CONSTRAINT empresas_saas_iniciais_serie_chk
  CHECK (iniciais_serie ~ '^[A-Z]{2}$');

COMMENT ON COLUMN public.empresas_saas.iniciais_serie IS
  'Iniciais da empresa (2 letras) usadas no início do nº de série de recondicionamento. Padrão TC.';

-- ---------------------------------------------------------------------
-- 2. log_clientes.codigo_sequencial (1..9999; 0000 é reservado a "sem cliente")
-- ---------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS public.log_clientes_codigo_sequencial_seq
  AS integer START WITH 1 MINVALUE 1 MAXVALUE 9999 NO CYCLE;

ALTER TABLE public.log_clientes
  ADD COLUMN IF NOT EXISTS codigo_sequencial integer;

-- Backfill na ordem de cadastro
WITH ordenados AS (
  SELECT id, row_number() OVER (ORDER BY data_cadastro NULLS LAST, id) AS rn
  FROM public.log_clientes
  WHERE codigo_sequencial IS NULL
)
UPDATE public.log_clientes c
SET codigo_sequencial = o.rn
FROM ordenados o
WHERE c.id = o.id;

-- Posiciona a sequência após o maior código existente
SELECT setval(
  'public.log_clientes_codigo_sequencial_seq',
  GREATEST((SELECT COALESCE(max(codigo_sequencial), 0) FROM public.log_clientes), 1),
  (SELECT count(*) > 0 FROM public.log_clientes)
);

ALTER SEQUENCE public.log_clientes_codigo_sequencial_seq
  OWNED BY public.log_clientes.codigo_sequencial;

ALTER TABLE public.log_clientes
  ALTER COLUMN codigo_sequencial SET DEFAULT nextval('public.log_clientes_codigo_sequencial_seq'),
  ALTER COLUMN codigo_sequencial SET NOT NULL;

ALTER TABLE public.log_clientes
  ADD CONSTRAINT log_clientes_codigo_sequencial_uk UNIQUE (codigo_sequencial),
  ADD CONSTRAINT log_clientes_codigo_sequencial_chk CHECK (codigo_sequencial BETWEEN 1 AND 9999);

GRANT USAGE, SELECT ON SEQUENCE public.log_clientes_codigo_sequencial_seq TO authenticated;

-- ---------------------------------------------------------------------
-- 3. rh_colaboradores: sigla do técnico, valor-hora de oportunidade e RLS
--    valor_hora (já existente) passa a ser oficialmente o valor-hora de CUSTO.
-- ---------------------------------------------------------------------
ALTER TABLE public.rh_colaboradores
  ADD COLUMN IF NOT EXISTS sigla_tecnico char(2),
  ADD COLUMN IF NOT EXISTS valor_hora_oportunidade numeric(12,2) NOT NULL DEFAULT 0;

ALTER TABLE public.rh_colaboradores
  ADD CONSTRAINT rh_colaboradores_sigla_tecnico_chk
  CHECK (sigla_tecnico IS NULL OR sigla_tecnico ~ '^[A-Z]{2}$');

CREATE UNIQUE INDEX IF NOT EXISTS rh_colaboradores_sigla_tecnico_uk
  ON public.rh_colaboradores (sigla_tecnico)
  WHERE sigla_tecnico IS NOT NULL;

COMMENT ON COLUMN public.rh_colaboradores.valor_hora IS
  'Valor-hora de CUSTO do colaborador (R$). Usado no custo de mão de obra das OSR.';
COMMENT ON COLUMN public.rh_colaboradores.sigla_tecnico IS
  'Sigla de 2 letras do técnico, usada no nº de série de recondicionamento.';
COMMENT ON COLUMN public.rh_colaboradores.valor_hora_oportunidade IS
  'Valor-hora de oportunidade do técnico (R$): quanto a hora renderia em serviço faturável.';

ALTER TABLE public.rh_colaboradores ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS rh_colaboradores_select_autenticados ON public.rh_colaboradores;
DROP POLICY IF EXISTS rh_colaboradores_insert_autenticados ON public.rh_colaboradores;
DROP POLICY IF EXISTS rh_colaboradores_update_autenticados ON public.rh_colaboradores;
DROP POLICY IF EXISTS rh_colaboradores_delete_autenticados ON public.rh_colaboradores;

CREATE POLICY rh_colaboradores_select_autenticados ON public.rh_colaboradores
  FOR SELECT TO authenticated USING (true);
CREATE POLICY rh_colaboradores_insert_autenticados ON public.rh_colaboradores
  FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY rh_colaboradores_update_autenticados ON public.rh_colaboradores
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY rh_colaboradores_delete_autenticados ON public.rh_colaboradores
  FOR DELETE TO authenticated USING (true);

REVOKE ALL ON public.rh_colaboradores FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.rh_colaboradores TO authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.rh_colaboradores_matricula_seq TO authenticated;

-- ---------------------------------------------------------------------
-- 4. Tabelas OSR
-- ---------------------------------------------------------------------

-- 4.1 Catálogo de defeitos
CREATE TABLE public.osr_defeitos (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  codigo         text,
  descricao      text NOT NULL,
  categoria      text,
  ativo          boolean NOT NULL DEFAULT true,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  criado_por     text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_defeitos_codigo_uk UNIQUE (tenant_id, codigo),
  CONSTRAINT osr_defeitos_descricao_chk CHECK (length(btrim(descricao)) > 0)
);

-- 4.2 Ativos físicos (suprimento/peça/equipamento em recondicionamento)
CREATE TABLE public.osr_ativos (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  produto_id             uuid REFERENCES public.log_produtos(id),
  descricao              text,
  cliente_origem_id      uuid REFERENCES public.log_clientes(id),
  equipamento_id         uuid REFERENCES public.srv_equipamentos(id),
  origem_carcaca         char(2) NOT NULL,
  numero_serie_original  text,
  numero_serie           char(16),
  patrimonio             text,
  status                 text NOT NULL DEFAULT 'Em Recondicionamento',
  data_descarte          timestamptz,
  motivo_descarte        text,
  descartado_por         text,
  -- Fase 2: etiqueta térmica com QR Code (payload = numero_serie)
  etiqueta_impressa_em   timestamptz,
  etiqueta_impressoes    integer NOT NULL DEFAULT 0,
  criado_em              timestamptz NOT NULL DEFAULT now(),
  atualizado_em          timestamptz NOT NULL DEFAULT now(),
  criado_por             text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_ativos_origem_chk CHECK (origem_carcaca IN ('OR', 'CO')),
  CONSTRAINT osr_ativos_status_chk CHECK (status IN ('Em Recondicionamento', 'Disponível', 'Descartado')),
  CONSTRAINT osr_ativos_identificacao_chk CHECK (produto_id IS NOT NULL OR length(btrim(coalesce(descricao, ''))) > 0),
  CONSTRAINT osr_ativos_numero_serie_uk UNIQUE (tenant_id, numero_serie),
  CONSTRAINT osr_ativos_numero_serie_formato_chk CHECK (
    numero_serie IS NULL
    OR numero_serie ~ '^[A-Z]{2}(OR|CO)[A-Z]{2}[0-9]{4}(0[1-9]|1[0-2])[0-9]{2}(0[1-9]|[1-9][0-9])$'
  ),
  CONSTRAINT osr_ativos_descarte_chk CHECK (
    status <> 'Descartado' OR (data_descarte IS NOT NULL AND length(btrim(coalesce(motivo_descarte, ''))) > 0)
  ),
  CONSTRAINT osr_ativos_etiqueta_chk CHECK (etiqueta_impressoes >= 0)
);

-- 4.3 Ordens de Serviço de Recondicionamento
CREATE TABLE public.osr_ordens (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id           uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  numero_osr          integer GENERATED ALWAYS AS IDENTITY,
  cliente_id          uuid REFERENCES public.log_clientes(id),
  tecnico_id          uuid REFERENCES public.rh_colaboradores(id),
  status              text NOT NULL DEFAULT 'Pendente',
  prioridade          text NOT NULL DEFAULT 'Normal',
  origem              text NOT NULL DEFAULT 'Manual',
  data_abertura       timestamptz NOT NULL DEFAULT now(),
  data_inicio         timestamptz,
  data_conclusao      timestamptz,
  observacoes         text,
  -- Vínculos preparados para as próximas fases
  requisicao_id       uuid REFERENCES public.log_requisicoes(id),
  ost_id              uuid REFERENCES public.srv_ordens_servico(id),
  orcamento_id        uuid REFERENCES public.com_pedidos_venda(id),
  faturamento_id      uuid REFERENCES public.fin_lancamentos(id),
  status_faturamento  text NOT NULL DEFAULT 'Não Faturar',
  valor_orcado        numeric(12,2),
  valor_faturado      numeric(12,2),
  -- Fases 2/3: PDF da OSR gerado no n8n + Gotenberg
  pdf_url             text,
  pdf_gerado_em       timestamptz,
  pdf_versao          integer NOT NULL DEFAULT 0,
  criado_em           timestamptz NOT NULL DEFAULT now(),
  atualizado_em       timestamptz NOT NULL DEFAULT now(),
  criado_por          text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_ordens_numero_uk UNIQUE (numero_osr),
  CONSTRAINT osr_ordens_status_chk CHECK (status IN ('Pendente', 'Em Andamento', 'Concluída', 'Cancelada')),
  CONSTRAINT osr_ordens_prioridade_chk CHECK (prioridade IN ('Baixa', 'Normal', 'Urgente', 'Emergência')),
  CONSTRAINT osr_ordens_origem_chk CHECK (origem IN ('Manual', 'Requisição')),
  CONSTRAINT osr_ordens_faturamento_chk CHECK (status_faturamento IN ('Não Faturar', 'A Faturar', 'Faturado')),
  CONSTRAINT osr_ordens_requisicao_chk CHECK (origem <> 'Requisição' OR requisicao_id IS NOT NULL),
  CONSTRAINT osr_ordens_pdf_versao_chk CHECK (pdf_versao >= 0)
);

-- 4.4 Itens da OSR
CREATE TABLE public.osr_itens (
  id                                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id                         uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id                          uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  ativo_id                          uuid NOT NULL REFERENCES public.osr_ativos(id),
  defeito_id                        uuid REFERENCES public.osr_defeitos(id),
  defeito_relatado                  text,
  laudo                             text,
  servico_executado                 text,
  status                            text NOT NULL DEFAULT 'Pendente',
  tempo_gasto_min                   integer,
  valor_hora_custo_snapshot         numeric(12,2),
  valor_hora_oportunidade_snapshot  numeric(12,2),
  custo_mao_obra                    numeric(12,2),
  custo_oportunidade                numeric(12,2),
  data_inicio                       timestamptz,
  data_conclusao                    timestamptz,
  criado_em                         timestamptz NOT NULL DEFAULT now(),
  atualizado_em                     timestamptz NOT NULL DEFAULT now(),
  criado_por                        text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_itens_status_chk CHECK (status IN ('Pendente', 'Em Andamento', 'Concluído', 'Descartado')),
  CONSTRAINT osr_itens_tempo_chk CHECK (tempo_gasto_min IS NULL OR tempo_gasto_min >= 0),
  CONSTRAINT osr_itens_ordem_ativo_uk UNIQUE (ordem_id, ativo_id)
);

-- 4.5 Contadores do nº de série (escrita apenas via função SECURITY DEFINER)
CREATE TABLE public.osr_serie_contadores (
  tenant_id      uuid NOT NULL REFERENCES public.empresas_saas(id),
  prefixo        char(14) NOT NULL,
  ultimo         smallint NOT NULL DEFAULT 0,
  atualizado_em  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, prefixo)
);

-- ---------------------------------------------------------------------
-- 5. Índices
-- ---------------------------------------------------------------------
CREATE INDEX osr_defeitos_tenant_idx          ON public.osr_defeitos (tenant_id, ativo);
CREATE INDEX osr_ativos_tenant_status_idx     ON public.osr_ativos (tenant_id, status);
CREATE INDEX osr_ativos_produto_idx           ON public.osr_ativos (produto_id);
CREATE INDEX osr_ativos_cliente_idx           ON public.osr_ativos (cliente_origem_id);
CREATE INDEX osr_ativos_equipamento_idx       ON public.osr_ativos (equipamento_id);
CREATE INDEX osr_ordens_tenant_status_idx     ON public.osr_ordens (tenant_id, status);
CREATE INDEX osr_ordens_cliente_idx           ON public.osr_ordens (cliente_id);
CREATE INDEX osr_ordens_tecnico_idx           ON public.osr_ordens (tecnico_id);
CREATE INDEX osr_ordens_requisicao_idx        ON public.osr_ordens (requisicao_id);
CREATE INDEX osr_ordens_ost_idx               ON public.osr_ordens (ost_id);
CREATE INDEX osr_ordens_orcamento_idx         ON public.osr_ordens (orcamento_id);
CREATE INDEX osr_ordens_faturamento_idx       ON public.osr_ordens (faturamento_id);
CREATE INDEX osr_itens_ordem_idx              ON public.osr_itens (ordem_id);
CREATE INDEX osr_itens_ativo_idx              ON public.osr_itens (ativo_id);
CREATE INDEX osr_itens_defeito_idx            ON public.osr_itens (defeito_id);

-- ---------------------------------------------------------------------
-- 6. Funções e triggers
-- ---------------------------------------------------------------------

-- 6.1 atualizado_em
CREATE OR REPLACE FUNCTION public.fn_osr_set_atualizado_em()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.atualizado_em := now();
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_osr_defeitos_atualizado_em BEFORE UPDATE ON public.osr_defeitos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();
CREATE TRIGGER trg_osr_ativos_atualizado_em BEFORE UPDATE ON public.osr_ativos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();
CREATE TRIGGER trg_osr_ordens_atualizado_em BEFORE UPDATE ON public.osr_ordens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();
CREATE TRIGGER trg_osr_itens_atualizado_em BEFORE UPDATE ON public.osr_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

-- 6.2 Validação de itens: ativo descartado e consistência de tenant
CREATE OR REPLACE FUNCTION public.fn_osr_itens_validar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ativo_status  text;
  v_ativo_tenant  uuid;
  v_ordem_tenant  uuid;
BEGIN
  SELECT status, tenant_id INTO v_ativo_status, v_ativo_tenant
  FROM public.osr_ativos WHERE id = NEW.ativo_id;

  SELECT tenant_id INTO v_ordem_tenant
  FROM public.osr_ordens WHERE id = NEW.ordem_id;

  IF v_ativo_tenant IS DISTINCT FROM NEW.tenant_id
     OR v_ordem_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'Ativo ou ordem pertencem a outra empresa.' USING ERRCODE = '42501';
  END IF;

  IF (TG_OP = 'INSERT' OR NEW.ativo_id IS DISTINCT FROM OLD.ativo_id)
     AND v_ativo_status = 'Descartado' THEN
    RAISE EXCEPTION 'Este ativo foi descartado e não pode entrar em uma nova OSR.' USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_osr_itens_bloqueia_descartado
  BEFORE INSERT OR UPDATE OF ativo_id, ordem_id ON public.osr_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_itens_validar();

-- 6.3 Auditoria (função existente registrar_auditoria)
CREATE TRIGGER trg_auditoria_osr_ordens AFTER INSERT OR UPDATE OR DELETE ON public.osr_ordens
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();
CREATE TRIGGER trg_auditoria_osr_itens AFTER INSERT OR UPDATE OR DELETE ON public.osr_itens
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();
CREATE TRIGGER trg_auditoria_osr_ativos AFTER INSERT OR UPDATE OR DELETE ON public.osr_ativos
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

-- 6.4 Gerador do nº de série (16 caracteres)
CREATE OR REPLACE FUNCTION public.fn_osr_gerar_numero_serie(
  p_origem      text,
  p_tecnico_id  uuid,
  p_cliente_id  uuid DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant    uuid := public.fn_tenant_atual();
  v_origem    text := upper(btrim(coalesce(p_origem, '')));
  v_iniciais  text;
  v_sigla     text;
  v_cliente   text;
  v_mmaa      text;
  v_prefixo   text;
  v_seq       integer;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Usuário sem empresa vinculada: não é possível gerar o nº de série.' USING ERRCODE = '42501';
  END IF;

  IF v_origem NOT IN ('OR', 'CO') THEN
    RAISE EXCEPTION 'Origem da carcaça inválida: use OR (Original) ou CO (Compatível).' USING ERRCODE = '22023';
  END IF;

  IF p_tecnico_id IS NULL THEN
    RAISE EXCEPTION 'Informe o técnico responsável para gerar o nº de série.' USING ERRCODE = '22023';
  END IF;

  SELECT coalesce(iniciais_serie, 'TC') INTO v_iniciais
  FROM public.empresas_saas WHERE id = v_tenant;
  v_iniciais := coalesce(v_iniciais, 'TC');

  SELECT sigla_tecnico INTO v_sigla
  FROM public.rh_colaboradores WHERE id = p_tecnico_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Técnico não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_sigla IS NULL THEN
    RAISE EXCEPTION 'Técnico sem sigla cadastrada. Cadastre a sigla em Configurações > Quadro Operacional (RH).' USING ERRCODE = '22023';
  END IF;

  IF p_cliente_id IS NULL THEN
    v_cliente := '0000';
  ELSE
    SELECT lpad(codigo_sequencial::text, 4, '0') INTO v_cliente
    FROM public.log_clientes WHERE id = p_cliente_id;
    IF v_cliente IS NULL THEN
      RAISE EXCEPTION 'Cliente não encontrado ou sem código sequencial.' USING ERRCODE = '22023';
    END IF;
  END IF;

  v_mmaa    := to_char(now() AT TIME ZONE 'America/Belem', 'MMYY');
  v_prefixo := v_iniciais || v_origem || v_sigla || v_cliente || v_mmaa;

  INSERT INTO public.osr_serie_contadores AS c (tenant_id, prefixo, ultimo)
  VALUES (v_tenant, v_prefixo, 1)
  ON CONFLICT (tenant_id, prefixo)
  DO UPDATE SET ultimo = c.ultimo + 1, atualizado_em = now()
  RETURNING c.ultimo INTO v_seq;

  IF v_seq > 99 THEN
    RAISE EXCEPTION 'Limite de 99 números de série atingido para o prefixo % neste mês.', v_prefixo USING ERRCODE = 'P0001';
  END IF;

  RETURN v_prefixo || lpad(v_seq::text, 2, '0');
END;
$$;

-- 6.5 Gera e grava o nº de série no ativo (uso preferencial pela interface)
CREATE OR REPLACE FUNCTION public.fn_osr_atribuir_numero_serie(
  p_ativo_id    uuid,
  p_tecnico_id  uuid
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ativo   public.osr_ativos%ROWTYPE;
  v_numero  text;
BEGIN
  SELECT * INTO v_ativo
  FROM public.osr_ativos
  WHERE id = p_ativo_id AND tenant_id = public.fn_tenant_atual()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Ativo não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_ativo.numero_serie IS NOT NULL THEN
    RAISE EXCEPTION 'Este ativo já possui nº de série (%).', v_ativo.numero_serie USING ERRCODE = 'P0001';
  END IF;
  IF v_ativo.status = 'Descartado' THEN
    RAISE EXCEPTION 'Ativo descartado não recebe nº de série.' USING ERRCODE = 'P0001';
  END IF;

  v_numero := public.fn_osr_gerar_numero_serie(v_ativo.origem_carcaca, p_tecnico_id, v_ativo.cliente_origem_id);

  UPDATE public.osr_ativos SET numero_serie = v_numero WHERE id = p_ativo_id;

  RETURN v_numero;
END;
$$;

-- 6.6 Abertura atômica da OSR (ordem + ativos novos + itens + nº de série
--     + encaminhamento da requisição). SECURITY INVOKER: a RLS se aplica.
--     p_ordem: {cliente_id, tecnico_id, prioridade, observacoes, requisicao_id}
--     p_itens: [{ativo_id | (produto_id, descricao, origem_carcaca,
--               numero_serie_original, patrimonio), defeito_id,
--               defeito_relatado, gerar_numero_serie}]
--     O texto 'Encaminhado p/ Recondicionamento' deve ser igual a
--     STATUS_REQ_ENCAMINHADO_OSR em src/entities/requisicao/model/constants.ts
CREATE OR REPLACE FUNCTION public.fn_osr_abrir_ordem(p_ordem jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem     public.osr_ordens%ROWTYPE;
  v_item      jsonb;
  v_ativo_id  uuid;
BEGIN
  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'Inclua ao menos um item na OSR.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.osr_ordens (cliente_id, tecnico_id, prioridade, origem, requisicao_id, observacoes)
  VALUES (
    nullif(p_ordem ->> 'cliente_id', '')::uuid,
    nullif(p_ordem ->> 'tecnico_id', '')::uuid,
    coalesce(nullif(p_ordem ->> 'prioridade', ''), 'Normal'),
    CASE WHEN nullif(p_ordem ->> 'requisicao_id', '') IS NULL THEN 'Manual' ELSE 'Requisição' END,
    nullif(p_ordem ->> 'requisicao_id', '')::uuid,
    nullif(btrim(p_ordem ->> 'observacoes'), '')
  )
  RETURNING * INTO v_ordem;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_itens) LOOP
    v_ativo_id := nullif(v_item ->> 'ativo_id', '')::uuid;

    IF v_ativo_id IS NULL THEN
      INSERT INTO public.osr_ativos (produto_id, descricao, cliente_origem_id, origem_carcaca, numero_serie_original, patrimonio)
      VALUES (
        nullif(v_item ->> 'produto_id', '')::uuid,
        nullif(btrim(v_item ->> 'descricao'), ''),
        v_ordem.cliente_id,
        upper(coalesce(v_item ->> 'origem_carcaca', '')),
        nullif(btrim(v_item ->> 'numero_serie_original'), ''),
        nullif(btrim(v_item ->> 'patrimonio'), '')
      )
      RETURNING id INTO v_ativo_id;
    ELSE
      -- Reincidência: ativo que já foi recondicionado volta para a bancada
      UPDATE public.osr_ativos SET status = 'Em Recondicionamento'
      WHERE id = v_ativo_id AND status = 'Disponível';
    END IF;

    INSERT INTO public.osr_itens (ordem_id, ativo_id, defeito_id, defeito_relatado)
    VALUES (
      v_ordem.id,
      v_ativo_id,
      nullif(v_item ->> 'defeito_id', '')::uuid,
      nullif(btrim(v_item ->> 'defeito_relatado'), '')
    );

    IF coalesce((v_item ->> 'gerar_numero_serie')::boolean, false) THEN
      IF v_ordem.tecnico_id IS NULL THEN
        RAISE EXCEPTION 'Selecione o técnico para gerar o nº de série.' USING ERRCODE = '22023';
      END IF;
      IF (SELECT a.numero_serie FROM public.osr_ativos a WHERE a.id = v_ativo_id) IS NULL THEN
        PERFORM public.fn_osr_atribuir_numero_serie(v_ativo_id, v_ordem.tecnico_id);
      END IF;
    END IF;
  END LOOP;

  IF v_ordem.requisicao_id IS NOT NULL THEN
    UPDATE public.log_requisicoes
    SET status                  = 'Encaminhado p/ Recondicionamento',
        data_atendimento        = now(),
        observacoes_atendimento = 'OSR-' || lpad(v_ordem.numero_osr::text, 6, '0')
    WHERE id = v_ordem.requisicao_id AND status = 'Pendente';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Esta requisição não está mais pendente (já foi tratada por outra pessoa).' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN jsonb_build_object('id', v_ordem.id, 'numero_osr', v_ordem.numero_osr);
END;
$$;

REVOKE ALL ON FUNCTION public.fn_osr_gerar_numero_serie(text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_atribuir_numero_serie(uuid, uuid)     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)              FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_itens_validar()                         FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_gerar_numero_serie(text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_atribuir_numero_serie(uuid, uuid)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)              TO authenticated;

-- ---------------------------------------------------------------------
-- 7. View de reincidência
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_reincidencia
WITH (security_invoker = true)
AS
SELECT
  i.tenant_id,
  i.ativo_id,
  count(DISTINCT i.ordem_id)                                                          AS total_osr,
  count(DISTINCT i.ordem_id) FILTER (WHERE o.data_abertura >= now() - interval '90 days') AS osr_ultimos_90d,
  max(i.data_conclusao)                                                               AS ultima_conclusao,
  count(DISTINCT i.defeito_id)                                                        AS defeitos_distintos
FROM public.osr_itens i
JOIN public.osr_ordens o ON o.id = i.ordem_id
WHERE o.status <> 'Cancelada'
GROUP BY i.tenant_id, i.ativo_id;

-- ---------------------------------------------------------------------
-- 8. RLS multi-tenant nas tabelas OSR
-- ---------------------------------------------------------------------
DO $$
DECLARE
  t text;
  v_delete_using text;
BEGIN
  FOREACH t IN ARRAY ARRAY['osr_defeitos', 'osr_ativos', 'osr_ordens', 'osr_itens'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);

    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())',
      t || '_select_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_insert_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_update_tenant', t);

    -- Exclusão de ordens e do catálogo de defeitos: só administrador
    IF t IN ('osr_ordens', 'osr_defeitos') THEN
      v_delete_using := 'tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual()';
    ELSE
      v_delete_using := 'tenant_id = public.fn_tenant_atual()';
    END IF;
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)',
      t || '_delete_tenant', t, v_delete_using);

    EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;
END
$$;

-- Contadores: leitura do próprio tenant; escrita só pela função geradora
ALTER TABLE public.osr_serie_contadores ENABLE ROW LEVEL SECURITY;
CREATE POLICY osr_serie_contadores_select_tenant ON public.osr_serie_contadores
  FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual());
REVOKE ALL ON public.osr_serie_contadores FROM anon, authenticated;
GRANT SELECT ON public.osr_serie_contadores TO authenticated;

REVOKE ALL ON public.vw_osr_reincidencia FROM anon;
GRANT SELECT ON public.vw_osr_reincidencia TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência — APAGA os dados de OSR):
--   BEGIN;
--   DROP VIEW     IF EXISTS public.vw_osr_reincidencia;
--   DROP FUNCTION IF EXISTS public.fn_osr_abrir_ordem(jsonb, jsonb);
--   DROP FUNCTION IF EXISTS public.fn_osr_atribuir_numero_serie(uuid, uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_gerar_numero_serie(text, uuid, uuid);
--   DROP TABLE    IF EXISTS public.osr_itens;
--   DROP TABLE    IF EXISTS public.osr_ordens;
--   DROP TABLE    IF EXISTS public.osr_ativos;
--   DROP TABLE    IF EXISTS public.osr_defeitos;
--   DROP TABLE    IF EXISTS public.osr_serie_contadores;
--   DROP FUNCTION IF EXISTS public.fn_osr_itens_validar();
--   DROP FUNCTION IF EXISTS public.fn_osr_set_atualizado_em();
--   DROP POLICY IF EXISTS rh_colaboradores_select_autenticados ON public.rh_colaboradores;
--   DROP POLICY IF EXISTS rh_colaboradores_insert_autenticados ON public.rh_colaboradores;
--   DROP POLICY IF EXISTS rh_colaboradores_update_autenticados ON public.rh_colaboradores;
--   DROP POLICY IF EXISTS rh_colaboradores_delete_autenticados ON public.rh_colaboradores;
--   ALTER TABLE public.rh_colaboradores DISABLE ROW LEVEL SECURITY;
--   DROP INDEX IF EXISTS public.rh_colaboradores_sigla_tecnico_uk;
--   ALTER TABLE public.rh_colaboradores DROP CONSTRAINT IF EXISTS rh_colaboradores_sigla_tecnico_chk;
--   ALTER TABLE public.rh_colaboradores DROP COLUMN IF EXISTS sigla_tecnico,
--                                       DROP COLUMN IF EXISTS valor_hora_oportunidade;
--   ALTER TABLE public.log_clientes DROP COLUMN IF EXISTS codigo_sequencial;  -- remove a sequência (OWNED BY)
--   ALTER TABLE public.empresas_saas DROP COLUMN IF EXISTS iniciais_serie;
--   COMMIT;
-- =====================================================================
