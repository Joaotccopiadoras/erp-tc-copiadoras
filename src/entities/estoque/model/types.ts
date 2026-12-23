/** Tipos do ledger de estoque (log_movimentacoes.tipo). */
export type TipoMovimentacao = "ENTRADA" | "SAIDA" | "TRANSFERENCIA" | "AJUSTE_POSITIVO" | "AJUSTE_NEGATIVO";

/** Quem gerou a movimentação (log_movimentacoes.origem_modulo). */
export type OrigemMovimentacao = "MANUAL" | "REQUISICAO" | "OSR" | "INVENTARIO" | "NF_ENTRADA" | "VENDA" | "OST";

const ROTULOS_TIPO: Record<TipoMovimentacao, string> = {
  ENTRADA: "Entrada",
  SAIDA: "Saída",
  TRANSFERENCIA: "Transferência",
  AJUSTE_POSITIVO: "Ajuste (+)",
  AJUSTE_NEGATIVO: "Ajuste (−)",
};

const ROTULOS_ORIGEM: Record<OrigemMovimentacao, string> = {
  MANUAL: "Manual",
  REQUISICAO: "Requisição",
  OSR: "Recondicionamento",
  INVENTARIO: "Inventário",
  NF_ENTRADA: "Entrada de NF",
  VENDA: "Venda",
  OST: "Ordem de serviço",
};

export const rotuloTipoMovimentacao = (tipo: string | null | undefined) =>
  (tipo && ROTULOS_TIPO[tipo as TipoMovimentacao]) || tipo || "—";

export const rotuloOrigemMovimentacao = (origem: string | null | undefined) =>
  (origem && ROTULOS_ORIGEM[origem as OrigemMovimentacao]) || origem || "—";

/** Saldo de um produto num local (log_saldos_estoque + log_locais_estoque). */
export interface SaldoLocal {
  local_id: string;
  local_nome: string;
  codigo: string | null;
  ativo: boolean;
  ordem: number;
  padrao_entrada: boolean;
  padrao_osr: boolean;
  permite_venda: boolean;
  quantidade_disponivel: number;
  quantidade_reservada: number;
}

/** Linha do ledger como as telas de extrato leem. */
export interface MovimentacaoEstoque {
  id: string;
  tipo: string;
  sentido: number;
  quantidade: number;
  origem_modulo: string;
  documento: string | null;
  documento_ref: string | null;
  fornecedor_cliente: string | null;
  centro_custo: string | null;
  observacao: string | null;
  usuario_nome: string | null;
  data_movimentacao: string;
  saldo_local_posterior: number | null;
  local: { nome: string } | null;
}
