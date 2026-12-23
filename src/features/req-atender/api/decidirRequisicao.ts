import { db } from "@/shared/lib/supabase/db";

export interface ResultadoAtendimento {
  id: string;
  status: string;
  produto: string;
  quantidade: number;
  saldo_anterior: number;
  saldo_atual: number;
  local_id: string;
  local_nome: string;
  saldo_local_anterior: number;
  saldo_local_atual: number;
  movimentacao_id: string;
  documento: string;
}

/**
 * Entrega e baixa do estoque pelo motor de movimentação, atômico no servidor (fn_req_atender).
 * Sem local: o servidor usa o padrão (OSR ou entrada) e, sem saldo nele, o primeiro local ativo com saldo.
 */
export async function atenderRequisicao(reqId: string, localId: string | null): Promise<ResultadoAtendimento> {
  const { data, error } = await db.rpc("fn_req_atender", { p_req_id: reqId, p_local_id: localId });
  if (error) throw error;
  return data as ResultadoAtendimento;
}

export type StatusDecisao = "Enviado p/ Compras" | "Negado";

/** Envia para compras ou nega (motivo obrigatório na negação). */
export async function alterarStatusRequisicao(reqId: string, status: StatusDecisao, motivo: string | null): Promise<void> {
  const { error } = await db.rpc("fn_req_alterar_status", { p_req_id: reqId, p_status: status, p_motivo: motivo });
  if (error) throw error;
}
