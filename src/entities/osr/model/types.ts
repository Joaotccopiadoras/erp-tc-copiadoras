export type OsrStatus = "Pendente" | "Em Andamento" | "Concluída" | "Cancelada";
export type OsrItemStatus = "Pendente" | "Em Andamento" | "Concluído" | "Descartado";
export type OsrAtivoStatus = "Em Recondicionamento" | "Disponível" | "Descartado";
export type OrigemCarcaca = "OR" | "CO";
export type OsrPrioridade = "Baixa" | "Normal" | "Urgente" | "Emergência";
export type TipoItem = "Suprimento" | "Peça";
export type PrimeiroRecondicionamento = "SIM" | "NÃO" | "INDEFINIDO";
/** Dono da carcaça (independe do cliente de origem): base da transformação de estoque (Fase 3). */
export type PropriedadeCarcaca = "EMPRESA" | "CLIENTE";

export interface OsrClienteRef {
  id: string;
  nome_fantasia: string | null;
  razao_social: string;
  codigo_sequencial: number | null;
}

export interface OsrTecnicoRef {
  id: string;
  nome: string;
  sigla_tecnico: string | null;
  valor_hora?: number | null;
  valor_hora_oportunidade?: number | null;
}

export interface OsrDefeito {
  id: string;
  codigo: string | null;
  descricao: string;
  categoria: string | null;
  ativo: boolean;
}

export interface OsrAtivo {
  id: string;
  produto_id: string | null;
  descricao: string | null;
  cliente_origem_id: string | null;
  equipamento_id: string | null;
  origem_carcaca: OrigemCarcaca;
  propriedade_carcaca: PropriedadeCarcaca;
  tipo_item: TipoItem;
  numero_serie_original: string | null;
  numero_serie: string | null;
  patrimonio: string | null;
  status: OsrAtivoStatus;
  data_descarte: string | null;
  motivo_descarte: string | null;
  descartado_por: string | null;
  /** Estrutura não suporta novos recondicionamentos (bloqueia nova OSR). */
  sem_condicoes_novo_recond: boolean;
  motivo_sem_condicoes: string | null;
  etiqueta_impressa_em: string | null;
  etiqueta_impressoes: number;
  criado_em: string;
  produto?: { id: string; nome: string; sku: string | null } | null;
  cliente?: { id: string; nome_fantasia: string | null; razao_social: string; codigo_sequencial: number | null } | null;
}

export interface OsrItem {
  id: string;
  ordem_id: string;
  ativo_id: string;
  defeito_id: string | null;
  defeito_relatado: string | null;
  primeiro_recondicionamento: PrimeiroRecondicionamento | null;
  laudo: string | null;
  servico_executado: string | null;
  status: OsrItemStatus;
  tempo_gasto_min: number | null;
  valor_hora_custo_snapshot: number | null;
  valor_hora_oportunidade_snapshot: number | null;
  custo_mao_obra: number | null;
  custo_oportunidade: number | null;
  data_inicio: string | null;
  data_conclusao: string | null;
  observacoes_tecnicas: string | null;
  criado_em: string;
  ativo?: OsrAtivo | null;
  defeito?: Pick<OsrDefeito, "id" | "codigo" | "descricao"> | null;
}

export interface OsrOrdem {
  id: string;
  numero_osr: number;
  cliente_id: string | null;
  tecnico_id: string | null;
  status: OsrStatus;
  prioridade: OsrPrioridade;
  origem: "Manual" | "Requisição";
  data_abertura: string;
  data_inicio: string | null;
  data_conclusao: string | null;
  observacoes: string | null;
  observacoes_tecnicas: string | null;
  motivo_cancelamento: string | null;
  cancelado_em: string | null;
  cancelado_por: string | null;
  requisicao_id: string | null;
  ost_id: string | null;
  orcamento_id: string | null;
  faturamento_id: string | null;
  status_faturamento: "Não Faturar" | "A Faturar" | "Faturado";
  valor_orcado: number | null;
  valor_faturado: number | null;
  pdf_url: string | null;
  pdf_gerado_em: string | null;
  pdf_versao: number;
  criado_em: string;
  criado_por: string | null;
}

/** Linha do painel (com joins resumidos). */
export interface OsrOrdemResumo extends OsrOrdem {
  cliente: OsrClienteRef | null;
  tecnico: OsrTecnicoRef | null;
  itens: { count: number }[];
}

/** Detalhe completo da OSR. */
export interface OsrOrdemDetalhe extends OsrOrdem {
  cliente: OsrClienteRef | null;
  tecnico: OsrTecnicoRef | null;
  requisicao: {
    id: string;
    produto_texto: string | null;
    quantidade: number;
    colaborador_nome: string | null;
    setor_solicitante: string;
  } | null;
  itens: OsrItem[];
}

export interface OsrReincidencia {
  ativo_id: string;
  total_osr: number;
  osr_ultimos_90d: number;
  ultima_conclusao: string | null;
  defeitos_distintos: number;
  /** Itens concluídos com sucesso (recondicionamentos já sofridos). */
  recondicionamentos_concluidos: number;
}

/** Item do histórico de um ativo (itens de OSR anteriores). */
export interface OsrHistoricoItem extends OsrItem {
  ordem: {
    id: string;
    numero_osr: number;
    status: OsrStatus;
    data_abertura: string;
    data_conclusao: string | null;
    tecnico: { nome: string; sigla_tecnico: string | null } | null;
  } | null;
}

/** Linha da grade de OSR finalizadas (view vw_osr_ordens_busca). */
export interface OsrOrdemBusca {
  id: string;
  numero_osr: number;
  status: OsrStatus;
  prioridade: OsrPrioridade;
  origem: "Manual" | "Requisição";
  cliente_id: string | null;
  tecnico_id: string | null;
  data_abertura: string;
  data_conclusao: string | null;
  cancelado_em: string | null;
  motivo_cancelamento: string | null;
  data_finalizacao: string;
  cliente_codigo: number | null;
  cliente_nome: string | null;
  tecnico_nome: string | null;
  tecnico_sigla: string | null;
  total_itens: number;
}
