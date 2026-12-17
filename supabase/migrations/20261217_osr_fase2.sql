-- =====================================================================
-- Migration: 20261217_osr_fase2
-- Objetivo : Fase 2 do submódulo de Recondicionamento (OSR).
--            Incremental sobre 20261216_osr_fase1.sql e
--            20261216_osr_fase1_complemento.sql (já aplicadas).
--
--   1. osr_ordens: cancelamento (motivo/data/autor + CHECK) e
--      observacoes_tecnicas; osr_itens.observacoes_tecnicas
--   2. osr_ativos.propriedade_carcaca ('EMPRESA' | 'CLIENTE')
--   3. osr_apontamentos_tempo (cronômetro persistido) + RLS
--   4. osr_anexos (fotos/arquivos) + RLS
--   5. Funções:
--        fn_osr_inserir_itens        (núcleo reutilizável de inserção)
--        fn_osr_abrir_ordem          (mesmo contrato; usa o núcleo)
--        fn_osr_adicionar_itens      (edição: novos itens em OSR aberta)
--        fn_osr_remover_item         (edição: remove item pendente)
--        fn_osr_cancelar_ordem       (cancelamento atômico)
--        fn_osr_cronometro_iniciar / fn_osr_cronometro_pausar
--        fn_osr_registrar_impressao_etiqueta
--   6. Trigger fn_osr_bloquear_edicao_finalizada
--   7. vw_osr_ordens_busca (grade paginada de concluídas/canceladas)
--   8. Storage: bucket privado osr-anexos + políticas por tenant
--
-- Todas as funções são SECURITY INVOKER: a RLS multi-tenant se aplica.
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase2_check.sql
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 0. Guarda: fase 1 + complemento aplicados
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regprocedure('public.fn_osr_finalizar_item(uuid,text,integer,text,text,boolean,text)') IS NULL
     OR to_regprocedure('public.fn_tenant_atual()') IS NULL THEN
    RAISE EXCEPTION 'Pré-requisito ausente: aplique antes 20261216_osr_fase1.sql e 20261216_osr_fase1_complemento.sql.';
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. Cancelamento e observações técnicas
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ordens
  ADD COLUMN IF NOT EXISTS motivo_cancelamento  text,
  ADD COLUMN IF NOT EXISTS cancelado_em         timestamptz,
  ADD COLUMN IF NOT EXISTS cancelado_por        text,
  ADD COLUMN IF NOT EXISTS observacoes_tecnicas text;

ALTER TABLE public.osr_itens
  ADD COLUMN IF NOT EXISTS observacoes_tecnicas text;

-- OSR canceladas antes desta migration (sem motivo) não podem violar o CHECK
UPDATE public.osr_ordens
SET motivo_cancelamento = 'Cancelada antes da Fase 2 (motivo não registrado).',
    cancelado_em        = coalesce(cancelado_em, atualizado_em)
WHERE status = 'Cancelada'
  AND length(btrim(coalesce(motivo_cancelamento, ''))) < 5;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'osr_ordens_cancelamento_chk'
                   AND conrelid = 'public.osr_ordens'::regclass) THEN
    ALTER TABLE public.osr_ordens
      ADD CONSTRAINT osr_ordens_cancelamento_chk
      CHECK (status <> 'Cancelada' OR length(btrim(coalesce(motivo_cancelamento, ''))) >= 5);
  END IF;
END
$$;

COMMENT ON COLUMN public.osr_ordens.motivo_cancelamento IS 'Obrigatório (mín. 5 caracteres) quando status = Cancelada.';
COMMENT ON COLUMN public.osr_ordens.observacoes_tecnicas IS 'Observações técnicas gerais da OSR (editáveis mesmo após a conclusão).';
COMMENT ON COLUMN public.osr_itens.observacoes_tecnicas IS 'Observações técnicas do item (editáveis mesmo após a conclusão).';

