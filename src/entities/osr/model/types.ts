export type OsrStatus = "Pendente" | "Em Andamento" | "Concluída" | "Cancelada";
export type OsrItemStatus = "Pendente" | "Em Andamento" | "Concluído" | "Descartado";
export type OsrAtivoStatus = "Em Recondicionamento" | "Disponível" | "Descartado";
export type OrigemCarcaca = "OR" | "CO";
export type OsrPrioridade = "Baixa" | "Normal" | "Urgente" | "Emergência";
export type TipoItem = "Suprimento" | "Peça";
export type PrimeiroRecondicionamento = "SIM" | "NÃO" | "INDEFINIDO";
/** Dono da carcaça (independe do cliente de origem): base da transformação de estoque (Fase 3). */
export type PropriedadeCarcaca = "EMPRESA" | "CLIENTE";
/** Unidade de consumo na bancada e na ficha técnica. */
export type UnidadeMedida = "un" | "g" | "kg" | "ml" | "l";
export type StatusLote = "Aberto" | "Esgotado";
export type ModoLancamentoInsumo = "QUANTIDADE" | "SALDO_RESTANTE";
/** Vias do PDF: Operacional (sem custos) e Gerencial (com custos). */
export type ViaPdfOsr = "OPERACIONAL" | "GERENCIAL";

export interface OsrProdutoRef {
  id: string;
  nome: string;
  sku: string | null;
  /** Saldo global (log_produtos.estoque_atual), quando consultado. */
  estoque_atual?: number | null;
}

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
  /** Fase 3: snapshot dos insumos de bancada na finalização. */
  custo_insumos: number | null;
  /** Fase 3: custo_base da carcaça baixada na transformação de estoque. */
  custo_carcaca: number | null;
  ficha_tecnica_id: string | null;
  produto_final_id: string | null;
  mov_saida_carcaca_id: string | null;
  mov_entrada_final_id: string | null;
  estoque_movimentado_em: string | null;
  criado_em: string;
  ativo?: OsrAtivo | null;
  defeito?: Pick<OsrDefeito, "id" | "codigo" | "descricao"> | null;
}

