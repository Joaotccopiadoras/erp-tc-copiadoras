import { db } from "@/shared/lib/supabase/db";
import type { PrioridadeRequisicao } from "@/entities/osr";

export interface RequisitarInsumoParams {
  ordemId: string;
  produtoId: string;
  quantidade: number;
  prioridade: PrioridadeRequisicao;
}

export interface RequisicaoInsumoCriada {
  id: string;
  documento_ref: string;
  produto: string;
  quantidade: number;
}

/**
 * Abre em log_requisicoes uma requisição "Insumo p/ Recondicionamento" vinculada à OSR
 * (osr_ordem_id + documento_ref OSR-xxxxxx). O estoquista atende na tela de Requisições.
 */
export async function requisitarInsumo(p: RequisitarInsumoParams): Promise<RequisicaoInsumoCriada> {
  const { data, error } = await db.rpc("fn_osr_requisitar_insumo", {
    p_ordem_id: p.ordemId,
    p_produto_id: p.produtoId,
    p_quantidade: p.quantidade,
    p_prioridade: p.prioridade,
  });
  if (error) throw error;
  return data as RequisicaoInsumoCriada;
}
