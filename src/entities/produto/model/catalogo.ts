import { formatarQuantidade } from "@/shared/lib/format";
import type { CondicaoProduto } from "./condicao";

/** Tipo do item (log_produtos.tipo_item, CHECK da Logística F1/E1). */
export type TipoItem = "SUPRIMENTO" | "PECA" | "MAQUINA" | "INSUMO";

export const TIPOS_ITEM: { valor: TipoItem; rotulo: string }[] = [
  { valor: "SUPRIMENTO", rotulo: "Suprimento" },
  { valor: "PECA", rotulo: "Peça" },
  { valor: "MAQUINA", rotulo: "Máquina" },
  { valor: "INSUMO", rotulo: "Insumo" },
];

export function rotuloTipoItem(valor: string | null | undefined): string {
  if (!valor) return "";
  return TIPOS_ITEM.find((t) => t.valor === valor)?.rotulo ?? valor;
}

/** Quantidade em pt-BR (até 3 decimais). */
/** Mantido por compatibilidade: use formatarQuantidade de @/shared/lib/format. */
export const formatarQtd = (v: number) => formatarQuantidade(v);

/** Saldo de um local no jsonb saldos_por_local (só locais com saldo ≠ 0 ou reserva). */
export interface SaldoLocalCatalogo {
  local_id: string;
  local_nome: string;
  codigo: string | null;
  permite_venda: boolean;
  ativo: boolean;
  quantidade_disponivel: number;
  quantidade_reservada: number;
}

/**
 * Linha de fn_log_catalogo_buscar. `id`, `fabricante`, `modelo` e `categoria`
 * mantêm a forma de ProdutoResumo para quem já usava o modal antigo.
 */
export interface ProdutoCatalogo {
  id: string;
  sku: string | null;
  nome: string;
  part_number: string | null;
  tipo_item: TipoItem | null;
  condicao: CondicaoProduto | null;
  unidade_medida: string;
  ativo: boolean;
  preco_venda: number;
  custo_medio: number;
  ultimo_custo: number;
  estoque_minimo: number;
  saldo_disponivel_total: number;
  saldo_disponivel_venda: number;
  saldos_por_local: SaldoLocalCatalogo[];
  qtd_em_recondicionamento: number;
  qtd_em_compra: number;
  nota_media: number | null;
  qtd_avaliacoes: number;
  marca_fabricante_id: string | null;
  marca_fabricante_nome: string | null;
  categoria_id: string | null;
  categoria_nome: string | null;
  familia_id: string | null;
  familia_nome: string | null;
  perfil_id: string | null;
  perfil_nome: string | null;
  imagem_thumb_path: string | null;
  /** URL assinada da miniatura (bucket privado log-catalogo), quando houver. */
  thumbUrl: string | null;
  /** Compatibilidade com ProdutoResumo. */
  fabricante: string | null;
  modelo: string | null;
  categoria: string | null;
}

/** Filtros de fn_log_catalogo_buscar (p_filtros). Todos opcionais. */
export interface FiltrosCatalogo {
  tipo_item?: TipoItem | TipoItem[];
  condicao?: CondicaoProduto | CondicaoProduto[];
  marca_id?: string;
  categoria_id?: string;
  familia_id?: string;
  perfil_id?: string;
  local_id?: string;
  apenas_com_saldo?: boolean;
  apenas_negativo?: boolean;
  em_recondicionamento?: boolean;
  em_compra?: boolean;
  status?: "ATIVOS" | "INATIVOS" | "TODOS";
}
