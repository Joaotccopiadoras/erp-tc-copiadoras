-- =====================================================================
-- Migration: 20261221_osr_fase4_sem_garantia
-- Objetivo : retirar a garantia do Recondicionamento (o bloco "Campo e
--            Garantia" foi descartado da interface).
--   1. fn_osr_itens_campo_validar: deixa de preencher prazo_garantia_dias
--      com osr_parametros.garantia_padrao_dias nos itens novos.
--   2. fn_osr_payload_comprovante: sem a chave "garantia" nos itens
--      entregues (o Comprovante de Entrega não mostra mais "garantia
--      até"). Demais regras iguais (entrega parcial etc.).
--   3. fn_osr_preparar_notificacao: o bloco de itens entregues do e-mail
--      não traz mais "- garantia até DD/MM/AAAA".
--   As colunas (osr_itens.prazo_garantia_dias, osr_parametros.
--   garantia_padrao_dias) ficam no banco, sem uso; nenhum dado é alterado.
--   Mesmas assinaturas e SECURITY; CREATE OR REPLACE mantém os GRANTs.
-- Idempotente. DEPOIS: seção 1 de supabase/tests/osr_fase4_e6_check.sql.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Trigger dos campos do item, sem a garantia padrão
-- ---------------------------------------------------------------------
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
    -- (garantia padrão removida: o bloco de garantia foi descartado)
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

-- ---------------------------------------------------------------------
-- 2. Payload do Comprovante de Entrega, sem garantia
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

-- ---------------------------------------------------------------------
-- 3. Prévia da notificação ao cliente, sem "garantia até"
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_preparar_notificacao(p_ordem_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_evento       constant text := 'osr_notificar_cliente_email';
  v_o            public.osr_ordens%ROWTYPE;
  v_tz           constant text := 'America/Belem';
  v_numero       text;
  v_cliente      record;
  v_nome         text;
  v_email_crm    text;
  v_sugerido     text;
  v_empresa      text;
  v_conclusao    text;
  v_entregues    jsonb := '[]'::jsonb;
  v_descartados  jsonb := '[]'::jsonb;
  v_comp         jsonb;
  v_bloco_ent    text := '';
  v_bloco_desc   text := '';
  v_linha_comp   constant text := 'O comprovante de entrega, com as fotos dos itens, está disponível no link deste e-mail.';
  v_tpl_assunto  text;
  v_tpl_corpo    text;
  v_personal     boolean := false;
  v_valores      jsonb;
  v_ultimo       jsonb;
  v_ultimo_env   timestamptz;
  v_pendente     boolean;
  v_total        integer;
  v_bloqueio     text;
  v_item         jsonb;
BEGIN
  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  v_numero    := 'OSR-' || lpad(v_o.numero_osr::text, 6, '0');
  v_conclusao := to_char(v_o.data_conclusao AT TIME ZONE v_tz, 'DD/MM/YYYY');
  v_empresa   := coalesce(public.fn_osr_empresa_atual() ->> 'nome_fantasia', 'Equipe técnica');

  SELECT c.id, c.codigo_sequencial, coalesce(c.nome_fantasia, c.razao_social) AS nome, c.email
    INTO v_cliente
  FROM public.log_clientes c WHERE c.id = v_o.cliente_id;
  v_nome      := v_cliente.nome;
  v_email_crm := nullif(btrim(v_cliente.email), '');

  -- CRM pode guardar mais de um e-mail ("a@x.com; b@y.com"): sugere o primeiro válido
  SELECT lower(e) INTO v_sugerido
  FROM regexp_split_to_table(coalesce(v_email_crm, ''), '[;,[:space:]]+') WITH ORDINALITY AS t(e, n)
  WHERE public.fn_osr_email_valido(lower(e))
  ORDER BY n LIMIT 1;

  -- Envios anteriores (PENDENTE antigo, sem resposta há 10 min, não trava a OSR)
  SELECT count(*),
         bool_or(status_envio = 'PENDENTE' AND criado_em > now() - interval '10 minutes'),
         max(enviado_em) FILTER (WHERE status_envio = 'ENVIADO')
    INTO v_total, v_pendente, v_ultimo_env
  FROM public.osr_notificacoes WHERE ordem_id = p_ordem_id;

  SELECT jsonb_build_object('status_envio', n.status_envio, 'email_destinatario', n.email_destinatario,
                            'criado_em', n.criado_em, 'enviado_em', n.enviado_em, 'erro', n.erro)
    INTO v_ultimo
  FROM public.osr_notificacoes n WHERE n.ordem_id = p_ordem_id
  ORDER BY n.criado_em DESC LIMIT 1;

  v_bloqueio := CASE
    WHEN v_o.status <> 'Concluída' THEN 'O cliente só pode ser notificado com a OSR concluída.'
    WHEN v_o.cliente_id IS NULL THEN 'A OSR não tem cliente vinculado (estoque próprio).'
    WHEN coalesce(v_pendente, false) THEN 'Já existe um envio em andamento para esta OSR. Aguarde o resultado.'
  END;

  -- Resumo só com a OSR concluída (mesma seleção do comprovante, sem custos)
  IF v_o.status = 'Concluída' THEN
    v_comp := public.fn_osr_payload_comprovante(p_ordem_id);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'seq', i ->> 'seq', 'descricao', i ->> 'descricao', 'numero_serie', i ->> 'numero_serie') ORDER BY (i ->> 'seq')::int), '[]'::jsonb)
      INTO v_entregues
    FROM jsonb_array_elements(v_comp -> 'itens_entregues') i;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'seq', i ->> 'seq', 'descricao', i ->> 'descricao', 'numero_serie', i ->> 'numero_serie',
             'motivo', i ->> 'motivo') ORDER BY (i ->> 'seq')::int), '[]'::jsonb)
      INTO v_descartados
    FROM jsonb_array_elements(v_comp -> 'itens_descarte') i;
  END IF;

  IF jsonb_array_length(v_entregues) > 0 THEN
    v_bloco_ent := 'Itens entregues (' || jsonb_array_length(v_entregues) || '):';
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_entregues) LOOP
      v_bloco_ent := v_bloco_ent || E'\n- ' || (v_item ->> 'seq') || '. ' || (v_item ->> 'descricao')
                  || coalesce(' (nº de série ' || nullif(v_item ->> 'numero_serie', '') || ')', '');
    END LOOP;
  END IF;

  IF jsonb_array_length(v_descartados) > 0 THEN
    v_bloco_desc := 'Itens sem condições de recondicionamento (' || jsonb_array_length(v_descartados) || '):';
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_descartados) LOOP
      v_bloco_desc := v_bloco_desc || E'\n- ' || (v_item ->> 'seq') || '. ' || (v_item ->> 'descricao')
                   || coalesce(' (nº de série ' || nullif(v_item ->> 'numero_serie', '') || ')', '')
                   || ' - motivo: ' || (v_item ->> 'motivo');
    END LOOP;
  END IF;

  -- Modelo da empresa (Configurações > Gatilhos e Webhooks) ou o padrão
  SELECT t.assunto_template, t.corpo_template INTO v_tpl_assunto, v_tpl_corpo
  FROM public.sistema_email_templates t
  WHERE t.tenant_id = v_o.tenant_id AND t.evento = v_evento;
  v_personal := FOUND;
  IF NOT v_personal THEN
    v_tpl_assunto := public.fn_email_template_padrao(v_evento) ->> 'assunto';
    v_tpl_corpo   := public.fn_email_template_padrao(v_evento) ->> 'corpo';
  END IF;

  v_valores := jsonb_build_object(
    'cliente_nome',      coalesce(v_nome, 'cliente'),
    'ordem_numero',      v_numero,
    'data_conclusao',    coalesce(v_conclusao, '—'),
    'bloco_entregues',   v_bloco_ent,
    'bloco_descartados', v_bloco_desc,
    'empresa_nome',      v_empresa);

  RETURN jsonb_build_object(
    'ordem', jsonb_build_object(
      'id',             v_o.id,
      'numero',         v_numero,
      'status',         v_o.status,
      'data_conclusao', to_char(v_o.data_conclusao AT TIME ZONE v_tz, 'DD/MM/YYYY HH24:MI')),
    'cliente', CASE WHEN v_cliente.id IS NULL THEN NULL ELSE jsonb_build_object(
      'id',        v_cliente.id,
      'codigo',    lpad(coalesce(v_cliente.codigo_sequencial, 0)::text, 4, '0'),
      'nome',      v_nome,
      'email_crm', v_email_crm) END,
    'email_sugerido',         v_sugerido,
    'empresa',                v_empresa,
    'assunto',                left(regexp_replace(public.fn_email_template_renderizar(v_tpl_assunto, v_valores),
                                                  '\s+', ' ', 'g'), 200),
    'texto',                  public.fn_email_template_renderizar(v_tpl_corpo,
                                v_valores || jsonb_build_object('linha_comprovante', '')),
    'texto_com_comprovante',  public.fn_email_template_renderizar(v_tpl_corpo,
                                v_valores || jsonb_build_object('linha_comprovante', v_linha_comp)),
    'template_personalizado', v_personal,
    'resumo',                 jsonb_build_object('entregues', v_entregues, 'descartados', v_descartados),
    'comprovante', jsonb_build_object(
      'disponivel',   v_o.pdf_comprovante_url IS NOT NULL,
      'storage_path', v_o.pdf_comprovante_url,
      'gerado_em',    v_o.pdf_comprovante_gerado_em),
    'pode_enviar',            v_bloqueio IS NULL,
    'bloqueio',               v_bloqueio,
    'pendente',               coalesce(v_pendente, false),
    'exige_motivo',           v_ultimo_env IS NOT NULL,
    'ultimo_enviado_em',      v_ultimo_env,
    'ultimo',                 v_ultimo,
    'total_envios',           coalesce(v_total, 0)
  );
END;
$$;

COMMIT;

-- =====================================================================
-- ROLLBACK (executar manualmente, se necessário): reexecutar as
-- definições anteriores (blocos CREATE OR REPLACE isolados):
--   1. fn_osr_itens_campo_validar  -> 20261218_osr_fase4_e2_ost_garantia.sql
--   2. fn_osr_payload_comprovante  -> 20261220_osr_fase4_e3_comprovante_parcial.sql
--   3. fn_osr_preparar_notificacao -> 20261221_sistema_email_templates.sql
-- Nenhum dado precisa ser revertido.
-- =====================================================================
