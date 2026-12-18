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
 * Grava a ficha e sincroniza os insumos (upsert por ficha+produto, remove os retirados).
 * tenant_id: default da tabela (ficha) e herdado da ficha por trigger (insumos).
 */
export async function salvarFicha(input: SalvarFichaInput): Promise<string> {
  const cabecalho = {
    produto_origem_id: input.produto_origem_id,
    produto_final_id: input.produto_final_id,
    tempo_padrao_min: input.tempo_padrao_min,
    observacoes: input.observacoes,
  };

  let fichaId = input.id ?? null;
  if (fichaId) {
    const { error } = await db.from("osr_fichas_tecnicas").update(cabecalho).eq("id", fichaId);
    if (error) throw error;
  } else {
    const { data, error } = await db.from("osr_fichas_tecnicas").insert(cabecalho).select("id").single();
    if (error) throw error;
    fichaId = (data as { id: string }).id;
  }

  const produtos = input.insumos.map((i) => i.produto_id);
  let remover = db.from("osr_fichas_tecnicas_insumos").delete().eq("ficha_id", fichaId);
  if (produtos.length > 0) remover = remover.not("produto_id", "in", `(${produtos.join(",")})`);
  const { error: erroRemover } = await remover;
  if (erroRemover) throw erroRemover;

  if (input.insumos.length > 0) {
    const { error } = await db.from("osr_fichas_tecnicas_insumos").upsert(
      input.insumos.map((i) => ({ ...i, ficha_id: fichaId })),
      { onConflict: "ficha_id,produto_id" },
    );
    if (error) throw error;
  }

  return fichaId as string;
}

/** Ativa / desativa a ficha (exclusão física é restrita a administradores). */
export async function alterarAtivoFicha(id: string, ativo: boolean): Promise<void> {
  const { error } = await db.from("osr_fichas_tecnicas").update({ ativo }).eq("id", id);
  if (error) throw error;
}
