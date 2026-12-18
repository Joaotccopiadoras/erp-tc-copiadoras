import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrFichaBusca, OsrFichaDetalhe } from "../model/types";

const COLUNAS_BUSCA =
  "id, produto_origem_id, produto_final_id, tempo_padrao_min, ativo, observacoes, atualizado_em, origem_nome, origem_sku, origem_estoque, final_nome, final_sku, final_estoque, total_insumos";

const DETALHE = `*,
  origem:log_produtos!produto_origem_id(id, nome, sku, estoque_atual),
  final:log_produtos!produto_final_id(id, nome, sku, estoque_atual),
  insumos:osr_fichas_tecnicas_insumos(*, produto:log_produtos!produto_id(id, nome, sku))`;

/** Grade de fichas técnicas (busca por produto de origem ou final). */
export function buscarFichas(incluirInativas: boolean): BuscaPaginada<OsrFichaBusca> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("vw_osr_fichas_busca")
      .select(COLUNAS_BUSCA, { count: "exact" })
      .order("origem_nome")
      .range(from, to);
    if (!incluirInativas) q = q.eq("ativo", true);

    const t = termo.trim().toLowerCase();
    if (t) q = q.ilike("texto_busca", `%${t}%`);

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrFichaBusca[], total: count ?? 0 };
  };
}

export async function buscarFichaDetalhe(id: string): Promise<OsrFichaDetalhe> {
  const { data, error } = await db.from("osr_fichas_tecnicas").select(DETALHE).eq("id", id).single();
  if (error) throw error;
  return data as unknown as OsrFichaDetalhe;
}

/**
 * Fichas ATIVAS das carcaças informadas (uma por produto de origem).
 * Usada no detalhe da OSR para prever a transformação de estoque e sugerir insumos.
 */
export async function listarFichasAtivasPorOrigem(produtoIds: string[]): Promise<Record<string, OsrFichaDetalhe>> {
  const ids = [...new Set(produtoIds.filter(Boolean))];
  if (ids.length === 0) return {};
  const { data, error } = await db
    .from("osr_fichas_tecnicas")
    .select(DETALHE)
    .eq("ativo", true)
    .in("produto_origem_id", ids);
  if (error) throw error;
  const mapa: Record<string, OsrFichaDetalhe> = {};
  for (const f of (data ?? []) as unknown as OsrFichaDetalhe[]) mapa[f.produto_origem_id] = f;
  return mapa;
}
