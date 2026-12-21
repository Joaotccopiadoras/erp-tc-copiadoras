-- =====================================================================
-- Migration: 20261222_log_fase1_e0_faxina
-- Objetivo : Logística / Fase 1 / Entrega 0 — auditoria e faxina segura
--            antes do novo Catálogo e dos Locais de Estoque (E1).
--
--   1. Nome do produto guardado em texto antes de desvincular o catálogo:
--      osr_itens_insumos.produto_nome e osr_itens.produto_final_nome;
--      produto_id passa a aceitar NULL em osr_itens_insumos e
--      osr_bancada_lotes (só acrescenta; não remove nada).
--   2. Bloco único (DO), tudo em memória:
--      * checagens: existe exatamente uma OSR-000024 (a única OSR real) e
--        nenhuma tabela fora do OSR/estoque legado referencia log_produtos
--        com dados (Comercial, Compras, Produção, OST, equipamentos,
--        saldos/séries): a lista com as contagens sai no erro;
--      * retrato da OSR-000024, desvínculo do catálogo, limpeza dos dados
--        de teste e conferência antes x depois.
--      Se falhar, o bloco inteiro é desfeito e o script para antes de
--      remover qualquer função, coluna ou tabela.
--   3. OSR deixa de depender das colunas descartadas no polimento:
--      fn_osr_abrir_ordem e fn_osr_payload_pdf sem prioridade;
--      fn_osr_payload_pdf/fn_osr_payload_comprovante usam o nome guardado
--      quando o produto não existir mais; fn_osr_bloquear_edicao_finalizada
--      sem os campos de campo/garantia/destino; vw_osr_ordens_busca sem
--      prioridade; vw_osr_vinculos_ost só com a OSR aberta pela OST
--      (osr_ordens.ost_id); fn_osr_parametros sem rendimento mínimo;
--      saem vw_osr_passagens_ativo e o trigger fn_osr_itens_campo_validar.
--      Correção da E6: fn_req_atender grava documento_id NULL (a coluna é
--      FK de log_documentos_entrada; a referência fica em documento_ref).
--   4. Remoção das colunas obsoletas:
--      osr_ordens.prioridade; osr_itens.ost_recolhimento_id,
--      equipamento_recolhimento_id, contador_retorno, ost_reinstalacao_id,
--      equipamento_reinstalacao_id, contador_saida, prazo_garantia_dias,
--      destino_produto_final; osr_parametros.garantia_padrao_dias e
--      pct_rendimento_minimo. Tabelas órfãs srv_recond_*.
--
-- Feito para colar e rodar no SQL Editor do Supabase: sem BEGIN/COMMIT
-- externos, sem TEMP TABLE e sem schema auxiliar (o editor não garante a
-- mesma sessão entre os comandos). Cada comando é atômico por si; a ordem
-- garante que nada é removido se as checagens ou a limpeza falharem.
-- Pode ser rodado de novo: DDL com IF [NOT] EXISTS / OR REPLACE, e a
-- limpeza repetida não encontra mais o que apagar.
-- ANTES: faça backup do banco (os dados apagados não voltam no rollback).
-- DEPOIS: supabase/tests/log_fase1_e0_check.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Nome do produto em texto (o catálogo atual será zerado)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_itens_insumos ADD COLUMN IF NOT EXISTS produto_nome text;
ALTER TABLE public.osr_itens         ADD COLUMN IF NOT EXISTS produto_final_nome text;
ALTER TABLE public.osr_itens_insumos ALTER COLUMN produto_id DROP NOT NULL;
ALTER TABLE public.osr_bancada_lotes ALTER COLUMN produto_id DROP NOT NULL;

COMMENT ON COLUMN public.osr_itens_insumos.produto_nome IS
  'Nome do insumo no momento do lançamento; usado quando o produto não existe mais no catálogo (Logística F1/E0).';
