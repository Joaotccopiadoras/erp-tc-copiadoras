import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { MOTIVO_RECOND_SUPRIMENTO, STATUS_REQ_ATENDIDO, STATUS_REQ_PENDENTE } from "../model/constants";
import type { RequisicaoDemanda, RequisicaoInsumoOsr } from "../model/types";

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
