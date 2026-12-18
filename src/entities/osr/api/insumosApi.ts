import { db } from "@/shared/lib/supabase/db";
import type { OsrItemInsumo } from "../model/types";

/** Insumos de bancada lançados nos itens da OSR (ordem de lançamento). */
export async function listarInsumosDaOrdem(ordemId: string): Promise<OsrItemInsumo[]> {
  const { data, error } = await db
    .from("osr_itens_insumos")
    .select("*, produto:log_produtos!produto_id(id, nome, sku)")
    .eq("ordem_id", ordemId)
    .order("criado_em");
  if (error) throw error;
  return (data ?? []) as unknown as OsrItemInsumo[];
}
