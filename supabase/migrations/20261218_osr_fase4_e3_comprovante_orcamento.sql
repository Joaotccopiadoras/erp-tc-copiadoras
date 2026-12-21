-- =====================================================================
-- Migration: 20261218_osr_fase4_e3_comprovante_orcamento
-- Objetivo : Fase 4 / Entrega 3 do Recondicionamento (OSR): anexos para
--            o cliente, Comprovante de Entrega e Encaminhamento Comercial.
--            Incremental sobre as Fases 1–3 e as Entregas 1 e 2 da Fase 4.
--   1. osr_arquivos_remover: lixeira de arquivos do bucket osr-anexos.
--      Alimentada por triggers (anexo excluído, PDF removido pela retenção,
--      versão de PDF apagada); a Edge Function osr-n8n esvazia a fila e
--      varre arquivos órfãos da pasta da OSR
--   2. osr_ordens: pdf_comprovante_url / pdf_comprovante_gerado_em
--      (liberados no bloqueio de OSR finalizada)
--   3. fn_osr_payload_comprovante + fn_osr_payload_pdf v2: 3ª via
--      COMPROVANTE_ENTREGA (só OSR Concluída, itens entregues e
--      descartados, fotos marcadas para o cliente, sem nenhum custo,
--      bloco de recebimento)
--   4. fn_osr_registrar_pdf v3: aceita COMPROVANTE_ENTREGA
--   5. com_pedidos_venda.documento_ref (ex.: OSR-000123)
--   6. fn_osr_gerar_orcamento: orçamento no Comercial para carcaças do
--      CLIENTE; grava orcamento_id, valor_orcado e status_faturamento
--      'A Faturar' na OSR. O custo real nunca vai para o orçamento.
--
-- Risco registrado (não alterado aqui): com_pedidos_venda e
-- com_pedidos_venda_itens não têm RLS nem tenant_id (ERP legado).
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e3_check.sql e republicar a Edge
-- Function osr-n8n (npx supabase functions deploy osr-n8n).
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Lixeira de arquivos (osr_arquivos_remover)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_arquivos_remover (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid NOT NULL REFERENCES public.empresas_saas(id),
  bucket        text NOT NULL DEFAULT 'osr-anexos',
  storage_path  text NOT NULL,
  origem        text NOT NULL,
  motivo        text,
  criado_em     timestamptz NOT NULL DEFAULT now(),
  criado_por    text DEFAULT (auth.jwt() ->> 'email'),
  tentativas    integer NOT NULL DEFAULT 0,
  ultimo_erro   text,
  removido_em   timestamptz,
  CONSTRAINT osr_arquivos_remover_bucket_chk CHECK (bucket = 'osr-anexos'),
  CONSTRAINT osr_arquivos_remover_origem_chk CHECK (origem IN ('osr_anexos', 'osr_pdf_versoes')),
  CONSTRAINT osr_arquivos_remover_path_chk   CHECK (split_part(storage_path, '/', 1) = tenant_id::text),
  CONSTRAINT osr_arquivos_remover_uk         UNIQUE (bucket, storage_path)
);

CREATE INDEX IF NOT EXISTS osr_arquivos_remover_pendentes_idx
  ON public.osr_arquivos_remover (tenant_id, criado_em) WHERE removido_em IS NULL;

COMMENT ON TABLE public.osr_arquivos_remover IS
  'Fila de arquivos a apagar do bucket osr-anexos. Escrita só por triggers; esvaziada pela Edge Function osr-n8n (acao limpar_arquivos).';

ALTER TABLE public.osr_arquivos_remover ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS osr_arquivos_remover_select ON public.osr_arquivos_remover;
CREATE POLICY osr_arquivos_remover_select ON public.osr_arquivos_remover
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual());
-- Sem INSERT/UPDATE/DELETE para usuários: entra por trigger e sai por
-- fn_osr_arquivos_registrar_resultado.
REVOKE ALL ON public.osr_arquivos_remover FROM anon;
REVOKE ALL ON public.osr_arquivos_remover FROM authenticated;
GRANT SELECT ON public.osr_arquivos_remover TO authenticated;