COMMENT ON COLUMN public.osr_itens.produto_final_nome IS
  'Nome do produto final; usado quando o produto não existe mais no catálogo (Logística F1/E0).';

-- ---------------------------------------------------------------------
-- 2. Checagens e limpeza dos dados de teste (bloco único)
-- ---------------------------------------------------------------------
-- Tudo em memória, num só DO: o SQL Editor do Supabase não garante a mesma
-- sessão entre os comandos do script, então nada aqui depende de tabela
-- temporária, schema auxiliar ou transação aberta antes. Qualquer RAISE
-- desfaz o bloco inteiro (inclusive o desligar/religar dos triggers) e o
-- script para antes das seções 3 e 4: nenhuma função, coluna ou tabela é
-- removida.
--
-- Preserva a OSR-000024 com itens, ativos, apontamentos, anexos, PDFs,
-- insumos lançados (e seus lotes), notificações e eventos; as requisições
-- ligadas a ela ficam, com o produto em texto. Saem as demais OSRs,
-- requisições, movimentações, fichas técnicas, lotes, e log_produtos é
-- zerada. Os arquivos das OSRs apagadas entram na lixeira
-- (osr_arquivos_remover) pelos triggers de sempre.
DO $$
DECLARE
  v_ordem_id      uuid;
  v_ordem_req_id  uuid;
  v_qtd           integer;
  v_ativos_keep   uuid[];
  v_lotes_keep    uuid[];
  v_reqs_keep     uuid[];
  v_antes         jsonb;
  v_depois        jsonb;
  v_bloqueios     text;
  v_linhas        bigint;
  r               record;
