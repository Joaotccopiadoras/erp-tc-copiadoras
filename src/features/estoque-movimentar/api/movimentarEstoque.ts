import { db } from "@/shared/lib/supabase/db";
import type { OrigemMovimentacao, TipoMovimentacao } from "@/entities/estoque";

/** Um movimento para o motor (fn_log_movimentar_estoque). */
export interface MovimentoEstoque {
  produto_id: string;
  tipo: TipoMovimentacao;
  quantidade: number;
  local_origem_id?: string | null;
  local_destino_id?: string | null;
  custo_unitario?: number | null;
  origem_modulo: OrigemMovimentacao;
  documento_ref?: string | null;
  observacao?: string | null;
  documento_id?: string | null;
  fornecedor_cliente?: string | null;
  centro_custo?: string | null;
  referencia?: string | null;
  /**
   * Saldo negativo controlado: só vale para SAIDA e AJUSTE_NEGATIVO (venda e peças da OST
   * faturadas antes da NF de compra). TRANSFERENCIA nunca fica negativa. Padrão: false.
   */
  permitir_negativo?: boolean;
}

export interface ResultadoMovimento {
  produto_id: string;
  produto: string;
  tipo: TipoMovimentacao;
  quantidade: number;
  movimentacoes: string[];
  estoque_total: number;
  /** true quando o local de origem ficou com saldo negativo neste movimento. */
  saldo_negativo: boolean;
  local_origem: { id: string; nome: string; saldo_anterior: number; saldo_atual: number } | null;
  local_destino: { id: string; nome: string; saldo_anterior: number; saldo_atual: number } | null;
}

/**
 * Vários movimentos numa única transação no servidor (fn_log_movimentar_estoque_lote):
 * se um falhar (ex.: saldo insuficiente sem permitir_negativo), nenhum é gravado.
 * SAIDA sem local de origem: o servidor escolhe o local (padrão do módulo e, sem saldo nele,
 * o primeiro local ativo com saldo). ENTRADA sem destino: local padrão de entrada.
 */
export async function movimentarEstoqueLote(movimentos: MovimentoEstoque[]): Promise<ResultadoMovimento[]> {
  if (movimentos.length === 0) return [];
  const { data, error } = await db.rpc("fn_log_movimentar_estoque_lote", { p_movimentos: movimentos });
  if (error) throw error;
  return (data ?? []) as ResultadoMovimento[];
}

/** Aviso legível dos movimentos que deixaram saldo negativo (vazio se nenhum). */
export function avisoSaldoNegativo(resultados: ResultadoMovimento[]): string | null {
  const negativos = resultados.filter((r) => r.saldo_negativo && r.local_origem);
  if (negativos.length === 0) return null;
  const itens = negativos
    .map((r) => `${r.produto} (${r.local_origem?.nome}: ${Number(r.local_origem?.saldo_atual).toLocaleString("pt-BR")})`)
    .join(", ");
  return `Estoque negativo: ${itens}. Lance a NF de entrada para regularizar.`;
}

/** Um movimento pelo motor (fn_log_movimentar_estoque), numa transação no servidor. */
export async function movimentarEstoque(mov: MovimentoEstoque): Promise<ResultadoMovimento> {
  const { data, error } = await db.rpc("fn_log_movimentar_estoque", {
    p_produto_id: mov.produto_id,
    p_tipo: mov.tipo,
    p_quantidade: mov.quantidade,
    p_local_origem_id: mov.local_origem_id ?? null,
    p_local_destino_id: mov.local_destino_id ?? null,
    p_custo_unitario: mov.custo_unitario ?? null,
    p_origem_modulo: mov.origem_modulo,
    p_documento_ref: mov.documento_ref ?? null,
    p_observacao: mov.observacao ?? null,
    p_documento_id: mov.documento_id ?? null,
    p_fornecedor_cliente: mov.fornecedor_cliente ?? null,
    p_centro_custo: mov.centro_custo ?? null,
    p_referencia: mov.referencia ?? null,
    p_permitir_negativo: mov.permitir_negativo ?? false,
  });
  if (error) throw error;
  return data as ResultadoMovimento;
}