-- Enfileira o arquivo do registro apagado / removido pela retenção.
-- DEFINER: a fila não aceita escrita direta dos usuários.
CREATE OR REPLACE FUNCTION public.fn_osr_arquivos_enfileirar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_motivo text;
BEGIN
  IF TG_TABLE_NAME = 'osr_anexos' THEN
    v_motivo := 'Anexo excluído';
  ELSIF TG_OP = 'DELETE' THEN
    -- Versão já removida pela retenção: o arquivo já está na fila
    IF OLD.removido_em IS NOT NULL THEN
      RETURN OLD;
    END IF;
    v_motivo := 'Versão de PDF apagada';
  ELSE
    -- UPDATE em osr_pdf_versoes: só quando a retenção marca a versão
    IF NOT (OLD.removido_em IS NULL AND NEW.removido_em IS NOT NULL) THEN
      RETURN NEW;
    END IF;
    v_motivo := coalesce(NEW.removido_motivo, 'Retenção de PDFs');
  END IF;

  IF OLD.storage_path !~* '^https?://' AND split_part(OLD.storage_path, '/', 1) = OLD.tenant_id::text THEN
    INSERT INTO public.osr_arquivos_remover (tenant_id, storage_path, origem, motivo)
    VALUES (OLD.tenant_id, OLD.storage_path, TG_TABLE_NAME, v_motivo)
    ON CONFLICT (bucket, storage_path) DO UPDATE
      SET removido_em = NULL, tentativas = 0, ultimo_erro = NULL, motivo = EXCLUDED.motivo;
  END IF;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DROP TRIGGER IF EXISTS trg_osr_anexos_lixeira ON public.osr_anexos;
CREATE TRIGGER trg_osr_anexos_lixeira
  AFTER DELETE ON public.osr_anexos
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_arquivos_enfileirar();

DROP TRIGGER IF EXISTS trg_osr_pdf_versoes_lixeira ON public.osr_pdf_versoes;
CREATE TRIGGER trg_osr_pdf_versoes_lixeira
  AFTER UPDATE OF removido_em OR DELETE ON public.osr_pdf_versoes
  FOR EACH ROW EXECUTE FUNCTION public.fn_osr_arquivos_enfileirar();

-- Resultado do esvaziamento (chamado pela Edge Function com o JWT do
-- usuário): só toca a fila da própria empresa.
CREATE OR REPLACE FUNCTION public.fn_osr_arquivos_registrar_resultado(
  p_removidos uuid[],
  p_falhas    jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant    uuid := public.fn_tenant_atual();
  v_removidos integer := 0;
  v_falhas    integer := 0;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Usuário sem empresa definida.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.osr_arquivos_remover
  SET removido_em = now(), ultimo_erro = NULL
  WHERE id = ANY (coalesce(p_removidos, '{}'::uuid[]))
    AND tenant_id = v_tenant
    AND removido_em IS NULL;
  GET DIAGNOSTICS v_removidos = ROW_COUNT;

  UPDATE public.osr_arquivos_remover a
  SET tentativas = a.tentativas + 1,
      ultimo_erro = left(f.erro, 500)
  FROM jsonb_to_recordset(coalesce(p_falhas, '[]'::jsonb)) AS f(id uuid, erro text)
  WHERE a.id = f.id AND a.tenant_id = v_tenant AND a.removido_em IS NULL;
  GET DIAGNOSTICS v_falhas = ROW_COUNT;

  RETURN jsonb_build_object('removidos', v_removidos, 'falhas', v_falhas);
END;
$$;

-- ---------------------------------------------------------------------
-- 2. osr_ordens: Comprovante de Entrega
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ordens
  ADD COLUMN IF NOT EXISTS pdf_comprovante_url       text,
  ADD COLUMN IF NOT EXISTS pdf_comprovante_gerado_em timestamptz;

COMMENT ON COLUMN public.osr_ordens.pdf_comprovante_url IS
  'Comprovante de Entrega (3ª via, para o cliente): storage_path no bucket osr-anexos ou URL.';

-- Bloqueio de OSR finalizada (mesma regra da Entrega 2 + comprovante)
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
                                   'pdf_comprovante_url', 'pdf_comprovante_gerado_em',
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
-- 3. Comprovante de Entrega (3ª via)
--    Só OSR Concluída. Sem nenhum valor de custo. Fotos: apenas imagens
--    marcadas exibir_para_cliente (nunca INTERNO), no máximo 4 por item
--    (e 4 da OSR inteira) e osr_parametros.max_fotos_comprovante no
--    total; laudos de descarte têm prioridade. A Edge Function acrescenta
--    a URL assinada de cada foto antes de enviar ao n8n.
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
BEGIN
  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_o.status <> 'Concluída' THEN
    RAISE EXCEPTION 'O comprovante de entrega só pode ser gerado com a OSR concluída.' USING ERRCODE = 'P0001';
  END IF;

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
    WHERE an.ordem_id = p_ordem_id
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
      'declaracao', 'Declaro que recebi os itens relacionados neste comprovante, conferidos no ato da entrega, '
                    || 'e que fui informado do descarte dos itens sem condições de recondicionamento, '
                    || 'conforme os motivos e as fotos apresentados.',
      'cliente',    v_cliente ->> 'nome',
      'campos',     jsonb_build_array('Nome legível', 'Documento (RG/CPF)', 'Data', 'Assinatura')),
    'totais', jsonb_build_object(
      'itens_entregues', jsonb_array_length(v_entregues),
      'itens_descarte',  jsonb_array_length(v_descarte),
      'fotos',           jsonb_array_length(v_fotos))
  );
