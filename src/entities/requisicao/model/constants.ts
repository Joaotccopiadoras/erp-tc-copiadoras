/**
 * Motivo usado pelos setores para pedir o recondicionamento de um suprimento/peça.
 * Requisições com este motivo aparecem em Assistência Técnica > Recondicionamento > Demandas.
 */
export const MOTIVO_RECOND_SUPRIMENTO = "Recondicionamento de Suprimento/Peça";

/** Insumos retirados para a bancada fracionada do recondicionamento (OSR Fase 3). */
export const MOTIVO_INSUMO_RECOND = "Insumo p/ Recondicionamento";

/**
 * Status gravado na requisição quando uma OSR é aberta a partir dela.
 * Deve ser idêntico ao texto usado em public.fn_osr_abrir_ordem (migration 20261216_osr_fase1).
 */
export const STATUS_REQ_ENCAMINHADO_OSR = "Encaminhado p/ Recondicionamento";

export const STATUS_REQ_PENDENTE = "Pendente";

/** Status gravado pelo estoquista ao entregar o material (tela legada de Requisições). */
export const STATUS_REQ_ATENDIDO = "Atendido";

/** Estoquista enviou para compras (falta no estoque). */
export const STATUS_REQ_COMPRAS = "Enviado p/ Compras";

/** Estoquista negou o pedido (motivo em observacoes_atendimento). */
export const STATUS_REQ_NEGADO = "Negado";

/** Status de log_requisicoes, na ordem das abas da tela de Requisições. */
export const STATUS_REQUISICAO = [
  STATUS_REQ_PENDENTE,
  STATUS_REQ_COMPRAS,
  STATUS_REQ_ATENDIDO,
  STATUS_REQ_ENCAMINHADO_OSR,
  STATUS_REQ_NEGADO,
] as const;

export const STATUS_REQ_CLASSE: Record<string, string> = {
  [STATUS_REQ_PENDENTE]: "bg-slate-800 text-white",
  [STATUS_REQ_COMPRAS]: "bg-indigo-100 text-indigo-700",
  [STATUS_REQ_ATENDIDO]: "bg-emerald-100 text-emerald-700",
  [STATUS_REQ_ENCAMINHADO_OSR]: "bg-teal-100 text-teal-700",
  [STATUS_REQ_NEGADO]: "bg-red-100 text-red-700",
};

/** Prioridades da requisição interna (formulário "Nova Solicitação"). */
export const PRIORIDADES_REQ_INTERNA = [
  { valor: "Baixa", descricao: "Baixa (pode aguardar)" },
  { valor: "Normal", descricao: "Normal (rotina)" },
  { valor: "Urgente", descricao: "Urgente (impacta o serviço)" },
  { valor: "Emergência", descricao: "Emergência (máquina/empresa parada)" },
] as const;

export const PRIORIDADE_REQ_CLASSE: Record<string, string> = {
  Emergência: "text-red-600 bg-red-100",
  Urgente: "text-amber-600 bg-amber-100",
};

/** Motivo genérico, disponível para todos os setores. */
export const MOTIVO_OUTROS = "Outros";

/** Aplicações (centro de custo) por setor solicitante. */
export const MOTIVOS_POR_SETOR: Record<string, readonly string[]> = {
  "Técnico / Assistência": [
    "OS Avulsa",
    "OS de Contrato (Locação)",
    "Suprimento p/ Locação",
    "Uso e Consumo (Bancada)",
    "Ferramentas",
    MOTIVO_INSUMO_RECOND,
    MOTIVO_RECOND_SUPRIMENTO,
  ],
  "Gráfica / Produção": ["Insumo p/ Produção Gráfica", "Uso e Consumo Gráfica", "Ferramentas / Manutenção"],
  "Administrativo / Frota": [
    "Material de Escritório",
    "Uso e Consumo Geral",
    "Manutenção Estrutural (Lâmpadas, etc)",
    "Peças/Manutenção Veículos",
  ],
  "Comercial / Vendas": ["Material para Demonstração", "Brindes / Cortesia", "Material de Escritório", MOTIVO_RECOND_SUPRIMENTO],
  "Licitações / Contratos": ["Equipamento p/ Contrato de Locação", "Itens para Edital/Licitação", MOTIVO_RECOND_SUPRIMENTO],
};

/** Mínimo de caracteres do motivo de negação (igual a fn_req_alterar_status). */
export const MIN_MOTIVO_NEGACAO = 5;
