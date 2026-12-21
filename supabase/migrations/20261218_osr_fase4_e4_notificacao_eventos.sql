-- =====================================================================
-- Migration: 20261218_osr_fase4_e4_notificacao_eventos
-- Objetivo : Fase 4 / Entrega 4 do Recondicionamento (OSR): notificação
--            assistida ao cliente por e-mail e fila de eventos osr_concluida.
--            Incremental sobre as Fases 1–3 e as Entregas 1 a 3 da Fase 4.
--   1. fn_osr_email_valido: validação única de e-mail (tabela e funções)
--   2. osr_notificacoes: histórico de envios ao cliente (PENDENTE, ENVIADO,
--      FALHA). Um envio pendente por OSR (índice único parcial); reenviar
--      depois de ENVIADO exige motivo. Usuários só leem; a escrita passa
--      por fn_osr_notificacao_criar (usuário) e fn_osr_notificacao_concluir
--      (só service_role, usada pela Edge Function osr-n8n)
--   3. fn_osr_preparar_notificacao: e-mail do CRM, prévia do texto pt-BR,
--      comprovante disponível, último envio e bloqueios
--   4. osr_eventos: fila (outbox) alimentada por trigger quando a OSR vira
--      Concluída; entregue ao n8n pela Edge Function osr-eventos-dispatch
--      (fn_osr_eventos_reservar / fn_osr_eventos_resultado, só service_role)
--
-- Nenhum custo sai nesta entrega: e-mail e evento não levam valores.
-- Risco registrado (não alterado aqui): log_clientes não tem RLS nem
-- tenant_id (ERP legado); "Salvar no cadastro" grava o e-mail ali.
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/osr_fase4_e4_check.sql, publicar as Edge Functions
-- (npx supabase functions deploy osr-n8n / osr-eventos-dispatch), cadastrar
-- o secret OSR_EVENTOS_SECRET e o Database Webhook de osr_eventos (ver o
-- fim deste arquivo).
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Validação de e-mail
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_email_valido(p_email text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT p_email IS NOT NULL
     AND length(p_email) <= 254
     AND p_email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$';
$$;

-- ---------------------------------------------------------------------
-- 2. osr_notificacoes
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_notificacoes (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id           uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  ordem_id            uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  tipo                text NOT NULL DEFAULT 'OSR_CONCLUIDA',
  canal               text NOT NULL DEFAULT 'EMAIL',
  email_destinatario  text NOT NULL,
  email_crm           text,
  assunto             text NOT NULL,
  texto               text NOT NULL,
  incluir_comprovante boolean NOT NULL DEFAULT false,
  comprovante_path    text,
  status_envio        text NOT NULL DEFAULT 'PENDENTE',
  reenvio_motivo      text,
  criado_em           timestamptz NOT NULL DEFAULT now(),
  enviado_por         text DEFAULT (auth.jwt() ->> 'email'),
  enviado_em          timestamptz,
  finalizado_em       timestamptz,
  mensagem_id         text,
  erro                text,
  CONSTRAINT osr_notificacoes_tipo_chk        CHECK (tipo IN ('OSR_CONCLUIDA')),
  CONSTRAINT osr_notificacoes_canal_chk       CHECK (canal IN ('EMAIL')),
  CONSTRAINT osr_notificacoes_status_chk      CHECK (status_envio IN ('PENDENTE', 'ENVIADO', 'FALHA')),
  CONSTRAINT osr_notificacoes_email_chk       CHECK (public.fn_osr_email_valido(email_destinatario)),
  CONSTRAINT osr_notificacoes_comprovante_chk CHECK (NOT incluir_comprovante OR comprovante_path IS NOT NULL),
  CONSTRAINT osr_notificacoes_enviado_chk     CHECK (status_envio <> 'ENVIADO' OR enviado_em IS NOT NULL)
);

-- Um envio em andamento por OSR (evita o clique duplo)
CREATE UNIQUE INDEX IF NOT EXISTS osr_notificacoes_pendente_uk
  ON public.osr_notificacoes (ordem_id) WHERE status_envio = 'PENDENTE';
CREATE INDEX IF NOT EXISTS osr_notificacoes_ordem_idx
  ON public.osr_notificacoes (ordem_id, criado_em DESC);
CREATE INDEX IF NOT EXISTS osr_notificacoes_tenant_idx
  ON public.osr_notificacoes (tenant_id, criado_em DESC);

COMMENT ON TABLE public.osr_notificacoes IS
  'Envios de e-mail ao cliente sobre a OSR (histórico permanente). Escrita só por fn_osr_notificacao_criar e fn_osr_notificacao_concluir.';

ALTER TABLE public.osr_notificacoes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS osr_notificacoes_select ON public.osr_notificacoes;
CREATE POLICY osr_notificacoes_select ON public.osr_notificacoes
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual());
REVOKE ALL ON public.osr_notificacoes FROM anon;
REVOKE ALL ON public.osr_notificacoes FROM authenticated;
GRANT SELECT ON public.osr_notificacoes TO authenticated;
GRANT ALL ON public.osr_notificacoes TO service_role;

