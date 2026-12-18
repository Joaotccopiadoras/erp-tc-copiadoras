import { db } from "@/shared/lib/supabase/db";

/** Grava etiqueta_impressa_em e incrementa etiqueta_impressoes (atômico no banco). Retorna o total. */
export async function registrarImpressaoEtiqueta(ativoId: string): Promise<number> {
  const { data, error } = await db.rpc("fn_osr_registrar_impressao_etiqueta", { p_ativo_id: ativoId });
  if (error) throw error;
  return Number(data ?? 0);
}
