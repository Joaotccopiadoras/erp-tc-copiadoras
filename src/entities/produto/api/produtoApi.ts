import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";

export interface ProdutoResumo {
  id: string;
  sku: string | null;
  nome: string;
  fabricante: string | null;
  modelo: string | null;
  categoria: string | null;
}

const COLUNAS = "id, sku, nome, fabricante, modelo, categoria";

/** Custo base (log_produtos.custo_base) de um produto, para prévias de custo. */
export async function buscarCustoBaseProduto(id: string): Promise<{ id: string; nome: string; custo_base: number }> {
  const { data, error } = await db.from("log_produtos").select("id, nome, custo_base").eq("id", id).single();
  if (error) throw error;
  const p = data as { id: string; nome: string; custo_base: number | null };
  return { ...p, custo_base: Number(p.custo_base ?? 0) };
}

export const buscarProdutosPaginado: BuscaPaginada<ProdutoResumo> = async ({ termo, from, to }) => {
  let q = db.from("log_produtos").select(COLUNAS, { count: "exact" }).order("nome").range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`nome.ilike.%${t}%,sku.ilike.%${t}%,modelo.ilike.%${t}%,fabricante.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as ProdutoResumo[], total: count ?? 0 };
};
