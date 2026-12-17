import { db } from "@/shared/lib/supabase/db";
import type { OsrHistoricoItem, OsrItem } from "../model/types";

export async function atualizarItem(id: string, patch: Partial<OsrItem>): Promise<void> {
  const { error } = await db.from("osr_itens").update(patch).eq("id", id);
  if (error) throw error;
}

/** Histórico de recondicionamentos de um ativo (mais recente primeiro). */
export async function listarHistoricoAtivo(ativoId: string): Promise<OsrHistoricoItem[]> {
  const { data, error } = await db
    .from("osr_itens")
    .select(
      `*,
       ordem:osr_ordens!ordem_id(id, numero_osr, status, data_abertura, data_conclusao,
         tecnico:rh_colaboradores!tecnico_id(nome, sigla_tecnico)),
       defeito:osr_defeitos!defeito_id(id, codigo, descricao)`,
    )
    .eq("ativo_id", ativoId)
    .order("criado_em", { ascending: false });
  if (error) throw error;
  return (data ?? []) as unknown as OsrHistoricoItem[];
}
