import { db } from "@/shared/lib/supabase/db";
import type { DirecaoOrdem } from "@/entities/local-estoque";

/** Troca o local de posição com o vizinho (fn_log_locais_mover: atômica, só admin). */
export async function moverLocal(id: string, direcao: DirecaoOrdem): Promise<void> {
  const { error } = await db.rpc("fn_log_locais_mover", { p_id: id, p_direcao: direcao });
  if (error) throw error;
}
