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

export function dataRequisicao(r: Pick<RequisicaoDemanda, "criado_em" | "data_solicitacao">): string | null {
  return r.data_solicitacao ?? r.criado_em ?? null;
}
