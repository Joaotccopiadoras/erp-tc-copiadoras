import { db } from "@/shared/lib/supabase/db";
import type { OsrApontamento } from "@/entities/osr";

/**
 * Inicia (ou retoma) o cronômetro do item no relógio do servidor.
 * Idempotente: se já houver segmento aberto, devolve o mesmo.
 * Item Pendente passa para Em Andamento (e a OSR também).
 */
export async function iniciarCronometro(itemId: string): Promise<OsrApontamento> {
  const { data, error } = await db.rpc("fn_osr_cronometro_iniciar", { p_item_id: itemId });
  if (error) throw error;
  return data as OsrApontamento;
}

/** Pausa o segmento aberto, com justificativa opcional. */
export async function pausarCronometro(apontamentoId: string, observacao: string): Promise<OsrApontamento> {
  const { data, error } = await db.rpc("fn_osr_cronometro_pausar", {
    p_apontamento_id: apontamentoId,
    p_observacao: observacao.trim() || null,
  });
  if (error) throw error;
  return data as OsrApontamento;
}
