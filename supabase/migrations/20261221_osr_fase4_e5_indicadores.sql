-- =====================================================================
-- Migration: 20261221_osr_fase4_e5_indicadores
-- Objetivo : Fase 4 / Entrega 5 do Recondicionamento (OSR): indicadores
--            gerenciais (aba "Indicadores"). Somente leitura; nenhuma
--            tabela nova.
--   Todas as funções são SECURITY INVOKER (a RLS por empresa vale) e
--   recusam quem não passa em fn_osr_pode_ver_custos() (42501).
--   Período: p_inicio / p_fim (date, inclusive) no fuso America/Belem;
--   NULL = mês atual. Máximo de 2 anos.
--   Base: itens Concluído ou Descartado finalizados no período, de OSR não
--   cancelada, com os custos de vw_osr_custos_itens.
--     fn_osr_ind_resumo          sucesso x descarte, custo real, oportunidade
--                                (bloco à parte), perda líquida, tempo médio
--     fn_osr_ind_make_or_buy     custo real médio x custo_base (alertas antes)
--     fn_osr_ind_defeitos        ranking de defeitos
--     fn_osr_ind_reincidencias   ativos (nº de série) que voltaram: passagem
--                                finalizada no período e 2+ passagens até o
--                                fim do período (sem garantia/contadores)
--     fn_osr_ind_tecnicos        técnico x tipo de item
--     fn_osr_resumo_executivo    JSON consolidado (até 10 por lista) para IA
--   Listas: p_termo (busca no servidor), p_offset, p_limit (padrão 15,
--   máximo 100) e total_count (count(*) over()).
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e5_check.sql.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Período (America/Belem) e permissão
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_periodo(
  p_inicio date,
  p_fim    date,
  OUT inicio    date,
  OUT fim       date,
  OUT inicio_ts timestamptz,
  OUT fim_ts    timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_hoje date := (now() AT TIME ZONE 'America/Belem')::date;
BEGIN
  IF NOT public.fn_osr_pode_ver_custos() THEN
    RAISE EXCEPTION 'Indicadores restritos a administrador ou acesso financeiro.' USING ERRCODE = '42501';
  END IF;
  inicio := coalesce(p_inicio, date_trunc('month', v_hoje)::date);
  fim    := coalesce(p_fim, v_hoje);
  IF inicio > fim THEN
    RAISE EXCEPTION 'Período inválido: a data inicial é posterior à final.' USING ERRCODE = '22023';
  END IF;
  IF fim - inicio > 731 THEN
    RAISE EXCEPTION 'Período máximo de 2 anos.' USING ERRCODE = '22023';
  END IF;
  -- [inicio 00:00, fim+1 00:00) no horário de Belém
  inicio_ts := inicio::timestamp AT TIME ZONE 'America/Belem';
  fim_ts    := (fim + 1)::timestamp AT TIME ZONE 'America/Belem';
END;
$$;

-- ---------------------------------------------------------------------
-- 2. Base: itens finalizados no período, com custos (sem permissão = vazio)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_itens(p_inicio_ts timestamptz, p_fim_ts timestamptz)
RETURNS TABLE (
  item_id            uuid,
  ordem_id           uuid,
  ativo_id           uuid,
  tecnico_id         uuid,
  tipo_item          text,
  produto_id         uuid,
  defeito_id         uuid,
  status             text,
  condenado_triagem  boolean,
  custo_insumos      numeric,
  custo_mao_obra     numeric,
  custo_real         numeric,
  custo_oportunidade numeric,
  tempo_min          integer,
  custo_parcial      boolean,
  finalizado_em      timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT i.id, i.ordem_id, i.ativo_id, o.tecnico_id, a.tipo_item,
         coalesce(i.produto_final_id, a.produto_id),
         i.defeito_id, i.status, i.condenado_triagem,
         c.custo_insumos, c.custo_mao_obra, c.custo_real, c.custo_oportunidade,
         c.tempo_real_min, c.custo_parcial,
         f.finalizado_em
  FROM public.osr_itens i
  JOIN public.osr_ordens o  ON o.id = i.ordem_id
  JOIN public.osr_ativos a  ON a.id = i.ativo_id
  JOIN public.vw_osr_custos_itens c ON c.item_id = i.id
  CROSS JOIN LATERAL (SELECT coalesce(i.data_conclusao, a.data_descarte, o.data_conclusao) AS finalizado_em) f
  WHERE public.fn_osr_pode_ver_custos()
    AND o.status <> 'Cancelada'
    AND i.status IN ('Concluído', 'Descartado')
    AND f.finalizado_em >= p_inicio_ts
    AND f.finalizado_em <  p_fim_ts;
$$;

-- ---------------------------------------------------------------------
-- 3. Resumo
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_resumo(p_inicio date DEFAULT NULL, p_fim date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_p        record;
  v_r        record;
  v_ordens   integer;
  v_reinc    integer;
  v_ativos   integer;
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);

  SELECT count(*)                                                        AS finalizados,
         count(*) FILTER (WHERE b.status = 'Concluído')                  AS concluidos,
         count(*) FILTER (WHERE b.status = 'Descartado')                 AS descartados,
         count(*) FILTER (WHERE b.condenado_triagem)                     AS condenados,
         count(*) FILTER (WHERE b.custo_parcial)                         AS parciais,
         count(DISTINCT b.ativo_id)                                      AS ativos,
         coalesce(sum(b.custo_real) FILTER (WHERE b.status = 'Concluído'), 0)         AS custo_total,
         avg(b.custo_real) FILTER (WHERE b.status = 'Concluído')                      AS custo_medio,
         coalesce(sum(b.custo_insumos) FILTER (WHERE b.status = 'Concluído'), 0)      AS insumos_total,
         coalesce(sum(b.custo_mao_obra) FILTER (WHERE b.status = 'Concluído'), 0)     AS mao_obra_total,
         coalesce(sum(b.custo_oportunidade), 0)                                       AS oport_total,
         avg(b.custo_oportunidade)                                                    AS oport_media,
         coalesce(sum(b.custo_real) FILTER (WHERE b.status = 'Descartado'), 0)        AS perda_total,
         coalesce(sum(b.custo_insumos) FILTER (WHERE b.status = 'Descartado'), 0)     AS perda_insumos,
         coalesce(sum(b.custo_mao_obra) FILTER (WHERE b.status = 'Descartado'), 0)    AS perda_mao_obra,
         avg(b.tempo_min) FILTER (WHERE b.status = 'Concluído')                       AS tempo_medio,
         avg(b.tempo_min) FILTER (WHERE b.status = 'Descartado')                      AS tempo_medio_descarte
    INTO v_r
  FROM public.fn_osr_ind_itens(v_p.inicio_ts, v_p.fim_ts) b;

  SELECT count(*) INTO v_ordens
  FROM public.osr_ordens o
  WHERE o.status = 'Concluída' AND o.data_conclusao >= v_p.inicio_ts AND o.data_conclusao < v_p.fim_ts;

  SELECT coalesce(max(r.total_count), 0) INTO v_reinc FROM public.fn_osr_ind_reincidencias(v_p.inicio, v_p.fim, NULL, 0, 1) r;
  v_ativos := v_r.ativos;

  RETURN jsonb_build_object(
    'periodo', jsonb_build_object('inicio', v_p.inicio, 'fim', v_p.fim,
                                  'inicio_formatado', to_char(v_p.inicio, 'DD/MM/YYYY'),
                                  'fim_formatado', to_char(v_p.fim, 'DD/MM/YYYY')),
    'volume', jsonb_build_object(
      'ordens_concluidas',      v_ordens,
      'itens_finalizados',      v_r.finalizados,
      'itens_concluidos',       v_r.concluidos,
      'itens_descartados',      v_r.descartados,
      'condenados_triagem',     v_r.condenados,
      'taxa_sucesso_pct',       CASE WHEN v_r.finalizados > 0 THEN round(100.0 * v_r.concluidos / v_r.finalizados, 1) END,
      'taxa_descarte_pct',      CASE WHEN v_r.finalizados > 0 THEN round(100.0 * v_r.descartados / v_r.finalizados, 1) END,
      'itens_custo_parcial',    v_r.parciais),
    'custo_real', jsonb_build_object(
      'total',     round(v_r.custo_total, 2),
      'medio',     round(v_r.custo_medio, 2),
      'insumos',   round(v_r.insumos_total, 2),
      'mao_obra',  round(v_r.mao_obra_total, 2)),
    'oportunidade', jsonb_build_object(
      'total',     round(v_r.oport_total, 2),
      'medio',     round(v_r.oport_media, 2),
      'observacao', 'Custo de oportunidade: valor que as horas técnicas gerariam em outro serviço; não entra no custo real.'),
    'perda_descarte', jsonb_build_object(
      'total',     round(v_r.perda_total, 2),
      'insumos',   round(v_r.perda_insumos, 2),
      'mao_obra',  round(v_r.perda_mao_obra, 2),
      'itens',     v_r.descartados),
    'tempo', jsonb_build_object(
      'medio_min',          round(v_r.tempo_medio, 0),
      'medio_descarte_min', round(v_r.tempo_medio_descarte, 0)),
    'reincidencia', jsonb_build_object(
      'ativos_reincidentes', v_reinc,
      'ativos_finalizados',  v_ativos,
      'taxa_pct',            CASE WHEN v_ativos > 0 THEN round(100.0 * v_reinc / v_ativos, 1) END)
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 4. Make or buy (por produto final; alertas primeiro)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_make_or_buy(
  p_inicio date DEFAULT NULL,
  p_fim    date DEFAULT NULL,
  p_termo  text DEFAULT NULL,
  p_offset integer DEFAULT 0,
  p_limit  integer DEFAULT 15
)
RETURNS TABLE (
  produto_id       uuid,
  produto_nome     text,
  sku              text,
  quantidade       bigint,
  custo_real_medio numeric,
  custo_base       numeric,
  diferenca        numeric,
  diferenca_pct    numeric,
  alerta           boolean,
  total_count      bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_p     record;
  v_termo text := nullif(btrim(coalesce(p_termo, '')), '');
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);
  RETURN QUERY
  WITH g AS (
    SELECT b.produto_id                AS pid,
           count(*)                    AS qtd,
           round(avg(b.custo_real), 2) AS medio
    FROM public.fn_osr_ind_itens(v_p.inicio_ts, v_p.fim_ts) b
    WHERE b.status = 'Concluído' AND b.produto_id IS NOT NULL
    GROUP BY b.produto_id
  )
  SELECT g.pid, p.nome, p.sku, g.qtd, g.medio, p.custo_base,
         CASE WHEN p.custo_base > 0 THEN round(g.medio - p.custo_base, 2) END,
         CASE WHEN p.custo_base > 0 THEN round(100.0 * (g.medio - p.custo_base) / p.custo_base, 1) END,
         coalesce(p.custo_base > 0 AND g.medio > p.custo_base, false),
         count(*) OVER ()
  FROM g
  JOIN public.log_produtos p ON p.id = g.pid
  WHERE v_termo IS NULL OR p.nome ILIKE '%' || v_termo || '%' OR p.sku ILIKE '%' || v_termo || '%'
  ORDER BY coalesce(p.custo_base > 0 AND g.medio > p.custo_base, false) DESC,
           (g.medio - p.custo_base) DESC NULLS LAST, g.qtd DESC, p.nome
  OFFSET greatest(coalesce(p_offset, 0), 0)
  LIMIT least(greatest(coalesce(p_limit, 15), 1), 100);
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Ranking de defeitos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_defeitos(
  p_inicio date DEFAULT NULL,
  p_fim    date DEFAULT NULL,
  p_termo  text DEFAULT NULL,
  p_offset integer DEFAULT 0,
  p_limit  integer DEFAULT 15
)
RETURNS TABLE (
  defeito_id       uuid,
  defeito          text,
  codigo           text,
  categoria        text,
  ocorrencias      bigint,
  descartes        bigint,
  pct_descarte     numeric,
  custo_real_medio numeric,
  total_count      bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_p     record;
  v_termo text := nullif(btrim(coalesce(p_termo, '')), '');
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);
  RETURN QUERY
  WITH g AS (
    SELECT b.defeito_id                                         AS did,
           count(*)                                             AS qtd,
           count(*) FILTER (WHERE b.status = 'Descartado')      AS desc_qtd,
           round(avg(b.custo_real), 2)                          AS medio
    FROM public.fn_osr_ind_itens(v_p.inicio_ts, v_p.fim_ts) b
    GROUP BY b.defeito_id
  )
  SELECT g.did, coalesce(d.descricao, 'Sem defeito catalogado'), d.codigo, d.categoria,
         g.qtd, g.desc_qtd, round(100.0 * g.desc_qtd / g.qtd, 1), g.medio,
         count(*) OVER ()
  FROM g
  LEFT JOIN public.osr_defeitos d ON d.id = g.did
  WHERE v_termo IS NULL
     OR coalesce(d.descricao, 'Sem defeito catalogado') ILIKE '%' || v_termo || '%'
     OR d.codigo ILIKE '%' || v_termo || '%'
  ORDER BY g.qtd DESC, g.desc_qtd DESC, coalesce(d.descricao, 'Sem defeito catalogado')
  OFFSET greatest(coalesce(p_offset, 0), 0)
  LIMIT least(greatest(coalesce(p_limit, 15), 1), 100);
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Reincidências: ativo com passagem finalizada no período e 2+
--    passagens (OSR não cancelada) até o fim do período
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_reincidencias(
  p_inicio date DEFAULT NULL,
  p_fim    date DEFAULT NULL,
  p_termo  text DEFAULT NULL,
  p_offset integer DEFAULT 0,
  p_limit  integer DEFAULT 15
)
RETURNS TABLE (
  ativo_id            uuid,
  numero_serie        text,
  descricao           text,
  cliente_nome        text,
  passagens_periodo   bigint,
  passagens_total     bigint,
  ultima_entrada      timestamptz,
  dias_desde_anterior integer,
  defeitos            text,
  custo_real_total    numeric,
  descartado          boolean,
  total_count         bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_p     record;
  v_termo text := nullif(btrim(coalesce(p_termo, '')), '');
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);
  RETURN QUERY
  WITH no_periodo AS (
    SELECT b.ativo_id AS aid, count(DISTINCT b.ordem_id) AS qtd
    FROM public.fn_osr_ind_itens(v_p.inicio_ts, v_p.fim_ts) b
    GROUP BY b.ativo_id
  ),
  passagens AS (
    SELECT i.ativo_id AS aid, i.ordem_id, o.data_abertura, i.defeito_id, c.custo_real,
           row_number() OVER (PARTITION BY i.ativo_id ORDER BY o.data_abertura DESC, o.id) AS pos
    FROM public.osr_itens i
    JOIN public.osr_ordens o ON o.id = i.ordem_id
    JOIN public.vw_osr_custos_itens c ON c.item_id = i.id
    JOIN no_periodo np ON np.aid = i.ativo_id
    WHERE o.status <> 'Cancelada' AND o.data_abertura < v_p.fim_ts
  ),
  g AS (
    SELECT ps.aid,
           count(DISTINCT ps.ordem_id)                                        AS total,
           max(ps.data_abertura)                                              AS ultima,
           (max(ps.data_abertura) FILTER (WHERE ps.pos = 1))::date
             - (max(ps.data_abertura) FILTER (WHERE ps.pos = 2))::date        AS intervalo,
           string_agg(DISTINCT d.descricao, '; ')                             AS defs,
           round(sum(ps.custo_real), 2)                                       AS custo
    FROM passagens ps
    LEFT JOIN public.osr_defeitos d ON d.id = ps.defeito_id
    GROUP BY ps.aid
    HAVING count(DISTINCT ps.ordem_id) >= 2
  )
  SELECT a.id, btrim(a.numero_serie), coalesce(pr.nome, a.descricao),
         coalesce(cl.nome_fantasia, cl.razao_social, 'Estoque próprio'),
         np.qtd, g.total, g.ultima, g.intervalo, g.defs, g.custo,
         (a.status = 'Descartado'),
         count(*) OVER ()
  FROM g
  JOIN no_periodo np            ON np.aid = g.aid
  JOIN public.osr_ativos a      ON a.id = g.aid
  LEFT JOIN public.log_produtos pr ON pr.id = a.produto_id
  LEFT JOIN public.log_clientes cl ON cl.id = a.cliente_origem_id
  WHERE v_termo IS NULL
     OR a.numero_serie ILIKE '%' || v_termo || '%'
     OR a.numero_serie_original ILIKE '%' || v_termo || '%'
     OR coalesce(pr.nome, a.descricao) ILIKE '%' || v_termo || '%'
  ORDER BY g.total DESC, g.intervalo ASC NULLS LAST, g.ultima DESC
  OFFSET greatest(coalesce(p_offset, 0), 0)
  LIMIT least(greatest(coalesce(p_limit, 15), 1), 100);
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Técnicos x tipo de item
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_ind_tecnicos(
  p_inicio date DEFAULT NULL,
  p_fim    date DEFAULT NULL,
  p_termo  text DEFAULT NULL,
  p_offset integer DEFAULT 0,
  p_limit  integer DEFAULT 15
)
RETURNS TABLE (
  tecnico_id         uuid,
  tecnico_nome       text,
  sigla              text,
  tipo_item          text,
  itens              bigint,
  concluidos         bigint,
  descartados        bigint,
  custo_real_medio   numeric,
  oportunidade_media numeric,
  tempo_medio_min    numeric,
  total_count        bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_p     record;
  v_termo text := nullif(btrim(coalesce(p_termo, '')), '');
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);
  RETURN QUERY
  WITH g AS (
    SELECT b.tecnico_id                                              AS tid,
           b.tipo_item                                               AS tipo,
           count(*)                                                  AS qtd,
           count(*) FILTER (WHERE b.status = 'Concluído')            AS ok_qtd,
           count(*) FILTER (WHERE b.status = 'Descartado')           AS desc_qtd,
           round(avg(b.custo_real) FILTER (WHERE b.status = 'Concluído'), 2) AS medio,
           round(avg(b.custo_oportunidade), 2)                       AS oport,
           round(avg(b.tempo_min) FILTER (WHERE b.status = 'Concluído'), 0) AS tempo
    FROM public.fn_osr_ind_itens(v_p.inicio_ts, v_p.fim_ts) b
    GROUP BY b.tecnico_id, b.tipo_item
  )
  SELECT g.tid, coalesce(t.nome, 'Sem técnico'), btrim(t.sigla_tecnico)::text, g.tipo,
         g.qtd, g.ok_qtd, g.desc_qtd, g.medio, g.oport, g.tempo,
         count(*) OVER ()
  FROM g
  LEFT JOIN public.rh_colaboradores t ON t.id = g.tid
  WHERE v_termo IS NULL
     OR coalesce(t.nome, 'Sem técnico') ILIKE '%' || v_termo || '%'
     OR t.sigla_tecnico ILIKE '%' || v_termo || '%'
     OR g.tipo ILIKE '%' || v_termo || '%'
  ORDER BY coalesce(t.nome, 'Sem técnico'), g.tipo
  OFFSET greatest(coalesce(p_offset, 0), 0)
  LIMIT least(greatest(coalesce(p_limit, 15), 1), 100);
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Resumo executivo (JSON para o resumo por IA no n8n)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_resumo_executivo(p_inicio date DEFAULT NULL, p_fim date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_p record;
BEGIN
  SELECT * INTO v_p FROM public.fn_osr_ind_periodo(p_inicio, p_fim);
  RETURN jsonb_build_object(
    'gerado_em',    to_char(now() AT TIME ZONE 'America/Belem', 'DD/MM/YYYY HH24:MI'),
    'empresa',      public.fn_osr_empresa_atual() ->> 'nome_fantasia',
    'resumo',       public.fn_osr_ind_resumo(v_p.inicio, v_p.fim),
    'make_or_buy_alertas', (SELECT coalesce(jsonb_agg(to_jsonb(m) - 'total_count' - 'produto_id'), '[]'::jsonb)
                            FROM public.fn_osr_ind_make_or_buy(v_p.inicio, v_p.fim, NULL, 0, 10) m WHERE m.alerta),
    'defeitos',     (SELECT coalesce(jsonb_agg(to_jsonb(d) - 'total_count' - 'defeito_id'), '[]'::jsonb)
                     FROM public.fn_osr_ind_defeitos(v_p.inicio, v_p.fim, NULL, 0, 10) d),
    'reincidencias', (SELECT coalesce(jsonb_agg(to_jsonb(r) - 'total_count' - 'ativo_id'), '[]'::jsonb)
                      FROM public.fn_osr_ind_reincidencias(v_p.inicio, v_p.fim, NULL, 0, 10) r),
    'tecnicos',     (SELECT coalesce(jsonb_agg(to_jsonb(t) - 'total_count' - 'tecnico_id'), '[]'::jsonb)
                     FROM public.fn_osr_ind_tecnicos(v_p.inicio, v_p.fim, NULL, 0, 10) t)
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 9. Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_ind_periodo(date, date)                                FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_itens(timestamptz, timestamptz)                    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_resumo(date, date)                                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_make_or_buy(date, date, text, integer, integer)    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_defeitos(date, date, text, integer, integer)       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_reincidencias(date, date, text, integer, integer)  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_ind_tecnicos(date, date, text, integer, integer)       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_resumo_executivo(date, date)                           FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_periodo(date, date)                               TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_itens(timestamptz, timestamptz)                   TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_resumo(date, date)                                TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_make_or_buy(date, date, text, integer, integer)   TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_defeitos(date, date, text, integer, integer)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_reincidencias(date, date, text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_ind_tecnicos(date, date, text, integer, integer)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_resumo_executivo(date, date)                          TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (executar manualmente, se necessário; nenhum dado é afetado):
-- BEGIN;
--   DROP FUNCTION IF EXISTS public.fn_osr_resumo_executivo(date, date);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_resumo(date, date);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_tecnicos(date, date, text, integer, integer);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_reincidencias(date, date, text, integer, integer);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_defeitos(date, date, text, integer, integer);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_make_or_buy(date, date, text, integer, integer);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_itens(timestamptz, timestamptz);
--   DROP FUNCTION IF EXISTS public.fn_osr_ind_periodo(date, date);
-- COMMIT;
-- =====================================================================
