import { db } from "@/shared/lib/supabase/db";

export interface ResultadoCancelamento {
  numero_osr: number;
  ativos_liberados: number;
  requisicao_reaberta: boolean;
}

/** Cancelamento atômico (public.fn_osr_cancelar_ordem). */
export async function cancelarOrdemOsr(ordemId: string, motivo: string): Promise<ResultadoCancelamento> {
  const { data, error } = await db.rpc("fn_osr_cancelar_ordem", { p_ordem_id: ordemId, p_motivo: motivo });
  if (error) throw error;
  return data as ResultadoCancelamento;
}
