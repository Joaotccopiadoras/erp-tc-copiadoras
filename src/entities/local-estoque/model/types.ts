/** Local de estoque da empresa (log_locais_estoque, Logística F1/E1). */
export interface LocalEstoque {
  id: string;
  nome: string;
  codigo: string | null;
  descricao: string | null;
  /** Saldo deste local pode ser vendido (ex.: ShowRoom). */
  permite_venda: boolean;
  /** Local sugerido nas entradas de mercadoria (um por empresa). */
  padrao_entrada: boolean;
  /** Local sugerido para a OSR/bancada (um por empresa). */
  padrao_osr: boolean;
  ativo: boolean;
  ordem: number;
  criado_em: string;
  atualizado_em: string;
}

export type DirecaoOrdem = "CIMA" | "BAIXO";
