-- =====================================================================
-- Migration: 20261218_osr_fase4_e2_ost_garantia
-- Objetivo : Fase 4 / Entrega 2 do Recondicionamento (OSR): OST,
--            garantia, contadores, triagem rápida e destino do produto.
--            Incremental sobre as Fases 1–3 e a Entrega 1 da Fase 4.
--   1. osr_anexos: categoria (LAUDO_DESCARTE | ANTES_DEPOIS | INTERNO) e
--      exibir_para_cliente (antecipados da Entrega 3); o laudo de um item
--      condenado na triagem não pode ser apagado nem recategorizado
--   2. osr_itens: recolhimento (OST, equipamento, contador de retorno),
--      reinstalação (OST, equipamento, contador de saída), prazo de
--      garantia (padrão de osr_parametros), destino do produto final e
--      condenado_triagem
--   3. osr_ordens: origem 'OST' (aberta a partir de uma OST)
--   4. Bloqueio de OSR finalizada: libera os campos de campo/garantia/
--      destino (a reinstalação acontece depois da conclusão) e o vínculo
--      com a OST
--   5. fn_osr_abrir_ordem: aceita ost_id (cliente da OST por padrão)
--   6. fn_osr_condenar_triagem: descarte na triagem, exige foto
--      LAUDO_DESCARTE do item, sem cobrar mão de obra
--   7. vw_osr_passagens_ativo: passagens do ativo com páginas rodadas e
--      classificação (retrabalho em garantia / prematura / desgaste normal)
--   8. vw_osr_vinculos_ost: OSRs ligadas a cada OST (abertura, recolhimento,
--      reinstalação)
--
-- Risco registrado (não alterado aqui): srv_ordens_servico e log_produtos
-- não têm RLS nem tenant_id (modelo de empresa única do ERP legado).
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e2_check.sql
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. osr_anexos: categoria e exibir_para_cliente
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_anexos
  ADD COLUMN IF NOT EXISTS categoria           text    NOT NULL DEFAULT 'INTERNO',
  ADD COLUMN IF NOT EXISTS exibir_para_cliente boolean NOT NULL DEFAULT false;

ALTER TABLE public.osr_anexos DROP CONSTRAINT IF EXISTS osr_anexos_categoria_chk;
ALTER TABLE public.osr_anexos
  ADD CONSTRAINT osr_anexos_categoria_chk CHECK (categoria IN ('LAUDO_DESCARTE', 'ANTES_DEPOIS', 'INTERNO'));

-- Só aparece para o cliente o que não é de uso interno
ALTER TABLE public.osr_anexos DROP CONSTRAINT IF EXISTS osr_anexos_exibir_cliente_chk;
ALTER TABLE public.osr_anexos
  ADD CONSTRAINT osr_anexos_exibir_cliente_chk CHECK (NOT exibir_para_cliente OR categoria <> 'INTERNO');

CREATE INDEX IF NOT EXISTS osr_anexos_item_categoria_idx ON public.osr_anexos (item_id, categoria);

COMMENT ON COLUMN public.osr_anexos.categoria IS
  'LAUDO_DESCARTE (prova do descarte/condenação do item), ANTES_DEPOIS (registro do serviço) ou INTERNO.';
COMMENT ON COLUMN public.osr_anexos.exibir_para_cliente IS
  'Entra no comprovante de entrega (Entrega 3). Nunca para anexos INTERNO.';