END;
$$;

COMMENT ON FUNCTION public.fn_osr_payload_comprovante(uuid) IS
  'Payload do Comprovante de Entrega (via COMPROVANTE_ENTREGA de fn_osr_payload_pdf): sem custos, só fotos marcadas para o cliente.';

-- fn_osr_payload_pdf v2: idêntica à da Fase 3 (seção 6.7) para
-- OPERACIONAL e GERENCIAL; COMPROVANTE_ENTREGA delega ao payload acima.
CREATE OR REPLACE FUNCTION public.fn_osr_payload_pdf(p_ordem_id uuid, p_via text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_via        text := upper(btrim(coalesce(p_via, '')));
  v_gerencial  boolean;
  v_o          public.osr_ordens%ROWTYPE;
  v_numero     text;
  v_versao     integer;
  v_tz         constant text := 'America/Belem';
  v_fmt        constant text := 'DD/MM/YYYY HH24:MI';
  v_cliente    jsonb;
  v_tecnico    jsonb;
  v_req        text;
  v_itens      jsonb;
  v_totais     jsonb;
  v_ct         record;
BEGIN
  IF v_via NOT IN ('OPERACIONAL', 'GERENCIAL', 'COMPROVANTE_ENTREGA') THEN
    RAISE EXCEPTION 'Via inválida: use OPERACIONAL, GERENCIAL ou COMPROVANTE_ENTREGA.' USING ERRCODE = '22023';
  END IF;
  -- 3ª via (para o cliente): payload próprio, sem custos
  IF v_via = 'COMPROVANTE_ENTREGA' THEN
    RETURN public.fn_osr_payload_comprovante(p_ordem_id);
  END IF;
  v_gerencial := v_via = 'GERENCIAL';
  IF v_gerencial AND NOT public.fn_osr_pode_ver_custos() THEN
    RAISE EXCEPTION 'Sem permissão para a Via Gerencial (requer administrador ou acesso financeiro).' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;

  v_numero := 'OSR-' || lpad(v_o.numero_osr::text, 6, '0');
  v_versao := v_o.pdf_versao + 1;

  SELECT jsonb_build_object('codigo', lpad(coalesce(c.codigo_sequencial, 0)::text, 4, '0'),
                            'nome', coalesce(c.nome_fantasia, c.razao_social),
                            'cnpj_cpf', c.cnpj_cpf)
    INTO v_cliente
  FROM public.log_clientes c WHERE c.id = v_o.cliente_id;
  v_cliente := coalesce(v_cliente, jsonb_build_object('codigo', '0000', 'nome', 'Estoque próprio', 'cnpj_cpf', null));

  SELECT jsonb_build_object('nome', t.nome, 'sigla', t.sigla_tecnico) INTO v_tecnico
  FROM public.rh_colaboradores t WHERE t.id = v_o.tecnico_id;

  SELECT concat_ws(' · ', r.produto_texto || ' (x' || trim_scale(r.quantidade) || ')', r.colaborador_nome, r.setor_solicitante)
    INTO v_req
  FROM public.log_requisicoes r WHERE r.id = v_o.requisicao_id;

  SELECT coalesce(jsonb_agg(x.obj ORDER BY x.seq), '[]'::jsonb) INTO v_itens
  FROM (
    SELECT
      row_number() OVER (ORDER BY i.criado_em, i.id) AS seq,
      jsonb_build_object(
        'seq',                 row_number() OVER (ORDER BY i.criado_em, i.id),
        'descricao',           coalesce(pr.nome, a.descricao, 'Item sem descrição'),
        'tipo_item',           a.tipo_item,
        'numero_serie',        btrim(a.numero_serie),
        'numero_serie_original', a.numero_serie_original,
        'propriedade_carcaca', a.propriedade_carcaca,
        'defeito',             concat_ws(' — ', d.descricao, nullif(btrim(i.defeito_relatado), '')),
        'servico_executado',   i.servico_executado,
        'laudo',               i.laudo,
        'observacoes_tecnicas', i.observacoes_tecnicas,
        'status',              i.status,
        'motivo_descarte',     CASE WHEN i.status = 'Descartado' THEN a.motivo_descarte END,
        'data_conclusao',      to_char(i.data_conclusao AT TIME ZONE v_tz, v_fmt),
        'tempo_real_min',      ci.tempo_real_min,
        'insumos',             coalesce(ins.resumo, '[]'::jsonb),
        'estoque', jsonb_build_object(
                     'movimentado',   i.estoque_movimentado_em IS NOT NULL,
                     'carcaca',       CASE WHEN i.estoque_movimentado_em IS NOT NULL THEN pr.nome END,
                     'produto_final', pf.nome)
      )
      || CASE WHEN v_gerencial THEN jsonb_build_object(
           'custos', jsonb_build_object(
             'insumos',         ci.custo_insumos,
             'mao_obra',        ci.custo_mao_obra,
             'real',            ci.custo_real,
             'oportunidade',    ci.custo_oportunidade,
             'carcaca',         i.custo_carcaca,
             'parcial',         ci.custo_parcial,
             'insumos_detalhe', coalesce(ins.detalhe, '[]'::jsonb)))
         ELSE '{}'::jsonb END AS obj
    FROM public.osr_itens i
    JOIN public.osr_ativos a              ON a.id = i.ativo_id
    LEFT JOIN public.log_produtos pr      ON pr.id = a.produto_id
    LEFT JOIN public.log_produtos pf      ON pf.id = i.produto_final_id
    LEFT JOIN public.osr_defeitos d       ON d.id = i.defeito_id
    LEFT JOIN public.vw_osr_custos_itens ci ON ci.item_id = i.id
    LEFT JOIN LATERAL (
      SELECT
        jsonb_agg(jsonb_build_object('produto', g.nome, 'quantidade', trim_scale(g.qtd), 'unidade', g.unidade_medida)
                  ORDER BY g.nome) AS resumo,
        jsonb_agg(jsonb_build_object('produto', g.nome, 'quantidade', trim_scale(g.qtd), 'unidade', g.unidade_medida,
                                     'custo_unitario', round(g.custo / nullif(g.qtd, 0), 4),
                                     'custo_total', round(g.custo, 2))
                  ORDER BY g.nome) AS detalhe
      FROM (
        SELECT p.nome, ii.unidade_medida, sum(ii.quantidade) AS qtd, sum(ii.custo_total) AS custo
        FROM public.osr_itens_insumos ii
        JOIN public.log_produtos p ON p.id = ii.produto_id
        WHERE ii.item_id = i.id
        GROUP BY p.nome, ii.unidade_medida
      ) g
    ) ins ON true
    WHERE i.ordem_id = p_ordem_id
  ) x;

  SELECT * INTO v_ct FROM public.vw_osr_custos_ordens WHERE ordem_id = p_ordem_id;

  v_totais := jsonb_build_object('itens', coalesce(v_ct.total_itens, 0), 'tempo_real_min', coalesce(v_ct.tempo_real_min, 0))
    || CASE WHEN v_gerencial THEN jsonb_build_object(
         'custos', jsonb_build_object(
           'insumos',      coalesce(v_ct.custo_insumos, 0),
           'mao_obra',     coalesce(v_ct.custo_mao_obra, 0),
           'real',         coalesce(v_ct.custo_real, 0),
           'oportunidade', coalesce(v_ct.custo_oportunidade, 0),
           'carcacas',     coalesce(v_ct.custo_carcacas, 0),
           'parcial',      coalesce(v_ct.custo_parcial, false)))
       ELSE '{}'::jsonb END;

  RETURN jsonb_build_object(
    'evento',              'osr_gerar_pdf',
    'via',                 v_via,
    'versao',              v_versao,
    'gerado_em',           to_char(now() AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS') || '-03:00',
    'gerado_em_formatado', to_char(now() AT TIME ZONE v_tz, v_fmt),
    'gerado_por',          auth.jwt() ->> 'email',
    'empresa',             public.fn_osr_empresa_atual(),
    'destino', jsonb_build_object(
      'bucket',       'osr-anexos',
      'storage_path', v_o.tenant_id::text || '/' || v_o.id::text || '/pdf/' || v_numero
                      || '-v' || v_versao || '-' || lower(v_via) || '.pdf'),
    'ordem', jsonb_build_object(
      'id',                   v_o.id,
      'numero',               v_numero,
      'status',               v_o.status,
      'prioridade',           v_o.prioridade,
      'origem',               v_o.origem,
      'data_abertura',        to_char(v_o.data_abertura AT TIME ZONE v_tz, v_fmt),
      'data_inicio',          to_char(v_o.data_inicio AT TIME ZONE v_tz, v_fmt),
      'data_conclusao',       to_char(v_o.data_conclusao AT TIME ZONE v_tz, v_fmt),
      'observacoes',          v_o.observacoes,
      'observacoes_tecnicas', v_o.observacoes_tecnicas,
      'motivo_cancelamento',  v_o.motivo_cancelamento,
      'requisicao_ref',       v_req),
    'cliente',             v_cliente,
    'tecnico',             v_tecnico,
    'itens',               v_itens,
    'totais',              v_totais
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 4. fn_osr_registrar_pdf v3 (mesma assinatura e retorno da v2)
--    + COMPROVANTE_ENTREGA (exige OSR Concluída). A retenção marca
--    removido_em e o trigger da lixeira enfileira o arquivo; "remover"
--    continua no retorno por compatibilidade.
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
  IF v_via = 'COMPROVANTE_ENTREGA' AND v_status <> 'Concluída' THEN
    RAISE EXCEPTION 'O comprovante de entrega só pode ser gerado com a OSR concluída.' USING ERRCODE = 'P0001';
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

-- ---------------------------------------------------------------------
-- 5. com_pedidos_venda.documento_ref
-- ---------------------------------------------------------------------
ALTER TABLE public.com_pedidos_venda ADD COLUMN IF NOT EXISTS documento_ref text;
CREATE INDEX IF NOT EXISTS com_pedidos_venda_documento_ref_idx
  ON public.com_pedidos_venda (documento_ref) WHERE documento_ref IS NOT NULL;
COMMENT ON COLUMN public.com_pedidos_venda.documento_ref IS
  'Documento de origem do orçamento (ex.: OSR-000123 do Recondicionamento).';

-- ---------------------------------------------------------------------
-- 6. fn_osr_gerar_orcamento
--    p_itens : [{item_id, valor, descricao?}]  (só carcaças do CLIENTE)
--    p_opcoes: {validade_dias (1–180, padrão 15), condicao_pagamento, observacoes}
--    Cria o orçamento (status 'Orçamento') em com_pedidos_venda com linhas
--    de serviço (sem produto: não baixa estoque ao faturar) e liga à OSR.
--    Não lê nem grava nenhum custo: o preço é o informado pelo usuário.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_gerar_orcamento(
  p_ordem_id uuid,
  p_itens    jsonb,
  p_opcoes   jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_o             public.osr_ordens%ROWTYPE;
  v_numero        text;
  v_opcoes        jsonb := coalesce(p_opcoes, '{}'::jsonb);
  v_validade      integer;
  v_condicao      text := nullif(btrim(v_opcoes ->> 'condicao_pagamento'), '');
  v_obs           text := nullif(btrim(v_opcoes ->> 'observacoes'), '');
  v_hoje          date := (now() AT TIME ZONE 'America/Belem')::date;
  v_cliente_nome  text;
  v_total         numeric(12,2);
  v_qtd           integer;
  v_pedido_id     uuid;
  v_numero_ped    integer;
  v_existente     integer;
  r               record;
BEGIN
  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'Selecione ao menos um item para o orçamento.' USING ERRCODE = '22023';
  END IF;
  v_validade := coalesce(nullif(v_opcoes ->> 'validade_dias', '')::numeric::integer, 15);
  IF v_validade NOT BETWEEN 1 AND 180 THEN
    RAISE EXCEPTION 'A validade do orçamento deve ficar entre 1 e 180 dias.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_o.status = 'Cancelada' THEN
    RAISE EXCEPTION 'OSR cancelada não pode ser encaminhada ao Comercial.' USING ERRCODE = 'P0001';
  END IF;
  IF v_o.orcamento_id IS NOT NULL THEN
    SELECT numero_pedido INTO v_existente FROM public.com_pedidos_venda WHERE id = v_o.orcamento_id;
    RAISE EXCEPTION 'Esta OSR já foi encaminhada ao Comercial (orçamento PED-%).', lpad(coalesce(v_existente, 0)::text, 4, '0')
      USING ERRCODE = 'P0001';
  END IF;
  IF v_o.cliente_id IS NULL THEN
    RAISE EXCEPTION 'Defina o cliente da OSR antes de gerar o orçamento.' USING ERRCODE = 'P0001';
  END IF;

  v_numero := 'OSR-' || lpad(v_o.numero_osr::text, 6, '0');

  IF (SELECT count(*) - count(DISTINCT e ->> 'item_id') FROM jsonb_array_elements(p_itens) e) > 0 THEN
    RAISE EXCEPTION 'Há item repetido no orçamento.' USING ERRCODE = '22023';
  END IF;

  FOR r IN
    SELECT (e ->> 'item_id')::uuid      AS item_id,
           (e ->> 'valor')::numeric     AS valor,
           i.id                         AS existe,
           a.propriedade_carcaca
    FROM jsonb_array_elements(p_itens) e
    LEFT JOIN public.osr_itens i  ON i.id = (e ->> 'item_id')::uuid AND i.ordem_id = p_ordem_id
    LEFT JOIN public.osr_ativos a ON a.id = i.ativo_id
  LOOP
    IF r.existe IS NULL THEN
      RAISE EXCEPTION 'Item do orçamento não pertence a esta OSR.' USING ERRCODE = '22023';
    END IF;
    IF r.propriedade_carcaca IS DISTINCT FROM 'CLIENTE' THEN
      RAISE EXCEPTION 'Só itens com carcaça do cliente geram orçamento. Carcaça da empresa segue para estoque, locação ou revenda.'
        USING ERRCODE = 'P0001';
    END IF;
    IF r.valor IS NULL OR round(r.valor, 2) <= 0 THEN
      RAISE EXCEPTION 'Informe um valor maior que zero para cada item do orçamento.' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  SELECT sum(round((e ->> 'valor')::numeric, 2)), count(*)
    INTO v_total, v_qtd
  FROM jsonb_array_elements(p_itens) e;

  SELECT coalesce(c.nome_fantasia, c.razao_social) INTO v_cliente_nome
  FROM public.log_clientes c WHERE c.id = v_o.cliente_id;

  INSERT INTO public.com_pedidos_venda (
    cliente_id, cliente_nome, data_emissao, validade_orcamento, status,
    valor_subtotal, valor_desconto, valor_frete, valor_total,
    condicao_pagamento, observacoes, documento_ref)
  VALUES (
    v_o.cliente_id, v_cliente_nome, v_hoje, v_hoje + v_validade, 'Orçamento',
    v_total, 0, 0, v_total,
    v_condicao, concat_ws(E'\n', 'Origem: ' || v_numero || ' (Recondicionamento)', v_obs), v_numero)
  RETURNING id, numero_pedido INTO v_pedido_id, v_numero_ped;

  INSERT INTO public.com_pedidos_venda_itens (pedido_id, produto_id, produto_nome, quantidade, preco_unitario, total_item)
  SELECT v_pedido_id,
         NULL,
         left(coalesce(
           nullif(btrim(e.obj ->> 'descricao'), ''),
           'Recondicionamento — ' || coalesce(pr.nome, a.descricao, 'item')
             || CASE WHEN nullif(btrim(a.numero_serie), '') IS NOT NULL THEN ' (S/N ' || btrim(a.numero_serie) || ')' ELSE '' END
         ), 300),
         1,
         round((e.obj ->> 'valor')::numeric, 2),
         round((e.obj ->> 'valor')::numeric, 2)
  FROM jsonb_array_elements(p_itens) WITH ORDINALITY AS e(obj, ord)
  JOIN public.osr_itens i          ON i.id = (e.obj ->> 'item_id')::uuid
  JOIN public.osr_ativos a         ON a.id = i.ativo_id
  LEFT JOIN public.log_produtos pr ON pr.id = a.produto_id
  ORDER BY e.ord;

  UPDATE public.osr_ordens
  SET orcamento_id       = v_pedido_id,
      valor_orcado       = v_total,
      status_faturamento = 'A Faturar'
  WHERE id = p_ordem_id;

  RETURN jsonb_build_object(
    'pedido_id',     v_pedido_id,
    'numero_pedido', v_numero_ped,
    'documento',     'PED-' || lpad(v_numero_ped::text, 4, '0'),
    'documento_ref', v_numero,
    'valor_total',   v_total,
    'itens',         v_qtd
  );
END;
$$;

-- ---------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_arquivos_enfileirar()                         FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_osr_arquivos_registrar_resultado(uuid[], jsonb)   FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_payload_comprovante(uuid)                     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_payload_pdf(uuid, text)                       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_gerar_orcamento(uuid, jsonb, jsonb)           FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_arquivos_registrar_resultado(uuid[], jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_payload_comprovante(uuid)                   TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_payload_pdf(uuid, text)                     TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_registrar_pdf(uuid, text, text)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_gerar_orcamento(uuid, jsonb, jsonb)         TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência)
--   BEGIN;
--   DROP FUNCTION IF EXISTS public.fn_osr_gerar_orcamento(uuid, jsonb, jsonb);
--   -- Orçamentos já criados continuam no Comercial; para desligar da OSR:
--   -- UPDATE public.osr_ordens SET orcamento_id = NULL, valor_orcado = NULL,
--   --        status_faturamento = 'Não Faturar' WHERE orcamento_id IS NOT NULL;
--   DROP INDEX IF EXISTS public.com_pedidos_venda_documento_ref_idx;
--   ALTER TABLE public.com_pedidos_venda DROP COLUMN IF EXISTS documento_ref;
--   -- 4 e 3: reaplique fn_osr_registrar_pdf (seção 6) de 20261218_osr_fase4_e1_seguranca.sql
--   --        e fn_osr_payload_pdf (seção 6.7) de 20261217_osr_fase3.sql
--   DROP FUNCTION IF EXISTS public.fn_osr_payload_comprovante(uuid);
--   -- 2: reaplique fn_osr_bloquear_edicao_finalizada (seção 4) de 20261218_osr_fase4_e2_ost_garantia.sql
--   ALTER TABLE public.osr_ordens
--     DROP COLUMN IF EXISTS pdf_comprovante_gerado_em,
--     DROP COLUMN IF EXISTS pdf_comprovante_url;
--   -- 1: antes, esvazie a fila (Edge Function osr-n8n, acao limpar_arquivos)
--   DROP TRIGGER  IF EXISTS trg_osr_pdf_versoes_lixeira ON public.osr_pdf_versoes;
--   DROP TRIGGER  IF EXISTS trg_osr_anexos_lixeira ON public.osr_anexos;
--   DROP FUNCTION IF EXISTS public.fn_osr_arquivos_registrar_resultado(uuid[], jsonb);
--   DROP FUNCTION IF EXISTS public.fn_osr_arquivos_enfileirar();
--   DROP TABLE    IF EXISTS public.osr_arquivos_remover;
--   COMMIT;
-- =====================================================================
