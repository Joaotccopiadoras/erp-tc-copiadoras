import { db } from "@/shared/lib/supabase/db";
import type { UnidadeMedida } from "@/entities/osr";

export interface FichaInsumoInput {
  produto_id: string;
  quantidade_prevista: number;
  unidade_medida: UnidadeMedida;
}

export interface SalvarFichaInput {
  id?: string | null;
  produto_origem_id: string;
  produto_final_id: string;
  tempo_padrao_min: number | null;
  observacoes: string | null;
  insumos: FichaInsumoInput[];
}

/**
 * Grava cabeçalho e insumos previstos numa única transação no banco
 * (fn_osr_salvar_ficha_tecnica): ou tudo é salvo, ou nada muda.
 */
export async function salvarFicha(input: SalvarFichaInput): Promise<string> {
  const { data, error } = await db.rpc("fn_osr_salvar_ficha_tecnica", {
    p_ficha_id: input.id ?? null,
    p_cabecalho: {
      produto_origem_id: input.produto_origem_id,
      produto_final_id: input.produto_final_id,
      tempo_padrao_min: input.tempo_padrao_min,
      observacoes: input.observacoes,
    },
    p_insumos: input.insumos.map((i) => ({
      produto_id: i.produto_id,
      quantidade_prevista: i.quantidade_prevista,
      unidade_medida: i.unidade_medida,
    })),
  });
  if (error) throw error;
  return data as string;
}

/** Ativa / desativa a ficha (exclusão física é restrita a administradores). */
export async function alterarAtivoFicha(id: string, ativo: boolean): Promise<void> {
  const { error } = await db.from("osr_fichas_tecnicas").update({ ativo }).eq("id", id);
  if (error) throw error;
}
