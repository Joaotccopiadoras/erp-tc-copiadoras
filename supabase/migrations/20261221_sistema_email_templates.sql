-- =====================================================================
-- Migration: 20261221_sistema_email_templates
-- Objetivo : modelos de e-mail (assunto e corpo) por evento de automação,
--            por empresa, reutilizáveis por OSR e futuros módulos (OSG,
--            OST, Comercial). Incremental sobre a Entrega 4 da Fase 4.
--   1. sistema_email_templates: um modelo por (tenant_id, evento). Leitura
--      para a empresa; gravação só para administrador da empresa.
--   2. fn_email_template_padrao(evento): texto padrão (fonte única, usada
--      pelo "Restaurar padrão" das Configurações e pela renderização).
--   3. fn_email_template_renderizar(template, valores): troca {{chave}}.
--   4. fn_osr_preparar_notificacao v2: usa o modelo da empresa (ou o
--      padrão) com as variáveis {{cliente_nome}}, {{ordem_numero}},
--      {{data_conclusao}}, {{bloco_entregues}}, {{bloco_descartados}},
--      {{linha_comprovante}} e {{empresa_nome}}.
--   5. fn_osr_notificacao_criar v2: p_assunto e p_texto opcionais (prévia
--      editada no modal); grava no histórico exatamente o que foi enviado
--      (osr_notificacoes.texto_editado indica a edição).
--
-- Idempotente: pode ser executada mais de uma vez.
-- DEPOIS: supabase/tests/sistema_email_templates_check.sql e republicar a
-- Edge Function osr-n8n (npx supabase functions deploy osr-n8n). Publique a
-- função DEPOIS desta migration (ela envia p_assunto/p_texto).
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. sistema_email_templates
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.sistema_email_templates (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id        uuid NOT NULL DEFAULT public.fn_tenant_atual() REFERENCES public.empresas_saas(id),
  evento           text NOT NULL,
  assunto_template text NOT NULL,
  corpo_template   text NOT NULL,
  atualizado_em    timestamptz NOT NULL DEFAULT now(),
  atualizado_por   text DEFAULT (auth.jwt() ->> 'email'),
  CONSTRAINT sistema_email_templates_uk          UNIQUE (tenant_id, evento),
  CONSTRAINT sistema_email_templates_evento_chk  CHECK (evento ~ '^[a-z0-9_]{3,80}$'),
  CONSTRAINT sistema_email_templates_assunto_chk CHECK (length(btrim(assunto_template)) BETWEEN 1 AND 200
                                                        AND assunto_template !~ '[\r\n]'),
  CONSTRAINT sistema_email_templates_corpo_chk   CHECK (length(btrim(corpo_template)) BETWEEN 1 AND 10000)
);

COMMENT ON TABLE public.sistema_email_templates IS
  'Modelo de e-mail (assunto e corpo com variáveis {{chave}}) por empresa e evento de automação. Sem linha = texto padrão (fn_email_template_padrao).';

CREATE OR REPLACE FUNCTION public.fn_sistema_email_templates_carimbar()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.atualizado_em  := now();
  NEW.atualizado_por := coalesce(auth.jwt() ->> 'email', NEW.atualizado_por);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sistema_email_templates_carimbar ON public.sistema_email_templates;
CREATE TRIGGER trg_sistema_email_templates_carimbar
  BEFORE INSERT OR UPDATE ON public.sistema_email_templates
  FOR EACH ROW EXECUTE FUNCTION public.fn_sistema_email_templates_carimbar();

ALTER TABLE public.sistema_email_templates ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sistema_email_templates_select ON public.sistema_email_templates;
DROP POLICY IF EXISTS sistema_email_templates_insert ON public.sistema_email_templates;
DROP POLICY IF EXISTS sistema_email_templates_update ON public.sistema_email_templates;
DROP POLICY IF EXISTS sistema_email_templates_delete ON public.sistema_email_templates;
CREATE POLICY sistema_email_templates_select ON public.sistema_email_templates
  FOR SELECT TO authenticated
  USING (tenant_id = public.fn_tenant_atual());
