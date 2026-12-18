import type { OsrFichaDetalhe, OsrItem } from "@/entities/osr";

export type PreviaEstoque =
  | {
      tipo: "TRANSFORMA";
      origem: string;
      final: string;
      /** Saldo global da carcaça no momento da consulta (null = desconhecido). */
      saldoOrigem: number | null;
      /** Saldo < 1: o servidor bloqueará a conclusão. */
      semSaldo: boolean;
    }
  | { tipo: "SEM_MOVIMENTO"; motivo: string };

/**
 * Prévia do que a conclusão "Deu certo" fará no estoque. Espelha as regras de
 * fn_osr_movimentar_estoque_item (a decisão final é sempre do servidor).
 */
export function previaTransformacao(item: OsrItem, ficha: OsrFichaDetalhe | null | undefined): PreviaEstoque {
  const ativo = item.ativo;
  if (ativo?.propriedade_carcaca === "CLIENTE") {
    return { tipo: "SEM_MOVIMENTO", motivo: "Carcaça do cliente: sem movimentação de estoque." };
  }
  if (!ativo?.produto_id) {
    return { tipo: "SEM_MOVIMENTO", motivo: "Item sem produto do catálogo: sem movimentação de estoque." };
  }
  if (!ficha) {
    return {
      tipo: "SEM_MOVIMENTO",
      motivo: "Sem ficha técnica ativa para este produto: sem movimentação de estoque.",
    };
  }
  const saldo = ficha.origem?.estoque_atual;
  const saldoOrigem = saldo == null ? null : Number(saldo);
  return {
    tipo: "TRANSFORMA",
    origem: ficha.origem?.nome ?? ativo.produto?.nome ?? "Carcaça",
    final: ficha.final?.nome ?? "Produto final",
    saldoOrigem,
    semSaldo: saldoOrigem != null && saldoOrigem < 1,
  };
}
