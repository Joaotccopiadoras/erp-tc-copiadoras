-- =====================================================================
-- Logística · Fase 1 · Entrega 2
-- Ledger atômico, integração OSR/Requisições e disponibilidade com
-- "Em Recondicionamento".
--
--   1. log_movimentacoes vira um ledger: colunas novas (origem_modulo,
--      observacao, sentido, saldo do local antes/depois, grupo_id da
--      transferência), tipos normalizados (ENTRADA, SAIDA, TRANSFERENCIA,
--      AJUSTE_POSITIVO, AJUSTE_NEGATIVO) e quantidade sempre positiva.
--   2. Carga inicial de log_saldos_estoque a partir de log_produto_saldos
--      (por local) e de estoque_atual (a diferença vai para o local padrão
--      de entrada), com movimentação de "saldo inicial" no ledger.
--      log_produto_saldos sai.
--   3. Travas: ledger só de inserção (UPDATE/DELETE recusados) e inserção,
--      saldo por local, estoque_atual, custo_medio e ultimo_custo só pelo
--      motor de movimentação (marca da transação ligada pela RPC).
--   4. fn_log_movimentar_estoque (SECURITY INVOKER): única porta de entrada
--      do saldo. fn_log_movimentar_estoque_lote: vários movimentos numa
--      transação. fn_log_local_saida_auto: escolha do local de saída.
--   5. fn_req_atender(p_req_id, p_local_id DEFAULT NULL) e
--      fn_osr_movimentar_estoque_item passam pelo motor (local padrão OSR,
--      com reserva no primeiro local ativo com saldo).
--   6. vw_log_catalogo_disponibilidade e fn_log_catalogo_buscar (paginada),
--      com qtd_em_recondicionamento e qtd_em_compra.
--   Saldo negativo controlado: log_saldos_estoque aceita saldo negativo;
--   o motor só o permite em SAIDA/AJUSTE_NEGATIVO com p_permitir_negativo
--   (venda e peças da OST faturadas antes da NF de compra). TRANSFERENCIA,
--   requisição e OSR nunca deixam saldo negativo.
--
-- Para colar e rodar no SQL Editor do Supabase: sem BEGIN/COMMIT externos,
-- sem TEMP TABLE, sem schema auxiliar; checagens em blocos DO
-- independentes. Pode ser rodada de novo. ANTES: backup.
-- DEPOIS: supabase/tests/log_fase1_e2_check.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Guardas
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_qtd     integer;
  v_lista   text;
BEGIN
  IF to_regclass('public.log_saldos_estoque') IS NULL
     OR to_regclass('public.log_locais_estoque') IS NULL
     OR to_regprocedure('public.fn_log_validar_tenant_refs()') IS NULL
     OR to_regprocedure('public.fn_osr_nome_usuario_atual()') IS NULL THEN
    RAISE EXCEPTION 'E2 abortada: aplique antes a E1 (20261222_log_fase1_e1_schema_locais.sql).';
  END IF;

  SELECT count(*) INTO v_qtd FROM public.empresas_saas;
  IF v_qtd <> 1 THEN
    RAISE EXCEPTION 'E2 abortada: a carga inicial de saldos espera exatamente uma empresa em empresas_saas e encontrei %.', v_qtd;
  END IF;

  -- Nenhum gatilho legado pode mexer no estoque por fora do motor
  SELECT string_agg(format('%s.%s', c.relname, t.tgname), ', ') INTO v_lista
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_proc p  ON p.oid = t.tgfoid
  WHERE NOT t.tgisinternal
    AND c.relnamespace = 'public'::regnamespace
    AND c.relname IN ('log_movimentacoes', 'log_produtos', 'log_saldos_estoque')
    AND p.proname NOT LIKE 'fn_log_%'
    AND p.prosrc ~ '(estoque_atual|log_produto_saldos|log_saldos_estoque)';
  IF v_lista IS NOT NULL THEN
    RAISE EXCEPTION 'E2 abortada: gatilhos legados alteram estoque por fora do motor: %. Revise antes de aplicar.', v_lista;
  END IF;

  -- Tipos legados conhecidos
  SELECT string_agg(DISTINCT coalesce(tipo, '(nulo)'), ', ') INTO v_lista
  FROM public.log_movimentacoes
  WHERE tipo IS NULL
     OR tipo NOT IN ('Entrada', 'Saída', 'Saida', 'Ajuste',
                     'ENTRADA', 'SAIDA', 'TRANSFERENCIA', 'AJUSTE_POSITIVO', 'AJUSTE_NEGATIVO');
  IF v_lista IS NOT NULL THEN
    RAISE EXCEPTION 'E2 abortada: log_movimentacoes tem tipos desconhecidos (%). Classifique-os antes de aplicar.', v_lista;
  END IF;

  SELECT count(*) INTO v_qtd FROM public.log_movimentacoes WHERE quantidade IS NULL OR quantidade = 0;
  IF v_qtd > 0 THEN
    RAISE EXCEPTION 'E2 abortada: % movimentação(ões) com quantidade nula ou zero. Revise antes de aplicar.', v_qtd;
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 1. Ledger: colunas novas e normalização do legado
-- ---------------------------------------------------------------------
ALTER TABLE public.log_movimentacoes
  ADD COLUMN IF NOT EXISTS origem_modulo         text,
  ADD COLUMN IF NOT EXISTS observacao            text,
  ADD COLUMN IF NOT EXISTS sentido               smallint,
  ADD COLUMN IF NOT EXISTS saldo_local_anterior  numeric(12,3),
  ADD COLUMN IF NOT EXISTS saldo_local_posterior numeric(12,3),
  ADD COLUMN IF NOT EXISTS grupo_id              uuid;

-- Normalização (antes das travas da seção 3; só toca valores legados)
DO $$
DECLARE
  v_qtd integer;
BEGIN
  UPDATE public.log_movimentacoes
  SET sentido    = CASE
                     WHEN tipo = 'Entrada' THEN 1
                     WHEN tipo IN ('Saída', 'Saida') THEN -1
                     WHEN tipo = 'Ajuste' AND quantidade > 0 THEN 1
                     ELSE -1
                   END,
      tipo       = CASE
                     WHEN tipo = 'Entrada' THEN 'ENTRADA'
                     WHEN tipo IN ('Saída', 'Saida') THEN 'SAIDA'
                     WHEN tipo = 'Ajuste' AND quantidade > 0 THEN 'AJUSTE_POSITIVO'
                     ELSE 'AJUSTE_NEGATIVO'
                   END,
      quantidade = abs(quantidade)
  WHERE tipo IN ('Entrada', 'Saída', 'Saida', 'Ajuste');
  GET DIAGNOSTICS v_qtd = ROW_COUNT;
  RAISE NOTICE 'E2: % movimentação(ões) legada(s) normalizada(s).', v_qtd;

  -- Já nos códigos novos, mas sem sentido (ex.: rodada parcial)
  UPDATE public.log_movimentacoes
  SET sentido = CASE WHEN tipo IN ('ENTRADA', 'AJUSTE_POSITIVO') THEN 1 ELSE -1 END
  WHERE sentido IS NULL AND tipo <> 'TRANSFERENCIA';

  UPDATE public.log_movimentacoes
  SET origem_modulo = CASE
                        WHEN documento_id IS NOT NULL                                   THEN 'NF_ENTRADA'
                        WHEN documento LIKE 'INV-%'                                     THEN 'INVENTARIO'
                        WHEN documento LIKE 'OSR-%' OR centro_custo = 'Recondicionamento' THEN 'OSR'
                        WHEN documento_ref LIKE 'REQ-%'                                 THEN 'REQUISICAO'
                        WHEN documento LIKE 'PED-%'                                     THEN 'VENDA'
                        WHEN documento LIKE 'OS-%'                                      THEN 'OST'
                        ELSE 'MANUAL'
                      END
  WHERE origem_modulo IS NULL;

  -- Local da movimentação legada (quando só origem/destino foram gravados)
  UPDATE public.log_movimentacoes
  SET local_id = CASE WHEN sentido = 1 THEN destino_id ELSE origem_id END
  WHERE local_id IS NULL AND coalesce(destino_id, origem_id) IS NOT NULL;
END $$;

ALTER TABLE public.log_movimentacoes
  ALTER COLUMN origem_modulo SET DEFAULT 'MANUAL',
  ALTER COLUMN origem_modulo SET NOT NULL,
  ALTER COLUMN sentido SET NOT NULL;