-- Integridade do anexo: item da mesma OSR; laudo sempre de um item;
-- laudo de item condenado na triagem é prova e não sai mais.
CREATE OR REPLACE FUNCTION public.fn_osr_anexos_validar()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_condenado boolean;
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    IF NEW.item_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.item_id IS DISTINCT FROM OLD.item_id) THEN
      IF NOT EXISTS (SELECT 1 FROM public.osr_itens i WHERE i.id = NEW.item_id AND i.ordem_id = NEW.ordem_id) THEN
        RAISE EXCEPTION 'O item do anexo não pertence a esta OSR.' USING ERRCODE = '22023';
      END IF;
    END IF;
    IF NEW.categoria = 'LAUDO_DESCARTE' AND NEW.item_id IS NULL
       AND (TG_OP = 'INSERT' OR NEW.categoria IS DISTINCT FROM OLD.categoria) THEN
      RAISE EXCEPTION 'O laudo de descarte precisa estar vinculado a um item da OSR.' USING ERRCODE = '22023';
    END IF;
  END IF;

  IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.categoria = 'LAUDO_DESCARTE' AND OLD.item_id IS NOT NULL
     AND (TG_OP = 'DELETE' OR NEW.categoria IS DISTINCT FROM OLD.categoria
          OR NEW.item_id IS DISTINCT FROM OLD.item_id OR NEW.storage_path IS DISTINCT FROM OLD.storage_path) THEN
    SELECT i.condenado_triagem INTO v_condenado FROM public.osr_itens i WHERE i.id = OLD.item_id;
    -- Item inexistente (exclusão em cascata da OSR): segue
    IF coalesce(v_condenado, false) THEN
      RAISE EXCEPTION 'Este laudo comprova a condenação do item na triagem e não pode ser removido ou alterado.'
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

