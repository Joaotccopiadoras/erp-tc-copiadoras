export type StatusPedidoCompra = "RASCUNHO" | "ENVIADO" | "RECEBIDO_PARCIAL" | "CONCLUIDO" | "CANCELADO";

export const STATUS_PEDIDO_COMPRA: { valor: StatusPedidoCompra; rotulo: string; classe: string }[] = [
  { valor: "RASCUNHO", rotulo: "Rascunho", classe: "bg-slate-100 text-slate-700 border-slate-200" },
  { valor: "ENVIADO", rotulo: "Enviado", classe: "bg-blue-50 text-blue-700 border-blue-200" },
  { valor: "RECEBIDO_PARCIAL", rotulo: "Recebido parcial", classe: "bg-amber-50 text-amber-800 border-amber-200" },
  { valor: "CONCLUIDO", rotulo: "Concluído", classe: "bg-emerald-50 text-emerald-700 border-emerald-200" },
  { valor: "CANCELADO", rotulo: "Cancelado", classe: "bg-red-50 text-red-700 border-red-200" },
];

export function infoStatusPedido(status: string | null | undefined) {
  return (
    STATUS_PEDIDO_COMPRA.find((s) => s.valor === status) ?? {
      valor: status as StatusPedidoCompra,
      rotulo: status || "—",
      classe: "bg-slate-100 text-slate-600 border-slate-200",
    }
  );
}

/** Pedido ainda espera mercadoria (conta em "em compra" e recebe NF). */
export const pedidoRecebeNf = (status: string | null | undefined) => status === "ENVIADO" || status === "RECEBIDO_PARCIAL";

/** OC-000123 */
export const formatarNumeroPedido = (numero: number | null | undefined) => `OC-${String(numero ?? 0).padStart(6, "0")}`;

/** Mínimo de caracteres do motivo de cancelamento / encerramento (o servidor exige 3). */
export const MIN_MOTIVO_PEDIDO = 3;

export interface PedidoCompraResumo {
  id: string;
  numero_pedido: number;
  fornecedor_id: string | null;
  fornecedor_nome: string | null;
  data_pedido: string | null;
  previsao_entrega: string | null;
  status: StatusPedidoCompra;
  valor_total: number;
  qtd_itens: number;
  qtd_pedida: number;
  qtd_recebida: number;
}

export interface PedidoCompraItem {
  id: string;
  produto_id: string;
  produto_nome: string | null;
  sku: string | null;
  part_number: string | null;
  unidade_medida: string | null;
  quantidade_pedida: number;
  quantidade_recebida: number;
  custo_unitario_previsto: number;
  total_item: number;
  previsao_entrega: string | null;
  observacao: string | null;
}

export interface PedidoCompraDetalhe extends Omit<PedidoCompraResumo, "qtd_itens" | "qtd_pedida" | "qtd_recebida"> {
  condicao_pagamento: string | null;
  observacoes: string | null;
  valor_frete: number;
  enviado_em: string | null;
  concluido_em: string | null;
  cancelado_em: string | null;
  motivo_cancelamento: string | null;
  criado_em: string | null;
  itens: PedidoCompraItem[];
}

export interface FiltrosPedidoCompra {
  status?: StatusPedidoCompra | null;
  /** Vários status (ex.: ENVIADO e RECEBIDO_PARCIAL para receber NF). */
  statusEm?: StatusPedidoCompra[] | null;
  fornecedorId?: string | null;
  /** AAAA-MM-DD (data do pedido) */
  de?: string | null;
  ate?: string | null;
}

/** Corpo de fn_log_pedido_compra_salvar (itens = conjunto completo). */
export interface PayloadPedidoCompra {
  id?: string | null;
  fornecedor_id: string | null;
  previsao_entrega: string | null;
  condicao_pagamento: string | null;
  observacoes: string | null;
  valor_frete: number;
  itens: {
    produto_id: string;
    quantidade_pedida: number;
    custo_unitario_previsto: number;
    previsao_entrega?: string | null;
    observacao?: string | null;
  }[];
}

export type AcaoPedidoCompra = "ENVIAR" | "VOLTAR_RASCUNHO" | "CANCELAR" | "ENCERRAR";

export interface ResultadoAcaoPedido {
  id: string;
  numero_pedido: number;
  status_anterior: StatusPedidoCompra;
  status: StatusPedidoCompra;
}