export interface OsrOrdem {
  id: string;
  /** Pasta raiz dos arquivos no bucket osr-anexos. */
  tenant_id: string;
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
  pdf_gerencial_url: string | null;
  pdf_gerencial_gerado_em: string | null;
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
  /** Peças/insumos efetivamente lançados no item (osr_itens_insumos). */
  insumos?: {
    id: string;
    quantidade: number;
    unidade_medida: UnidadeMedida;
    produto: OsrProdutoRef | null;
  }[];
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

/** Segmento do cronômetro (osr_apontamentos_tempo). */
export interface OsrApontamento {
  id: string;
  ordem_id: string;
  item_id: string;
  tecnico_id: string;
  iniciado_em: string;
  pausado_em: string | null;
  duracao_segundos: number | null;
  observacao_tempo: string | null;
  criado_por: string | null;
  tecnico?: { nome: string; sigla_tecnico: string | null } | null;
}

/** Ficha técnica: carcaça de origem -> produto final + insumos previstos. */
export interface OsrFichaTecnica {
  id: string;
  produto_origem_id: string;
  produto_final_id: string;
  tempo_padrao_min: number | null;
  ativo: boolean;
  observacoes: string | null;
  atualizado_em: string;
}

export interface OsrFichaInsumo {
  id: string;
  ficha_id: string;
  produto_id: string;
  quantidade_prevista: number;
  unidade_medida: UnidadeMedida;
  produto?: OsrProdutoRef | null;
}

export interface OsrFichaDetalhe extends OsrFichaTecnica {
  origem: OsrProdutoRef | null;
  final: OsrProdutoRef | null;
  insumos: OsrFichaInsumo[];
}

/** Linha da grade de fichas (view vw_osr_fichas_busca). */
export interface OsrFichaBusca extends OsrFichaTecnica {
  origem_nome: string;
  origem_sku: string | null;
  origem_estoque: number;
  final_nome: string;
  final_sku: string | null;
  final_estoque: number;
  total_insumos: number;
}

/** Lote de insumo na bancada (view vw_osr_bancada_lotes). */
export interface OsrBancadaLote {
  id: string;
  produto_id: string;
  requisicao_id: string | null;
  quantidade_inicial: number;
  saldo: number;
  unidade_medida: UnidadeMedida;
  custo_total: number;
  custo_unitario: number;
  status: StatusLote;
  recebido_em: string;
  recebido_por: string | null;
  produto_nome: string;
  produto_sku: string | null;
  documento_ref: string | null;
  osr_ordem_id: string | null;
  colaborador_nome: string | null;
}

/** Consumo de insumo lançado no item (osr_itens_insumos). */
export interface OsrItemInsumo {
  id: string;
  ordem_id: string;
  item_id: string;
  lote_id: string;
  produto_id: string;
  quantidade: number;
  unidade_medida: UnidadeMedida;
  custo_unitario: number;
  custo_total: number;
  modo_lancamento: ModoLancamentoInsumo;
  saldo_lote_antes: number | null;
  saldo_lote_depois: number | null;
  criado_em: string;
  criado_por: string | null;
  produto?: OsrProdutoRef | null;
}

/**
 * Custos por item (view vw_osr_custos_itens).
 * custo_real = insumos + mão de obra; custo_oportunidade sempre separado.
 * custo_parcial: item ainda não finalizado (estimativa pelo cronômetro).
 */
export interface OsrCustosItem {
  item_id: string;
  ordem_id: string;
  status: OsrItemStatus;
  qtd_apontamentos: number;
  cronometro_rodando: boolean;
  segundos_apontados: number;
  tempo_real_min: number;
  custo_insumos: number;
  custo_mao_obra: number;
  custo_real: number;
  custo_oportunidade: number;
  custo_carcaca: number | null;
  custo_parcial: boolean;
  estoque_movimentado_em: string | null;
}

/** Custos consolidados da OSR (view vw_osr_custos_ordens). */
export interface OsrCustosOrdem {
  ordem_id: string;
  total_itens: number;
  tempo_real_min: number;
  custo_insumos: number;
  custo_mao_obra: number;
  custo_real: number;
  custo_oportunidade: number;
  custo_carcacas: number;
  custo_parcial: boolean;
  cronometro_rodando: boolean;
}

/** Resultado da transformação de estoque (carcaça -> produto final). */
export interface OsrEstoqueTransformacao {
  movimentado: boolean;
  motivo: string | null;
  produto_origem?: string | null;
  produto_final?: string | null;
  custo_carcaca?: number | null;
  custo_entrada?: number | null;
}

/** Retorno de fn_osr_finalizar_item (Fase 3). */
export interface OsrResultadoFinalizacao {
  resultado: "SUCESSO" | "FALHA";
  tempo_min: number;
  tempo_pelo_cronometro: boolean;
  custo_mao_obra: number;
  custo_oportunidade: number;
  custo_insumos: number;
  custo_real: number;
  estoque: OsrEstoqueTransformacao;
}

/** Payload do PDF montado no servidor (fn_osr_payload_pdf). */
export interface OsrPayloadPdf {
  evento: "osr_gerar_pdf";
  via: ViaPdfOsr;
  versao: number;
  destino: { bucket: string; storage_path: string };
  [chave: string]: unknown;
}

/** Anexo/foto da OSR (osr_anexos + bucket privado osr-anexos). */
export interface OsrAnexo {
  id: string;
  ordem_id: string;
  /** null = anexo da OSR inteira. */
  item_id: string | null;
  storage_path: string;
  nome_arquivo: string;
  mime_type: string | null;
  tamanho_bytes: number | null;
  legenda: string | null;
  criado_em: string;
  criado_por: string | null;
  /** URL assinada temporária (preenchida na listagem). */
  url?: string | null;
}