-- ---------------------------------------------------------------------
-- 2. Propriedade da carcaça (independente de cliente_origem_id)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ativos
  ADD COLUMN IF NOT EXISTS propriedade_carcaca text NOT NULL DEFAULT 'EMPRESA';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'osr_ativos_propriedade_carcaca_chk'
                   AND conrelid = 'public.osr_ativos'::regclass) THEN
    ALTER TABLE public.osr_ativos
      ADD CONSTRAINT osr_ativos_propriedade_carcaca_chk
      CHECK (propriedade_carcaca IN ('EMPRESA', 'CLIENTE'));
  END IF;
END
$$;

COMMENT ON COLUMN public.osr_ativos.propriedade_carcaca IS
  'EMPRESA = patrimônio da empresa (mesmo recolhida de um cliente); CLIENTE = pertence ao cliente. Base da transformação de estoque (Fase 3).';

-- ---------------------------------------------------------------------
-- 3. Apontamentos de tempo (cronômetro persistido)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_apontamentos_tempo (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id          uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  item_id           uuid NOT NULL REFERENCES public.osr_itens(id) ON DELETE CASCADE,
  tecnico_id        uuid NOT NULL REFERENCES public.rh_colaboradores(id),
  iniciado_em       timestamptz NOT NULL DEFAULT now(),
  pausado_em        timestamptz,
  duracao_segundos  integer,
  observacao_tempo  text,
  criado_em         timestamptz NOT NULL DEFAULT now(),
  atualizado_em     timestamptz NOT NULL DEFAULT now(),
  criado_por        text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_apontamentos_periodo_chk CHECK (pausado_em IS NULL OR pausado_em >= iniciado_em),
  CONSTRAINT osr_apontamentos_duracao_chk CHECK (
    (pausado_em IS NULL AND duracao_segundos IS NULL)
    OR (pausado_em IS NOT NULL AND duracao_segundos >= 0)
  )
);

CREATE INDEX IF NOT EXISTS osr_apontamentos_ordem_idx   ON public.osr_apontamentos_tempo (ordem_id);
CREATE INDEX IF NOT EXISTS osr_apontamentos_item_idx    ON public.osr_apontamentos_tempo (item_id);
CREATE INDEX IF NOT EXISTS osr_apontamentos_tecnico_idx ON public.osr_apontamentos_tempo (tecnico_id);
-- Um único cronômetro rodando por item
CREATE UNIQUE INDEX IF NOT EXISTS osr_apontamentos_item_aberto_uk
  ON public.osr_apontamentos_tempo (item_id) WHERE pausado_em IS NULL;

-- ---------------------------------------------------------------------
-- 4. Anexos (Storage: bucket osr-anexos)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_anexos (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id       uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  item_id        uuid REFERENCES public.osr_itens(id) ON DELETE SET NULL,
  storage_path   text NOT NULL,
  nome_arquivo   text NOT NULL,
  mime_type      text,
  tamanho_bytes  integer,
  legenda        text,
  criado_em      timestamptz NOT NULL DEFAULT now(),
  criado_por     text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT osr_anexos_storage_path_uk UNIQUE (storage_path),
  -- O caminho sempre começa pela pasta do próprio tenant
  CONSTRAINT osr_anexos_storage_path_chk CHECK (split_part(storage_path, '/', 1) = tenant_id::text),
  CONSTRAINT osr_anexos_tamanho_chk CHECK (tamanho_bytes IS NULL OR tamanho_bytes >= 0)
);

CREATE INDEX IF NOT EXISTS osr_anexos_ordem_idx ON public.osr_anexos (ordem_id);
CREATE INDEX IF NOT EXISTS osr_anexos_item_idx  ON public.osr_anexos (item_id);

-- ---------------------------------------------------------------------
-- 3 + 4. Triggers e RLS das tabelas novas
-- ---------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_osr_apontamentos_atualizado_em ON public.osr_apontamentos_tempo;
CREATE TRIGGER trg_osr_apontamentos_atualizado_em BEFORE UPDATE ON public.osr_apontamentos_tempo
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_set_atualizado_em();

