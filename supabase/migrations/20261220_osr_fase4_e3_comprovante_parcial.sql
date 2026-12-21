-- =====================================================================
-- Migration: 20261220_osr_fase4_e3_comprovante_parcial
-- Objetivo : Comprovante de Entrega (via COMPROVANTE_ENTREGA) também em
--            OSR parcial. Incremental sobre a Entrega 3 da Fase 4.
--   - fn_osr_payload_comprovante (chamada por fn_osr_payload_pdf, que só
--     repassa a via; a trava "OSR Concluída" ficava aqui):
--       * recusa OSR Cancelada;
--       * exige pelo menos 1 item Concluído ou Descartado;
--       * itens Pendente / Em Andamento ficam de fora de itens_entregues,
--         itens_descarte e das fotos;
--       * novo campo entrega_parcial (OSR não Concluída ou com itens
--         pendentes) e totais.itens_pendentes; a declaração de
--         recebimento identifica a entrega parcial.
--   - fn_osr_registrar_pdf v4: mesma regra para gravar o comprovante.
-- Sem mudança de tabela, de assinatura nem de permissão (CREATE OR REPLACE
-- mantém os GRANTs da Entrega 3).
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e3_parcial_check.sql. A Edge Function
-- osr-n8n não muda.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. fn_osr_payload_comprovante (entrega parcial)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_payload_comprovante(p_ordem_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_o          public.osr_ordens%ROWTYPE;
  v_numero     text;
  v_versao     integer;
  v_tz         constant text := 'America/Belem';
  v_fmt        constant text := 'DD/MM/YYYY HH24:MI';
  v_fmt_data   constant text := 'DD/MM/YYYY';
  v_max_total  integer;
  v_max_item   constant integer := 4;
  v_cliente    jsonb;
  v_tecnico    jsonb;
  v_fotos      jsonb;
  v_entregues  jsonb;
  v_descarte   jsonb;
  v_gerais     jsonb;
  v_prontos    integer;
  v_pendentes  integer;
  v_parcial    boolean;
BEGIN
  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_o.status = 'Cancelada' THEN
    RAISE EXCEPTION 'O comprovante de entrega não pode ser gerado para uma OSR cancelada.' USING ERRCODE = 'P0001';
  END IF;

  -- Entrega parcial: basta 1 item Concluído ou Descartado; os demais ficam de fora
  SELECT count(*) FILTER (WHERE status IN ('Concluído', 'Descartado')),
         count(*) FILTER (WHERE status NOT IN ('Concluído', 'Descartado'))
    INTO v_prontos, v_pendentes
  FROM public.osr_itens WHERE ordem_id = p_ordem_id;
  IF v_prontos = 0 THEN
    RAISE EXCEPTION 'O comprovante de entrega exige pelo menos 1 item concluído ou descartado.' USING ERRCODE = 'P0001';
  END IF;
  v_parcial := v_o.status <> 'Concluída' OR v_pendentes > 0;

  v_numero := 'OSR-' || lpad(v_o.numero_osr::text, 6, '0');
  v_versao := v_o.pdf_versao + 1;
  SELECT max_fotos_comprovante INTO v_max_total FROM public.fn_osr_parametros();
  v_max_total := greatest(coalesce(v_max_total, 12), 1);

  SELECT jsonb_build_object('codigo',   lpad(coalesce(c.codigo_sequencial, 0)::text, 4, '0'),
                            'nome',     coalesce(c.nome_fantasia, c.razao_social),
                            'razao_social', c.razao_social,
                            'cnpj_cpf', c.cnpj_cpf,
                            'endereco', c.endereco,
                            'telefone', c.telefone)
    INTO v_cliente
  FROM public.log_clientes c WHERE c.id = v_o.cliente_id;
  v_cliente := coalesce(v_cliente, jsonb_build_object('codigo', '0000', 'nome', 'Estoque próprio'));

  SELECT jsonb_build_object('nome', t.nome, 'sigla', t.sigla_tecnico) INTO v_tecnico
  FROM public.rh_colaboradores t WHERE t.id = v_o.tecnico_id;

  -- Fotos escolhidas para o cliente
  WITH itens AS (
    SELECT i.id, row_number() OVER (ORDER BY i.criado_em, i.id) AS seq
    FROM public.osr_itens i WHERE i.ordem_id = p_ordem_id
  ),
  candidatas AS (
    SELECT an.id, an.item_id, an.storage_path, an.legenda, an.categoria, an.criado_em, it.seq,
           row_number() OVER (PARTITION BY an.item_id
                              ORDER BY (an.categoria = 'LAUDO_DESCARTE') DESC, an.criado_em, an.id) AS pos_item
    FROM public.osr_anexos an
    LEFT JOIN itens it ON it.id = an.item_id
    LEFT JOIN public.osr_itens ia ON ia.id = an.item_id
    WHERE an.ordem_id = p_ordem_id
      AND (an.item_id IS NULL OR ia.status IN ('Concluído', 'Descartado'))
      AND an.exibir_para_cliente
      AND an.categoria <> 'INTERNO'
      AND an.mime_type LIKE 'image/%'
  ),
  escolhidas AS (
    SELECT c.*,
           row_number() OVER (ORDER BY (c.categoria = 'LAUDO_DESCARTE') DESC, c.seq NULLS LAST, c.criado_em, c.id) AS pos_total
    FROM candidatas c
    WHERE c.pos_item <= v_max_item
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'anexo_id',     e.id,
           'item_id',      e.item_id,
           'storage_path', e.storage_path,
           'legenda',      e.legenda,
           'categoria',    e.categoria) ORDER BY e.seq NULLS LAST, e.pos_item), '[]'::jsonb)
    INTO v_fotos
  FROM escolhidas e
  WHERE e.pos_total <= v_max_total;

  -- Itens entregues (concluídos com sucesso)
  SELECT coalesce(jsonb_agg(x.obj ORDER BY x.seq), '[]'::jsonb) INTO v_entregues
  FROM (
    SELECT it.seq,
      jsonb_build_object(
        'seq',                 it.seq,
        'descricao',           coalesce(pf.nome, pr.nome, a.descricao, 'Item sem descrição'),
        'carcaca',             coalesce(pr.nome, a.descricao),
        'tipo_item',           a.tipo_item,
        'numero_serie',        btrim(a.numero_serie),
        'propriedade_carcaca', a.propriedade_carcaca,
        'servico_executado',   i.servico_executado,
        'laudo',               i.laudo,
        'data_conclusao',      to_char(i.data_conclusao AT TIME ZONE v_tz, v_fmt),
        'garantia', CASE WHEN i.prazo_garantia_dias IS NOT NULL THEN jsonb_build_object(
                      'dias', i.prazo_garantia_dias,
                      'ate',  to_char((i.data_conclusao AT TIME ZONE v_tz)::date + i.prazo_garantia_dias, v_fmt_data))
                    END,
        'fotos', (SELECT coalesce(jsonb_agg(f - 'item_id'), '[]'::jsonb)
                  FROM jsonb_array_elements(v_fotos) f WHERE f ->> 'item_id' = i.id::text)
      ) AS obj
    FROM (SELECT i2.id, row_number() OVER (ORDER BY i2.criado_em, i2.id) AS seq
          FROM public.osr_itens i2 WHERE i2.ordem_id = p_ordem_id) it
    JOIN public.osr_itens i          ON i.id = it.id
    JOIN public.osr_ativos a         ON a.id = i.ativo_id
    LEFT JOIN public.log_produtos pr ON pr.id = a.produto_id
    LEFT JOIN public.log_produtos pf ON pf.id = i.produto_final_id
    WHERE i.status = 'Concluído'
  ) x;

  -- Itens descartados (com o motivo e as fotos do laudo)
  SELECT coalesce(jsonb_agg(x.obj ORDER BY x.seq), '[]'::jsonb) INTO v_descarte
  FROM (
    SELECT it.seq,
      jsonb_build_object(
        'seq',                 it.seq,
        'descricao',           coalesce(pr.nome, a.descricao, 'Item sem descrição'),
        'tipo_item',           a.tipo_item,
        'numero_serie',        btrim(a.numero_serie),
        'propriedade_carcaca', a.propriedade_carcaca,
        'motivo',              coalesce(nullif(btrim(a.motivo_descarte), ''), nullif(btrim(i.laudo), ''), 'Sem condições de recondicionamento'),
        'condenado_triagem',   i.condenado_triagem,
        'data',                to_char(coalesce(i.data_conclusao, a.data_descarte) AT TIME ZONE v_tz, v_fmt),
        'fotos', (SELECT coalesce(jsonb_agg(f - 'item_id'), '[]'::jsonb)
                  FROM jsonb_array_elements(v_fotos) f WHERE f ->> 'item_id' = i.id::text)
      ) AS obj
    FROM (SELECT i2.id, row_number() OVER (ORDER BY i2.criado_em, i2.id) AS seq
          FROM public.osr_itens i2 WHERE i2.ordem_id = p_ordem_id) it
    JOIN public.osr_itens i          ON i.id = it.id
    JOIN public.osr_ativos a         ON a.id = i.ativo_id
    LEFT JOIN public.log_produtos pr ON pr.id = a.produto_id
    WHERE i.status = 'Descartado'
  ) x;

  SELECT coalesce(jsonb_agg(f - 'item_id'), '[]'::jsonb) INTO v_gerais
  FROM jsonb_array_elements(v_fotos) f WHERE f ->> 'item_id' IS NULL;

  RETURN jsonb_build_object(
    'evento',              'osr_gerar_pdf',
    'via',                 'COMPROVANTE_ENTREGA',
    'entrega_parcial',     v_parcial,
    'versao',              v_versao,
    'gerado_em',           to_char(now() AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS') || '-03:00',
    'gerado_em_formatado', to_char(now() AT TIME ZONE v_tz, v_fmt),
    'gerado_por',          auth.jwt() ->> 'email',
    'empresa',             public.fn_osr_empresa_atual(),
    'destino', jsonb_build_object(
      'bucket',       'osr-anexos',
      'storage_path', v_o.tenant_id::text || '/' || v_o.id::text || '/pdf/' || v_numero
                      || '-v' || v_versao || '-comprovante_entrega.pdf'),
    'ordem', jsonb_build_object(
      'id',             v_o.id,
      'numero',         v_numero,
      'status',         v_o.status,
      'data_abertura',  to_char(v_o.data_abertura AT TIME ZONE v_tz, v_fmt),
      'data_conclusao', to_char(v_o.data_conclusao AT TIME ZONE v_tz, v_fmt)),
    'cliente',          v_cliente,
    'tecnico',          v_tecnico,
    'itens_entregues',  v_entregues,
    'itens_descarte',   v_descarte,
    'fotos_gerais',     v_gerais,
    'fotos_config',     jsonb_build_object('max_total', v_max_total, 'max_por_item', v_max_item),
    'recebimento', jsonb_build_object(
      'titulo',     'Recebimento',
      'declaracao', CASE WHEN v_parcial THEN 'ENTREGA PARCIAL. ' ELSE '' END
                    || 'Declaro que recebi os itens relacionados neste comprovante, conferidos no ato da entrega, '
                    || 'e que fui informado do descarte dos itens sem condições de recondicionamento, '
                    || 'conforme os motivos e as fotos apresentados.'
                    || CASE WHEN v_parcial THEN ' Os demais itens da ordem seguem em recondicionamento.' ELSE '' END,
      'cliente',    v_cliente ->> 'nome',
      'campos',     jsonb_build_array('Nome legível', 'Documento (RG/CPF)', 'Data', 'Assinatura')),
    'totais', jsonb_build_object(
      'itens_entregues', jsonb_array_length(v_entregues),
      'itens_descarte',  jsonb_array_length(v_descarte),
      'itens_pendentes', v_pendentes,
      'fotos',           jsonb_array_length(v_fotos))
  );
END;
$$;

COMMENT ON FUNCTION public.fn_osr_payload_comprovante(uuid) IS
  'Payload do Comprovante de Entrega (via COMPROVANTE_ENTREGA de fn_osr_payload_pdf): OSR não cancelada com pelo menos 1 item Concluído/Descartado; entrega_parcial; sem custos, só fotos marcadas para o cliente.';

-- ---------------------------------------------------------------------
-- 2. fn_osr_registrar_pdf v4 (mesma assinatura e retorno)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_registrar_pdf(p_ordem_id uuid, p_via text, p_arquivo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_via       text := upper(btrim(coalesce(p_via, '')));
  v_arquivo   text := nullif(btrim(p_arquivo), '');
  v_tenant    uuid;
  v_status    text;
  v_versao    integer;
  v_retencao  integer;
  v_remover   jsonb;
BEGIN
  IF v_via NOT IN ('OPERACIONAL', 'GERENCIAL', 'COMPROVANTE_ENTREGA') THEN
    RAISE EXCEPTION 'Via inválida: use OPERACIONAL, GERENCIAL ou COMPROVANTE_ENTREGA.' USING ERRCODE = '22023';
  END IF;
  IF v_via = 'GERENCIAL' AND NOT public.fn_osr_pode_ver_custos() THEN
    RAISE EXCEPTION 'Sem permissão para a Via Gerencial (requer administrador ou acesso financeiro).' USING ERRCODE = '42501';
  END IF;
  IF v_arquivo IS NULL THEN
    RAISE EXCEPTION 'O servidor de PDF não devolveu o arquivo.' USING ERRCODE = '22023';
  END IF;

  SELECT tenant_id, status INTO v_tenant, v_status FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_via = 'COMPROVANTE_ENTREGA' THEN
    IF v_status = 'Cancelada' THEN
      RAISE EXCEPTION 'O comprovante de entrega não pode ser gerado para uma OSR cancelada.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.osr_itens
                   WHERE ordem_id = p_ordem_id AND status IN ('Concluído', 'Descartado')) THEN
      RAISE EXCEPTION 'O comprovante de entrega exige pelo menos 1 item concluído ou descartado.' USING ERRCODE = 'P0001';
    END IF;
  END IF;
  -- storage_path na pasta de PDFs da própria OSR, ou URL https absoluta
  IF v_arquivo !~* '^https://'
     AND v_arquivo NOT LIKE v_tenant::text || '/' || p_ordem_id::text || '/pdf/%' THEN
    RAISE EXCEPTION 'Caminho do PDF fora da pasta da OSR.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.osr_ordens
  SET pdf_url                   = CASE WHEN v_via = 'OPERACIONAL' THEN v_arquivo ELSE pdf_url END,
      pdf_gerado_em             = CASE WHEN v_via = 'OPERACIONAL' THEN now() ELSE pdf_gerado_em END,
      pdf_gerencial_url         = CASE WHEN v_via = 'GERENCIAL' THEN v_arquivo ELSE pdf_gerencial_url END,
      pdf_gerencial_gerado_em   = CASE WHEN v_via = 'GERENCIAL' THEN now() ELSE pdf_gerencial_gerado_em END,
      pdf_comprovante_url       = CASE WHEN v_via = 'COMPROVANTE_ENTREGA' THEN v_arquivo ELSE pdf_comprovante_url END,
      pdf_comprovante_gerado_em = CASE WHEN v_via = 'COMPROVANTE_ENTREGA' THEN now() ELSE pdf_comprovante_gerado_em END,
      pdf_versao                = pdf_versao + 1
  WHERE id = p_ordem_id
  RETURNING pdf_versao INTO v_versao;

  INSERT INTO public.osr_pdf_versoes (tenant_id, ordem_id, via, versao, storage_path)
  VALUES (v_tenant, p_ordem_id, v_via, v_versao, v_arquivo)
  ON CONFLICT (ordem_id, versao) DO UPDATE
    SET via = EXCLUDED.via, storage_path = EXCLUDED.storage_path, gerado_em = now(), removido_em = NULL;

  -- Retenção: mantém as N versões mais recentes desta via
  SELECT retencao_pdfs INTO v_retencao FROM public.fn_osr_parametros();
  WITH excedentes AS (
    SELECT id
    FROM public.osr_pdf_versoes
    WHERE ordem_id = p_ordem_id AND via = v_via AND removido_em IS NULL
    ORDER BY versao DESC
    OFFSET greatest(coalesce(v_retencao, 3), 1)
  ),
  marcadas AS (
    UPDATE public.osr_pdf_versoes v
    SET removido_em = now(), removido_motivo = 'Retenção: mantidas as ' || coalesce(v_retencao, 3) || ' versões mais recentes'
    FROM excedentes e
    WHERE v.id = e.id
    RETURNING v.storage_path
  )
  SELECT coalesce(jsonb_agg(storage_path) FILTER (WHERE storage_path !~* '^https?://'), '[]'::jsonb)
    INTO v_remover
  FROM marcadas;

  RETURN jsonb_build_object('via', v_via, 'versao', v_versao, 'arquivo', v_arquivo, 'remover', v_remover);
END;
$$;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual): volta a exigir OSR Concluída
--   Reaplique as seções 3 (fn_osr_payload_comprovante) e 4
--   (fn_osr_registrar_pdf v3) de 20261218_osr_fase4_e3_comprovante_orcamento.sql.
--   Comprovantes parciais já gerados continuam no histórico.
-- =====================================================================