BEGIN
  -- 2.1 Exatamente uma OSR-000024
  SELECT count(*) INTO v_qtd FROM public.osr_ordens WHERE numero_osr = 24;
  IF v_qtd <> 1 THEN
    RAISE EXCEPTION 'E0 abortada: esperava exatamente uma OSR-000024 e encontrei %.', v_qtd;
  END IF;
  SELECT o.id, o.requisicao_id INTO v_ordem_id, v_ordem_req_id
  FROM public.osr_ordens o WHERE o.numero_osr = 24;

  -- 2.2 Referências a log_produtos fora do OSR e do estoque legado tratado aqui
  FOR r IN
    SELECT n.nspname AS esquema, cl.relname AS tabela, a.attname AS coluna
    FROM pg_constraint c
    JOIN pg_class cl     ON cl.oid = c.conrelid
    JOIN pg_namespace n  ON n.oid = cl.relnamespace
    JOIN pg_attribute a  ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE c.contype = 'f'
      AND c.confrelid = 'public.log_produtos'::regclass
      AND NOT (n.nspname = 'public' AND cl.relname IN (
            'osr_ativos', 'osr_itens', 'osr_itens_insumos', 'osr_bancada_lotes',
            'osr_fichas_tecnicas', 'osr_fichas_tecnicas_insumos',
            'log_requisicoes', 'log_movimentacoes',
            'srv_recond_fichas', 'srv_recond_insumos', 'srv_recond_vazios'))
    ORDER BY 1, 2, 3
  LOOP
    EXECUTE format('SELECT count(*) FROM %I.%I WHERE %I IS NOT NULL', r.esquema, r.tabela, r.coluna) INTO v_linhas;
    IF v_linhas > 0 THEN
      v_bloqueios := concat_ws('; ', v_bloqueios, format('%s.%s: %s registro(s)', r.tabela, r.coluna, v_linhas));
    END IF;
  END LOOP;
  IF v_bloqueios IS NOT NULL THEN
    RAISE EXCEPTION 'E0 abortada: outros módulos ainda referenciam produtos (%). Nada foi limpo nem removido.', v_bloqueios
      USING HINT = 'Confirme se esses registros também são de teste e decida limpar ou desvincular antes de zerar log_produtos.';
  END IF;

  -- 2.3 Retrato da OSR-000024 antes da faxina (conferido em 2.7)
  SELECT jsonb_build_object(
    'itens',        (SELECT count(*) FROM public.osr_itens x              WHERE x.ordem_id = v_ordem_id),
    'anexos',       (SELECT count(*) FROM public.osr_anexos x             WHERE x.ordem_id = v_ordem_id),
    'pdfs',         (SELECT count(*) FROM public.osr_pdf_versoes x        WHERE x.ordem_id = v_ordem_id),
    'apontamentos', (SELECT count(*) FROM public.osr_apontamentos_tempo x WHERE x.ordem_id = v_ordem_id),
    'insumos',      (SELECT count(*) FROM public.osr_itens_insumos x      WHERE x.ordem_id = v_ordem_id),
    'notificacoes', (SELECT count(*) FROM public.osr_notificacoes x       WHERE x.ordem_id = v_ordem_id),
    'eventos',      (SELECT count(*) FROM public.osr_eventos x            WHERE x.ordem_id = v_ordem_id),
    'custo_real',   (SELECT coalesce(sum(coalesce(i.custo_mao_obra, 0) + coalesce(i.custo_insumos, 0)), 0)
                       FROM public.osr_itens i WHERE i.ordem_id = v_ordem_id),
    'cabecalho',    (SELECT to_jsonb(o) - 'atualizado_em' - 'requisicao_id'
                       FROM public.osr_ordens o WHERE o.id = v_ordem_id))
  INTO v_antes;

  -- 2.4 O que fica: ativos, lotes e requisições ligados à OSR-000024
  SELECT coalesce(array_agg(DISTINCT i.ativo_id), '{}') INTO v_ativos_keep
  FROM public.osr_itens i WHERE i.ordem_id = v_ordem_id;

  SELECT coalesce(array_agg(DISTINCT ii.lote_id), '{}') INTO v_lotes_keep
  FROM public.osr_itens_insumos ii WHERE ii.ordem_id = v_ordem_id;

  SELECT coalesce(array_agg(rq.id), '{}') INTO v_reqs_keep
  FROM public.log_requisicoes rq
  WHERE rq.osr_ordem_id = v_ordem_id
     OR rq.id = v_ordem_req_id
     OR rq.id IN (SELECT l.requisicao_id FROM public.osr_bancada_lotes l
                  WHERE l.id = ANY (v_lotes_keep) AND l.requisicao_id IS NOT NULL);

  -- Bloqueios de OSR finalizada, do laudo de descarte e o sync de saldo dos
  -- lotes ficam desligados só dentro deste bloco (um erro desfaz o DISABLE).
  -- As lixeiras de anexos/PDFs continuam ligadas.
  ALTER TABLE public.osr_ordens        DISABLE TRIGGER trg_osr_ordens_bloqueia_finalizada;
  ALTER TABLE public.osr_itens         DISABLE TRIGGER trg_osr_itens_bloqueia_finalizada;
  ALTER TABLE public.osr_anexos        DISABLE TRIGGER trg_osr_anexos_validar;
  ALTER TABLE public.osr_itens_insumos DISABLE TRIGGER trg_osr_itens_insumos_sync;

  -- 2.5 OSR-000024: nome em texto e desvínculo do catálogo
  UPDATE public.osr_itens_insumos ii
  SET produto_nome = p.nome
  FROM public.log_produtos p
  WHERE p.id = ii.produto_id AND ii.produto_nome IS NULL
    AND ii.ordem_id = v_ordem_id;

  UPDATE public.osr_itens i
  SET produto_final_nome = p.nome
  FROM public.log_produtos p
  WHERE p.id = i.produto_final_id AND i.produto_final_nome IS NULL
    AND i.ordem_id = v_ordem_id;

  UPDATE public.osr_ativos a
  SET descricao = coalesce(nullif(btrim(a.descricao), ''), p.nome)
  FROM public.log_produtos p
  WHERE p.id = a.produto_id AND a.id = ANY (v_ativos_keep);

  UPDATE public.log_requisicoes rq
  SET produto_texto = coalesce(nullif(btrim(rq.produto_texto), ''), p.nome)
  FROM public.log_produtos p
  WHERE p.id = rq.produto_id AND rq.id = ANY (v_reqs_keep);

  -- mov_*: as movimentações de estoque saem todas (item.estoque_movimentado_em fica)
  UPDATE public.osr_itens
  SET produto_final_id     = NULL,
      ficha_tecnica_id     = NULL,
      mov_saida_carcaca_id = NULL,
      mov_entrada_final_id = NULL
  WHERE ordem_id = v_ordem_id;

  UPDATE public.osr_itens_insumos SET produto_id = NULL WHERE ordem_id = v_ordem_id;
  UPDATE public.osr_bancada_lotes SET produto_id = NULL WHERE id = ANY (v_lotes_keep);
  UPDATE public.osr_ativos        SET produto_id = NULL WHERE id = ANY (v_ativos_keep);
  UPDATE public.log_requisicoes   SET produto_id = NULL WHERE id = ANY (v_reqs_keep);

  -- 2.6 Demais OSRs (filhos antes dos pais; notificações/eventos em cascata),
  --     fichas técnicas, requisições, movimentações e catálogo
  UPDATE public.log_requisicoes SET osr_ordem_id = NULL
  WHERE osr_ordem_id IS NOT NULL AND id <> ALL (v_reqs_keep);

  DELETE FROM public.osr_itens_insumos      WHERE ordem_id <> v_ordem_id;
  DELETE FROM public.osr_bancada_lotes      WHERE id <> ALL (v_lotes_keep);
  DELETE FROM public.osr_apontamentos_tempo WHERE ordem_id <> v_ordem_id;
  DELETE FROM public.osr_anexos             WHERE ordem_id <> v_ordem_id;
  DELETE FROM public.osr_pdf_versoes        WHERE ordem_id <> v_ordem_id;
  DELETE FROM public.osr_itens              WHERE ordem_id <> v_ordem_id;
  DELETE FROM public.osr_ordens             WHERE id <> v_ordem_id;
  DELETE FROM public.osr_ativos             WHERE id <> ALL (v_ativos_keep);

  DELETE FROM public.osr_fichas_tecnicas_insumos;
  DELETE FROM public.osr_fichas_tecnicas;
  DELETE FROM public.log_requisicoes WHERE id <> ALL (v_reqs_keep);
  DELETE FROM public.log_movimentacoes;
  DELETE FROM public.log_produtos;

  ALTER TABLE public.osr_ordens        ENABLE TRIGGER trg_osr_ordens_bloqueia_finalizada;
  ALTER TABLE public.osr_itens         ENABLE TRIGGER trg_osr_itens_bloqueia_finalizada;
  ALTER TABLE public.osr_anexos        ENABLE TRIGGER trg_osr_anexos_validar;
  ALTER TABLE public.osr_itens_insumos ENABLE TRIGGER trg_osr_itens_insumos_sync;

  -- 2.7 A OSR-000024 tem de sair exatamente como entrou
  SELECT jsonb_build_object(
    'itens',        (SELECT count(*) FROM public.osr_itens x              WHERE x.ordem_id = v_ordem_id),
    'anexos',       (SELECT count(*) FROM public.osr_anexos x             WHERE x.ordem_id = v_ordem_id),
    'pdfs',         (SELECT count(*) FROM public.osr_pdf_versoes x        WHERE x.ordem_id = v_ordem_id),
    'apontamentos', (SELECT count(*) FROM public.osr_apontamentos_tempo x WHERE x.ordem_id = v_ordem_id),
    'insumos',      (SELECT count(*) FROM public.osr_itens_insumos x      WHERE x.ordem_id = v_ordem_id),
    'notificacoes', (SELECT count(*) FROM public.osr_notificacoes x       WHERE x.ordem_id = v_ordem_id),
    'eventos',      (SELECT count(*) FROM public.osr_eventos x            WHERE x.ordem_id = v_ordem_id),
    'custo_real',   (SELECT coalesce(sum(coalesce(i.custo_mao_obra, 0) + coalesce(i.custo_insumos, 0)), 0)
                       FROM public.osr_itens i WHERE i.ordem_id = v_ordem_id),
    'cabecalho',    (SELECT to_jsonb(o) - 'atualizado_em' - 'requisicao_id'
                       FROM public.osr_ordens o WHERE o.id = v_ordem_id))
  INTO v_depois;

  IF (v_antes - 'cabecalho') IS DISTINCT FROM (v_depois - 'cabecalho') THEN
    RAISE EXCEPTION 'E0 abortada: a OSR-000024 mudou (antes %, depois %).',
      v_antes - 'cabecalho', v_depois - 'cabecalho';
  END IF;
  IF (v_antes -> 'cabecalho') IS DISTINCT FROM (v_depois -> 'cabecalho') THEN
    RAISE EXCEPTION 'E0 abortada: o cabeçalho da OSR-000024 mudou.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.log_produtos) THEN
    RAISE EXCEPTION 'E0 abortada: log_produtos não ficou vazia.';
  END IF;

  RAISE NOTICE 'E0 ok: OSR-000024 preservada (% itens, % anexos, % PDFs, % insumos); catálogo zerado.',
    v_depois ->> 'itens', v_depois ->> 'anexos', v_depois ->> 'pdfs', v_depois ->> 'insumos';
