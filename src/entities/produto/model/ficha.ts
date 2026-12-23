import type { CondicaoProduto } from "./condicao";
import type { TipoItem } from "./catalogo";

/** Unidades de medida aceitas (CHECK log_produtos_unidade_chk). */
export const UNIDADES_PRODUTO: { valor: string; rotulo: string }[] = [
  { valor: "un", rotulo: "Unidade (un)" },
  { valor: "cx", rotulo: "Caixa (cx)" },
  { valor: "pct", rotulo: "Pacote (pct)" },
  { valor: "kit", rotulo: "Kit" },
  { valor: "par", rotulo: "Par" },
  { valor: "rolo", rotulo: "Rolo" },
  { valor: "g", rotulo: "Grama (g)" },
  { valor: "kg", rotulo: "Quilo (kg)" },
  { valor: "ml", rotulo: "Mililitro (ml)" },
  { valor: "l", rotulo: "Litro (l)" },
  { valor: "m", rotulo: "Metro (m)" },
];

/** Unidade do rendimento (CHECK log_produtos_rendimento_chk). */
export const UNIDADES_RENDIMENTO: { valor: string; rotulo: string }[] = [
  { valor: "PAGINAS", rotulo: "Páginas" },
  { valor: "DIGITALIZACOES", rotulo: "Digitalizações" },
  { valor: "METROS", rotulo: "Metros" },
  { valor: "USOS", rotulo: "Usos" },
];

export const TIPOS_EQUIPAMENTO: { valor: string; rotulo: string }[] = [
  { valor: "MULTIFUNCIONAL", rotulo: "Multifuncional" },
  { valor: "IMPRESSORA", rotulo: "Impressora" },
  { valor: "COPIADORA", rotulo: "Copiadora" },
  { valor: "PLOTTER", rotulo: "Plotter" },
  { valor: "SCANNER", rotulo: "Scanner" },
  { valor: "PRODUCAO", rotulo: "Produção" },
  { valor: "OUTRO", rotulo: "Outro" },
];

/** Origem da mercadoria (tabela A do CST, 0 a 8). */
export const ORIGENS_MERCADORIA: { valor: number; rotulo: string }[] = [
  { valor: 0, rotulo: "0 · Nacional" },
  { valor: 1, rotulo: "1 · Estrangeira, importação direta" },
  { valor: 2, rotulo: "2 · Estrangeira, mercado interno" },
  { valor: 3, rotulo: "3 · Nacional, conteúdo importado > 40%" },
  { valor: 4, rotulo: "4 · Nacional, processos básicos" },
  { valor: 5, rotulo: "5 · Nacional, conteúdo importado ≤ 40%" },
  { valor: 6, rotulo: "6 · Estrangeira direta, sem similar (CAMEX)" },
  { valor: 7, rotulo: "7 · Estrangeira interna, sem similar (CAMEX)" },
  { valor: 8, rotulo: "8 · Nacional, conteúdo importado > 70%" },
];

export type TipoCodigoAlt = "PART_NUMBER_EQUIVALENTE" | "CODIGO_FORNECEDOR" | "OUTRO";

export const TIPOS_CODIGO_ALT: { valor: TipoCodigoAlt; rotulo: string }[] = [
  { valor: "PART_NUMBER_EQUIVALENTE", rotulo: "PN equivalente" },
  { valor: "CODIGO_FORNECEDOR", rotulo: "Código do fornecedor" },
  { valor: "OUTRO", rotulo: "Outro" },
];

export interface CodigoAlternativo {
  codigo: string;
  tipo: TipoCodigoAlt;
  observacao: string | null;
}

export interface ModeloCompativel {
  id: string;
  nome: string;
  marca_nome: string | null;
}

export interface FiscalProduto {
  ncm: string | null;
  cest: string | null;
  origem_mercadoria: number | null;
  unidade_tributavel: string | null;
  perfil_tributario: string | null;
}

export interface MaquinaProduto {
  ano_lancamento: number | null;
  tamanho_max_midia: string | null;
  velocidade_ppm: number | null;
  cor_mono: "COR" | "MONO" | null;
  tipo_equipamento: string | null;
}

export interface RefNome {
  id: string;
  nome: string;
}

/** Produto completo para a ficha (log_produtos + satélites + nomes dos domínios). */
export interface ProdutoFicha {
  id: string;
  tenant_id: string;
  sku: string | null;
  nome: string;
  part_number: string | null;
  ean_gtin: string | null;
  tipo_item: TipoItem | null;
  condicao: CondicaoProduto | null;
  unidade_medida: string;
  rendimento_qtd: number | null;
  rendimento_unidade: string | null;
  marca: RefNome | null;
  categoria: RefNome | null;
  familia: RefNome | null;
  perfil: RefNome | null;
  custo_base: number;
  preco_venda: number;
  estoque_minimo: number;
  ponto_pedido: number;
  publicar_marketplace: boolean;
  ativo: boolean;
  rastreia_serie: boolean;
  descricao_longa: string | null;
  custo_medio: number;
  ultimo_custo: number;
  imagem_path: string | null;
  imagem_thumb_path: string | null;
  /** Textos legados (só leitura, para referência). */
  modelo_legado: string | null;
  fiscal: FiscalProduto | null;
  maquina: MaquinaProduto | null;
  codigos_alt: CodigoAlternativo[];
  modelos: ModeloCompativel[];
}

/** p_produto de fn_log_produto_salvar (chave ausente mantém o valor atual). */
export interface PayloadProduto {
  id?: string;
  sku: string | null;
  nome: string;
  part_number: string | null;
  ean_gtin: string | null;
  tipo_item: TipoItem | null;
  condicao: CondicaoProduto | null;
  unidade_medida: string;
  rendimento_qtd: number | null;
  rendimento_unidade: string | null;
  marca_fabricante_id: string | null;
  categoria_id: string | null;
  familia_id: string | null;
  perfil_id: string | null;
  custo_base: number;
  preco_venda: number;
  estoque_minimo: number;
  ponto_pedido: number;
  publicar_marketplace: boolean;
  ativo: boolean;
  rastreia_serie: boolean;
  descricao_longa: string | null;
  fiscal: FiscalProduto | null;
  /** Ausente = não mexe; null = remove (produto deixou de ser máquina). */
  maquina?: MaquinaProduto | null;
  codigos_alt: CodigoAlternativo[];
  modelos: string[];
}

/** Aspectos sugeridos numa resenha de qualidade (texto livre no banco). */
export const ASPECTOS_AVALIACAO = ["Qualidade de impressão", "Rendimento", "Durabilidade", "Encaixe / compatibilidade", "Embalagem", "Geral"];

export interface AvaliacaoProduto {
  id: string;
  nota: number;
  aspecto: string | null;
  lote: string | null;
  comentario: string | null;
  recomendado: boolean | null;
  criado_em: string;
  criado_por: string | null;
}

export interface ResumoAvaliacoes {
  media: number | null;
  total: number;
  /** Quantidade por nota (índice 0 = nota 1). */
  distribuicao: number[];
  recomendam: number;
  opinaram: number;
}

export interface NotaIdentificacao {
  id: string;
  nota: string;
  foto_path: string | null;
  fotoUrl: string | null;
  criado_em: string;
  criado_por: string | null;
}
