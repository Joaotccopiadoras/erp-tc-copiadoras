import { db } from "@/shared/lib/supabase/db";
import type { ItemRascunho } from "../model/types";
import { mapearItensRpc } from "./abrirOsr";

export interface AdicionarItensInput {
  ordemId: string;
  /** Cliente do cabeçalho da OSR (herança do cliente de origem do item). */
  clienteId: string | null;
  itens: ItemRascunho[];
}

/** Inclusão atômica de itens em OSR Pendente / Em Andamento (public.fn_osr_adicionar_itens). */
export async function adicionarItensOsr({ ordemId, clienteId, itens }: AdicionarItensInput): Promise<number> {
  const { data, error } = await db.rpc("fn_osr_adicionar_itens", {
    p_ordem_id: ordemId,
    p_itens: mapearItensRpc(itens, clienteId),
  });
  if (error) throw error;
  return data as number;
}
