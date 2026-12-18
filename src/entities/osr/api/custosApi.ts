import { db } from "@/shared/lib/supabase/db";
import type { OsrCustosItem, OsrCustosOrdem } from "../model/types";

/** Custos por item (real = insumos + mão de obra; oportunidade separada). */
export async function listarCustosItens(ordemId: string): Promise<Record<string, OsrCustosItem>> {
  const { data, error } = await db.from("vw_osr_custos_itens").select("*").eq("ordem_id", ordemId);
  if (error) throw error;
  const mapa: Record<string, OsrCustosItem> = {};
  for (const c of (data ?? []) as OsrCustosItem[]) mapa[c.item_id] = c;
  return mapa;
}

export async function buscarCustosOrdem(ordemId: string): Promise<OsrCustosOrdem | null> {
  const { data, error } = await db.from("vw_osr_custos_ordens").select("*").eq("ordem_id", ordemId).maybeSingle();
  if (error) throw error;
  return (data as OsrCustosOrdem | null) ?? null;
}
