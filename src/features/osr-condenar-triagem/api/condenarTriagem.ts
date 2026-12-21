import { db } from "@/shared/lib/supabase/db";

export interface CondenarTriagemParams {
  itemId: string;
  motivo: string;
}

export interface ResultadoCondenacao {
  item_id: string;
  laudos: number;
  custo_insumos: number;
}

/**
 * Descarte na triagem (public.fn_osr_condenar_triagem): exige foto LAUDO_DESCARTE do item,
 * encerra o cronômetro sem cobrar mão de obra e marca item e ativo como Descartado.
 */
export async function condenarTriagem({ itemId, motivo }: CondenarTriagemParams): Promise<ResultadoCondenacao> {
  const { data, error } = await db.rpc("fn_osr_condenar_triagem", { p_item_id: itemId, p_motivo: motivo.trim() });
  if (error) throw error;
  return data as ResultadoCondenacao;
}
