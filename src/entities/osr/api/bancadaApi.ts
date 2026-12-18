import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrBancadaLote } from "../model/types";

const COLUNAS =
  "id, produto_id, requisicao_id, quantidade_inicial, saldo, unidade_medida, custo_total, custo_unitario, status, recebido_em, recebido_por, produto_nome, produto_sku, documento_ref, osr_ordem_id, colaborador_nome";

/**
 * Lotes da bancada (view vw_osr_bancada_lotes), abertos primeiro e mais recentes.
 * produtoId: somente lotes daquele insumo (sugestão da ficha técnica).
 */
export function buscarLotesBancada(apenasAbertos: boolean, produtoId?: string | null): BuscaPaginada<OsrBancadaLote> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("vw_osr_bancada_lotes")
      .select(COLUNAS, { count: "exact" })
      .order("status")
      .order("recebido_em", { ascending: false })
      .range(from, to);
    if (apenasAbertos) q = q.eq("status", "Aberto");
    if (produtoId) q = q.eq("produto_id", produtoId);

    const t = termo.trim().toLowerCase();
    if (t) q = q.ilike("texto_busca", `%${t}%`);

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrBancadaLote[], total: count ?? 0 };
  };
}
