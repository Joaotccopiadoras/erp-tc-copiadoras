-- =====================================================================
-- Migration: 20261216_osr_fase1_complemento
-- Objetivo : Complemento incremental da Fase 1 do OSR (a migration
--            20261216_osr_fase1.sql JÁ está aplicada e não é alterada).
--
--   1. osr_ativos.tipo_item ('Suprimento' | 'Peça')
--   2. osr_itens.primeiro_recondicionamento ('SIM' | 'NÃO' | 'INDEFINIDO')
--      — forçado para 'NÃO' quando o ativo já existe (reincidência)
--   3. Cliente de origem por item em fn_osr_abrir_ordem
--      (chave 'cliente_origem_id' presente no item = valor explícito,
--       NULL = interno / TC 0000; chave ausente = herda o cliente da ordem)
--   4. osr_ativos.sem_condicoes_novo_recond / motivo_sem_condicoes
--      + bloqueio em fn_osr_itens_validar
--      + fn_osr_finalizar_item (finalização atômica: deu certo / não deu
--        certo = descartado para reciclagem)
--   5. vw_osr_reincidencia: nova coluna recondicionamentos_concluidos
--   6. Blindagem de registrar_auditoria()
--
-- Idempotente: pode ser executada mais de uma vez.
-- ANTES/DEPOIS: supabase/tests/osr_fase1_check.sql (seção 7).
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 0. Guarda: a migration base precisa estar aplicada
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.osr_ativos') IS NULL
     OR to_regclass('public.osr_itens') IS NULL
     OR to_regprocedure('public.fn_osr_abrir_ordem(jsonb,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'Pré-requisito ausente: aplique antes a migration 20261216_osr_fase1.sql.';
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. Tipo do item (Suprimento ou Peça)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ativos
  ADD COLUMN IF NOT EXISTS tipo_item text NOT NULL DEFAULT 'Suprimento';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'osr_ativos_tipo_item_chk'
                   AND conrelid = 'public.osr_ativos'::regclass) THEN
    ALTER TABLE public.osr_ativos
      ADD CONSTRAINT osr_ativos_tipo_item_chk CHECK (tipo_item IN ('Suprimento', 'Peça'));
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 2. Primeiro recondicionamento
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_itens
  ADD COLUMN IF NOT EXISTS primeiro_recondicionamento text;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'osr_itens_primeiro_recond_chk'
                   AND conrelid = 'public.osr_itens'::regclass) THEN
    ALTER TABLE public.osr_itens
      ADD CONSTRAINT osr_itens_primeiro_recond_chk
      CHECK (primeiro_recondicionamento IS NULL OR primeiro_recondicionamento IN ('SIM', 'NÃO', 'INDEFINIDO'));
  END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 4a. Carcaça sem condições para novos recondicionamentos
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ativos
  ADD COLUMN IF NOT EXISTS sem_condicoes_novo_recond boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS motivo_sem_condicoes text;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conname = 'osr_ativos_sem_condicoes_chk'
                   AND conrelid = 'public.osr_ativos'::regclass) THEN
    ALTER TABLE public.osr_ativos
      ADD CONSTRAINT osr_ativos_sem_condicoes_chk
      CHECK (NOT sem_condicoes_novo_recond OR length(btrim(coalesce(motivo_sem_condicoes, ''))) > 0);
  END IF;
END
$$;

COMMENT ON COLUMN public.osr_ativos.tipo_item IS
  'Suprimento ou Peça.';
COMMENT ON COLUMN public.osr_ativos.sem_condicoes_novo_recond IS
  'true = a estrutura/carcaça não suporta novos recondicionamentos (bloqueia nova OSR).';
COMMENT ON COLUMN public.osr_itens.primeiro_recondicionamento IS
  'SIM / NÃO / INDEFINIDO. Forçado para NÃO quando o ativo já tinha histórico de OSR.';

-- ---------------------------------------------------------------------
-- 4b. Validação de itens: descartado OU sem condições bloqueiam nova OSR
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_itens_validar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ativo         public.osr_ativos%ROWTYPE;
  v_ordem_tenant  uuid;