ALTER TABLE public.log_movimentacoes DROP CONSTRAINT IF EXISTS log_movimentacoes_tipo_chk;
ALTER TABLE public.log_movimentacoes DROP CONSTRAINT IF EXISTS log_movimentacoes_origem_modulo_chk;
ALTER TABLE public.log_movimentacoes DROP CONSTRAINT IF EXISTS log_movimentacoes_sentido_chk;
ALTER TABLE public.log_movimentacoes DROP CONSTRAINT IF EXISTS log_movimentacoes_quantidade_chk;
ALTER TABLE public.log_movimentacoes
  ADD CONSTRAINT log_movimentacoes_tipo_chk
    CHECK (tipo IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA', 'AJUSTE_POSITIVO', 'AJUSTE_NEGATIVO')),
  ADD CONSTRAINT log_movimentacoes_origem_modulo_chk
    CHECK (origem_modulo IN ('MANUAL', 'REQUISICAO', 'OSR', 'INVENTARIO', 'NF_ENTRADA', 'VENDA', 'OST')),
  ADD CONSTRAINT log_movimentacoes_sentido_chk CHECK (sentido IN (-1, 1)),
  ADD CONSTRAINT log_movimentacoes_quantidade_chk CHECK (quantidade > 0);

CREATE INDEX IF NOT EXISTS log_movimentacoes_produto_idx ON public.log_movimentacoes (produto_id, data_movimentacao DESC);
CREATE INDEX IF NOT EXISTS log_movimentacoes_local_idx   ON public.log_movimentacoes (local_id);
CREATE INDEX IF NOT EXISTS log_movimentacoes_doc_idx     ON public.log_movimentacoes (documento_id) WHERE documento_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS log_movimentacoes_grupo_idx   ON public.log_movimentacoes (grupo_id) WHERE grupo_id IS NOT NULL;

COMMENT ON COLUMN public.log_movimentacoes.tipo IS 'ENTRADA, SAIDA, TRANSFERENCIA, AJUSTE_POSITIVO ou AJUSTE_NEGATIVO.';
COMMENT ON COLUMN public.log_movimentacoes.quantidade IS 'Sempre positiva; o sinal está em sentido.';
COMMENT ON COLUMN public.log_movimentacoes.sentido IS '+1 entra no local (local_id), -1 sai do local.';
COMMENT ON COLUMN public.log_movimentacoes.grupo_id IS 'Liga as duas linhas (saída e entrada) de uma transferência.';
COMMENT ON COLUMN public.log_movimentacoes.origem_modulo IS 'Quem gerou: MANUAL, REQUISICAO, OSR, INVENTARIO, NF_ENTRADA, VENDA ou OST.';
COMMENT ON TABLE public.log_movimentacoes IS
  'Ledger de estoque, só de inserção. Escrito apenas por fn_log_movimentar_estoque.';

-- ---------------------------------------------------------------------
-- 2. Carga inicial de log_saldos_estoque e saída de log_produto_saldos
-- ---------------------------------------------------------------------
-- 2.1 Trava de exclusão de local sem log_produto_saldos
CREATE OR REPLACE FUNCTION public.fn_log_locais_bloquear_exclusao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  f         record;
  v_existe  boolean;
BEGIN
  IF EXISTS (SELECT 1 FROM public.log_saldos_estoque s
             WHERE s.local_id = OLD.id AND (s.quantidade_disponivel > 0 OR s.quantidade_reservada > 0)) THEN
    RAISE EXCEPTION 'O local "%" tem saldo em estoque e não pode ser excluído. Inative-o.', OLD.nome
      USING ERRCODE = 'P0001';
  END IF;

  FOR f IN
    SELECT cl.relname AS tabela, a.attname AS coluna
    FROM pg_constraint c
    JOIN pg_class cl    ON cl.oid = c.conrelid
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE c.contype = 'f' AND c.confrelid = 'public.log_locais_estoque'::regclass
      AND cl.relnamespace = 'public'::regnamespace
      AND cl.relname NOT IN ('log_saldos_estoque', 'log_produto_saldos')
  LOOP
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I WHERE %I = $1)', f.tabela, f.coluna) INTO v_existe USING OLD.id;
    IF v_existe THEN
      RAISE EXCEPTION 'O local "%" tem movimentações ou registros vinculados (%) e não pode ser excluído. Inative-o.', OLD.nome, f.tabela
        USING ERRCODE = 'P0001';
    END IF;
  END LOOP;
  RETURN OLD;
END;
$$;

-- 2.2 Carga (só produtos ainda sem nenhuma linha em log_saldos_estoque)
DO $$
DECLARE
  r              record;
  s              record;
  v_tem_legado   boolean := to_regclass('public.log_produto_saldos') IS NOT NULL;
  v_padrao       uuid;
  v_soma         numeric;
  v_dif          numeric;
  v_produtos     integer := 0;
  v_linhas       integer := 0;
  v_ajustados    integer := 0;
  v_divergentes  integer;
BEGIN
  FOR r IN
    SELECT p.id, p.tenant_id, p.nome, greatest(coalesce(p.estoque_atual, 0), 0) AS global
    FROM public.log_produtos p
    WHERE NOT EXISTS (SELECT 1 FROM public.log_saldos_estoque x WHERE x.produto_id = p.id)
  LOOP
    v_soma := 0;

    IF v_tem_legado THEN
      FOR s IN EXECUTE
        'SELECT ps.local_id, sum(ps.quantidade) AS qtd
           FROM public.log_produto_saldos ps
           JOIN public.log_locais_estoque l ON l.id = ps.local_id AND l.tenant_id = $2
          WHERE ps.produto_id = $1 AND ps.quantidade > 0
          GROUP BY ps.local_id'
        USING r.id, r.tenant_id
      LOOP
        INSERT INTO public.log_saldos_estoque (tenant_id, produto_id, local_id, quantidade_disponivel)
        VALUES (r.tenant_id, r.id, s.local_id, s.qtd);
        INSERT INTO public.log_movimentacoes (tenant_id, produto_id, tipo, sentido, quantidade, local_id, destino_id,
                                              custo_unitario, documento, origem_modulo, observacao, usuario_nome,
                                              saldo_local_anterior, saldo_local_posterior)
        VALUES (r.tenant_id, r.id, 'AJUSTE_POSITIVO', 1, s.qtd, s.local_id, s.local_id, 0, 'SALDO-INICIAL-E2',
                'INVENTARIO', 'Saldo inicial por local (log_produto_saldos) na implantação do ledger.', 'Sistema', 0, s.qtd);
        v_soma := v_soma + s.qtd;
        v_linhas := v_linhas + 1;
      END LOOP;
    END IF;

    v_dif := r.global - v_soma;
    IF v_dif > 0 THEN
      SELECT l.id INTO v_padrao
      FROM public.log_locais_estoque l
      WHERE l.tenant_id = r.tenant_id AND l.ativo
      ORDER BY l.padrao_entrada DESC, l.ordem, l.nome
      LIMIT 1;
      IF v_padrao IS NULL THEN
        RAISE EXCEPTION 'E2 abortada: a empresa do produto "%" não tem local ativo para receber o saldo inicial.', r.nome;
      END IF;
      INSERT INTO public.log_saldos_estoque (tenant_id, produto_id, local_id, quantidade_disponivel)
      VALUES (r.tenant_id, r.id, v_padrao, v_dif)
      ON CONFLICT (tenant_id, produto_id, local_id)
      DO UPDATE SET quantidade_disponivel = public.log_saldos_estoque.quantidade_disponivel + EXCLUDED.quantidade_disponivel;
      INSERT INTO public.log_movimentacoes (tenant_id, produto_id, tipo, sentido, quantidade, local_id, destino_id,
                                            custo_unitario, documento, origem_modulo, observacao, usuario_nome,
                                            saldo_local_anterior, saldo_local_posterior)
      VALUES (r.tenant_id, r.id, 'AJUSTE_POSITIVO', 1, v_dif, v_padrao, v_padrao, 0, 'SALDO-INICIAL-E2',
              'INVENTARIO', 'Saldo inicial sem local (estoque_atual) lançado no local padrão de entrada.', 'Sistema',
              coalesce((SELECT x.quantidade_disponivel - v_dif FROM public.log_saldos_estoque x
                        WHERE x.produto_id = r.id AND x.local_id = v_padrao), 0),
              (SELECT x.quantidade_disponivel FROM public.log_saldos_estoque x
                WHERE x.produto_id = r.id AND x.local_id = v_padrao));
      v_linhas := v_linhas + 1;
    ELSIF v_dif < 0 THEN
      -- Contagem por local maior que o global: vale a contagem por local
      v_ajustados := v_ajustados + 1;
    END IF;

    UPDATE public.log_produtos
    SET estoque_atual = (SELECT coalesce(sum(x.quantidade_disponivel), 0) FROM public.log_saldos_estoque x WHERE x.produto_id = r.id)
    WHERE id = r.id AND estoque_atual IS DISTINCT FROM
          (SELECT coalesce(sum(x.quantidade_disponivel), 0) FROM public.log_saldos_estoque x WHERE x.produto_id = r.id);
    v_produtos := v_produtos + 1;
  END LOOP;

  -- Conferência: estoque_atual = soma dos saldos por local, para todo produto
  SELECT count(*) INTO v_divergentes
  FROM public.log_produtos p
  WHERE coalesce(p.estoque_atual, 0) <>
        (SELECT coalesce(sum(x.quantidade_disponivel), 0) FROM public.log_saldos_estoque x WHERE x.produto_id = p.id);
  IF v_divergentes > 0 THEN
    RAISE EXCEPTION 'E2 abortada: % produto(s) com estoque_atual diferente da soma dos saldos por local.', v_divergentes;
  END IF;

  RAISE NOTICE 'E2 carga de saldos: % produto(s) avaliados, % linha(s) de saldo criadas, % produto(s) com contagem por local maior que o global (vale a contagem).',
    v_produtos, v_linhas, v_ajustados;
END $$;

-- 2.3 log_produto_saldos sai (nenhuma função pode citá-la)
DO $$
DECLARE
  v_funcoes text;
