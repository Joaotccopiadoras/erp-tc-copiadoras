import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrOrdem, OsrOrdemBusca, OsrOrdemDetalhe, OsrOrdemResumo, OsrStatus } from "../model/types";

/** Contagem leve (HEAD + count exato, sem trafegar linhas) — usada nas colunas colapsadas. */
export async function contarOrdensPorStatus(status: OsrStatus): Promise<number> {
  const { count, error } = await db.from("osr_ordens").select("id", { count: "exact", head: true }).eq("status", status);
  if (error) throw error;
  return count ?? 0;
}

export interface FiltrosOrdensFinalizadas {
  incluirCanceladas: boolean;
  /** AAAA-MM-DD (inclusive). */
  de: string;
  /** AAAA-MM-DD (inclusive). */
  ate: string;
}

/**
 * Grade de OSR concluídas (e opcionalmente canceladas), paginada no servidor.
 * Busca direta por nº da OSR, cliente, técnico ou nº de série (view vw_osr_ordens_busca).
 */
export function buscarOrdensFinalizadas(filtros: FiltrosOrdensFinalizadas): BuscaPaginada<OsrOrdemBusca> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("vw_osr_ordens_busca")
      .select(
        "id, numero_osr, status, prioridade, origem, cliente_id, tecnico_id, data_abertura, data_conclusao, cancelado_em, motivo_cancelamento, data_finalizacao, cliente_codigo, cliente_nome, tecnico_nome, tecnico_sigla, total_itens",
        { count: "exact" },
      )
      .in("status", filtros.incluirCanceladas ? ["Concluída", "Cancelada"] : ["Concluída"])
      .order("data_finalizacao", { ascending: false })
      .order("numero_osr", { ascending: false })
      .range(from, to);

    // Período no fuso de Belém (mesmo usado no nº de série)
    if (filtros.de) q = q.gte("data_finalizacao", `${filtros.de}T00:00:00-03:00`);
    if (filtros.ate) q = q.lte("data_finalizacao", `${filtros.ate}T23:59:59.999-03:00`);

    const t = sanitizarTermoBusca(termo).toLowerCase();
    if (t) q = q.ilike("texto_busca", `%${t}%`);

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrOrdemBusca[], total: count ?? 0 };
  };
}

const CLIENTE = "id, nome_fantasia, razao_social, codigo_sequencial";
const OST = "id, numero_os, cliente_nome, equipamento, numero_serie, status";
const EQUIPAMENTO = "id, numero_serie, patrimonio";

/** Ordens de um status, paginadas no servidor. Busca por nº da OSR ou nome do cliente. */
export function buscarOrdensPorStatus(status: OsrStatus): BuscaPaginada<OsrOrdemResumo> {
  return async ({ termo, from, to }) => {
    const t = sanitizarTermoBusca(termo).replace(/^OSR-?/i, "");
    const buscaPorCliente = !!t && !/^\d+$/.test(t);

    let q = db
      .from("osr_ordens")
      .select(
        `*, cliente:log_clientes!cliente_id${buscaPorCliente ? "!inner" : ""}(${CLIENTE}), tecnico:rh_colaboradores!tecnico_id(id, nome, sigla_tecnico), itens:osr_itens(count)`,
        { count: "exact" },
      )
      .eq("status", status)
      .order(status === "Concluída" ? "data_conclusao" : "data_abertura", { ascending: status !== "Concluída" })
      .range(from, to);

    if (t && !buscaPorCliente) q = q.eq("numero_osr", parseInt(t, 10));
    if (buscaPorCliente) q = q.or(`nome_fantasia.ilike.%${t}%,razao_social.ilike.%${t}%`, { referencedTable: "cliente" });

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as OsrOrdemResumo[], total: count ?? 0 };
  };
}

export async function buscarOrdemDetalhe(id: string): Promise<OsrOrdemDetalhe> {
  const { data, error } = await db
    .from("osr_ordens")
    .select(
      `*,
       cliente:log_clientes!cliente_id(${CLIENTE}),
       tecnico:rh_colaboradores!tecnico_id(id, nome, sigla_tecnico, valor_hora, valor_hora_oportunidade),
       requisicao:log_requisicoes!requisicao_id(id, produto_texto, quantidade, colaborador_nome, setor_solicitante),
       ost:srv_ordens_servico!ost_id(${OST}),
       orcamento:com_pedidos_venda!orcamento_id(id, numero_pedido, status, valor_total, documento_ref),
       itens:osr_itens(*,
         ativo:osr_ativos!ativo_id(*, produto:log_produtos!produto_id(id, nome, sku)),
         defeito:osr_defeitos!defeito_id(id, codigo, descricao),
         ost_recolhimento:srv_ordens_servico!ost_recolhimento_id(${OST}),
         equipamento_recolhimento:srv_equipamentos!equipamento_recolhimento_id(${EQUIPAMENTO}),
         ost_reinstalacao:srv_ordens_servico!ost_reinstalacao_id(${OST}),
         equipamento_reinstalacao:srv_equipamentos!equipamento_reinstalacao_id(${EQUIPAMENTO}))`,
    )
    .eq("id", id)
    .order("criado_em", { referencedTable: "itens", ascending: true })
    .single();
  if (error) throw error;
  return data as unknown as OsrOrdemDetalhe;
}

export async function atualizarOrdem(id: string, patch: Partial<OsrOrdem>): Promise<void> {
  const { error } = await db.from("osr_ordens").update(patch).eq("id", id);
  if (error) throw error;
}