-- ---------------------------------------------------------------------
-- 2. osr_itens: campo (OST/equipamento/contadores), garantia, destino,
--    condenado na triagem
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_itens
  ADD COLUMN IF NOT EXISTS ost_recolhimento_id          uuid REFERENCES public.srv_ordens_servico(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS equipamento_recolhimento_id  uuid REFERENCES public.srv_equipamentos(id)   ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS contador_retorno             bigint,
  ADD COLUMN IF NOT EXISTS ost_reinstalacao_id          uuid REFERENCES public.srv_ordens_servico(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS equipamento_reinstalacao_id  uuid REFERENCES public.srv_equipamentos(id)   ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS contador_saida               bigint,
  ADD COLUMN IF NOT EXISTS prazo_garantia_dias          integer,
  ADD COLUMN IF NOT EXISTS destino_produto_final        text,
  ADD COLUMN IF NOT EXISTS condenado_triagem            boolean NOT NULL DEFAULT false;

ALTER TABLE public.osr_itens DROP CONSTRAINT IF EXISTS osr_itens_contadores_chk;
ALTER TABLE public.osr_itens
  ADD CONSTRAINT osr_itens_contadores_chk CHECK (
    (contador_retorno IS NULL OR contador_retorno >= 0) AND (contador_saida IS NULL OR contador_saida >= 0));

ALTER TABLE public.osr_itens DROP CONSTRAINT IF EXISTS osr_itens_garantia_chk;
ALTER TABLE public.osr_itens
  ADD CONSTRAINT osr_itens_garantia_chk CHECK (prazo_garantia_dias IS NULL OR prazo_garantia_dias BETWEEN 0 AND 1825);

ALTER TABLE public.osr_itens DROP CONSTRAINT IF EXISTS osr_itens_destino_chk;
ALTER TABLE public.osr_itens
  ADD CONSTRAINT osr_itens_destino_chk CHECK (
    destino_produto_final IS NULL OR destino_produto_final IN ('LOCACAO_CAMPO', 'REVENDA_COMERCIAL'));

ALTER TABLE public.osr_itens DROP CONSTRAINT IF EXISTS osr_itens_condenado_chk;
ALTER TABLE public.osr_itens
  ADD CONSTRAINT osr_itens_condenado_chk CHECK (NOT condenado_triagem OR status = 'Descartado');

CREATE INDEX IF NOT EXISTS osr_itens_ost_recolhimento_idx ON public.osr_itens (ost_recolhimento_id);
CREATE INDEX IF NOT EXISTS osr_itens_ost_reinstalacao_idx ON public.osr_itens (ost_reinstalacao_id);
CREATE INDEX IF NOT EXISTS osr_itens_ativo_criado_idx     ON public.osr_itens (ativo_id, criado_em);

COMMENT ON COLUMN public.osr_itens.contador_retorno IS 'Contador de páginas do equipamento quando o ativo foi recolhido.';
COMMENT ON COLUMN public.osr_itens.contador_saida   IS 'Contador de páginas do equipamento quando o ativo foi reinstalado.';
COMMENT ON COLUMN public.osr_itens.prazo_garantia_dias IS 'Garantia da passagem (dias a partir da conclusão). Padrão: osr_parametros.garantia_padrao_dias.';
COMMENT ON COLUMN public.osr_itens.destino_produto_final IS 'LOCACAO_CAMPO ou REVENDA_COMERCIAL. Só para carcaça da EMPRESA e item Concluído.';
COMMENT ON COLUMN public.osr_itens.condenado_triagem IS 'Descartado na triagem (fn_osr_condenar_triagem), sem cobrança de mão de obra.';

-- Padrões e regras dos campos novos
CREATE OR REPLACE FUNCTION public.fn_osr_itens_campo_validar()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_propriedade text;
  v_ost_ordem   uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- Garantia padrão da empresa
    IF NEW.prazo_garantia_dias IS NULL THEN
      SELECT p.garantia_padrao_dias INTO NEW.prazo_garantia_dias
      FROM public.osr_parametros p WHERE p.tenant_id = NEW.tenant_id;
    END IF;
    -- OSR aberta a partir de uma OST: o item foi recolhido nessa OST
    IF NEW.ost_recolhimento_id IS NULL THEN
      SELECT o.ost_id INTO v_ost_ordem FROM public.osr_ordens o WHERE o.id = NEW.ordem_id;
      NEW.ost_recolhimento_id := v_ost_ordem;
    END IF;
  END IF;

  -- Equipamento da OST quando não informado
  IF NEW.ost_recolhimento_id IS NOT NULL AND NEW.equipamento_recolhimento_id IS NULL
     AND (TG_OP = 'INSERT' OR NEW.ost_recolhimento_id IS DISTINCT FROM OLD.ost_recolhimento_id) THEN
    SELECT s.equipamento_id INTO NEW.equipamento_recolhimento_id
    FROM public.srv_ordens_servico s WHERE s.id = NEW.ost_recolhimento_id;
  END IF;
  IF NEW.ost_reinstalacao_id IS NOT NULL AND NEW.equipamento_reinstalacao_id IS NULL
     AND (TG_OP = 'INSERT' OR NEW.ost_reinstalacao_id IS DISTINCT FROM OLD.ost_reinstalacao_id) THEN
    SELECT s.equipamento_id INTO NEW.equipamento_reinstalacao_id
    FROM public.srv_ordens_servico s WHERE s.id = NEW.ost_reinstalacao_id;
  END IF;

  -- Reinstalação só depois do recondicionamento concluído
  IF (NEW.ost_reinstalacao_id IS NOT NULL OR NEW.equipamento_reinstalacao_id IS NOT NULL OR NEW.contador_saida IS NOT NULL)
     AND NEW.status <> 'Concluído'
     AND (TG_OP = 'INSERT'
          OR NEW.ost_reinstalacao_id IS DISTINCT FROM OLD.ost_reinstalacao_id
          OR NEW.equipamento_reinstalacao_id IS DISTINCT FROM OLD.equipamento_reinstalacao_id
          OR NEW.contador_saida IS DISTINCT FROM OLD.contador_saida) THEN
    RAISE EXCEPTION 'A reinstalação só pode ser registrada em item concluído com sucesso.' USING ERRCODE = 'P0001';
  END IF;

  -- Destino do produto final: item concluído e carcaça da empresa
  IF NEW.destino_produto_final IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.destino_produto_final IS DISTINCT FROM OLD.destino_produto_final) THEN
    IF NEW.status <> 'Concluído' THEN
      RAISE EXCEPTION 'Defina o destino do produto depois de concluir o item.' USING ERRCODE = 'P0001';
    END IF;
    SELECT a.propriedade_carcaca INTO v_propriedade FROM public.osr_ativos a WHERE a.id = NEW.ativo_id;
    IF v_propriedade IS DISTINCT FROM 'EMPRESA' THEN
      RAISE EXCEPTION 'O destino (locação em campo ou revenda) só se aplica a carcaça da empresa. Carcaça do cliente volta para o cliente.'
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_osr_itens_campo_validar ON public.osr_itens;
CREATE TRIGGER trg_osr_itens_campo_validar
  BEFORE INSERT OR UPDATE OF ost_recolhimento_id, equipamento_recolhimento_id, contador_retorno,
                             ost_reinstalacao_id, equipamento_reinstalacao_id, contador_saida,
                             destino_produto_final, status
  ON public.osr_itens
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_itens_campo_validar();

DROP TRIGGER IF EXISTS trg_osr_anexos_validar ON public.osr_anexos;
CREATE TRIGGER trg_osr_anexos_validar
  BEFORE INSERT OR UPDATE OR DELETE ON public.osr_anexos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_anexos_validar();

-- ---------------------------------------------------------------------
-- 3. osr_ordens: origem 'OST'
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ordens DROP CONSTRAINT IF EXISTS osr_ordens_origem_chk;
ALTER TABLE public.osr_ordens
  ADD CONSTRAINT osr_ordens_origem_chk CHECK (origem IN ('Manual', 'Requisição', 'OST'));

ALTER TABLE public.osr_ordens DROP CONSTRAINT IF EXISTS osr_ordens_ost_chk;
ALTER TABLE public.osr_ordens
  ADD CONSTRAINT osr_ordens_ost_chk CHECK (origem <> 'OST' OR ost_id IS NOT NULL);

-- ---------------------------------------------------------------------
-- 4. Bloqueio de OSR finalizada (mesma regra da Fase 3, com os campos
--    novos liberados: a reinstalação e o destino vêm depois da conclusão)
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
                                   'pdf_gerencial_url', 'pdf_gerencial_gerado_em',
                                   'observacoes_tecnicas', 'ost_id', 'atualizado_em'];
  v_livres_item    text[] := ARRAY['observacoes_tecnicas',
                                   'ost_recolhimento_id', 'equipamento_recolhimento_id', 'contador_retorno',
                                   'ost_reinstalacao_id', 'equipamento_reinstalacao_id', 'contador_saida',
                                   'prazo_garantia_dias', 'destino_produto_final',
                                   'atualizado_em'];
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