DROP TRIGGER IF EXISTS trg_auditoria_osr_apontamentos ON public.osr_apontamentos_tempo;
CREATE TRIGGER trg_auditoria_osr_apontamentos AFTER INSERT OR UPDATE OR DELETE ON public.osr_apontamentos_tempo
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

DROP TRIGGER IF EXISTS trg_auditoria_osr_anexos ON public.osr_anexos;
CREATE TRIGGER trg_auditoria_osr_anexos AFTER INSERT OR UPDATE OR DELETE ON public.osr_anexos
  FOR EACH ROW EXECUTE FUNCTION public.registrar_auditoria();

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['osr_apontamentos_tempo', 'osr_anexos'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);

    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_update_tenant', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_delete_tenant', t);

    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = public.fn_tenant_atual())',
      t || '_select_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_insert_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual())',
      t || '_update_tenant', t);
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (tenant_id = public.fn_tenant_atual())',
      t || '_delete_tenant', t);

    EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
  END LOOP;
END
$$;

-- ---------------------------------------------------------------------
-- 5.1 Núcleo de inserção de itens (antes embutido em fn_osr_abrir_ordem)
--     Valida que a OSR está Pendente ou Em Andamento.
--     Item: {ativo_id} (reincidência) ou {produto_id, descricao, tipo_item,
--     cliente_origem_id, origem_carcaca, propriedade_carcaca,
--     numero_serie_original, patrimonio, primeiro_recondicionamento}
--     + {defeito_id, defeito_relatado, gerar_numero_serie}.
--     cliente_origem_id: chave presente = valor explícito (NULL = interno/
--     TC 0000); chave ausente = herda o cliente da ordem.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_inserir_itens(p_ordem_id uuid, p_itens jsonb)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem        public.osr_ordens%ROWTYPE;
  v_item         jsonb;
  v_ativo_id     uuid;
  v_cliente_id   uuid;
  v_primeiro     text;
  v_propriedade  text;
  v_total        integer := 0;
BEGIN
  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'Inclua ao menos um item na OSR.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'A OSR está % e não aceita novos itens.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_itens) LOOP
    v_ativo_id := nullif(v_item ->> 'ativo_id', '')::uuid;

    IF v_ativo_id IS NULL THEN
      IF v_item ? 'cliente_origem_id' THEN
        v_cliente_id := nullif(v_item ->> 'cliente_origem_id', '')::uuid;
      ELSE
        v_cliente_id := v_ordem.cliente_id;
      END IF;

      v_propriedade := coalesce(upper(nullif(btrim(v_item ->> 'propriedade_carcaca'), '')), 'EMPRESA');

      INSERT INTO public.osr_ativos (
        produto_id, descricao, tipo_item, cliente_origem_id, origem_carcaca,
        propriedade_carcaca, numero_serie_original, patrimonio
      )
      VALUES (
        nullif(v_item ->> 'produto_id', '')::uuid,
        nullif(btrim(v_item ->> 'descricao'), ''),
        coalesce(nullif(v_item ->> 'tipo_item', ''), 'Suprimento'),
        v_cliente_id,
        upper(coalesce(v_item ->> 'origem_carcaca', '')),
        v_propriedade,
        nullif(btrim(v_item ->> 'numero_serie_original'), ''),
        nullif(btrim(v_item ->> 'patrimonio'), '')
      )
      RETURNING id INTO v_ativo_id;

      v_primeiro := upper(nullif(btrim(v_item ->> 'primeiro_recondicionamento'), ''));
      IF v_primeiro = 'NAO' THEN
        v_primeiro := 'NÃO';
      END IF;
    ELSE
      -- Ativo já cadastrado: reincidência → nunca é o primeiro recondicionamento
      v_primeiro := 'NÃO';
      UPDATE public.osr_ativos SET status = 'Em Recondicionamento'
      WHERE id = v_ativo_id AND status = 'Disponível';
    END IF;

    INSERT INTO public.osr_itens (ordem_id, ativo_id, defeito_id, defeito_relatado, primeiro_recondicionamento)
    VALUES (
      v_ordem.id,
      v_ativo_id,
      nullif(v_item ->> 'defeito_id', '')::uuid,
      nullif(btrim(v_item ->> 'defeito_relatado'), ''),
      v_primeiro
    );

    IF coalesce((v_item ->> 'gerar_numero_serie')::boolean, false) THEN
      IF v_ordem.tecnico_id IS NULL THEN
        RAISE EXCEPTION 'Selecione o técnico para gerar o nº de série.' USING ERRCODE = '22023';
      END IF;
      IF (SELECT a.numero_serie FROM public.osr_ativos a WHERE a.id = v_ativo_id) IS NULL THEN
        PERFORM public.fn_osr_atribuir_numero_serie(v_ativo_id, v_ordem.tecnico_id);
      END IF;
    END IF;

    v_total := v_total + 1;
  END LOOP;

  RETURN v_total;