-- ---------------------------------------------------------------------
-- 3. fn_osr_preparar_notificacao (INVOKER: RLS vale)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_preparar_notificacao(p_ordem_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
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
  v_corpo        text;
  v_fechamento   text;
  v_linha_comp   constant text := 'O comprovante de entrega, com as fotos dos itens, está disponível no link deste e-mail.';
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

  -- Resumo e texto só com a OSR concluída (mesma seleção do comprovante, sem custos)
  IF v_o.status = 'Concluída' THEN
    v_comp := public.fn_osr_payload_comprovante(p_ordem_id);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'seq', i ->> 'seq', 'descricao', i ->> 'descricao', 'numero_serie', i ->> 'numero_serie',
             'garantia_ate', i -> 'garantia' ->> 'ate') ORDER BY (i ->> 'seq')::int), '[]'::jsonb)
      INTO v_entregues
    FROM jsonb_array_elements(v_comp -> 'itens_entregues') i;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'seq', i ->> 'seq', 'descricao', i ->> 'descricao', 'numero_serie', i ->> 'numero_serie',
             'motivo', i ->> 'motivo') ORDER BY (i ->> 'seq')::int), '[]'::jsonb)
      INTO v_descartados
    FROM jsonb_array_elements(v_comp -> 'itens_descarte') i;
  END IF;

  v_corpo := 'Olá, ' || coalesce(v_nome, 'cliente') || '!' || E'\n\n'
          || 'Informamos que a ordem de recondicionamento ' || v_numero || ' foi concluída'
          || coalesce(' em ' || v_conclusao, '') || '.' || E'\n';

  IF jsonb_array_length(v_entregues) > 0 THEN
    v_corpo := v_corpo || E'\nItens entregues (' || jsonb_array_length(v_entregues) || E'):\n';
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_entregues) LOOP
      v_corpo := v_corpo || '- ' || (v_item ->> 'seq') || '. ' || (v_item ->> 'descricao')
              || coalesce(' (nº de série ' || nullif(v_item ->> 'numero_serie', '') || ')', '')
              || coalesce(' - garantia até ' || (v_item ->> 'garantia_ate'), '') || E'\n';
    END LOOP;
  END IF;

  IF jsonb_array_length(v_descartados) > 0 THEN
    v_corpo := v_corpo || E'\nItens sem condições de recondicionamento (' || jsonb_array_length(v_descartados) || E'):\n';
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_descartados) LOOP
      v_corpo := v_corpo || '- ' || (v_item ->> 'seq') || '. ' || (v_item ->> 'descricao')
              || coalesce(' (nº de série ' || nullif(v_item ->> 'numero_serie', '') || ')', '')
              || ' - motivo: ' || (v_item ->> 'motivo') || E'\n';
    END LOOP;
  END IF;

  v_fechamento := E'\nEm caso de dúvidas, responda a este e-mail ou fale com a nossa equipe.\n\n'
               || E'Atenciosamente,\n' || v_empresa;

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
    'assunto',                v_numero || ' concluída - ' || v_empresa,
    'texto',                  v_corpo || v_fechamento,
    'texto_com_comprovante',  v_corpo || E'\n' || v_linha_comp || E'\n' || v_fechamento,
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

COMMENT ON FUNCTION public.fn_osr_preparar_notificacao(uuid) IS
  'Prévia da notificação ao cliente: e-mail do CRM, texto pt-BR (com e sem a linha do comprovante), resumo sem custos e bloqueios.';