-- ---------------------------------------------------------------------
-- 5. Abertura atômica: + ost_id (origem 'OST'; cliente da OST por padrão)
--    Mesmo contrato das fases 1 e 2.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_abrir_ordem(p_ordem jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem        public.osr_ordens%ROWTYPE;
  v_requisicao   uuid := nullif(p_ordem ->> 'requisicao_id', '')::uuid;
  v_ost          uuid := nullif(p_ordem ->> 'ost_id', '')::uuid;
  v_cliente      uuid := nullif(p_ordem ->> 'cliente_id', '')::uuid;
  v_ost_cliente  uuid;
BEGIN
  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'Inclua ao menos um item na OSR.' USING ERRCODE = '22023';
  END IF;
  IF v_requisicao IS NOT NULL AND v_ost IS NOT NULL THEN
    RAISE EXCEPTION 'Escolha uma única origem para a OSR: requisição ou OST.' USING ERRCODE = '22023';
  END IF;

  IF v_ost IS NOT NULL THEN
    SELECT s.cliente_id INTO v_ost_cliente FROM public.srv_ordens_servico s WHERE s.id = v_ost;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'OST não encontrada.' USING ERRCODE = '22023';
    END IF;
    v_cliente := coalesce(v_cliente, v_ost_cliente);
  END IF;

  INSERT INTO public.osr_ordens (cliente_id, tecnico_id, prioridade, origem, requisicao_id, ost_id, observacoes)
  VALUES (
    v_cliente,
    nullif(p_ordem ->> 'tecnico_id', '')::uuid,
    coalesce(nullif(p_ordem ->> 'prioridade', ''), 'Normal'),
    CASE WHEN v_requisicao IS NOT NULL THEN 'Requisição'
         WHEN v_ost IS NOT NULL THEN 'OST'
         ELSE 'Manual' END,
    v_requisicao,
    v_ost,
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
-- 6. Condenar na triagem
--    * item Pendente ou Em Andamento de OSR aberta
--    * exige ao menos um anexo LAUDO_DESCARTE do item (foto/laudo)
--    * fecha o cronômetro aberto SEM cobrar mão de obra (tempo zero)
--    * insumos já lançados continuam no custo (foram consumidos)
--    * item Descartado + condenado_triagem; ativo Descartado
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_condenar_triagem(p_item_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item     public.osr_itens%ROWTYPE;
  v_ordem    public.osr_ordens%ROWTYPE;
  v_motivo   text := nullif(btrim(p_motivo), '');
  v_agora    timestamptz := now();
  v_laudos   integer;
  v_insumos  numeric;
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = v_item.ordem_id FOR UPDATE;
  IF v_ordem.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'A OSR está % e não pode mais ser alterada.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;
  IF v_item.status NOT IN ('Pendente', 'Em Andamento') THEN
    RAISE EXCEPTION 'Somente item pendente ou em andamento pode ser condenado na triagem.' USING ERRCODE = 'P0001';
  END IF;
  IF v_motivo IS NULL OR length(v_motivo) < 5 THEN
    RAISE EXCEPTION 'Informe o motivo da condenação (mínimo de 5 caracteres).' USING ERRCODE = '22023';
  END IF;

  SELECT count(*) INTO v_laudos
  FROM public.osr_anexos a
  WHERE a.item_id = p_item_id AND a.categoria = 'LAUDO_DESCARTE';
  IF v_laudos = 0 THEN
    RAISE EXCEPTION 'Anexe ao menos uma foto do laudo de descarte do item antes de condenar.' USING ERRCODE = 'P0001';
  END IF;

  -- Fecha o cronômetro aberto (fica registrado, mas não é cobrado)
  UPDATE public.osr_apontamentos_tempo
  SET pausado_em       = v_agora,
      duracao_segundos = greatest(0, floor(extract(epoch FROM v_agora - iniciado_em)))::integer,
      observacao_tempo = concat_ws(' · ', nullif(btrim(observacao_tempo), ''), 'Encerrado: item condenado na triagem')
  WHERE item_id = p_item_id AND pausado_em IS NULL;

  SELECT coalesce(round(sum(ii.custo_total), 2), 0) INTO v_insumos
  FROM public.osr_itens_insumos ii
  WHERE ii.item_id = p_item_id;

  UPDATE public.osr_itens
  SET status                           = 'Descartado',
      condenado_triagem                = true,
      tempo_gasto_min                  = 0,
      valor_hora_custo_snapshot        = 0,
      valor_hora_oportunidade_snapshot = 0,
      custo_mao_obra                   = 0,
      custo_oportunidade               = 0,
      custo_insumos                    = v_insumos,
      laudo                            = coalesce(nullif(btrim(laudo), ''), v_motivo),
      data_inicio                      = coalesce(data_inicio, v_agora),
      data_conclusao                   = v_agora
  WHERE id = p_item_id;

  UPDATE public.osr_ativos
  SET status                    = 'Descartado',
      data_descarte             = v_agora,
      motivo_descarte           = 'Condenado na triagem: ' || v_motivo,
      descartado_por            = auth.jwt() ->> 'email',
      sem_condicoes_novo_recond = true,
      motivo_sem_condicoes      = coalesce(motivo_sem_condicoes, 'Condenado na triagem: ' || v_motivo)
  WHERE id = v_item.ativo_id;

  -- A OSR passa a andar (para poder ser concluída quando todos os itens fecharem)
  IF v_ordem.status = 'Pendente' THEN
    UPDATE public.osr_ordens SET status = 'Em Andamento', data_inicio = coalesce(data_inicio, v_agora)
    WHERE id = v_ordem.id;
  END IF;

  RETURN jsonb_build_object(
    'item_id', p_item_id,
    'laudos', v_laudos,
    'custo_insumos', v_insumos
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Passagens do ativo (uma linha por item de OSR não cancelada),
--    comparada com a passagem anterior do mesmo ativo
--    * dias_desde_anterior: entrada atual − conclusão da anterior
--    * paginas_rodadas: contador de retorno atual − contador de saída da
--      anterior (só no mesmo equipamento, ou quando algum não foi informado)
--    * rendimento_esperado: log_produtos.rendimento_volume do produto final
--      da passagem anterior (ou da carcaça)
--    * classificacao (só quando a anterior foi concluída):
--        RETRABALHO_GARANTIA  voltou dentro do prazo de garantia
--        PREMATURA_PAGINAS    rodou menos que pct_rendimento_minimo
--        DESGASTE_NORMAL      demais casos
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_passagens_ativo
WITH (security_invoker = true)
AS
WITH base AS (
  SELECT
    i.id                          AS item_id,
    i.tenant_id,
    i.ativo_id,
    i.ordem_id,
    o.numero_osr,
    o.status                      AS ordem_status,
    i.status,
    i.criado_em                   AS data_entrada,
    i.data_conclusao              AS data_saida,
    i.ost_recolhimento_id,
    i.equipamento_recolhimento_id,
    i.contador_retorno,
    i.ost_reinstalacao_id,
    i.equipamento_reinstalacao_id,
    i.contador_saida,
    i.prazo_garantia_dias,
    i.destino_produto_final,
    i.condenado_triagem,
    a.produto_id                  AS produto_carcaca_id,
    row_number()                  OVER w AS passagem,
    lag(i.id)                     OVER w AS anterior_item_id,
    lag(i.status)                 OVER w AS anterior_status,
    lag(i.data_conclusao)         OVER w AS anterior_data_saida,
    lag(i.contador_saida)         OVER w AS anterior_contador_saida,
    lag(i.equipamento_reinstalacao_id) OVER w AS anterior_equipamento_id,
    lag(i.prazo_garantia_dias)    OVER w AS anterior_prazo_garantia_dias,
    lag(i.produto_final_id)       OVER w AS anterior_produto_final_id
  FROM public.osr_itens i
  JOIN public.osr_ordens o ON o.id = i.ordem_id
  JOIN public.osr_ativos a ON a.id = i.ativo_id
  WHERE o.status <> 'Cancelada'
  WINDOW w AS (PARTITION BY i.ativo_id ORDER BY i.criado_em, i.id)
)
SELECT
  b.item_id,
  b.tenant_id,
  b.ativo_id,
  b.ordem_id,
  b.numero_osr,
  b.ordem_status,
  b.status,
  b.passagem::integer                                   AS passagem,
  b.data_entrada,
  b.data_saida,
  b.ost_recolhimento_id,
  ost_r.numero_os                                       AS ost_recolhimento_numero,
  b.equipamento_recolhimento_id,
  eq_r.numero_serie                                     AS equipamento_recolhimento_serie,
  b.contador_retorno,
  b.ost_reinstalacao_id,
  ost_i.numero_os                                       AS ost_reinstalacao_numero,
  b.equipamento_reinstalacao_id,
  eq_i.numero_serie                                     AS equipamento_reinstalacao_serie,
  b.contador_saida,
  b.prazo_garantia_dias,
  CASE WHEN b.data_saida IS NOT NULL AND b.prazo_garantia_dias IS NOT NULL
       THEN (b.data_saida AT TIME ZONE 'America/Belem')::date + b.prazo_garantia_dias END AS garantia_ate,
  b.destino_produto_final,
  b.condenado_triagem,
  b.anterior_item_id,
  d.dias_desde_anterior,
  pg.paginas_rodadas,
  r.rendimento_esperado,
  CASE WHEN pg.paginas_rodadas IS NOT NULL AND r.rendimento_esperado > 0
       THEN round(pg.paginas_rodadas * 100.0 / r.rendimento_esperado, 1) END            AS pct_rendimento,
  coalesce(par.pct_rendimento_minimo, 50)                                               AS pct_rendimento_minimo,
  CASE
    WHEN b.anterior_item_id IS NULL OR b.anterior_status IS DISTINCT FROM 'Concluído' THEN NULL
    WHEN b.anterior_prazo_garantia_dias IS NOT NULL AND d.dias_desde_anterior IS NOT NULL
         AND d.dias_desde_anterior <= b.anterior_prazo_garantia_dias THEN 'RETRABALHO_GARANTIA'
    WHEN pg.paginas_rodadas IS NOT NULL AND r.rendimento_esperado > 0
         AND pg.paginas_rodadas < r.rendimento_esperado * coalesce(par.pct_rendimento_minimo, 50) / 100.0
         THEN 'PREMATURA_PAGINAS'
    ELSE 'DESGASTE_NORMAL'
  END                                                                                   AS classificacao
FROM base b
LEFT JOIN public.srv_ordens_servico ost_r ON ost_r.id = b.ost_recolhimento_id
LEFT JOIN public.srv_ordens_servico ost_i ON ost_i.id = b.ost_reinstalacao_id
LEFT JOIN public.srv_equipamentos  eq_r  ON eq_r.id  = b.equipamento_recolhimento_id
LEFT JOIN public.srv_equipamentos  eq_i  ON eq_i.id  = b.equipamento_reinstalacao_id
LEFT JOIN public.osr_parametros    par   ON par.tenant_id = b.tenant_id
LEFT JOIN LATERAL (
  SELECT coalesce(
           (SELECT p.rendimento_volume FROM public.log_produtos p WHERE p.id = b.anterior_produto_final_id),
           (SELECT p.rendimento_volume FROM public.log_produtos p WHERE p.id = b.produto_carcaca_id)
         ) AS rendimento_esperado
) r ON true
CROSS JOIN LATERAL (
  SELECT CASE WHEN b.anterior_data_saida IS NOT NULL
              THEN (b.data_entrada AT TIME ZONE 'America/Belem')::date
                   - (b.anterior_data_saida AT TIME ZONE 'America/Belem')::date END AS dias_desde_anterior
) d
CROSS JOIN LATERAL (
  SELECT CASE WHEN b.contador_retorno IS NOT NULL AND b.anterior_contador_saida IS NOT NULL
               AND b.contador_retorno >= b.anterior_contador_saida
               AND (b.equipamento_recolhimento_id IS NULL OR b.anterior_equipamento_id IS NULL
                    OR b.equipamento_recolhimento_id = b.anterior_equipamento_id)
              THEN b.contador_retorno - b.anterior_contador_saida END AS paginas_rodadas
) pg;

COMMENT ON VIEW public.vw_osr_passagens_ativo IS
  'Passagens do ativo pelo recondicionamento com OST/equipamento, páginas rodadas e classificação (Fase 4 / E2).';

-- ---------------------------------------------------------------------
-- 8. OSRs ligadas a cada OST (cartão "Recondicionamento" da OST)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_vinculos_ost
WITH (security_invoker = true)
AS
SELECT
  v.ost_id,
  o.id                                                   AS ordem_id,
  o.tenant_id,
  o.numero_osr,
  o.status,
  o.data_abertura,
  o.data_conclusao,
  bool_or(v.papel = 'ABERTURA')                          AS aberta_pela_ost,
  count(*) FILTER (WHERE v.papel = 'RECOLHIMENTO')::integer AS itens_recolhidos,
  count(*) FILTER (WHERE v.papel = 'REINSTALACAO')::integer AS itens_reinstalados
FROM (
  SELECT ost_id, id AS ordem_id, 'ABERTURA' AS papel FROM public.osr_ordens WHERE ost_id IS NOT NULL
  UNION ALL
  SELECT ost_recolhimento_id, ordem_id, 'RECOLHIMENTO' FROM public.osr_itens WHERE ost_recolhimento_id IS NOT NULL
  UNION ALL
  SELECT ost_reinstalacao_id, ordem_id, 'REINSTALACAO' FROM public.osr_itens WHERE ost_reinstalacao_id IS NOT NULL
) v
JOIN public.osr_ordens o ON o.id = v.ordem_id
GROUP BY v.ost_id, o.id;

COMMENT ON VIEW public.vw_osr_vinculos_ost IS
  'OSRs ligadas a uma OST: aberta pela OST, itens recolhidos e itens reinstalados nela (Fase 4 / E2).';

-- ---------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON public.vw_osr_passagens_ativo FROM anon;
REVOKE ALL ON public.vw_osr_vinculos_ost    FROM anon;
GRANT SELECT ON public.vw_osr_passagens_ativo TO authenticated;
GRANT SELECT ON public.vw_osr_vinculos_ost    TO authenticated;

REVOKE ALL ON FUNCTION public.fn_osr_condenar_triagem(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_itens_campo_validar()        FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_anexos_validar()             FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_condenar_triagem(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb)    TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência)
--   BEGIN;
--   DROP VIEW IF EXISTS public.vw_osr_vinculos_ost;
--   DROP VIEW IF EXISTS public.vw_osr_passagens_ativo;
--   DROP FUNCTION IF EXISTS public.fn_osr_condenar_triagem(uuid, text);
--   -- 5: reaplique fn_osr_abrir_ordem de 20261217_osr_fase2.sql (seção 5.2)
--   -- 4: reaplique fn_osr_bloquear_edicao_finalizada de 20261217_osr_fase3.sql
--   UPDATE public.osr_ordens SET origem = 'Manual' WHERE origem = 'OST';
--   ALTER TABLE public.osr_ordens DROP CONSTRAINT IF EXISTS osr_ordens_ost_chk;
--   ALTER TABLE public.osr_ordens DROP CONSTRAINT IF EXISTS osr_ordens_origem_chk;
--   ALTER TABLE public.osr_ordens
--     ADD CONSTRAINT osr_ordens_origem_chk CHECK (origem IN ('Manual', 'Requisição'));
--   DROP TRIGGER  IF EXISTS trg_osr_itens_campo_validar ON public.osr_itens;
--   DROP FUNCTION IF EXISTS public.fn_osr_itens_campo_validar();
--   DROP TRIGGER  IF EXISTS trg_osr_anexos_validar ON public.osr_anexos;
--   DROP FUNCTION IF EXISTS public.fn_osr_anexos_validar();
--   ALTER TABLE public.osr_itens
--     DROP CONSTRAINT IF EXISTS osr_itens_condenado_chk,
--     DROP CONSTRAINT IF EXISTS osr_itens_destino_chk,
--     DROP CONSTRAINT IF EXISTS osr_itens_garantia_chk,
--     DROP CONSTRAINT IF EXISTS osr_itens_contadores_chk,
--     DROP COLUMN IF EXISTS condenado_triagem,
--     DROP COLUMN IF EXISTS destino_produto_final,
--     DROP COLUMN IF EXISTS prazo_garantia_dias,
--     DROP COLUMN IF EXISTS contador_saida,
--     DROP COLUMN IF EXISTS equipamento_reinstalacao_id,
--     DROP COLUMN IF EXISTS ost_reinstalacao_id,
--     DROP COLUMN IF EXISTS contador_retorno,
--     DROP COLUMN IF EXISTS equipamento_recolhimento_id,
--     DROP COLUMN IF EXISTS ost_recolhimento_id;
--   -- osr_anexos.categoria / exibir_para_cliente são usados pela Entrega 3:
--   -- só remova se for desfazer também a Entrega 3.
--   -- ALTER TABLE public.osr_anexos
--   --   DROP CONSTRAINT IF EXISTS osr_anexos_exibir_cliente_chk,
--   --   DROP CONSTRAINT IF EXISTS osr_anexos_categoria_chk,
--   --   DROP COLUMN IF EXISTS exibir_para_cliente,
--   --   DROP COLUMN IF EXISTS categoria;
--   COMMIT;
-- =====================================================================