END;
$$;

-- ---------------------------------------------------------------------
-- 5.2 Abertura atômica (mesmo contrato da fase 1; itens via núcleo)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_abrir_ordem(p_ordem jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem  public.osr_ordens%ROWTYPE;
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

  PERFORM public.fn_osr_inserir_itens(v_ordem.id, p_itens);

  IF v_ordem.requisicao_id IS NOT NULL THEN
    UPDATE public.log_requisicoes
    SET status                  = 'Encaminhado p/ Recondicionamento',
        data_atendimento        = now(),
        observacoes_atendimento = concat_ws(E'\n',
                                    nullif(btrim(observacoes_atendimento), ''),
                                    'OSR-' || lpad(v_ordem.numero_osr::text, 6, '0'))
    WHERE id = v_ordem.requisicao_id AND status = 'Pendente';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Esta requisição não está mais pendente (já foi tratada por outra pessoa).' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN jsonb_build_object('id', v_ordem.id, 'numero_osr', v_ordem.numero_osr);
END;
$$;

-- ---------------------------------------------------------------------
-- 5.3 Edição: adicionar itens a uma OSR Pendente / Em Andamento
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_adicionar_itens(p_ordem_id uuid, p_itens jsonb)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  -- Trava a ordem para evitar corrida com conclusão/cancelamento
  PERFORM 1 FROM public.osr_ordens WHERE id = p_ordem_id FOR UPDATE;
  RETURN public.fn_osr_inserir_itens(p_ordem_id, p_itens);
END;
$$;

-- ---------------------------------------------------------------------
-- 5.4 Edição: remover item ainda Pendente (sem apontamento de tempo).
--     O ativo é mantido (rastreio do nº de série) e volta a 'Disponível'.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_remover_item(p_item_id uuid)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item   public.osr_itens%ROWTYPE;
  v_ordem  public.osr_ordens%ROWTYPE;
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = v_item.ordem_id FOR UPDATE;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'A OSR está % e não pode ser editada.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;
  IF v_item.status <> 'Pendente' THEN
    RAISE EXCEPTION 'Somente itens pendentes podem ser removidos.' USING ERRCODE = 'P0001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.osr_apontamentos_tempo a WHERE a.item_id = p_item_id) THEN
    RAISE EXCEPTION 'Este item já tem tempo apontado e não pode ser removido.' USING ERRCODE = 'P0001';
  END IF;
  IF (SELECT count(*) FROM public.osr_itens i WHERE i.ordem_id = v_item.ordem_id) <= 1 THEN
    RAISE EXCEPTION 'A OSR precisa de ao menos um item. Para desistir de toda a OSR, use "Cancelar OSR".'
      USING ERRCODE = 'P0001';
  END IF;

  DELETE FROM public.osr_itens WHERE id = p_item_id;

  UPDATE public.osr_ativos SET status = 'Disponível'
  WHERE id = v_item.ativo_id AND status = 'Em Recondicionamento';
END;
$$;

-- ---------------------------------------------------------------------
-- 5.5 Cancelamento atômico
--     * encerra cronômetros abertos
--     * grava status/motivo/data/autor
--     * ativos dos itens não finalizados: 'Em Recondicionamento' → 'Disponível'
--     * requisição de origem volta para 'Pendente' (se nenhuma outra OSR
--       ativa a atende), com registro nas observações
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_cancelar_ordem(p_ordem_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem      public.osr_ordens%ROWTYPE;
  v_motivo     text := nullif(btrim(p_motivo), '');
  v_agora      timestamptz := now();
  v_numero     text;
  v_ativos     integer := 0;
  v_req_volta  boolean := false;
BEGIN
  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = p_ordem_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'Somente OSR pendente ou em andamento pode ser cancelada (atual: %).', v_ordem.status
      USING ERRCODE = 'P0001';
  END IF;
  IF v_motivo IS NULL OR length(v_motivo) < 5 THEN
    RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo de 5 caracteres).' USING ERRCODE = '22023';
  END IF;

  v_numero := 'OSR-' || lpad(v_ordem.numero_osr::text, 6, '0');

  UPDATE public.osr_apontamentos_tempo
  SET pausado_em       = v_agora,
      duracao_segundos = greatest(0, floor(extract(epoch FROM v_agora - iniciado_em)))::integer,
      observacao_tempo = concat_ws(' · ', nullif(btrim(observacao_tempo), ''), 'Encerrado pelo cancelamento da OSR')
  WHERE ordem_id = p_ordem_id AND pausado_em IS NULL;

  UPDATE public.osr_ativos a
  SET status = 'Disponível'
  FROM public.osr_itens i
  WHERE i.ordem_id = p_ordem_id
    AND i.ativo_id = a.id
    AND i.status IN ('Pendente', 'Em Andamento')
    AND a.status = 'Em Recondicionamento';
  GET DIAGNOSTICS v_ativos = ROW_COUNT;

  UPDATE public.osr_ordens
  SET status              = 'Cancelada',
      motivo_cancelamento = v_motivo,
      cancelado_em        = v_agora,
      cancelado_por       = auth.jwt() ->> 'email'
  WHERE id = p_ordem_id;

  IF v_ordem.requisicao_id IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.osr_ordens o
       WHERE o.requisicao_id = v_ordem.requisicao_id
         AND o.id <> p_ordem_id
         AND o.status <> 'Cancelada'
     ) THEN
    UPDATE public.log_requisicoes
    SET status                  = 'Pendente',
        data_atendimento        = NULL,
        observacoes_atendimento = concat_ws(E'\n',
                                    nullif(btrim(observacoes_atendimento), ''),
                                    '[' || to_char(v_agora AT TIME ZONE 'America/Belem', 'DD/MM/YYYY') || '] '
                                      || v_numero || ' cancelada: ' || v_motivo)
    WHERE id = v_ordem.requisicao_id
      AND status = 'Encaminhado p/ Recondicionamento';
    v_req_volta := FOUND;
  END IF;

  RETURN jsonb_build_object(
    'numero_osr', v_ordem.numero_osr,
    'ativos_liberados', v_ativos,
    'requisicao_reaberta', v_req_volta
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 5.6 Cronômetro (relógio do servidor: consistente entre PC e celular)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_cronometro_iniciar(p_item_id uuid)
RETURNS public.osr_apontamentos_tempo
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item     public.osr_itens%ROWTYPE;
  v_ordem    public.osr_ordens%ROWTYPE;
  v_tecnico  uuid;
  v_apont    public.osr_apontamentos_tempo%ROWTYPE;
  v_agora    timestamptz := now();
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = v_item.ordem_id FOR UPDATE;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'A OSR está %: não é possível apontar tempo.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;
  IF v_item.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'O item já foi finalizado.' USING ERRCODE = 'P0001';
  END IF;

  -- Já rodando: idempotente (ex.: clique simultâneo no PC e no celular)
  SELECT * INTO v_apont FROM public.osr_apontamentos_tempo
  WHERE item_id = p_item_id AND pausado_em IS NULL;
  IF FOUND THEN
    RETURN v_apont;
  END IF;

  -- Técnico: colaborador vinculado ao usuário logado; senão, o técnico da OSR
  SELECT p.colaborador_id INTO v_tecnico
  FROM public.permissoes p
  WHERE p.colaborador_id IS NOT NULL
    AND (lower(p.email_auth) = lower(auth.jwt() ->> 'email') OR lower(p.email) = lower(auth.jwt() ->> 'email'))
  LIMIT 1;
  v_tecnico := coalesce(v_tecnico, v_ordem.tecnico_id);
  IF v_tecnico IS NULL THEN
    RAISE EXCEPTION 'Defina o técnico da OSR antes de iniciar o cronômetro.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.osr_apontamentos_tempo (ordem_id, item_id, tecnico_id, iniciado_em)
  VALUES (v_ordem.id, p_item_id, v_tecnico, v_agora)
  RETURNING * INTO v_apont;

  IF v_item.status = 'Pendente' THEN
    UPDATE public.osr_itens SET status = 'Em Andamento', data_inicio = coalesce(data_inicio, v_agora)
    WHERE id = p_item_id;
  END IF;
  IF v_ordem.status = 'Pendente' THEN
    UPDATE public.osr_ordens SET status = 'Em Andamento', data_inicio = coalesce(data_inicio, v_agora)
    WHERE id = v_ordem.id;
  END IF;

  RETURN v_apont;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_osr_cronometro_pausar(p_apontamento_id uuid, p_observacao text DEFAULT NULL)
RETURNS public.osr_apontamentos_tempo
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_apont  public.osr_apontamentos_tempo%ROWTYPE;
  v_agora  timestamptz := now();
BEGIN
  UPDATE public.osr_apontamentos_tempo
  SET pausado_em       = v_agora,
      duracao_segundos = greatest(0, floor(extract(epoch FROM v_agora - iniciado_em)))::integer,
      observacao_tempo = nullif(btrim(p_observacao), '')
  WHERE id = p_apontamento_id AND pausado_em IS NULL
  RETURNING * INTO v_apont;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cronômetro não encontrado ou já pausado.' USING ERRCODE = 'P0001';
  END IF;
  RETURN v_apont;
END;
$$;

-- ---------------------------------------------------------------------
-- 5.7 Etiqueta térmica: contador atômico de impressões
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_registrar_impressao_etiqueta(p_ativo_id uuid)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_total integer;
BEGIN
  UPDATE public.osr_ativos
  SET etiqueta_impressoes  = etiqueta_impressoes + 1,
      etiqueta_impressa_em = now()
  WHERE id = p_ativo_id AND numero_serie IS NOT NULL
  RETURNING etiqueta_impressoes INTO v_total;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Ativo não encontrado ou sem nº de série.' USING ERRCODE = '22023';
  END IF;
  RETURN v_total;
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Bloqueio de edição de OSR finalizada (Concluída / Cancelada)
--    Ordem: só faturamento, PDF e observações técnicas podem mudar.
--    Itens: só observações técnicas; sem inclusão/exclusão.
--    Exclusão da ordem (admin) segue permitida, inclusive em cascata.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_bloquear_edicao_finalizada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_status         text;
  v_livres_ordem   text[] := ARRAY['status_faturamento', 'faturamento_id', 'orcamento_id', 'valor_orcado',
                                   'valor_faturado', 'pdf_url', 'pdf_gerado_em', 'pdf_versao',
                                   'observacoes_tecnicas', 'atualizado_em'];
  v_livres_item    text[] := ARRAY['observacoes_tecnicas', 'atualizado_em'];
BEGIN
  IF TG_TABLE_NAME = 'osr_ordens' THEN
    IF OLD.status IN ('Concluída', 'Cancelada')
       AND (to_jsonb(NEW) - v_livres_ordem) IS DISTINCT FROM (to_jsonb(OLD) - v_livres_ordem) THEN
      RAISE EXCEPTION 'A OSR está % e não pode mais ser editada.', lower(OLD.status) USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  -- osr_itens
  SELECT o.status INTO v_status
  FROM public.osr_ordens o
  WHERE o.id = CASE WHEN TG_OP = 'DELETE' THEN OLD.ordem_id ELSE NEW.ordem_id END;

  -- Ordem inexistente (exclusão em cascata) ou ainda aberta: segue
  IF v_status IS NULL OR v_status NOT IN ('Concluída', 'Cancelada') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF TG_OP = 'UPDATE'
     AND (to_jsonb(NEW) - v_livres_item) IS NOT DISTINCT FROM (to_jsonb(OLD) - v_livres_item) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'A OSR está % e seus itens não podem mais ser alterados.', lower(v_status) USING ERRCODE = 'P0001';
END;
$$;

DROP TRIGGER IF EXISTS trg_osr_ordens_bloqueia_finalizada ON public.osr_ordens;
CREATE TRIGGER trg_osr_ordens_bloqueia_finalizada
  BEFORE UPDATE ON public.osr_ordens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_bloquear_edicao_finalizada();

DROP TRIGGER IF EXISTS trg_osr_itens_bloqueia_finalizada ON public.osr_itens;
CREATE TRIGGER trg_osr_itens_bloqueia_finalizada
  BEFORE INSERT OR UPDATE OR DELETE ON public.osr_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_bloquear_edicao_finalizada();

-- ---------------------------------------------------------------------
-- 5.x Permissões das funções
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_inserir_itens(uuid, jsonb)                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)                  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_adicionar_itens(uuid, jsonb)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_remover_item(uuid)                         FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_cancelar_ordem(uuid, text)                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_cronometro_iniciar(uuid)                   FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_cronometro_pausar(uuid, text)              FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_registrar_impressao_etiqueta(uuid)         FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_bloquear_edicao_finalizada()               FROM PUBLIC, anon;
-- SECURITY INVOKER chamada por outra função: o authenticated precisa de EXECUTE
GRANT EXECUTE ON FUNCTION public.fn_osr_inserir_itens(uuid, jsonb)              TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)               TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_adicionar_itens(uuid, jsonb)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_remover_item(uuid)                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_cancelar_ordem(uuid, text)              TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_cronometro_iniciar(uuid)                TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_cronometro_pausar(uuid, text)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_registrar_impressao_etiqueta(uuid)      TO authenticated;