BEGIN
  SELECT string_agg(p.proname, ', ') INTO v_funcoes
  FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace AND p.prosrc ~ '\mlog_produto_saldos\M'
    AND p.proname <> 'fn_log_locais_bloquear_exclusao';
  IF v_funcoes IS NOT NULL THEN
    RAISE EXCEPTION 'E2 abortada: funções ainda citam log_produto_saldos: %.', v_funcoes;
  END IF;
END $$;

DROP TABLE IF EXISTS public.log_produto_saldos;

-- 2.4 Saldo negativo controlado: sai a trava quantidade_disponivel >= 0
--     (o motor decide quando pode ficar negativo); reservado segue >= 0.
DO $$
DECLARE
  c record;
BEGIN
  FOR c IN
    SELECT con.conname
    FROM pg_constraint con
    WHERE con.conrelid = 'public.log_saldos_estoque'::regclass
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) ~ 'quantidade_disponivel'
  LOOP
    EXECUTE format('ALTER TABLE public.log_saldos_estoque DROP CONSTRAINT %I', c.conname);
    RAISE NOTICE 'E2: CHECK % removido de log_saldos_estoque (saldo negativo controlado).', c.conname;
  END LOOP;

  -- estoque_atual espelha a soma dos locais: também pode ficar negativo
  FOR c IN
    SELECT con.conname
    FROM pg_constraint con
    WHERE con.conrelid = 'public.log_produtos'::regclass
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) ~ '\mestoque_atual\M'
  LOOP
    EXECUTE format('ALTER TABLE public.log_produtos DROP CONSTRAINT %I', c.conname);
    RAISE NOTICE 'E2: CHECK % removido de log_produtos (estoque_atual = soma dos locais, pode ser negativo).', c.conname;
  END LOOP;

  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                 WHERE conrelid = 'public.log_saldos_estoque'::regclass
                   AND conname = 'log_saldos_estoque_reservada_chk') THEN
    ALTER TABLE public.log_saldos_estoque
      ADD CONSTRAINT log_saldos_estoque_reservada_chk CHECK (quantidade_reservada >= 0);
  END IF;
END $$;

COMMENT ON COLUMN public.log_saldos_estoque.quantidade_disponivel IS
  'Saldo do produto no local. Pode ficar negativo só por venda/OST faturada antes da NF de compra (p_permitir_negativo); a entrada da NF reconcilia.';

-- ---------------------------------------------------------------------
-- 3. Travas do motor
--    A RPC liga a marca local da transação 'log.motor_estoque' = 'on'.
--    authenticated/anon/service_role sem a marca: recusado. Manutenção
--    como superusuário (SQL Editor) passa.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_log_motor_ativo()
RETURNS boolean
LANGUAGE sql
VOLATILE
SET search_path = public
AS $$
  SELECT coalesce(current_setting('log.motor_estoque', true), '') = 'on'
      OR current_user NOT IN ('authenticated', 'anon', 'service_role');
$$;

-- Ledger: só de inserção, e inserção só pelo motor
CREATE OR REPLACE FUNCTION public.fn_log_movimentacoes_imutavel()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NOT public.fn_log_motor_ativo() THEN
      RAISE EXCEPTION 'Movimentação de estoque só pelo motor (fn_log_movimentar_estoque).' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  IF current_user IN ('authenticated', 'anon', 'service_role') THEN
    RAISE EXCEPTION 'O ledger de estoque não pode ser alterado nem excluído: lance um ajuste.' USING ERRCODE = '42501';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_movimentacoes_imutavel ON public.log_movimentacoes;
CREATE TRIGGER trg_log_movimentacoes_imutavel
  BEFORE INSERT OR UPDATE OR DELETE ON public.log_movimentacoes
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_movimentacoes_imutavel();

-- Saldo por local: só pelo motor (linha zerada pode sair, ex.: cascata do local)
CREATE OR REPLACE FUNCTION public.fn_log_saldos_somente_motor()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF NOT public.fn_log_motor_ativo() AND (OLD.quantidade_disponivel <> 0 OR OLD.quantidade_reservada <> 0) THEN
      RAISE EXCEPTION 'Saldo de estoque só muda pelo motor (fn_log_movimentar_estoque).' USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;
  IF NOT public.fn_log_motor_ativo() THEN
    RAISE EXCEPTION 'Saldo de estoque só muda pelo motor (fn_log_movimentar_estoque).' USING ERRCODE = '42501';
  END IF;
  NEW.atualizado_em := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_saldos_somente_motor ON public.log_saldos_estoque;
CREATE TRIGGER trg_log_saldos_somente_motor
  BEFORE INSERT OR UPDATE OR DELETE ON public.log_saldos_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_saldos_somente_motor();

-- Produto: estoque_atual, custo_medio e ultimo_custo só pelo motor
CREATE OR REPLACE FUNCTION public.fn_log_produtos_campos_motor()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF public.fn_log_motor_ativo() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF coalesce(NEW.estoque_atual, 0) <> 0 THEN
      RAISE EXCEPTION 'O estoque inicial entra por movimentação (entrada ou inventário), não no cadastro do produto.'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.estoque_atual IS DISTINCT FROM OLD.estoque_atual
     OR NEW.custo_medio IS DISTINCT FROM OLD.custo_medio
     OR NEW.ultimo_custo IS DISTINCT FROM OLD.ultimo_custo THEN
    RAISE EXCEPTION 'Estoque e custo médio só mudam pelo motor de movimentação (fn_log_movimentar_estoque).'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_log_produtos_campos_motor ON public.log_produtos;
CREATE TRIGGER trg_log_produtos_campos_motor
  BEFORE INSERT OR UPDATE ON public.log_produtos
  FOR EACH ROW EXECUTE FUNCTION public.fn_log_produtos_campos_motor();

REVOKE ALL ON FUNCTION public.fn_log_motor_ativo()             FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_movimentacoes_imutavel()  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_saldos_somente_motor()    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_produtos_campos_motor()   FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_motor_ativo() TO authenticated;

-- RLS: ledger sem UPDATE/DELETE; saldo gravável no tenant (o gatilho exige o motor)
DO $$
BEGIN
  DROP POLICY IF EXISTS log_movimentacoes_update_tenant ON public.log_movimentacoes;
  DROP POLICY IF EXISTS log_movimentacoes_delete_tenant ON public.log_movimentacoes;
  REVOKE UPDATE, DELETE, TRUNCATE ON public.log_movimentacoes FROM authenticated, anon;
  GRANT SELECT, INSERT ON public.log_movimentacoes TO authenticated;

  DROP POLICY IF EXISTS log_saldos_estoque_insert_tenant ON public.log_saldos_estoque;
  DROP POLICY IF EXISTS log_saldos_estoque_update_tenant ON public.log_saldos_estoque;
  DROP POLICY IF EXISTS log_saldos_estoque_delete_tenant ON public.log_saldos_estoque;
  CREATE POLICY log_saldos_estoque_insert_tenant ON public.log_saldos_estoque
    FOR INSERT TO authenticated WITH CHECK (tenant_id = public.fn_tenant_atual());
  CREATE POLICY log_saldos_estoque_update_tenant ON public.log_saldos_estoque
    FOR UPDATE TO authenticated USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual());
  CREATE POLICY log_saldos_estoque_delete_tenant ON public.log_saldos_estoque
    FOR DELETE TO authenticated USING (tenant_id = public.fn_tenant_atual());
  REVOKE ALL ON public.log_saldos_estoque FROM anon;
  GRANT SELECT, INSERT, UPDATE, DELETE ON public.log_saldos_estoque TO authenticated;
END $$;

-- ---------------------------------------------------------------------
-- 4. Motor de movimentação
-- ---------------------------------------------------------------------
-- 4.1 Local de saída automático: preferido (se tiver saldo), depois o
--     primeiro local ativo com saldo pela ordem. NULL = sem saldo.
--     p_preferencia: OSR (padrão OSR), VENDA (permite venda) ou ENTRADA.
CREATE OR REPLACE FUNCTION public.fn_log_local_saida_auto(
  p_produto_id  uuid,
  p_quantidade  numeric,
  p_preferencia text DEFAULT 'ENTRADA'
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT l.id
  FROM public.log_saldos_estoque s
  JOIN public.log_locais_estoque l ON l.id = s.local_id AND l.tenant_id = s.tenant_id
  WHERE s.produto_id = p_produto_id
    AND s.tenant_id = public.fn_tenant_atual()
    AND l.ativo
    AND s.quantidade_disponivel >= p_quantidade
  ORDER BY CASE upper(coalesce(p_preferencia, 'ENTRADA'))
             WHEN 'OSR'   THEN l.padrao_osr
             WHEN 'VENDA' THEN l.permite_venda
             ELSE l.padrao_entrada
           END DESC,
           l.ordem, l.nome
  LIMIT 1;
$$;

-- 4.2 RPC única e atômica (a assinatura sem p_permitir_negativo sai, se
--     existir de uma rodada anterior, para não haver sobrecarga ambígua)
DROP FUNCTION IF EXISTS public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text);

