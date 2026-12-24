/** Modalidade do frete (modFrete da NF-e). */
export const MODALIDADES_FRETE = [
  { valor: "0 - CIF", rotulo: "0 - CIF (por conta do emitente)" },
  { valor: "1 - FOB", rotulo: "1 - FOB (por conta do destinatário)" },
  { valor: "2 - Terceiros", rotulo: "2 - Por conta de terceiros" },
  { valor: "3 - Próprio remetente", rotulo: "3 - Próprio, por conta do remetente" },
  { valor: "4 - Próprio destinatário", rotulo: "4 - Próprio, por conta do destinatário" },
  { valor: "9 - Sem frete", rotulo: "9 - Sem ocorrência de transporte" },
] as const;

/** Frete pago pela empresa com CT-e (gera log_ctes). */
export const freteComCte = (modalidade: string) => /^(1|2|4)\b/.test(modalidade);

/** modFrete numérico do XML -> valor do cadastro. */
export function modalidadeDoXml(modFrete: string | null | undefined): string {
  return MODALIDADES_FRETE.find((m) => m.valor.startsWith(`${modFrete ?? ""} `))?.valor ?? "0 - CIF";
}

export const FORMAS_PAGAMENTO = ["Boleto", "PIX", "Transferência", "Cartão", "Dinheiro"] as const;

export interface DocumentoEntradaResumo {
  id: string;
  sequencial: number | null;
  tipo_documento: string | null;
  documento: string | null;
  chave_acesso: string | null;
  data_emissao: string | null;
  data_lancamento: string | null;
  fornecedor_id: string | null;
  fornecedor_nome: string;
  pedido_compra_id: string | null;
  numero_pedido: number | null;
  local_nome: string | null;
  cfop: string | null;
  modalidade_frete: string | null;
  transportadora: string | null;
  valor_total: number;
  valor_frete: number;
  valor_icms: number;
  valor_icms_st: number;
  valor_ipi: number;
  valor_pis: number;
  valor_cofins: number;
  valor_impostos: number;
  observacoes: string | null;
}

/** Item da nota (log_documentos_entrada_itens; notas antigas: ledger). */
export interface ItemDocumentoEntrada {
  id: string;
  produto_id: string;
  produto_nome: string;
  sku: string | null;
  unidade_medida: string | null;
  codigo_fornecedor: string | null;
  descricao_fornecedor: string | null;
  quantidade_embalagem: number | null;
  fator_conversao: number;
  quantidade: number;
  custo_unitario: number;
  local_nome: string | null;
  saldo_total_anterior: number | null;
  vinculado_pedido: boolean;
}

export interface ItensDocumento {
  itens: ItemDocumentoEntrada[];
  /** true = nota anterior à E4 (itens lidos do extrato de movimentações). */
  doLedger: boolean;
}

/** Corpo de fn_log_entrada_nf_registrar. */
export interface PayloadEntradaNf {
  documento: string;
  chave_acesso: string | null;
  cfop: string | null;
  data_emissao: string | null;
  tipo_documento: string;
  fornecedor_id: string | null;
  fornecedor_texto: string | null;
  transportadora_id: string | null;
  transportadora: string | null;
  modalidade_frete: string;
  valor_frete: number;
  valor_icms: number;
  valor_icms_st: number;
  valor_ipi: number;
  valor_pis: number;
  valor_cofins: number;
  valor_impostos: number;
  observacoes: string | null;
  pedido_compra_id: string | null;
  local_id: string | null;
  centro_custo: string | null;
  permitir_excedente?: boolean;
  gravar_codigos_fornecedor: boolean;
  itens: {
    produto_id: string;
    quantidade: number;
    custo_unitario: number;
    pedido_compra_item_id: string | null;
    quantidade_embalagem: number;
    fator_conversao: number;
    codigo_fornecedor: string | null;
    descricao_fornecedor: string | null;
    gravar_codigo: boolean;
    series: string[];
  }[];
  financeiro: {
    categoria_id: string | null;
    centro_custo: string | null;
    forma_pagamento: string | null;
    parcelas: { numero: string; vencimento: string; valor: number }[];
  } | null;
  cte: { numero: string; chave_acesso: string | null; valor_frete: number } | null;
}

export interface ResultadoEntradaNf {
  documento_id: string;
  sequencial: number;
  documento: string;
  local: { id: string; nome: string };
  valor_total: number;
  itens: {
    produto_id: string;
    produto: string;
    quantidade: number;
    custo_unitario: number;
    saldo_total_anterior: number;
    saldo_total_atual: number;
    saldo_local_anterior: number | null;
    regularizou_negativo: boolean;
    custo_medio: number;
    pedido_compra_item_id: string | null;
  }[];
  regularizados: number;
  locais_negativos: { produto_id: string; produto: string; local: string; saldo: number }[];
  codigos_gravados: number;
  parcelas: number;
  diferenca_financeiro: number | null;
  pedido: { id: string; numero_pedido: number; status_anterior: string; status: string } | null;
}
