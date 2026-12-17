import { db } from "@/shared/lib/supabase/db";

/** Remove item ainda Pendente (public.fn_osr_remover_item): o ativo é mantido e volta a 'Disponível'. */
export async function removerItemOsr(itemId: string): Promise<void> {
  const { error } = await db.rpc("fn_osr_remover_item", { p_item_id: itemId });
  if (error) throw error;
}
