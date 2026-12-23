export type MotivoReposicao = "NEGATIVO" | "ABAIXO_MINIMO" | "PONTO_PEDIDO";

export const MOTIVOS_REPOSICAO: { valor: MotivoReposicao; rotulo: string; classe: string }[] = [
  { valor: "NEGATIVO", rotulo: "Saldo negativo", classe: "bg-red-50 text-red-700 border-red-200" },
  { valor: "ABAIXO_MINIMO", rotulo: "Abaixo do mínimo", classe: "bg-amber-50 text-amber-800 border-amber-200" },
  { valor: "PONTO_PEDIDO", rotulo: "No ponto de pedido", classe: "bg-blue-50 text-blue-700 border-blue-200" },
];

export const infoMotivo = (m: string) =>
  MOTIVOS_REPOSICAO.find((x) => x.valor === m) ?? { valor: m as MotivoReposicao, rotulo: m, classe: "bg-slate-100 text-slate-600 border-slate-200" };

export interface ItemReposicao {
  produto_id: string;
  sku: string | null;
  nome: string;
  part_number: string | null;
  tipo_item: string | null;
  unidade_medida: string | null;
  marca_fabricante_nome: string | null;
  thumbUrl: string | null;
  saldo_disponivel_total: number;
  qtd_em_compra: number;
  qtd_em_recondicionamento: number;
  estoque_minimo: number;
  ponto_pedido: number;
  saldo_projetado: number;
  motivo: MotivoReposicao;
  qtd_sugerida: number;
  custo_sugerido: number;
}

export interface FiltrosReposicao {
  motivo?: MotivoReposicao;
  tipo_item?: string;
}

/** Item escolhido para a ordem (mantido entre páginas). */
export interface SelecaoReposicao {
  produto_id: string;
  nome: string;
  sku: string | null;
  unidade_medida: string | null;
  quantidade: string;
  custo: number;
}