CREATE POLICY sistema_email_templates_insert ON public.sistema_email_templates
  FOR INSERT TO authenticated
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());
CREATE POLICY sistema_email_templates_update ON public.sistema_email_templates
  FOR UPDATE TO authenticated
  USING (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual())
  WITH CHECK (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());
CREATE POLICY sistema_email_templates_delete ON public.sistema_email_templates
  FOR DELETE TO authenticated
  USING (public.fn_is_admin_atual() AND tenant_id = public.fn_tenant_atual());
REVOKE ALL ON public.sistema_email_templates FROM anon;
REVOKE ALL ON public.sistema_email_templates FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sistema_email_templates TO authenticated;
GRANT ALL ON public.sistema_email_templates TO service_role;

-- ---------------------------------------------------------------------
-- 2. Texto padrão por evento (NULL = evento sem modelo de e-mail)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_email_template_padrao(p_evento text)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT CASE p_evento
    WHEN 'osr_notificar_cliente_email' THEN jsonb_build_object(
      'assunto', '{{ordem_numero}} concluída - {{empresa_nome}}',
      'corpo',   E'Olá, {{cliente_nome}}!\n\n'
              || E'Informamos que a ordem de recondicionamento {{ordem_numero}} foi concluída em {{data_conclusao}}.\n\n'
              || E'{{bloco_entregues}}\n\n'
              || E'{{bloco_descartados}}\n\n'
              || E'{{linha_comprovante}}\n\n'
              || E'Em caso de dúvidas, responda a este e-mail ou fale com a nossa equipe.\n\n'
              || E'Atenciosamente,\n{{empresa_nome}}')
  END;
$$;

-- ---------------------------------------------------------------------
-- 3. Renderização: troca {{chave}} pelos valores; chaves desconhecidas
--    ficam como estão. Blocos vazios não deixam linhas em branco sobrando.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_email_template_renderizar(p_template text, p_valores jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public
AS $$
DECLARE
  v_texto text := replace(coalesce(p_template, ''), E'\r\n', E'\n');
  v_chave text;
  v_valor text;
BEGIN
  FOR v_chave, v_valor IN SELECT key, value FROM jsonb_each_text(coalesce(p_valores, '{}'::jsonb)) LOOP
    v_texto := replace(v_texto, '{{' || v_chave || '}}', coalesce(v_valor, ''));
  END LOOP;
  -- linhas só com espaços viram vazias; 3+ quebras viram uma linha em branco
  v_texto := regexp_replace(v_texto, '[ \t]+\n', E'\n', 'g');
  v_texto := regexp_replace(v_texto, '\n{3,}', E'\n\n', 'g');
  RETURN btrim(v_texto, E' \n\t');
END;
$$;

-- ---------------------------------------------------------------------
-- 4. fn_osr_preparar_notificacao v2 (INVOKER: RLS vale)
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

  IF jsonb_array_length(v_entregues) > 0 THEN
    v_bloco_ent := 'Itens entregues (' || jsonb_array_length(v_entregues) || '):';
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_entregues) LOOP
      v_bloco_ent := v_bloco_ent || E'\n- ' || (v_item ->> 'seq') || '. ' || (v_item ->> 'descricao')
                  || coalesce(' (nº de série ' || nullif(v_item ->> 'numero_serie', '') || ')', '')
                  || coalesce(' - garantia até ' || (v_item ->> 'garantia_ate'), '');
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

-- ---------------------------------------------------------------------
-- 5. osr_notificacoes.texto_editado + fn_osr_notificacao_criar v2
--    (assinatura nova: a v1 com 5 parâmetros sai; chamadas antigas
--     continuam válidas porque os novos parâmetros têm padrão)
-- ---------------------------------------------------------------------
ALTER TABLE public.osr_notificacoes ADD COLUMN IF NOT EXISTS texto_editado boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.osr_notificacoes.texto_editado IS
  'Assunto ou corpo editados no modal antes do envio (assunto/texto guardam exatamente o que foi enviado).';

