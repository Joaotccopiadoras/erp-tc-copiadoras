import { db } from "@/shared/lib/supabase/db";

/**
 * Ativa ou inativa um local (RLS: só admin). Local padrão de entrada/OSR não pode ser
 * inativado: o trigger fn_log_locais_regras recusa com a mensagem para o usuário.
 */
export async function alternarAtivoLocal(id: string, ativo: boolean): Promise<void> {
  const { error } = await db.from("log_locais_estoque").update({ ativo }).eq("id", id);
  if (error) throw error;
}