END $$;

-- ---------------------------------------------------------------------
-- 3. OSR sem as colunas descartadas
-- ---------------------------------------------------------------------
-- 3.1 Abertura atômica (mesmo contrato da E2, sem prioridade)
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

  INSERT INTO public.osr_ordens (cliente_id, tecnico_id, origem, requisicao_id, ost_id, observacoes)
  VALUES (
    v_cliente,
    nullif(p_ordem ->> 'tecnico_id', '')::uuid,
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

-- 3.2 Bloqueio de OSR finalizada (mesma regra da E3, sem campos removidos)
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

-- 3.3 Payload das vias Operacional/Gerencial (sem prioridade; nomes guardados)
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
                     'produto_final', coalesce(pf.nome, i.produto_final_nome))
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
        SELECT coalesce(p.nome, ii.produto_nome, 'Insumo sem cadastro') AS nome, ii.unidade_medida,
               sum(ii.quantidade) AS qtd, sum(ii.custo_total) AS custo
        FROM public.osr_itens_insumos ii
        LEFT JOIN public.log_produtos p ON p.id = ii.produto_id
        WHERE ii.item_id = i.id
        GROUP BY 1, ii.unidade_medida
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

-- 3.4 Payload do Comprovante de Entrega (nome guardado do produto final)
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
        'descricao',           coalesce(pf.nome, i.produto_final_nome, pr.nome, a.descricao, 'Item sem descrição'),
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