-- ---------------------------------------------------------------------
-- 7. View de busca (grade paginada de OSR concluídas / canceladas)
--    texto_busca: nº da OSR, cliente, técnico e nº de série dos itens,
--    em minúsculas, para um único ilike no servidor.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_ordens_busca
WITH (security_invoker = true)
AS
SELECT
  o.id,
  o.tenant_id,
  o.numero_osr,
  o.status,
  o.prioridade,
  o.origem,
  o.cliente_id,
  o.tecnico_id,
  o.data_abertura,
  o.data_inicio,
  o.data_conclusao,
  o.cancelado_em,
  o.motivo_cancelamento,
  coalesce(o.data_conclusao, o.cancelado_em, o.data_abertura) AS data_finalizacao,
  c.codigo_sequencial                                          AS cliente_codigo,
  coalesce(c.nome_fantasia, c.razao_social)                    AS cliente_nome,
  t.nome                                                       AS tecnico_nome,
  t.sigla_tecnico                                              AS tecnico_sigla,
  itens.total_itens,
  lower(concat_ws(' ',
    'osr-' || lpad(o.numero_osr::text, 6, '0'),
    o.numero_osr::text,
    c.nome_fantasia,
    c.razao_social,
    t.nome,
    t.sigla_tecnico,
    itens.series
  ))                                                           AS texto_busca
