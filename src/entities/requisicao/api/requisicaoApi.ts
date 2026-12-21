import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { MOTIVO_RECOND_SUPRIMENTO, STATUS_REQ_ATENDIDO, STATUS_REQ_PENDENTE } from "../model/constants";
import type { Requisicao, RequisicaoDemanda, RequisicaoInsumoOsr } from "../model/types";

/** Requisições pendentes com motivo de recondicionamento (somente leitura). */
export const buscarDemandasRecondPaginado: BuscaPaginada<RequisicaoDemanda> = async ({ termo, from, to }) => {
  let q = db
    .from("log_requisicoes")
    .select(
      // "*": a tela legada usa data_solicitacao e o schema.json lista criado_em — aceita os dois
      "*, produto:log_produtos(id, nome, sku)",
      { count: "exact" },
    )
    .eq("motivo_aplicacao", MOTIVO_RECOND_SUPRIMENTO)
    .eq("status", STATUS_REQ_PENDENTE)
    .order("id")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`produto_texto.ilike.%${t}%,colaborador_nome.ilike.%${t}%,setor_solicitante.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as unknown as RequisicaoDemanda[], total: count ?? 0 };
};

const COLUNAS_INSUMO =
  "id, osr_ordem_id, documento_ref, produto_id, produto_texto, quantidade, prioridade, status, colaborador_nome, setor_solicitante, criado_em, data_atendimento, observacoes_atendimento, numero_osr, lote_id, recebido";

/** Requisições de insumo abertas a partir de uma OSR (mais recentes primeiro). */
export async function listarRequisicoesInsumoDaOsr(ordemId: string): Promise<RequisicaoInsumoOsr[]> {
  const { data, error } = await db
    .from("vw_osr_requisicoes_insumo")
    .select(COLUNAS_INSUMO)
    .eq("osr_ordem_id", ordemId)
    .order("criado_em", { ascending: false });
  if (error) throw error;
  return (data ?? []) as RequisicaoInsumoOsr[];
}

/** Insumos já atendidos pelo estoque e ainda não recebidos na bancada (15 por página). */
export const buscarRequisicoesInsumoAReceber: BuscaPaginada<RequisicaoInsumoOsr> = async ({ termo, from, to }) => {
  let q = db
    .from("vw_osr_requisicoes_insumo")
    .select(COLUNAS_INSUMO, { count: "exact" })
    .eq("status", STATUS_REQ_ATENDIDO)
    .eq("recebido", false)
    .order("data_atendimento", { ascending: false, nullsFirst: false })
    .range(from, to);

  const t = termo.trim().toLowerCase();
  if (t) q = q.ilike("texto_busca", `%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as RequisicaoInsumoOsr[], total: count ?? 0 };
};

const COLUNAS_REQUISICAO =
  "id, setor_solicitante, colaborador_nome, produto_id, produto_texto, quantidade, prioridade, motivo_aplicacao, status, criado_em, data_atendimento, observacoes_atendimento, documento_ref, osr_ordem_id, produto:log_produtos(id, nome, sku, estoque_atual, unidade_medida)";

/**
 * Requisições internas, 15 por página, mais recentes primeiro.
 * status null = todas. Busca no servidor: material, solicitante, setor e referência (OSR-xxxxxx).
 */
export function buscarRequisicoesPaginado(status: string | null): BuscaPaginada<Requisicao> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("log_requisicoes")
      .select(COLUNAS_REQUISICAO, { count: "exact" })
      .order("criado_em", { ascending: false, nullsFirst: false })
      .order("id")
      .range(from, to);
    if (status) q = q.eq("status", status);

    const t = sanitizarTermoBusca(termo);
    if (t) {
      q = q.or(
        `produto_texto.ilike.%${t}%,colaborador_nome.ilike.%${t}%,setor_solicitante.ilike.%${t}%,documento_ref.ilike.%${t}%,motivo_aplicacao.ilike.%${t}%`,
      );
    }

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as Requisicao[], total: count ?? 0 };
  };
}

/** Quantidade de requisições em um status (só a contagem, sem carregar linhas). */
export async function contarRequisicoes(status: string): Promise<number> {
  const { count, error } = await db.from("log_requisicoes").select("id", { count: "exact", head: true }).eq("status", status);
  if (error) throw error;
  return count ?? 0;
}