-- 3.5 Correção da E6: documento_id é FK de log_documentos_entrada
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
  v_saldo   integer;
  v_custo   numeric;
  v_qtd     integer;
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
  IF v_req.quantidade <> trunc(v_req.quantidade) THEN
    RAISE EXCEPTION 'Quantidade fracionada (%) não pode ser baixada do estoque, que é controlado em unidades inteiras.',
      v_req.quantidade USING ERRCODE = 'P0001';
  END IF;
  v_qtd := v_req.quantidade::integer;

  -- Trava o produto e confere o saldo antes de baixar
  SELECT p.nome, coalesce(p.estoque_atual, 0), coalesce(p.custo_base, 0)
    INTO v_nome, v_saldo, v_custo
  FROM public.log_produtos p WHERE p.id = v_req.produto_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto da requisição não encontrado no catálogo.' USING ERRCODE = '22023';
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

-- 3.6 Parâmetros da empresa, sem rendimento mínimo
CREATE OR REPLACE FUNCTION public.fn_osr_parametros()
RETURNS public.osr_parametros
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v public.osr_parametros%ROWTYPE;
BEGIN
  SELECT * INTO v FROM public.osr_parametros WHERE tenant_id = public.fn_tenant_atual();
  IF NOT FOUND THEN
    v.tenant_id := public.fn_tenant_atual();
    v.retencao_pdfs := 3;
    v.max_fotos_comprovante := 12;
  END IF;
  RETURN v;
