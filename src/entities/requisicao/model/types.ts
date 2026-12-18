export interface RequisicaoDemanda {
  id: string;
  setor_solicitante: string;
  colaborador_nome: string | null;
  produto_id: string | null;
  produto_texto: string | null;
  quantidade: number;
  prioridade: string | null;
  motivo_aplicacao: string | null;
  status: string | null;
  criado_em?: string | null;
  data_solicitacao?: string | null;
  produto: { id: string; nome: string; sku: string | null } | null;
}

/** Requisição de insumo do recondicionamento (view vw_osr_requisicoes_insumo). */
export interface RequisicaoInsumoOsr {
  id: string;
  osr_ordem_id: string | null;
  documento_ref: string | null;
  produto_id: string | null;
  produto_texto: string | null;
  quantidade: number;
  prioridade: string | null;
  status: string | null;
  colaborador_nome: string | null;
  setor_solicitante: string;
  criado_em: string | null;
  data_atendimento: string | null;
  observacoes_atendimento: string | null;
  numero_osr: number | null;
  lote_id: string | null;
  /** Já entrou na bancada (gerou lote). */
  recebido: boolean;
}

export function dataRequisicao(r: Pick<RequisicaoDemanda, "criado_em" | "data_solicitacao">): string | null {
  return r.data_solicitacao ?? r.criado_em ?? null;
}