-- ---------------------------------------------------------------------
-- 4. fn_osr_notificacao_criar (DEFINER: a tabela não aceita escrita direta)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_notificacao_criar(
  p_ordem_id            uuid,
  p_email               text,
  p_incluir_comprovante boolean DEFAULT false,
  p_reenvio_motivo      text    DEFAULT NULL,
  p_atualizar_crm       boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant   uuid := public.fn_tenant_atual();
  v_o        public.osr_ordens%ROWTYPE;
  v_email    text := lower(btrim(coalesce(p_email, '')));
  v_motivo   text := nullif(btrim(coalesce(p_reenvio_motivo, '')), '');
  v_incluir  boolean := coalesce(p_incluir_comprovante, false);
  v_ultimo   timestamptz;
  v_prep     jsonb;
  v_id       uuid;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Usuário sem empresa definida.' USING ERRCODE = '42501';
  END IF;

  -- DEFINER ignora a RLS: a empresa é conferida aqui
  SELECT * INTO v_o FROM public.osr_ordens WHERE id = p_ordem_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OSR não encontrada.' USING ERRCODE = '22023';
  END IF;
  IF v_o.status <> 'Concluída' THEN
    RAISE EXCEPTION 'O cliente só pode ser notificado com a OSR concluída.' USING ERRCODE = 'P0001';
  END IF;
  IF v_o.cliente_id IS NULL THEN
    RAISE EXCEPTION 'A OSR não tem cliente vinculado (estoque próprio).' USING ERRCODE = 'P0001';
  END IF;
  IF NOT public.fn_osr_email_valido(v_email) THEN
    RAISE EXCEPTION 'E-mail inválido: "%".', coalesce(nullif(btrim(p_email), ''), '(vazio)') USING ERRCODE = '22023';
  END IF;
  IF v_incluir AND v_o.pdf_comprovante_url IS NULL THEN
    RAISE EXCEPTION 'Gere o Comprovante de entrega antes de incluí-lo no e-mail.' USING ERRCODE = 'P0001';
  END IF;

  -- Envio sem resposta há mais de 10 minutos não segura a OSR
  UPDATE public.osr_notificacoes
  SET status_envio = 'FALHA', finalizado_em = now(),
      erro = 'Sem resposta do serviço de envio (tempo esgotado).'
  WHERE ordem_id = p_ordem_id AND status_envio = 'PENDENTE' AND criado_em <= now() - interval '10 minutes';

  IF EXISTS (SELECT 1 FROM public.osr_notificacoes WHERE ordem_id = p_ordem_id AND status_envio = 'PENDENTE') THEN
    RAISE EXCEPTION 'Já existe um envio em andamento para esta OSR. Aguarde o resultado.' USING ERRCODE = 'P0001';
  END IF;

  SELECT max(enviado_em) INTO v_ultimo
  FROM public.osr_notificacoes WHERE ordem_id = p_ordem_id AND status_envio = 'ENVIADO';
  IF v_ultimo IS NOT NULL AND length(coalesce(v_motivo, '')) < 5 THEN
    RAISE EXCEPTION 'O cliente já foi notificado em %. Informe o motivo do reenvio (mínimo de 5 caracteres).',
      to_char(v_ultimo AT TIME ZONE 'America/Belem', 'DD/MM/YYYY HH24:MI') USING ERRCODE = 'P0001';
  END IF;

  v_prep := public.fn_osr_preparar_notificacao(p_ordem_id);

  IF coalesce(p_atualizar_crm, false) THEN
    UPDATE public.log_clientes SET email = v_email WHERE id = v_o.cliente_id;
  END IF;

  BEGIN
    INSERT INTO public.osr_notificacoes (
      tenant_id, ordem_id, email_destinatario, email_crm, assunto, texto,
      incluir_comprovante, comprovante_path, reenvio_motivo, enviado_por)
    VALUES (
      v_tenant, p_ordem_id, v_email, v_prep -> 'cliente' ->> 'email_crm', v_prep ->> 'assunto',
      CASE WHEN v_incluir THEN v_prep ->> 'texto_com_comprovante' ELSE v_prep ->> 'texto' END,
      v_incluir, CASE WHEN v_incluir THEN v_o.pdf_comprovante_url END,
      CASE WHEN v_ultimo IS NOT NULL THEN left(v_motivo, 500) END,
      auth.jwt() ->> 'email')
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Já existe um envio em andamento para esta OSR. Aguarde o resultado.' USING ERRCODE = 'P0001';
  END;

  -- Payload do n8n (evento osr_notificar_cliente_email). A Edge Function
  -- acrescenta comprovante.url_assinada; nenhum custo sai daqui.
  RETURN jsonb_build_object(
    'evento',          'osr_notificar_cliente_email',
    'notificacao_id',  v_id,
    'tenant_id',       v_tenant,
    'destinatario',    v_email,
    'assunto',         v_prep ->> 'assunto',
    'texto_base',      CASE WHEN v_incluir THEN v_prep ->> 'texto_com_comprovante' ELSE v_prep ->> 'texto' END,
    'polir_com_ia',    false,
    'reenvio',         v_ultimo IS NOT NULL,
    'reenvio_motivo',  CASE WHEN v_ultimo IS NOT NULL THEN left(v_motivo, 500) END,
    'empresa',         v_prep ->> 'empresa',
    'cliente',         jsonb_build_object('nome', v_prep -> 'cliente' ->> 'nome', 'codigo', v_prep -> 'cliente' ->> 'codigo'),
    'ordem',           jsonb_build_object('numero', v_prep -> 'ordem' ->> 'numero',
                                          'data_conclusao', v_prep -> 'ordem' ->> 'data_conclusao'),
    'resumo',          v_prep -> 'resumo',
    'comprovante',     jsonb_build_object('incluir', v_incluir,
                                          'storage_path', CASE WHEN v_incluir THEN v_o.pdf_comprovante_url END)
  );
END;
$$;

-- ---------------------------------------------------------------------
-- 5. fn_osr_notificacao_concluir (só service_role: o usuário não confirma
--    o próprio envio)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_osr_notificacao_concluir(
  p_notificacao_id uuid,
  p_status         text,
  p_mensagem_id    text DEFAULT NULL,
  p_erro           text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_status text := upper(btrim(coalesce(p_status, '')));
  v_row    public.osr_notificacoes%ROWTYPE;
BEGIN
  IF v_status NOT IN ('ENVIADO', 'FALHA') THEN
    RAISE EXCEPTION 'Status de envio inválido: %.', p_status USING ERRCODE = '22023';
  END IF;

  -- Confirmação tardia (depois do tempo esgotado) ainda vale para ENVIADO
  UPDATE public.osr_notificacoes
  SET status_envio  = v_status,
      enviado_em    = CASE WHEN v_status = 'ENVIADO' THEN now() END,
      finalizado_em = now(),
      mensagem_id   = left(nullif(btrim(p_mensagem_id), ''), 300),
      erro          = CASE WHEN v_status = 'FALHA'
                           THEN left(coalesce(nullif(btrim(p_erro), ''), 'Falha no envio.'), 1000) END
  WHERE id = p_notificacao_id
    AND (status_envio = 'PENDENTE' OR (status_envio = 'FALHA' AND v_status = 'ENVIADO'))
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Notificação não encontrada ou já finalizada.' USING ERRCODE = '22023';
  END IF;
  RETURN jsonb_build_object('id', v_row.id, 'status_envio', v_row.status_envio, 'enviado_em', v_row.enviado_em);
END;
$$;

-- ---------------------------------------------------------------------
-- 6. osr_eventos (outbox) + trigger de conclusão
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osr_eventos (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id            uuid NOT NULL REFERENCES public.empresas_saas(id),
  evento               text NOT NULL,
  ordem_id             uuid NOT NULL REFERENCES public.osr_ordens(id) ON DELETE CASCADE,
  status               text NOT NULL DEFAULT 'PENDENTE',
  tentativas           integer NOT NULL DEFAULT 0,
  proxima_tentativa_em timestamptz NOT NULL DEFAULT now(),
  reservado_em         timestamptz,
  enviado_em           timestamptz,
  ultimo_erro          text,
  criado_em            timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT osr_eventos_evento_chk CHECK (evento IN ('osr_concluida')),
  CONSTRAINT osr_eventos_status_chk CHECK (status IN ('PENDENTE', 'PROCESSANDO', 'ENVIADO', 'FALHA', 'IGNORADO')),
  CONSTRAINT osr_eventos_uk         UNIQUE (evento, ordem_id)
);

CREATE INDEX IF NOT EXISTS osr_eventos_fila_idx
  ON public.osr_eventos (proxima_tentativa_em) WHERE status IN ('PENDENTE', 'PROCESSANDO', 'FALHA');

COMMENT ON TABLE public.osr_eventos IS
  'Fila de eventos da OSR para o n8n (outbox). Escrita só por trigger; entregue pela Edge Function osr-eventos-dispatch.';

ALTER TABLE public.osr_eventos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS osr_eventos_select ON public.osr_eventos;
CREATE POLICY osr_eventos_select ON public.osr_eventos
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual() AND public.fn_is_admin_atual());
REVOKE ALL ON public.osr_eventos FROM anon;
REVOKE ALL ON public.osr_eventos FROM authenticated;
GRANT SELECT ON public.osr_eventos TO authenticated;
GRANT ALL ON public.osr_eventos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_osr_eventos_enfileirar_conclusao()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.osr_eventos (tenant_id, evento, ordem_id)
  VALUES (NEW.tenant_id, 'osr_concluida', NEW.id)
  ON CONFLICT (evento, ordem_id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_osr_ordens_evento_concluida ON public.osr_ordens;
CREATE TRIGGER trg_osr_ordens_evento_concluida
  AFTER UPDATE OF status ON public.osr_ordens
  FOR EACH ROW
  WHEN (NEW.status = 'Concluída' AND OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.fn_osr_eventos_enfileirar_conclusao();

-- Reserva um lote para entrega (SKIP LOCKED: duas execuções não pegam o
-- mesmo evento). Devolve a URL do gatilho ativo da empresa do evento e o
-- payload enxuto, sem custos.
CREATE OR REPLACE FUNCTION public.fn_osr_eventos_reservar(p_limite integer DEFAULT 20)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_tz        constant text := 'America/Belem';
  v_max       constant integer := 8;
  v_resultado jsonb;
BEGIN
  WITH alvo AS (
    SELECT e.id
    FROM public.osr_eventos e
    WHERE e.tentativas < v_max
      AND ((e.status IN ('PENDENTE', 'FALHA') AND e.proxima_tentativa_em <= now())
           OR (e.status = 'PROCESSANDO' AND e.reservado_em <= now() - interval '10 minutes'))
    ORDER BY e.criado_em
    LIMIT greatest(1, least(coalesce(p_limite, 20), 100))
    FOR UPDATE SKIP LOCKED
  ),
  reservados AS (
    UPDATE public.osr_eventos e
    SET status = 'PROCESSANDO', reservado_em = now(), tentativas = e.tentativas + 1
    FROM alvo
    WHERE e.id = alvo.id
    RETURNING e.*
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'id',         r.id,
           'evento',     r.evento,
           'tentativa',  r.tentativas,
           'url',        (SELECT w.url FROM public.sistema_webhooks w
                          WHERE w.tenant_id = r.tenant_id AND w.evento = r.evento AND w.ativo
                          ORDER BY w.criado_em DESC LIMIT 1),
           'payload', jsonb_build_object(
             'evento',       r.evento,
             'evento_id',    r.id,
             'tenant_id',    r.tenant_id,
             'ordem_id',     r.ordem_id,
             'ocorrido_em',  to_char(r.criado_em AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS') || '-03:00',
             'ordem', jsonb_build_object(
               'numero',         'OSR-' || lpad(o.numero_osr::text, 6, '0'),
               'status',         o.status,
               'data_conclusao', to_char(o.data_conclusao AT TIME ZONE v_tz, 'DD/MM/YYYY HH24:MI')),
             'cliente', CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object(
               'codigo', lpad(coalesce(c.codigo_sequencial, 0)::text, 4, '0'),
               'nome',   coalesce(c.nome_fantasia, c.razao_social)) END,
             'totais', (SELECT jsonb_build_object(
                          'itens',           count(*),
                          'itens_entregues', count(*) FILTER (WHERE i.status = 'Concluído'),
                          'itens_descarte',  count(*) FILTER (WHERE i.status = 'Descartado'))
                        FROM public.osr_itens i WHERE i.ordem_id = r.ordem_id))
         ) ORDER BY r.criado_em), '[]'::jsonb)
    INTO v_resultado
  FROM reservados r
  JOIN public.osr_ordens o ON o.id = r.ordem_id
  LEFT JOIN public.log_clientes c ON c.id = o.cliente_id;

  RETURN v_resultado;
END;
$$;

-- Resultado da entrega: ENVIADO, FALHA (nova tentativa com espera
-- crescente, até 8) ou IGNORADO (empresa sem gatilho ativo).
CREATE OR REPLACE FUNCTION public.fn_osr_eventos_resultado(p_evento_id uuid, p_status text, p_erro text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_status text := upper(btrim(coalesce(p_status, '')));
BEGIN
  IF v_status NOT IN ('ENVIADO', 'FALHA', 'IGNORADO') THEN
    RAISE EXCEPTION 'Status de evento inválido: %.', p_status USING ERRCODE = '22023';
  END IF;

  UPDATE public.osr_eventos
  SET status               = v_status,
      enviado_em           = CASE WHEN v_status = 'ENVIADO' THEN now() END,
      ultimo_erro          = CASE WHEN v_status = 'ENVIADO' THEN NULL ELSE left(p_erro, 1000) END,
      proxima_tentativa_em = CASE WHEN v_status = 'FALHA'
                                  THEN now() + make_interval(mins => least(power(2, tentativas)::integer, 360))
                                  ELSE proxima_tentativa_em END
  WHERE id = p_evento_id AND status = 'PROCESSANDO';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Evento não encontrado ou não reservado.' USING ERRCODE = '22023';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_osr_email_valido(text)                                    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_preparar_notificacao(uuid)                            FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_notificacao_concluir(uuid, text, text, text)          FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_osr_eventos_enfileirar_conclusao()                        FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_osr_eventos_reservar(integer)                             FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_osr_eventos_resultado(uuid, text, text)                   FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.fn_osr_email_valido(text)                                    TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_osr_preparar_notificacao(uuid)                            TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_notificacao_concluir(uuid, text, text, text)          TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_osr_eventos_reservar(integer)                             TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_osr_eventos_resultado(uuid, text, text)                   TO service_role;

COMMIT;

-- =====================================================================
-- CONFIGURAÇÃO (fora da migration, uma vez):
--   1. Secrets das Edge Functions:
--        npx supabase secrets set OSR_EVENTOS_SECRET=<segredo longo aleatório>
--      (N8N_SHARED_SECRET já existe desde a Entrega 1.)
--   2. Gatilhos em Configurações > Gatilhos e Webhooks (por empresa):
--        osr_notificar_cliente_email  e  osr_concluida
--      ou os secrets de fallback N8N_URL_OSR_NOTIFICAR_CLIENTE_EMAIL e
--      N8N_URL_OSR_CONCLUIDA.
--   3. Database Webhook (Dashboard > Database > Webhooks):
--        tabela osr_eventos, evento INSERT, tipo "Supabase Edge Functions",
--        função osr-eventos-dispatch, método POST, cabeçalho
--        x-tc-dispatch-secret: <OSR_EVENTOS_SECRET>
--   4. (Opcional) novas tentativas a cada 5 minutos com pg_cron + pg_net:
--        SELECT cron.schedule('osr-eventos-dispatch', '*/5 * * * *', $cron$
--          SELECT net.http_post(
--            url     := 'https://<project-ref>.supabase.co/functions/v1/osr-eventos-dispatch',
--            headers := jsonb_build_object('Content-Type', 'application/json',
--                                          'x-tc-dispatch-secret', '<OSR_EVENTOS_SECRET>'),
--            body    := '{}'::jsonb);
--        $cron$);
-- =====================================================================

-- =====================================================================
-- ROLLBACK (executar manualmente, se necessário):
-- BEGIN;
--   DROP TRIGGER  IF EXISTS trg_osr_ordens_evento_concluida ON public.osr_ordens;
--   DROP FUNCTION IF EXISTS public.fn_osr_eventos_resultado(uuid, text, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_eventos_reservar(integer);
--   DROP FUNCTION IF EXISTS public.fn_osr_eventos_enfileirar_conclusao();
--   DROP TABLE    IF EXISTS public.osr_eventos;
--   DROP FUNCTION IF EXISTS public.fn_osr_notificacao_concluir(uuid, text, text, text);
--   DROP FUNCTION IF EXISTS public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean);
--   DROP FUNCTION IF EXISTS public.fn_osr_preparar_notificacao(uuid);
--   DROP TABLE    IF EXISTS public.osr_notificacoes;
--   DROP FUNCTION IF EXISTS public.fn_osr_email_valido(text);
--   -- (opcional) SELECT cron.unschedule('osr-eventos-dispatch');
-- COMMIT;
-- =====================================================================
