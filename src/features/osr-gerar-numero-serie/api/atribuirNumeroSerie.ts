import { db } from "@/shared/lib/supabase/db";

/** Gera o nº de série (16 caracteres) no servidor e grava no ativo. */
export async function atribuirNumeroSerie(ativoId: string, tecnicoId: string): Promise<string> {
  const { data, error } = await db.rpc("fn_osr_atribuir_numero_serie", {
    p_ativo_id: ativoId,
    p_tecnico_id: tecnicoId,
  });
  if (error) throw error;
  return data as string;
}