END;
$$;

-- 3.7 Busca de OSR finalizadas, sem prioridade
DROP VIEW IF EXISTS public.vw_osr_ordens_busca;
CREATE VIEW public.vw_osr_ordens_busca
WITH (security_invoker = true)
AS
SELECT
  o.id,
  o.tenant_id,
  o.numero_osr,
  o.status,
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

-- 3.8 OSRs ligadas a uma OST: só a abertura pela OST
DROP VIEW IF EXISTS public.vw_osr_vinculos_ost;
CREATE VIEW public.vw_osr_vinculos_ost
WITH (security_invoker = true)
AS
SELECT
  o.ost_id,
  o.id             AS ordem_id,
  o.tenant_id,
  o.numero_osr,
  o.status,
  o.data_abertura,
  o.data_conclusao
FROM public.osr_ordens o
WHERE o.ost_id IS NOT NULL;

COMMENT ON VIEW public.vw_osr_vinculos_ost IS
  'OSRs abertas a partir de uma OST (cartão "Recondicionamento" da OST). Logística F1/E0.';
REVOKE ALL ON public.vw_osr_vinculos_ost FROM anon;
GRANT SELECT ON public.vw_osr_vinculos_ost TO authenticated;

-- 3.9 Passagens do ativo (dependia de contadores/garantia) e trigger dos campos
DROP VIEW IF EXISTS public.vw_osr_passagens_ativo;
DROP TRIGGER IF EXISTS trg_osr_itens_campo_validar ON public.osr_itens;
DROP FUNCTION IF EXISTS public.fn_osr_itens_campo_validar();

-- 3.10 Nenhuma outra função pode citar o que sai (corpo plpgsql não entra no pg_depend)
DO $$
DECLARE
  v_funcoes text;
BEGIN
  SELECT string_agg(p.proname, ', ' ORDER BY p.proname) INTO v_funcoes
  FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace
    AND (p.prosrc ~ '(ost_recolhimento_id|equipamento_recolhimento_id|contador_retorno|ost_reinstalacao_id|equipamento_reinstalacao_id|contador_saida|prazo_garantia_dias|destino_produto_final|garantia_padrao_dias|pct_rendimento_minimo|vw_osr_passagens_ativo|srv_recond_)'
         OR p.prosrc ~ '(\mo\.prioridade\M|v_o\.prioridade|osr_ordens\s*\([^)]*\mprioridade\M)');
  IF v_funcoes IS NOT NULL THEN
    RAISE EXCEPTION 'E0 abortada: funções ainda citam colunas/tabelas removidas: %.', v_funcoes;
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 4. Colunas e tabelas obsoletas (sem CASCADE: uma view esquecida
--    faz o DROP falhar e o script para; corrija e rode de novo)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_ordens
  DROP CONSTRAINT IF EXISTS osr_ordens_prioridade_chk,
  DROP COLUMN IF EXISTS prioridade;

ALTER TABLE public.osr_itens
  DROP CONSTRAINT IF EXISTS osr_itens_contadores_chk,
  DROP CONSTRAINT IF EXISTS osr_itens_garantia_chk,
  DROP CONSTRAINT IF EXISTS osr_itens_destino_chk,
  DROP COLUMN IF EXISTS ost_recolhimento_id,
  DROP COLUMN IF EXISTS equipamento_recolhimento_id,
  DROP COLUMN IF EXISTS contador_retorno,
  DROP COLUMN IF EXISTS ost_reinstalacao_id,
  DROP COLUMN IF EXISTS equipamento_reinstalacao_id,
  DROP COLUMN IF EXISTS contador_saida,
  DROP COLUMN IF EXISTS prazo_garantia_dias,
  DROP COLUMN IF EXISTS destino_produto_final;