BEGIN
  SELECT * INTO v_ativo FROM public.osr_ativos WHERE id = NEW.ativo_id;

  SELECT tenant_id INTO v_ordem_tenant
  FROM public.osr_ordens WHERE id = NEW.ordem_id;

  IF v_ativo.tenant_id IS DISTINCT FROM NEW.tenant_id
     OR v_ordem_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'Ativo ou ordem pertencem a outra empresa.' USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'INSERT' OR NEW.ativo_id IS DISTINCT FROM OLD.ativo_id THEN
    IF v_ativo.status = 'Descartado' THEN
      RAISE EXCEPTION 'Este ativo foi descartado para reciclagem e não pode entrar em uma nova OSR.'
        USING ERRCODE = 'P0001';
    END IF;
    IF v_ativo.sem_condicoes_novo_recond THEN
      RAISE EXCEPTION 'Esta carcaça foi marcada sem condições para novos recondicionamentos (%) e não pode entrar em uma nova OSR.',
        coalesce(v_ativo.motivo_sem_condicoes, 'sem motivo informado')
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------
-- 2 + 3. Abertura atômica: tipo do item, cliente de origem por item e
--        primeiro recondicionamento (forçado 'NÃO' para ativo existente)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_abrir_ordem(p_ordem jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_ordem       public.osr_ordens%ROWTYPE;
  v_item        jsonb;
  v_ativo_id    uuid;
  v_cliente_id  uuid;
  v_primeiro    text;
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
      -- Cliente de origem do item: chave presente = valor explícito (NULL = interno/TC 0000);
      -- chave ausente = herda o cliente da ordem.
      IF v_item ? 'cliente_origem_id' THEN
        v_cliente_id := nullif(v_item ->> 'cliente_origem_id', '')::uuid;
      ELSE
        v_cliente_id := v_ordem.cliente_id;
      END IF;

      INSERT INTO public.osr_ativos (
        produto_id, descricao, tipo_item, cliente_origem_id, origem_carcaca, numero_serie_original, patrimonio
      )
      VALUES (
        nullif(v_item ->> 'produto_id', '')::uuid,
        nullif(btrim(v_item ->> 'descricao'), ''),
        coalesce(nullif(v_item ->> 'tipo_item', ''), 'Suprimento'),
        v_cliente_id,
        upper(coalesce(v_item ->> 'origem_carcaca', '')),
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

-- ---------------------------------------------------------------------
-- 4c. Finalização atômica do item
--     p_resultado: 'SUCESSO' (deu certo) | 'FALHA' (não deu certo →
--     item e ativo descartados para reciclagem)
--     p_sem_condicoes: no sucesso, marca que a carcaça não suporta novos
--     recondicionamentos (exige p_motivo).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_finalizar_item(
  p_item_id            uuid,
  p_resultado          text,
  p_tempo_min          integer,
  p_servico_executado  text    DEFAULT NULL,
  p_laudo              text    DEFAULT NULL,
  p_sem_condicoes      boolean DEFAULT false,
  p_motivo             text    DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item       public.osr_itens%ROWTYPE;
  v_ordem      public.osr_ordens%ROWTYPE;
  v_resultado  text := upper(btrim(coalesce(p_resultado, '')));
  v_motivo     text := nullif(btrim(p_motivo), '');
  v_servico    text := nullif(btrim(p_servico_executado), '');
  v_sem_cond   boolean := coalesce(p_sem_condicoes, false);
  v_vh         numeric := 0;
  v_vo         numeric := 0;
  v_agora      timestamptz := now();
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_item.status <> 'Em Andamento' THEN
    RAISE EXCEPTION 'Somente itens em andamento podem ser finalizados.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_ordem FROM public.osr_ordens WHERE id = v_item.ordem_id;
  IF v_ordem.status IN ('Concluída', 'Cancelada') THEN
    RAISE EXCEPTION 'A OSR já está %.', lower(v_ordem.status) USING ERRCODE = 'P0001';
  END IF;

  IF v_resultado NOT IN ('SUCESSO', 'FALHA') THEN
    RAISE EXCEPTION 'Resultado inválido: use SUCESSO (deu certo) ou FALHA (não deu certo).' USING ERRCODE = '22023';
  END IF;
  IF p_tempo_min IS NULL OR p_tempo_min <= 0 THEN
    RAISE EXCEPTION 'Informe o tempo gasto em minutos.' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'SUCESSO' AND v_servico IS NULL THEN
    RAISE EXCEPTION 'Descreva o serviço executado.' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'FALHA' AND v_motivo IS NULL THEN
    RAISE EXCEPTION 'Informe o motivo do descarte para reciclagem.' USING ERRCODE = '22023';
  END IF;
  IF v_resultado = 'SUCESSO' AND v_sem_cond AND v_motivo IS NULL THEN
    RAISE EXCEPTION 'Informe por que a carcaça não suporta novos recondicionamentos.' USING ERRCODE = '22023';
  END IF;

  SELECT coalesce(c.valor_hora, 0), coalesce(c.valor_hora_oportunidade, 0)
    INTO v_vh, v_vo
  FROM public.rh_colaboradores c
  WHERE c.id = v_ordem.tecnico_id;
  v_vh := coalesce(v_vh, 0);
  v_vo := coalesce(v_vo, 0);

  UPDATE public.osr_itens
  SET status                            = CASE WHEN v_resultado = 'SUCESSO' THEN 'Concluído' ELSE 'Descartado' END,
      tempo_gasto_min                   = p_tempo_min,
      servico_executado                 = v_servico,
      laudo                             = nullif(btrim(p_laudo), ''),
      valor_hora_custo_snapshot         = v_vh,
      valor_hora_oportunidade_snapshot  = v_vo,
      custo_mao_obra                    = round(p_tempo_min / 60.0 * v_vh, 2),
      custo_oportunidade                = round(p_tempo_min / 60.0 * v_vo, 2),
      data_conclusao                    = v_agora
  WHERE id = p_item_id;

  IF v_resultado = 'SUCESSO' THEN
    UPDATE public.osr_ativos
    SET status                    = 'Disponível',
        sem_condicoes_novo_recond = sem_condicoes_novo_recond OR v_sem_cond,
        motivo_sem_condicoes      = CASE WHEN v_sem_cond THEN v_motivo ELSE motivo_sem_condicoes END
    WHERE id = v_item.ativo_id;
  ELSE
    UPDATE public.osr_ativos
    SET status                    = 'Descartado',
        data_descarte             = v_agora,
        motivo_descarte           = v_motivo,
        descartado_por            = auth.jwt() ->> 'email',
        sem_condicoes_novo_recond = true,
        motivo_sem_condicoes      = coalesce(motivo_sem_condicoes, v_motivo)
    WHERE id = v_item.ativo_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_itens_validar() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_abrir_ordem(jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text) TO authenticated;

-- ---------------------------------------------------------------------
-- 5. View de reincidência: + recondicionamentos_concluidos (coluna nova
--    no fim, compatível com CREATE OR REPLACE VIEW)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_osr_reincidencia
WITH (security_invoker = true)
AS
SELECT
  i.tenant_id,
  i.ativo_id,
  count(DISTINCT i.ordem_id)                                                              AS total_osr,
  count(DISTINCT i.ordem_id) FILTER (WHERE o.data_abertura >= now() - interval '90 days') AS osr_ultimos_90d,
  max(i.data_conclusao)                                                                   AS ultima_conclusao,
  count(DISTINCT i.defeito_id)                                                            AS defeitos_distintos,
  count(*) FILTER (WHERE i.status = 'Concluído')                                          AS recondicionamentos_concluidos
FROM public.osr_itens i
JOIN public.osr_ordens o ON o.id = i.ordem_id
WHERE o.status <> 'Cancelada'
GROUP BY i.tenant_id, i.ativo_id;

REVOKE ALL ON public.vw_osr_reincidencia FROM anon;
GRANT SELECT ON public.vw_osr_reincidencia TO authenticated;

-- ---------------------------------------------------------------------
-- 6. Blindagem de registrar_auditoria()
--    * search_path fixo (SECURITY DEFINER)
--    * identifica por email_auth OU email
--    * DELETE tratado explicitamente com OLD
--    * retorno compatível com triggers BEFORE e AFTER
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.registrar_auditoria()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_jwt_email      text;
  v_identificador  text;
  v_registro       jsonb;
BEGIN
  v_jwt_email := auth.jwt() ->> 'email';

  IF v_jwt_email IS NOT NULL THEN
    SELECT '@' || p.nome_usuario INTO v_identificador
    FROM public.permissoes p
    WHERE LOWER(p.email_auth) = LOWER(v_jwt_email)
       OR LOWER(p.email)      = LOWER(v_jwt_email)
    ORDER BY (LOWER(p.email_auth) = LOWER(v_jwt_email)) DESC NULLS LAST
    LIMIT 1;
  END IF;

  IF TG_OP = 'DELETE' THEN
    v_registro := to_jsonb(OLD);
  ELSE
    v_registro := to_jsonb(NEW);
  END IF;

  INSERT INTO public.sistema_logs (usuario_email, acao, tabela, registro_id, detalhes)
  VALUES (
    COALESCE(v_identificador, v_jwt_email, 'Sistema/Webhook'),
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(v_registro ->> 'id', 'N/A'),
    v_registro
  );

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$function$;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência):
--   Reaplicar as definições de fn_osr_abrir_ordem, fn_osr_itens_validar e
--   vw_osr_reincidencia de 20261216_osr_fase1.sql (a view exige
--   DROP VIEW + CREATE, pois remove coluna) e a registrar_auditoria
--   original; depois:
--   BEGIN;
--   DROP FUNCTION IF EXISTS public.fn_osr_finalizar_item(uuid, text, integer, text, text, boolean, text);
--   ALTER TABLE public.osr_ativos DROP CONSTRAINT IF EXISTS osr_ativos_sem_condicoes_chk,
--                                 DROP CONSTRAINT IF EXISTS osr_ativos_tipo_item_chk,
--                                 DROP COLUMN IF EXISTS sem_condicoes_novo_recond,
--                                 DROP COLUMN IF EXISTS motivo_sem_condicoes,
--                                 DROP COLUMN IF EXISTS tipo_item;
--   ALTER TABLE public.osr_itens  DROP CONSTRAINT IF EXISTS osr_itens_primeiro_recond_chk,
--                                 DROP COLUMN IF EXISTS primeiro_recondicionamento;
--   COMMIT;
-- =====================================================================