DROP FUNCTION IF EXISTS public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean);

CREATE OR REPLACE FUNCTION public.fn_osr_notificacao_criar(
  p_ordem_id            uuid,
  p_email               text,
  p_incluir_comprovante boolean DEFAULT false,
  p_reenvio_motivo      text    DEFAULT NULL,
  p_atualizar_crm       boolean DEFAULT false,
  p_assunto             text    DEFAULT NULL,
  p_texto               text    DEFAULT NULL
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
  v_assunto  text := nullif(btrim(regexp_replace(coalesce(p_assunto, ''), '\s+', ' ', 'g')), '');
  v_texto    text := nullif(btrim(replace(coalesce(p_texto, ''), E'\r\n', E'\n'), E' \n\t'), '');
  v_padrao_a text;
  v_padrao_t text;
  v_editado  boolean;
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
  IF length(v_assunto) > 200 THEN
    RAISE EXCEPTION 'O assunto do e-mail pode ter no máximo 200 caracteres.' USING ERRCODE = '22023';
  END IF;
  IF length(v_texto) > 10000 THEN
    RAISE EXCEPTION 'O texto do e-mail pode ter no máximo 10.000 caracteres.' USING ERRCODE = '22023';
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

  -- Sem edição, vale o texto renderizado do modelo
  v_padrao_a := v_prep ->> 'assunto';
  v_padrao_t := CASE WHEN v_incluir THEN v_prep ->> 'texto_com_comprovante' ELSE v_prep ->> 'texto' END;
  v_editado  := (v_assunto IS NOT NULL AND v_assunto IS DISTINCT FROM v_padrao_a)
             OR (v_texto IS NOT NULL AND v_texto IS DISTINCT FROM v_padrao_t);
  v_assunto  := coalesce(v_assunto, v_padrao_a);
  v_texto    := coalesce(v_texto, v_padrao_t);

  IF coalesce(p_atualizar_crm, false) THEN
    UPDATE public.log_clientes SET email = v_email WHERE id = v_o.cliente_id;
  END IF;

  BEGIN
    INSERT INTO public.osr_notificacoes (
      tenant_id, ordem_id, email_destinatario, email_crm, assunto, texto, texto_editado,
      incluir_comprovante, comprovante_path, reenvio_motivo, enviado_por)
    VALUES (
      v_tenant, p_ordem_id, v_email, v_prep -> 'cliente' ->> 'email_crm', v_assunto, v_texto, v_editado,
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
    'assunto',         v_assunto,
    'texto_base',      v_texto,
    'texto_editado',   v_editado,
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
-- 6. Permissões
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_sistema_email_templates_carimbar()                                     FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_email_template_padrao(text)                                            FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_email_template_renderizar(text, jsonb)                                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_preparar_notificacao(uuid)                                         FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text)  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_email_template_padrao(text)                                         TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_email_template_renderizar(text, jsonb)                              TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_osr_preparar_notificacao(uuid)                                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text) TO authenticated;

COMMIT;

-- =====================================================================
-- ROLLBACK (executar manualmente, se necessário):
-- BEGIN;
--   DROP FUNCTION IF EXISTS public.fn_osr_notificacao_criar(uuid, text, boolean, text, boolean, text, text);
--   -- 5 e 4: reaplique as seções 3 e 4 de 20261218_osr_fase4_e4_notificacao_eventos.sql
--   --        (fn_osr_preparar_notificacao v1 e fn_osr_notificacao_criar v1) e os GRANTs da seção 7 dela
--   ALTER TABLE public.osr_notificacoes DROP COLUMN IF EXISTS texto_editado;
--   DROP FUNCTION IF EXISTS public.fn_email_template_renderizar(text, jsonb);
--   DROP FUNCTION IF EXISTS public.fn_email_template_padrao(text);
--   DROP TABLE    IF EXISTS public.sistema_email_templates;
--   DROP FUNCTION IF EXISTS public.fn_sistema_email_templates_carimbar();
-- COMMIT;
-- (Republique também a versão anterior da Edge Function osr-n8n.)
-- =====================================================================