ALTER TABLE public.osr_parametros
  DROP CONSTRAINT IF EXISTS osr_parametros_garantia_chk,
  DROP CONSTRAINT IF EXISTS osr_parametros_pct_chk,
  DROP COLUMN IF EXISTS garantia_padrao_dias,
  DROP COLUMN IF EXISTS pct_rendimento_minimo;

COMMENT ON TABLE public.osr_parametros IS
  'Parâmetros do Recondicionamento por empresa: retenção de PDFs e fotos do comprovante.';

-- Legado do recondicionamento antigo, sem uso no front, em funções ou views
DROP TABLE IF EXISTS public.srv_recond_insumos;
DROP TABLE IF EXISTS public.srv_recond_os;
DROP TABLE IF EXISTS public.srv_recond_vazios;
DROP TABLE IF EXISTS public.srv_recond_fichas;

-- =====================================================================
-- ROLLBACK (manual, apenas em emergência)
--   Os DADOS apagados na seção 2 só voltam pelo backup feito antes.
--   Estrutura:
--   BEGIN;
--   -- 4. colunas e CHECKs: reaplique as seções 2 de
--   --    20261218_osr_fase4_e2_ost_garantia.sql (osr_itens),
--   --    4 de 20261218_osr_fase4_e1_seguranca.sql (osr_parametros) e
--   ALTER TABLE public.osr_ordens ADD COLUMN IF NOT EXISTS prioridade text NOT NULL DEFAULT 'Normal';
--   ALTER TABLE public.osr_ordens ADD CONSTRAINT osr_ordens_prioridade_chk
--     CHECK (prioridade IN ('Baixa', 'Normal', 'Urgente', 'Emergência'));
--   -- srv_recond_*: sem uso; recrie a partir do backup se necessário.
--   -- 3. funções e views, nesta ordem:
--   --    fn_osr_itens_campo_validar + trigger: 20261221_osr_fase4_sem_garantia.sql (1)
--   --      e o CREATE TRIGGER de 20261218_osr_fase4_e2_ost_garantia.sql (2)
--   --    vw_osr_passagens_ativo, vw_osr_vinculos_ost (DROP + CREATE),
--   --      fn_osr_abrir_ordem: 20261218_osr_fase4_e2_ost_garantia.sql (5, 7, 8)
--   --    fn_osr_bloquear_edicao_finalizada, fn_osr_payload_pdf:
--   --      20261218_osr_fase4_e3_comprovante_orcamento.sql
--   --    fn_osr_payload_comprovante: 20261221_osr_fase4_sem_garantia.sql (2)
--   --    fn_req_atender: 20261221_osr_fase4_e6_requisicoes.sql (com o bug do documento_id)
--   --    fn_osr_parametros: 20261218_osr_fase4_e1_seguranca.sql (4)
--   --    vw_osr_ordens_busca (DROP + CREATE): 20261217_osr_fase2.sql (7)
--   -- 1. nomes guardados (só depois de recriar o catálogo e religar os produtos):
--   --   ALTER TABLE public.osr_bancada_lotes ALTER COLUMN produto_id SET NOT NULL;
--   --   ALTER TABLE public.osr_itens_insumos ALTER COLUMN produto_id SET NOT NULL;
--   --   ALTER TABLE public.osr_itens         DROP COLUMN IF EXISTS produto_final_nome;
--   --   ALTER TABLE public.osr_itens_insumos DROP COLUMN IF EXISTS produto_nome;
--   COMMIT;
-- =====================================================================
