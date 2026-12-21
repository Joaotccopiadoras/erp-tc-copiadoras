import { db } from "@/shared/lib/supabase/db";

export interface ItemOrcamentoInput {
  itemId: string;
  /** Preço de venda informado pelo usuário (nunca o custo interno). */
  valor: number;
  descricao?: string;
}

export interface OpcoesOrcamento {
  validadeDias: number;
  condicaoPagamento?: string;
  observacoes?: string;
}

export interface OrcamentoGerado {
  pedido_id: string;
  numero_pedido: number;
  /** Ex.: PED-0012 */
  documento: string;
  /** Ex.: OSR-000123 */
  documento_ref: string;
  valor_total: number;
  itens: number;
}

/**
 * Orçamento no Comercial (public.fn_osr_gerar_orcamento): só carcaças do cliente, linhas de
 * serviço sem produto (não baixam estoque) e a OSR passa a "A Faturar". O custo real não vai.
 */
export async function gerarOrcamento(
  ordemId: string,
  itens: ItemOrcamentoInput[],
  opcoes: OpcoesOrcamento,
): Promise<OrcamentoGerado> {
  const { data, error } = await db.rpc("fn_osr_gerar_orcamento", {
    p_ordem_id: ordemId,
    p_itens: itens.map((i) => ({ item_id: i.itemId, valor: i.valor, descricao: i.descricao?.trim() || null })),
    p_opcoes: {
      validade_dias: opcoes.validadeDias,
      condicao_pagamento: opcoes.condicaoPagamento?.trim() || null,
      observacoes: opcoes.observacoes?.trim() || null,
    },
  });
  if (error) throw error;
  return data as OrcamentoGerado;
}