FROM public.osr_ordens o
LEFT JOIN public.log_clientes c     ON c.id = o.cliente_id
LEFT JOIN public.rh_colaboradores t ON t.id = o.tecnico_id
LEFT JOIN LATERAL (
  SELECT count(*)::integer AS total_itens,
         string_agg(concat_ws(' ', a.numero_serie, a.numero_serie_original), ' ') AS series
  FROM public.osr_itens i
  JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE i.ordem_id = o.id
) itens ON true;

REVOKE ALL ON public.vw_osr_ordens_busca FROM anon;
GRANT SELECT ON public.vw_osr_ordens_busca TO authenticated;

-- Ordenação da grade por data de finalização
CREATE INDEX IF NOT EXISTS osr_ordens_tenant_status_conclusao_idx
  ON public.osr_ordens (tenant_id, status, data_conclusao DESC);

-- ---------------------------------------------------------------------
-- 8. Storage: bucket privado osr-anexos (pasta raiz = tenant_id)
--    Caminho: {tenant_id}/{ordem_id}/{uuid}.{ext}
-- ---------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'osr-anexos', 'osr-anexos', false, 10485760,
  ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
)
ON CONFLICT (id) DO UPDATE
SET public             = false,
    file_size_limit    = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS osr_anexos_storage_select ON storage.objects;