CREATE OR REPLACE FUNCTION public.fn_log_movimentar_estoque(
  p_produto_id          uuid,
  p_tipo                text,
  p_quantidade          numeric,
  p_local_origem_id     uuid    DEFAULT NULL,
  p_local_destino_id    uuid    DEFAULT NULL,
  p_custo_unitario      numeric DEFAULT NULL,
  p_origem_modulo       text    DEFAULT 'MANUAL',
  p_documento_ref       text    DEFAULT NULL,
  p_observacao          text    DEFAULT NULL,
  p_documento_id        uuid    DEFAULT NULL,
  p_fornecedor_cliente  text    DEFAULT NULL,
  p_centro_custo        text    DEFAULT NULL,
  p_referencia          text    DEFAULT NULL,
  p_permitir_negativo   boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_tenant      uuid := public.fn_tenant_atual();
  v_tipo        text := upper(btrim(coalesce(p_tipo, '')));
  -- Negativo só em SAIDA/AJUSTE_NEGATIVO pedido explicitamente; nunca em TRANSFERENCIA
  v_negativo    boolean := coalesce(p_permitir_negativo, false)
                           AND upper(btrim(coalesce(p_tipo, ''))) IN ('SAIDA', 'AJUSTE_NEGATIVO');
  v_modulo      text := upper(btrim(coalesce(p_origem_modulo, 'MANUAL')));
  v_qtd         numeric := p_quantidade;
  v_marca       text := current_setting('log.motor_estoque', true);
  v_prod        public.log_produtos%ROWTYPE;
  v_origem      uuid;
  v_destino     uuid;
  v_nome_o      text;
  v_nome_d      text;
  v_ativo       boolean;
  v_saldo_o     numeric;
  v_saldo_d     numeric;
  v_total_ant   numeric;
  v_total       numeric;
  v_custo       numeric;
  v_base_medio  numeric;
  v_custo_medio numeric;
  v_ultimo      numeric;
  v_grupo       uuid;
  v_mov         uuid;
  v_movs        uuid[] := ARRAY[]::uuid[];
  v_usuario     text := auth.jwt() ->> 'email';
  v_usuario_nm  text := public.fn_osr_nome_usuario_atual();
  v_doc         text := nullif(btrim(p_documento_ref), '');
  v_obs         text := nullif(btrim(p_observacao), '');
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Sessão sem empresa: entre novamente.' USING ERRCODE = '42501';
  END IF;
  IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA', 'AJUSTE_POSITIVO', 'AJUSTE_NEGATIVO') THEN
    RAISE EXCEPTION 'Tipo de movimentação inválido: %. Use ENTRADA, SAIDA, TRANSFERENCIA, AJUSTE_POSITIVO ou AJUSTE_NEGATIVO.', p_tipo
      USING ERRCODE = '22023';
  END IF;
  IF v_modulo NOT IN ('MANUAL', 'REQUISICAO', 'OSR', 'INVENTARIO', 'NF_ENTRADA', 'VENDA', 'OST') THEN
    RAISE EXCEPTION 'Origem da movimentação inválida: %.', p_origem_modulo USING ERRCODE = '22023';
  END IF;
  IF v_qtd IS NULL OR v_qtd <= 0 THEN
    RAISE EXCEPTION 'A quantidade precisa ser maior que zero.' USING ERRCODE = '22023';
  END IF;
  IF v_qtd <> round(v_qtd, 3) OR v_qtd >= 1000000000 THEN
    RAISE EXCEPTION 'Quantidade fora do formato (até 9 dígitos inteiros e 3 decimais): %.', v_qtd USING ERRCODE = '22023';
  END IF;
  IF p_custo_unitario IS NOT NULL AND p_custo_unitario < 0 THEN
    RAISE EXCEPTION 'O custo unitário não pode ser negativo.' USING ERRCODE = '22023';
  END IF;

  -- Produto do tenant, travado: serializa os movimentos do mesmo produto
  SELECT * INTO v_prod FROM public.log_produtos
  WHERE id = p_produto_id AND tenant_id = v_tenant
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto não encontrado nesta empresa.' USING ERRCODE = '42501';
  END IF;
  IF coalesce(v_prod.unidade_medida, 'un') = 'un' AND v_qtd <> trunc(v_qtd) THEN
    RAISE EXCEPTION 'Quantidade fracionada (%) não se aplica a "%", controlado em unidades inteiras.', v_qtd, v_prod.nome
      USING ERRCODE = 'P0001';
  END IF;

  -- Locais por tipo
  IF v_tipo IN ('ENTRADA', 'AJUSTE_POSITIVO') THEN
    IF p_local_origem_id IS NOT NULL THEN
      RAISE EXCEPTION 'Em % informe só o local de destino.', v_tipo USING ERRCODE = '22023';
    END IF;
    v_destino := p_local_destino_id;
    IF v_destino IS NULL THEN
      SELECT l.id INTO v_destino FROM public.log_locais_estoque l
      WHERE l.tenant_id = v_tenant AND l.ativo
      ORDER BY CASE WHEN v_modulo = 'OSR' THEN l.padrao_osr ELSE l.padrao_entrada END DESC, l.ordem, l.nome
      LIMIT 1;
      IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Nenhum local de estoque ativo para receber a entrada.' USING ERRCODE = 'P0001';
      END IF;
    END IF;
  ELSIF v_tipo IN ('SAIDA', 'AJUSTE_NEGATIVO') THEN
    IF p_local_destino_id IS NOT NULL THEN
      RAISE EXCEPTION 'Em % informe só o local de origem.', v_tipo USING ERRCODE = '22023';
    END IF;
    v_origem := p_local_origem_id;
    IF v_origem IS NULL THEN
      IF v_tipo = 'AJUSTE_NEGATIVO' THEN
        RAISE EXCEPTION 'Informe o local do ajuste negativo.' USING ERRCODE = '22023';
      END IF;
      v_origem := public.fn_log_local_saida_auto(p_produto_id, v_qtd,
                    CASE v_modulo WHEN 'OSR' THEN 'OSR' WHEN 'VENDA' THEN 'VENDA' ELSE 'ENTRADA' END);
      IF v_origem IS NULL AND v_negativo THEN
        -- Saldo negativo controlado: local preferido do módulo (venda: local
        -- de venda), depois o padrão de entrada, depois a ordem
        SELECT l.id INTO v_origem FROM public.log_locais_estoque l
        WHERE l.tenant_id = v_tenant AND l.ativo
        ORDER BY CASE v_modulo WHEN 'OSR' THEN l.padrao_osr WHEN 'VENDA' THEN l.permite_venda ELSE l.padrao_entrada END DESC,
                 l.padrao_entrada DESC, l.ordem, l.nome
        LIMIT 1;
      END IF;
      IF v_origem IS NULL THEN
        SELECT coalesce(sum(s.quantidade_disponivel), 0) INTO v_total
        FROM public.log_saldos_estoque s WHERE s.produto_id = p_produto_id AND s.tenant_id = v_tenant;
        RAISE EXCEPTION 'Estoque insuficiente de "%": nenhum local ativo tem % (saldo total %).',
          v_prod.nome, trim_scale(v_qtd), trim_scale(v_total) USING ERRCODE = 'P0001';
      END IF;
    END IF;
  ELSE -- TRANSFERENCIA
    v_origem  := p_local_origem_id;
    v_destino := p_local_destino_id;
    IF v_origem IS NULL OR v_destino IS NULL THEN
      RAISE EXCEPTION 'Na transferência informe o local de origem e o de destino.' USING ERRCODE = '22023';
    END IF;
    IF v_origem = v_destino THEN
      RAISE EXCEPTION 'Origem e destino da transferência precisam ser diferentes.' USING ERRCODE = '22023';
    END IF;
  END IF;

  IF v_origem IS NOT NULL THEN
    SELECT l.nome, l.ativo INTO v_nome_o, v_ativo FROM public.log_locais_estoque l
    WHERE l.id = v_origem AND l.tenant_id = v_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Local de origem não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT v_ativo THEN
      RAISE EXCEPTION 'O local "%" está inativo.', v_nome_o USING ERRCODE = 'P0001';
    END IF;
  END IF;
  IF v_destino IS NOT NULL THEN
    SELECT l.nome, l.ativo INTO v_nome_d, v_ativo FROM public.log_locais_estoque l
    WHERE l.id = v_destino AND l.tenant_id = v_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Local de destino não encontrado nesta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT v_ativo THEN
      RAISE EXCEPTION 'O local "%" está inativo.', v_nome_d USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- Liga o motor (marca local da transação)
  PERFORM set_config('log.motor_estoque', 'on', true);

  SELECT coalesce(sum(s.quantidade_disponivel), 0) INTO v_total_ant
  FROM public.log_saldos_estoque s WHERE s.produto_id = p_produto_id AND s.tenant_id = v_tenant;

  -- Linha do destino (criada se faltar) e travas em ordem fixa. Com saldo
  -- negativo permitido, a origem também pode não ter linha ainda.
  IF v_destino IS NOT NULL THEN
    INSERT INTO public.log_saldos_estoque (tenant_id, produto_id, local_id)
    VALUES (v_tenant, p_produto_id, v_destino)
    ON CONFLICT (tenant_id, produto_id, local_id) DO NOTHING;
  END IF;
  IF v_origem IS NOT NULL AND v_negativo THEN
    INSERT INTO public.log_saldos_estoque (tenant_id, produto_id, local_id)
    VALUES (v_tenant, p_produto_id, v_origem)
    ON CONFLICT (tenant_id, produto_id, local_id) DO NOTHING;
  END IF;
  PERFORM 1 FROM public.log_saldos_estoque s
  WHERE s.tenant_id = v_tenant AND s.produto_id = p_produto_id AND s.local_id IN (v_origem, v_destino)
  ORDER BY s.local_id
  FOR UPDATE;

  IF v_origem IS NOT NULL THEN
    SELECT s.quantidade_disponivel INTO v_saldo_o FROM public.log_saldos_estoque s
    WHERE s.tenant_id = v_tenant AND s.produto_id = p_produto_id AND s.local_id = v_origem;
    v_saldo_o := coalesce(v_saldo_o, 0);
    IF v_saldo_o < v_qtd AND NOT v_negativo THEN
      RAISE EXCEPTION 'Estoque insuficiente de "%" em "%": saldo %, pedido %.',
        v_prod.nome, v_nome_o, trim_scale(v_saldo_o), trim_scale(v_qtd) USING ERRCODE = 'P0001';
    END IF;
  END IF;
  IF v_destino IS NOT NULL THEN
    SELECT s.quantidade_disponivel INTO v_saldo_d FROM public.log_saldos_estoque s
    WHERE s.tenant_id = v_tenant AND s.produto_id = p_produto_id AND s.local_id = v_destino;
  END IF;

  -- Custo do movimento
  v_custo := CASE
               WHEN p_custo_unitario IS NOT NULL THEN p_custo_unitario
               ELSE coalesce(nullif(v_prod.custo_medio, 0), v_prod.custo_base, 0)
             END;

  -- Saldos
  IF v_origem IS NOT NULL THEN
    UPDATE public.log_saldos_estoque
    SET quantidade_disponivel = quantidade_disponivel - v_qtd
    WHERE tenant_id = v_tenant AND produto_id = p_produto_id AND local_id = v_origem;
  END IF;
  IF v_destino IS NOT NULL THEN
    UPDATE public.log_saldos_estoque
    SET quantidade_disponivel = quantidade_disponivel + v_qtd
    WHERE tenant_id = v_tenant AND produto_id = p_produto_id AND local_id = v_destino;
  END IF;

  -- Ledger
  IF v_tipo = 'TRANSFERENCIA' THEN
    v_grupo := gen_random_uuid();
  END IF;

  IF v_origem IS NOT NULL THEN
    INSERT INTO public.log_movimentacoes (
      tenant_id, produto_id, tipo, sentido, quantidade, local_id, origem_id, destino_id, custo_unitario,
      documento, documento_ref, documento_id, fornecedor_cliente, centro_custo, origem_modulo, observacao,
      saldo_local_anterior, saldo_local_posterior, grupo_id, usuario_id, usuario, usuario_nome, data_movimentacao
    ) VALUES (
      v_tenant, p_produto_id, v_tipo, -1, v_qtd, v_origem, v_origem, v_destino, v_custo,
      v_doc, nullif(btrim(p_referencia), ''), p_documento_id, nullif(btrim(p_fornecedor_cliente), ''),
      nullif(btrim(p_centro_custo), ''), v_modulo, v_obs,
      v_saldo_o, v_saldo_o - v_qtd, v_grupo, auth.uid(), v_usuario, v_usuario_nm, now()
    )
    RETURNING id INTO v_mov;
    v_movs := v_movs || v_mov;
  END IF;
  IF v_destino IS NOT NULL THEN
    INSERT INTO public.log_movimentacoes (
      tenant_id, produto_id, tipo, sentido, quantidade, local_id, origem_id, destino_id, custo_unitario,
      documento, documento_ref, documento_id, fornecedor_cliente, centro_custo, origem_modulo, observacao,
      saldo_local_anterior, saldo_local_posterior, grupo_id, usuario_id, usuario, usuario_nome, data_movimentacao
    ) VALUES (
      v_tenant, p_produto_id, v_tipo, 1, v_qtd, v_destino, v_origem, v_destino, v_custo,
      v_doc, nullif(btrim(p_referencia), ''), p_documento_id, nullif(btrim(p_fornecedor_cliente), ''),
      nullif(btrim(p_centro_custo), ''), v_modulo, v_obs,
      v_saldo_d, v_saldo_d + v_qtd, v_grupo, auth.uid(), v_usuario, v_usuario_nm, now()
    )
    RETURNING id INTO v_mov;
    v_movs := v_movs || v_mov;
  END IF;

  -- Custo médio ponderado (entrada com custo) e último custo
  v_custo_medio := v_prod.custo_medio;
  v_ultimo      := v_prod.ultimo_custo;
  -- Saldo total anterior <= 0 (zerado ou negativo por venda antes da NF):
  -- o custo médio passa a ser o custo desta entrada (sem ponderar com
  -- saldo negativo, que distorceria o valor ou dividiria por zero).
  IF v_tipo = 'ENTRADA' AND coalesce(p_custo_unitario, 0) > 0 THEN
    v_base_medio := coalesce(nullif(v_prod.custo_medio, 0), nullif(v_prod.custo_base, 0));
    IF v_total_ant <= 0 OR v_base_medio IS NULL THEN
      v_custo_medio := round(p_custo_unitario, 4);
    ELSE
      v_custo_medio := round((v_total_ant * v_base_medio + v_qtd * p_custo_unitario) / (v_total_ant + v_qtd), 4);
    END IF;
    v_ultimo := round(p_custo_unitario, 4);
  END IF;

  -- Saldo global (estoque_atual, mantido por compatibilidade) = soma dos locais
  SELECT coalesce(sum(s.quantidade_disponivel), 0) INTO v_total
  FROM public.log_saldos_estoque s WHERE s.produto_id = p_produto_id AND s.tenant_id = v_tenant;

  UPDATE public.log_produtos
  SET estoque_atual = v_total,
      custo_medio   = v_custo_medio,
      ultimo_custo  = v_ultimo
  WHERE id = p_produto_id;

  -- Desliga o motor (volta ao estado de quem chamou)
  PERFORM set_config('log.motor_estoque', coalesce(v_marca, ''), true);

  RETURN jsonb_build_object(
    'produto_id',      p_produto_id,
    'produto',         v_prod.nome,
    'tipo',            v_tipo,
    'quantidade',      v_qtd,
    'movimentacoes',   to_jsonb(v_movs),
    'grupo_id',        v_grupo,
    'local_origem',    CASE WHEN v_origem IS NULL THEN NULL ELSE jsonb_build_object(
                         'id', v_origem, 'nome', v_nome_o, 'saldo_anterior', v_saldo_o, 'saldo_atual', v_saldo_o - v_qtd) END,
    'local_destino',   CASE WHEN v_destino IS NULL THEN NULL ELSE jsonb_build_object(
                         'id', v_destino, 'nome', v_nome_d, 'saldo_anterior', v_saldo_d, 'saldo_atual', v_saldo_d + v_qtd) END,
    'estoque_anterior', v_total_ant,
    'estoque_total',   v_total,
    'saldo_negativo',  (v_origem IS NOT NULL AND v_saldo_o - v_qtd < 0),
    'custo_unitario',  v_custo,
    'custo_medio',     v_custo_medio,
    'ultimo_custo',    v_ultimo
  );
END;
$$;

COMMENT ON FUNCTION public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean) IS
  'Única porta de alteração de saldo: valida tenant e locais ativos, trava produto e saldos, impede saldo negativo (exceto SAIDA/AJUSTE_NEGATIVO com p_permitir_negativo; TRANSFERENCIA nunca), grava o ledger, recalcula custo médio na entrada com custo (saldo anterior <= 0: custo da entrada) e sincroniza estoque_atual. ENTRADA/AJUSTE_POSITIVO sem destino: local padrão (OSR ou entrada). SAIDA sem origem: local automático (fn_log_local_saida_auto).';

