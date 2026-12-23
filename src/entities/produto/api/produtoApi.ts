import { db } from "@/shared/lib/supabase/db";

/** Forma mínima de produto usada pelas telas (ProdutoCatalogo é compatível). */
export interface ProdutoResumo {
  id: string;
  sku: string | null;
  nome: string;
  fabricante: string | null;
  modelo: string | null;
  categoria: string | null;
}

/** Custo base (log_produtos.custo_base) de um produto, para prévias de custo. */
export async function buscarCustoBaseProduto(id: string): Promise<{ id: string; nome: string; custo_base: number }> {
  const { data, error } = await db.from("log_produtos").select("id, nome, custo_base").eq("id", id).single();
  if (error) throw error;
  const p = data as { id: string; nome: string; custo_base: number | null };
  return { ...p, custo_base: Number(p.custo_base ?? 0) };
}