DROP POLICY IF EXISTS osr_anexos_storage_insert ON storage.objects;
DROP POLICY IF EXISTS osr_anexos_storage_delete ON storage.objects;

CREATE POLICY osr_anexos_storage_select ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);

CREATE POLICY osr_anexos_storage_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);

CREATE POLICY osr_anexos_storage_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'osr-anexos' AND (storage.foldername(name))[1] = public.fn_tenant_atual()::text);
-- Sem UPDATE (arquivos são imutáveis) e sem políticas para anon.

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência — APAGA apontamentos e anexos):
--   BEGIN;
--   DROP POLICY IF EXISTS osr_anexos_storage_select ON storage.objects;
--   DROP POLICY IF EXISTS osr_anexos_storage_insert ON storage.objects;
--   DROP POLICY IF EXISTS osr_anexos_storage_delete ON storage.objects;
--   -- (esvazie o bucket pelo painel antes de: DELETE FROM storage.buckets WHERE id = 'osr-anexos';)
--   DROP VIEW     IF EXISTS public.vw_osr_ordens_busca;
--   DROP TRIGGER  IF EXISTS trg_osr_ordens_bloqueia_finalizada ON public.osr_ordens;
--   DROP TRIGGER  IF EXISTS trg_osr_itens_bloqueia_finalizada  ON public.osr_itens;
--   DROP FUNCTION IF EXISTS public.fn_osr_bloquear_edicao_finalizada();
--   DROP FUNCTION IF EXISTS public.fn_osr_registrar_impressao_etiqueta(uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_cronometro_pausar(uuid, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_cronometro_iniciar(uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_cancelar_ordem(uuid, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_remover_item(uuid);
--   DROP FUNCTION IF EXISTS public.fn_osr_adicionar_itens(uuid, jsonb);
--   -- reaplicar fn_osr_abrir_ordem de 20261216_osr_fase1_complemento.sql, depois:
--   DROP FUNCTION IF EXISTS public.fn_osr_inserir_itens(uuid, jsonb);
--   DROP TABLE    IF EXISTS public.osr_anexos;
--   DROP TABLE    IF EXISTS public.osr_apontamentos_tempo;
--   ALTER TABLE public.osr_ativos DROP CONSTRAINT IF EXISTS osr_ativos_propriedade_carcaca_chk,
--                                 DROP COLUMN IF EXISTS propriedade_carcaca;
--   ALTER TABLE public.osr_itens  DROP COLUMN IF EXISTS observacoes_tecnicas;
--   ALTER TABLE public.osr_ordens DROP CONSTRAINT IF EXISTS osr_ordens_cancelamento_chk,
--                                 DROP COLUMN IF EXISTS motivo_cancelamento,
--                                 DROP COLUMN IF EXISTS cancelado_em,
--                                 DROP COLUMN IF EXISTS cancelado_por,
--                                 DROP COLUMN IF EXISTS observacoes_tecnicas;
--   COMMIT;
-- =====================================================================