-- 4.3 Vários movimentos numa transação (Entradas de NF, venda, OST, inventário).
--     Cada item aceita permitir_negativo (boolean, padrão false).
CREATE OR REPLACE FUNCTION public.fn_log_movimentar_estoque_lote(p_movimentos jsonb)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  m          jsonb;
  v_res      jsonb := '[]'::jsonb;
BEGIN
  IF p_movimentos IS NULL OR jsonb_typeof(p_movimentos) <> 'array' OR jsonb_array_length(p_movimentos) = 0 THEN
    RAISE EXCEPTION 'Informe ao menos um movimento.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p_movimentos) > 500 THEN
    RAISE EXCEPTION 'Máximo de 500 movimentos por lote.' USING ERRCODE = '22023';
  END IF;

  FOR m IN SELECT value FROM jsonb_array_elements(p_movimentos) LOOP
    v_res := v_res || jsonb_build_array(public.fn_log_movimentar_estoque(
      p_produto_id         => (m ->> 'produto_id')::uuid,
      p_tipo               => m ->> 'tipo',
      p_quantidade         => (m ->> 'quantidade')::numeric,
      p_local_origem_id    => nullif(m ->> 'local_origem_id', '')::uuid,
      p_local_destino_id   => nullif(m ->> 'local_destino_id', '')::uuid,
      p_custo_unitario     => nullif(m ->> 'custo_unitario', '')::numeric,
      p_origem_modulo      => coalesce(m ->> 'origem_modulo', 'MANUAL'),
      p_documento_ref      => m ->> 'documento_ref',
      p_observacao         => m ->> 'observacao',
      p_documento_id       => nullif(m ->> 'documento_id', '')::uuid,
      p_fornecedor_cliente => m ->> 'fornecedor_cliente',
      p_centro_custo       => m ->> 'centro_custo',
      p_referencia         => m ->> 'referencia',
      p_permitir_negativo  => coalesce(nullif(m ->> 'permitir_negativo', '')::boolean, false)
    ));
  END LOOP;
  RETURN v_res;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_log_local_saida_auto(uuid, numeric, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_log_movimentar_estoque_lote(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_local_saida_auto(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_log_movimentar_estoque_lote(jsonb) TO authenticated;

-- ---------------------------------------------------------------------
-- 5. Integração: Requisições e OSR
-- ---------------------------------------------------------------------
-- 5.1 fn_req_atender com local de saída opcional (assinatura nova)
DROP FUNCTION IF EXISTS public.fn_req_atender(uuid);

CREATE OR REPLACE FUNCTION public.fn_req_atender(p_req_id uuid, p_local_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_req     public.log_requisicoes%ROWTYPE;
  v_nome    text;
  v_unidade text;
  v_saldo   numeric;
  v_qtd     numeric;
  v_local   uuid := p_local_id;
  v_doc     text;
  v_ref     text;
  v_mov     jsonb;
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
  v_qtd := v_req.quantidade;

  SELECT p.nome, p.unidade_medida, coalesce(p.estoque_atual, 0) INTO v_nome, v_unidade, v_saldo
  FROM public.log_produtos p WHERE p.id = v_req.produto_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto da requisição não encontrado no catálogo.' USING ERRCODE = '22023';
  END IF;
  IF coalesce(v_unidade, 'un') = 'un' AND v_qtd <> trunc(v_qtd) THEN
    RAISE EXCEPTION 'Quantidade fracionada (%) não se aplica a "%", controlado em unidades inteiras.', v_qtd, v_nome
      USING ERRCODE = 'P0001';
  END IF;

  -- Local: o escolhido; senão o padrão (OSR para requisição de OSR, entrada
  -- nas demais) e, sem saldo nele, o primeiro local ativo com saldo
  IF v_local IS NULL THEN
    v_local := public.fn_log_local_saida_auto(v_req.produto_id, v_qtd,
                 CASE WHEN v_req.osr_ordem_id IS NOT NULL THEN 'OSR' ELSE 'ENTRADA' END);
    IF v_local IS NULL THEN
      RAISE EXCEPTION 'Estoque insuficiente de "%": nenhum local ativo tem % (saldo total %). Envie para compras.',
        v_nome, trim_scale(v_qtd), trim_scale(v_saldo) USING ERRCODE = 'P0001';
    END IF;
  END IF;

  v_ref := 'REQ-' || upper(left(v_req.id::text, 8));
  v_doc := coalesce(nullif(btrim(v_req.documento_ref), ''), v_ref);

  v_mov := public.fn_log_movimentar_estoque(
    p_produto_id         => v_req.produto_id,
    p_tipo               => 'SAIDA',
    p_quantidade         => v_qtd,
    p_local_origem_id    => v_local,
    p_origem_modulo      => 'REQUISICAO',
    p_documento_ref      => v_doc,
    p_observacao         => nullif(btrim(v_req.colaborador_nome), ''),
    p_fornecedor_cliente => 'Consumo interno' || coalesce(' - ' || nullif(btrim(v_req.setor_solicitante), ''), ''),
    p_centro_custo       => coalesce(nullif(btrim(v_req.motivo_aplicacao), ''), 'Requisição interna'),
    p_referencia         => v_ref,
    p_permitir_negativo  => false
  );

  UPDATE public.log_requisicoes
  SET status                  = 'Atendido',
      data_atendimento        = now(),
      observacoes_atendimento = 'Material entregue e baixado do estoque (' || (v_mov -> 'local_origem' ->> 'nome') || ').'
  WHERE id = p_req_id;

  RETURN jsonb_build_object(
    'id',                   p_req_id,
    'status',               'Atendido',
    'produto',              v_nome,
    'quantidade',           v_qtd,
    'saldo_anterior',       (v_mov ->> 'estoque_anterior')::numeric,
    'saldo_atual',          (v_mov ->> 'estoque_total')::numeric,
    'local_id',             v_local,
    'local_nome',           v_mov -> 'local_origem' ->> 'nome',
    'saldo_local_anterior', (v_mov -> 'local_origem' ->> 'saldo_anterior')::numeric,
    'saldo_local_atual',    (v_mov -> 'local_origem' ->> 'saldo_atual')::numeric,
    'movimentacao_id',      v_mov -> 'movimentacoes' ->> 0,
    'documento',            v_doc
  );
END;
$$;

COMMENT ON FUNCTION public.fn_req_atender(uuid, uuid) IS
  'Atende a requisição (Pendente ou Enviado p/ Compras) baixando pelo motor (fn_log_movimentar_estoque) no local escolhido ou no padrão (OSR/entrada, com reserva no primeiro local ativo com saldo) e marca "Atendido", na mesma transação.';

REVOKE ALL ON FUNCTION public.fn_req_atender(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_req_atender(uuid, uuid) TO authenticated;

-- 5.2 Transformação de estoque da OSR pelo motor (mesmo contrato e regras
--     da Fase 3): carcaça sai do padrão OSR (ou do primeiro local ativo
--     com saldo) e o produto final entra no padrão OSR. Custo da entrada =
--     carcaça (custo_base) + insumos + mão de obra. custo_base não muda.
CREATE OR REPLACE FUNCTION public.fn_osr_movimentar_estoque_item(p_item_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_item          public.osr_itens%ROWTYPE;
  v_ativo         public.osr_ativos%ROWTYPE;
  v_ficha         public.osr_fichas_tecnicas%ROWTYPE;
  v_numero        text;
  v_origem_nome   text;
  v_origem_saldo  numeric;
  v_custo_carcaca numeric;
  v_final_nome    text;
  v_custo_final   numeric;
  v_local_saida   uuid;
  v_saida         jsonb;
  v_entrada       jsonb;
BEGIN
  SELECT * INTO v_item FROM public.osr_itens WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item da OSR não encontrado.' USING ERRCODE = '22023';
  END IF;
  IF v_item.estoque_movimentado_em IS NOT NULL THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Estoque já movimentado para este item.');
  END IF;
  IF v_item.status <> 'Concluído' THEN
    RAISE EXCEPTION 'Somente item concluído com sucesso movimenta o estoque.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_ativo FROM public.osr_ativos WHERE id = v_item.ativo_id;
  IF v_ativo.propriedade_carcaca = 'CLIENTE' THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Carcaça do cliente: sem movimentação de estoque.');
  END IF;
  IF v_ativo.produto_id IS NULL THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Item sem produto do catálogo: sem movimentação de estoque.');
  END IF;

  SELECT * INTO v_ficha
  FROM public.osr_fichas_tecnicas
  WHERE produto_origem_id = v_ativo.produto_id AND ativo
  LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('movimentado', false, 'motivo', 'Sem ficha técnica ativa para este produto: sem movimentação de estoque.');
  END IF;

  SELECT 'OSR-' || lpad(o.numero_osr::text, 6, '0') INTO v_numero
  FROM public.osr_ordens o WHERE o.id = v_item.ordem_id;

  -- 1. Saída da carcaça (sem saldo negativo)
  SELECT p.nome, coalesce(p.estoque_atual, 0), coalesce(p.custo_base, 0)
    INTO v_origem_nome, v_origem_saldo, v_custo_carcaca
  FROM public.log_produtos p WHERE p.id = v_ficha.produto_origem_id;

  v_local_saida := public.fn_log_local_saida_auto(v_ficha.produto_origem_id, 1, 'OSR');
  IF v_local_saida IS NULL THEN
    RAISE EXCEPTION 'Estoque insuficiente da carcaça "%" (saldo: %). Lance a entrada da carcaça no estoque antes de concluir o item.',
      v_origem_nome, trim_scale(v_origem_saldo) USING ERRCODE = 'P0001';
  END IF;

  v_saida := public.fn_log_movimentar_estoque(
    p_produto_id         => v_ficha.produto_origem_id,
    p_tipo               => 'SAIDA',
    p_quantidade         => 1,
    p_local_origem_id    => v_local_saida,
    p_custo_unitario     => v_custo_carcaca,
    p_origem_modulo      => 'OSR',
    p_documento_ref      => v_numero,
    p_fornecedor_cliente => 'Recondicionamento (carcaça)',
    p_centro_custo       => 'Recondicionamento',
    p_referencia         => v_ativo.numero_serie,
    p_permitir_negativo  => false
  );

  -- 2. Entrada do produto final com o custo real apurado (padrão OSR)
  v_custo_final := round(v_custo_carcaca + coalesce(v_item.custo_insumos, 0) + coalesce(v_item.custo_mao_obra, 0), 4);

  SELECT p.nome INTO v_final_nome FROM public.log_produtos p WHERE p.id = v_ficha.produto_final_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto final da ficha técnica não encontrado.' USING ERRCODE = '22023';
  END IF;

  v_entrada := public.fn_log_movimentar_estoque(
    p_produto_id         => v_ficha.produto_final_id,
    p_tipo               => 'ENTRADA',
    p_quantidade         => 1,
    p_custo_unitario     => v_custo_final,
    p_origem_modulo      => 'OSR',
    p_documento_ref      => v_numero,
    p_fornecedor_cliente => 'Recondicionamento (produto final)',
    p_centro_custo       => 'Recondicionamento',
    p_referencia         => v_ativo.numero_serie
  );

  UPDATE public.osr_itens
  SET ficha_tecnica_id       = v_ficha.id,
      produto_final_id       = v_ficha.produto_final_id,
      custo_carcaca          = v_custo_carcaca,
      mov_saida_carcaca_id   = (v_saida -> 'movimentacoes' ->> 0)::uuid,
      mov_entrada_final_id   = (v_entrada -> 'movimentacoes' ->> 0)::uuid,
      estoque_movimentado_em = now()
  WHERE id = p_item_id;

  RETURN jsonb_build_object(
    'movimentado', true,
    'motivo', null,
    'produto_origem', v_origem_nome,
    'produto_final', v_final_nome,
    'custo_carcaca', v_custo_carcaca,
    'custo_entrada', v_custo_final,
    'local_saida', v_saida -> 'local_origem' ->> 'nome',
    'local_entrada', v_entrada -> 'local_destino' ->> 'nome'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.fn_osr_movimentar_estoque_item(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_osr_movimentar_estoque_item(uuid) TO authenticated;

-- ---------------------------------------------------------------------
-- 6. Disponibilidade unificada
-- ---------------------------------------------------------------------
-- Em recondicionamento: itens Pendente/Em Andamento de OSR não cancelada,
-- carcaça da empresa, contados no produto final da ficha ativa (sem ficha:
-- no produto da carcaça). OST que vira OSR já entra pelos itens da OSR.
-- Em compra: quantidade dos itens de pedidos de compra em andamento (status
-- diferente de concluído/recebido/cancelado). log_pedidos_compra_itens não
-- registra recebimento parcial: o item conta inteiro até o pedido fechar.
CREATE OR REPLACE VIEW public.vw_log_catalogo_disponibilidade
WITH (security_invoker = true)
AS
SELECT
  p.id                                         AS produto_id,
  p.tenant_id,
  p.sku,
  p.nome,
  p.part_number,
  p.tipo_item,
  p.condicao,
  p.unidade_medida,
  p.ativo,
  p.publicar_marketplace,
  p.preco_venda,
  p.custo_medio,
  p.ultimo_custo,
  p.estoque_minimo,
  coalesce(sl.saldo_total, 0)                  AS saldo_disponivel_total,
  coalesce(sl.reservado_total, 0)              AS saldo_reservado_total,
  coalesce(sl.saldo_venda, 0)                  AS saldo_disponivel_venda,
  coalesce(sl.por_local, '[]'::jsonb)          AS saldos_por_local,
  coalesce(rc.qtd, 0)                          AS qtd_em_recondicionamento,
  av.nota_media,
  coalesce(av.qtd, 0)                          AS qtd_avaliacoes,
  coalesce(oc.qtd, 0)                          AS qtd_em_compra
FROM public.log_produtos p
LEFT JOIN LATERAL (
  SELECT sum(s.quantidade_disponivel)                                   AS saldo_total,
         sum(s.quantidade_reservada)                                    AS reservado_total,
         sum(s.quantidade_disponivel) FILTER (WHERE l.permite_venda AND l.ativo) AS saldo_venda,
         jsonb_agg(jsonb_build_object(
                     'local_id', l.id, 'local_nome', l.nome, 'codigo', l.codigo,
                     'permite_venda', l.permite_venda, 'ativo', l.ativo,
                     'quantidade_disponivel', s.quantidade_disponivel,
                     'quantidade_reservada', s.quantidade_reservada)
                   ORDER BY l.ordem, l.nome)
           FILTER (WHERE s.quantidade_disponivel <> 0 OR s.quantidade_reservada > 0) AS por_local
  FROM public.log_saldos_estoque s
  JOIN public.log_locais_estoque l ON l.id = s.local_id
  WHERE s.produto_id = p.id AND s.tenant_id = p.tenant_id
) sl ON true
LEFT JOIN LATERAL (
  SELECT count(*)::integer AS qtd
  FROM public.osr_itens i
  JOIN public.osr_ordens o ON o.id = i.ordem_id
  JOIN public.osr_ativos a ON a.id = i.ativo_id
  LEFT JOIN LATERAL (
    SELECT f.produto_final_id
    FROM public.osr_fichas_tecnicas f
    WHERE f.produto_origem_id = a.produto_id AND f.ativo AND f.tenant_id = a.tenant_id
    ORDER BY f.atualizado_em DESC
    LIMIT 1
  ) ft ON true
  WHERE i.tenant_id = p.tenant_id
    AND i.status IN ('Pendente', 'Em Andamento')
    AND o.status <> 'Cancelada'
    AND a.propriedade_carcaca = 'EMPRESA'
    AND coalesce(ft.produto_final_id, a.produto_id) = p.id
) rc ON true
LEFT JOIN LATERAL (
  SELECT round(avg(v.nota), 2) AS nota_media, count(*)::integer AS qtd
  FROM public.log_produtos_avaliacoes v
  WHERE v.produto_id = p.id
) av ON true
LEFT JOIN LATERAL (
  SELECT sum(it.quantidade) AS qtd
  FROM public.log_pedidos_compra_itens it
  JOIN public.log_pedidos_compra pc ON pc.id = it.pedido_id
  WHERE it.produto_id = p.id
    AND lower(btrim(coalesce(pc.status, 'Aberto'))) NOT IN
        ('concluído', 'concluido', 'recebido', 'entregue', 'finalizado', 'cancelado', 'cancelada')
) oc ON true;

COMMENT ON VIEW public.vw_log_catalogo_disponibilidade IS
  'Disponibilidade por produto: saldo total, saldo em locais de venda, saldo por local (jsonb, inclui saldo negativo), em recondicionamento (OSR), em compra (pedidos em andamento) e média das avaliações.';

REVOKE ALL ON public.vw_log_catalogo_disponibilidade FROM anon;
GRANT SELECT ON public.vw_log_catalogo_disponibilidade TO authenticated;

CREATE INDEX IF NOT EXISTS osr_itens_status_idx ON public.osr_itens (tenant_id, status);
CREATE INDEX IF NOT EXISTS osr_fichas_origem_idx ON public.osr_fichas_tecnicas (produto_origem_id) WHERE ativo;
CREATE INDEX IF NOT EXISTS log_produtos_avaliacoes_produto_idx ON public.log_produtos_avaliacoes (produto_id);
CREATE INDEX IF NOT EXISTS log_compat_modelo_idx ON public.log_produto_compatibilidade (modelo_id);
CREATE INDEX IF NOT EXISTS log_pedidos_compra_itens_produto_idx ON public.log_pedidos_compra_itens (produto_id);

-- Busca paginada (15 por padrão) com pg_trgm: nome, SKU, part number,
-- códigos alternativos, modelos compatíveis e notas de identificação.
DROP FUNCTION IF EXISTS public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean);

CREATE FUNCTION public.fn_log_catalogo_buscar(
  p_termo              text    DEFAULT NULL,
  p_pagina             integer DEFAULT 1,
  p_tamanho            integer DEFAULT 15,
  p_apenas_com_saldo   boolean DEFAULT false,
  p_incluir_inativos   boolean DEFAULT false
)
RETURNS TABLE (
  produto_id                uuid,
  sku                       text,
  nome                      text,
  part_number               text,
  tipo_item                 text,
  condicao                  text,
  unidade_medida            text,
  ativo                     boolean,
  preco_venda               numeric,
  custo_medio               numeric,
  saldo_disponivel_total    numeric,
  saldo_disponivel_venda    numeric,
  saldos_por_local          jsonb,
  qtd_em_recondicionamento  integer,
  qtd_em_compra             numeric,
  nota_media                numeric,
  qtd_avaliacoes            integer,
  relevancia                real,
  total_registros           bigint
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, extensions, pg_temp
AS $$
  WITH params AS (
    SELECT nullif(left(btrim(coalesce(p_termo, '')), 100), '')                       AS termo,
           greatest(coalesce(p_pagina, 1), 1)                                         AS pagina,
           least(greatest(coalesce(p_tamanho, 15), 1), 50)                            AS tamanho
  ),
  busca AS (
    SELECT pr.termo, pr.pagina, pr.tamanho,
           '%' || replace(replace(replace(lower(pr.termo), '\', '\\'), '%', '\%'), '_', '\_') || '%' AS padrao
    FROM params pr
  ),
  base AS (
    SELECT d.*,
           CASE WHEN b.termo IS NULL THEN 0::real
                ELSE greatest(
                  CASE WHEN lower(d.sku) = lower(b.termo) OR lower(d.part_number) = lower(b.termo) THEN 1::real ELSE 0::real END,
                  word_similarity(lower(b.termo), lower(d.nome)),
                  similarity(lower(coalesce(d.sku, '')), lower(b.termo)),
                  similarity(lower(coalesce(d.part_number, '')), lower(b.termo)),
                  coalesce((SELECT max(similarity(lower(c.codigo), lower(b.termo)))
                            FROM public.log_produtos_codigos_alt c WHERE c.produto_id = d.produto_id), 0),
                  coalesce((SELECT max(word_similarity(lower(b.termo), lower(m.nome)))
                            FROM public.log_produto_compatibilidade pc
                            JOIN public.log_modelos_equipamento m ON m.id = pc.modelo_id
                            WHERE pc.produto_id = d.produto_id), 0),
                  coalesce((SELECT max(word_similarity(lower(b.termo), lower(n.nota)))
                            FROM public.log_produtos_identificacao n WHERE n.produto_id = d.produto_id), 0) * 0.9::real
                )::real
           END AS relevancia
    FROM public.vw_log_catalogo_disponibilidade d
    CROSS JOIN busca b
    WHERE (p_incluir_inativos OR d.ativo IS NOT FALSE)
      AND (NOT coalesce(p_apenas_com_saldo, false) OR d.saldo_disponivel_total > 0)
      AND (
        b.termo IS NULL
        OR lower(d.nome) LIKE b.padrao
        OR lower(coalesce(d.sku, '')) LIKE b.padrao
        OR lower(coalesce(d.part_number, '')) LIKE b.padrao
        OR lower(b.termo) <% lower(d.nome)
        OR EXISTS (SELECT 1 FROM public.log_produtos_codigos_alt c
                   WHERE c.produto_id = d.produto_id
                     AND (lower(c.codigo) LIKE b.padrao OR lower(c.codigo) % lower(b.termo)))
        OR EXISTS (SELECT 1 FROM public.log_produto_compatibilidade pc
                   JOIN public.log_modelos_equipamento m ON m.id = pc.modelo_id
                   WHERE pc.produto_id = d.produto_id
                     AND (lower(m.nome) LIKE b.padrao OR lower(coalesce(m.codigo, '')) LIKE b.padrao
                          OR lower(b.termo) <% lower(m.nome)))
        OR EXISTS (SELECT 1 FROM public.log_produtos_identificacao n
                   WHERE n.produto_id = d.produto_id
                     AND (lower(n.nota) LIKE b.padrao OR lower(b.termo) <% lower(n.nota)))
      )
  )
  SELECT x.produto_id, x.sku, x.nome, x.part_number, x.tipo_item, x.condicao, x.unidade_medida, x.ativo,
         x.preco_venda, x.custo_medio, x.saldo_disponivel_total, x.saldo_disponivel_venda, x.saldos_por_local,
         x.qtd_em_recondicionamento, x.qtd_em_compra, x.nota_media, x.qtd_avaliacoes, x.relevancia,
         count(*) OVER () AS total_registros
  FROM base x
  ORDER BY x.relevancia DESC, x.nome, x.produto_id
  OFFSET (SELECT (b2.pagina - 1) * b2.tamanho FROM busca b2)
  LIMIT (SELECT b3.tamanho FROM busca b3);
$$;

COMMENT ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean) IS
  'Catálogo com disponibilidade (saldos, em recondicionamento, em compra), paginado no servidor (15 por padrão, máx. 50) com total_registros; busca pg_trgm por nome, SKU, part number, códigos alternativos, modelos compatíveis e notas de identificação.';

REVOKE ALL ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean) TO authenticated;

-- ---------------------------------------------------------------------
-- 7. Conferência final
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.log_produto_saldos') IS NOT NULL THEN
    RAISE EXCEPTION 'E2: log_produto_saldos ainda existe.';
  END IF;
  IF to_regprocedure('public.fn_req_atender(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'E2: a assinatura antiga fn_req_atender(uuid) ainda existe.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'log_movimentacoes'
             AND cmd IN ('UPDATE', 'DELETE', 'ALL')) THEN
    RAISE EXCEPTION 'E2: log_movimentacoes ainda tem política de UPDATE/DELETE.';
  END IF;
  IF to_regprocedure('public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text)') IS NOT NULL THEN
    RAISE EXCEPTION 'E2: a assinatura sem p_permitir_negativo de fn_log_movimentar_estoque ainda existe.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_constraint con
             WHERE con.conrelid = 'public.log_saldos_estoque'::regclass AND con.contype = 'c'
               AND pg_get_constraintdef(con.oid) ~ 'quantidade_disponivel') THEN
    RAISE EXCEPTION 'E2: log_saldos_estoque ainda tem CHECK sobre quantidade_disponivel.';
  END IF;
  RAISE NOTICE 'E2 aplicada. Rode supabase/tests/log_fase1_e2_check.sql.';
END $$;

-- =====================================================================
-- ROLLBACK (manual, revisar antes; restaure o backup se houver dados novos
-- lançados pelo motor que precisem voltar ao modelo antigo):
--
--   DROP FUNCTION IF EXISTS public.fn_log_catalogo_buscar(text, integer, integer, boolean, boolean);
--   DROP VIEW IF EXISTS public.vw_log_catalogo_disponibilidade;
--   DROP INDEX IF EXISTS public.osr_itens_status_idx, public.osr_fichas_origem_idx,
--     public.log_produtos_avaliacoes_produto_idx, public.log_compat_modelo_idx,
--     public.log_pedidos_compra_itens_produto_idx;
--   -- fn_osr_movimentar_estoque_item: reaplicar a seção 6.5 de 20261217_osr_fase3.sql
--   --   (antes, DROP dos gatilhos abaixo, pois ela grava estoque_atual direto)
--   DROP FUNCTION IF EXISTS public.fn_req_atender(uuid, uuid);
--   -- fn_req_atender(uuid): reaplicar a seção 4.8 de 20261222_log_fase1_e1_schema_locais.sql
--   DROP FUNCTION IF EXISTS public.fn_log_movimentar_estoque_lote(jsonb);
--   DROP FUNCTION IF EXISTS public.fn_log_movimentar_estoque(uuid, text, numeric, uuid, uuid, numeric, text, text, text, uuid, text, text, text, boolean);
--   DROP FUNCTION IF EXISTS public.fn_log_local_saida_auto(uuid, numeric, text);
--   DROP TRIGGER IF EXISTS trg_log_produtos_campos_motor ON public.log_produtos;
--   DROP TRIGGER IF EXISTS trg_log_saldos_somente_motor ON public.log_saldos_estoque;
--   DROP TRIGGER IF EXISTS trg_log_movimentacoes_imutavel ON public.log_movimentacoes;
--   DROP FUNCTION IF EXISTS public.fn_log_produtos_campos_motor(), public.fn_log_saldos_somente_motor(),
--     public.fn_log_movimentacoes_imutavel(), public.fn_log_motor_ativo();
--   DROP POLICY IF EXISTS log_saldos_estoque_insert_tenant ON public.log_saldos_estoque;
--   DROP POLICY IF EXISTS log_saldos_estoque_update_tenant ON public.log_saldos_estoque;
--   DROP POLICY IF EXISTS log_saldos_estoque_delete_tenant ON public.log_saldos_estoque;
--   REVOKE INSERT, UPDATE, DELETE ON public.log_saldos_estoque FROM authenticated;
--   CREATE POLICY log_movimentacoes_update_tenant ON public.log_movimentacoes FOR UPDATE TO authenticated
--     USING (tenant_id = public.fn_tenant_atual()) WITH CHECK (tenant_id = public.fn_tenant_atual());
--   CREATE POLICY log_movimentacoes_delete_tenant ON public.log_movimentacoes FOR DELETE TO authenticated
--     USING (tenant_id = public.fn_tenant_atual());
--   GRANT UPDATE, DELETE ON public.log_movimentacoes TO authenticated;
--   -- Saldo negativo: zerar saldos negativos por inventário (motor) antes de
--   --   voltar a trava; depois:
--   ALTER TABLE public.log_saldos_estoque DROP CONSTRAINT IF EXISTS log_saldos_estoque_reservada_chk,
--     ADD CONSTRAINT log_saldos_estoque_qtd_chk CHECK (quantidade_disponivel >= 0 AND quantidade_reservada >= 0);
--   -- log_produto_saldos: recriar (id, produto_id, local_id, quantidade) com
--   --   UNIQUE (produto_id, local_id), RLS e a política log_produto_saldos_authenticated
--   --   e repovoar a partir de log_saldos_estoque; reaplicar a seção 4.6 da E1.
--   ALTER TABLE public.log_movimentacoes
--     DROP CONSTRAINT IF EXISTS log_movimentacoes_tipo_chk,
--     DROP CONSTRAINT IF EXISTS log_movimentacoes_origem_modulo_chk,
--     DROP CONSTRAINT IF EXISTS log_movimentacoes_sentido_chk,
--     DROP CONSTRAINT IF EXISTS log_movimentacoes_quantidade_chk;
--   UPDATE public.log_movimentacoes SET
--     quantidade = CASE WHEN tipo = 'AJUSTE_NEGATIVO' THEN -quantidade ELSE quantidade END,
--     tipo = CASE tipo WHEN 'ENTRADA' THEN 'Entrada' WHEN 'SAIDA' THEN 'Saída'
--                      WHEN 'TRANSFERENCIA' THEN 'Transferência' ELSE 'Ajuste' END;
--   ALTER TABLE public.log_movimentacoes
--     DROP COLUMN IF EXISTS origem_modulo, DROP COLUMN IF EXISTS observacao, DROP COLUMN IF EXISTS sentido,
--     DROP COLUMN IF EXISTS saldo_local_anterior, DROP COLUMN IF EXISTS saldo_local_posterior,
--     DROP COLUMN IF EXISTS grupo_id;
-- =====================================================================
