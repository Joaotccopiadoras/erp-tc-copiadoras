import type {
  CategoriaAnexo,
  OrigemCarcaca,
  OsrAtivoStatus,
  OsrItemStatus,
  OsrPrioridade,
  OsrStatus,
  PrimeiroRecondicionamento,
  PropriedadeCarcaca,
  StatusEnvioNotificacao,
  TipoItem,
  UnidadeMedida,
  ViaPdfOsr,
} from "./types";

export const OSR_STATUS_PAINEL: OsrStatus[] = ["Pendente", "Em Andamento", "Concluída"];

/** Status em que a OSR ainda pode ser editada ou cancelada. */
export const OSR_STATUS_ABERTOS: OsrStatus[] = ["Pendente", "Em Andamento"];

export function ordemAberta(status: OsrStatus): boolean {
  return OSR_STATUS_ABERTOS.includes(status);
}

export const PROPRIEDADES_CARCACA: PropriedadeCarcaca[] = ["EMPRESA", "CLIENTE"];

export const PROPRIEDADE_CARCACA_LABEL: Record<PropriedadeCarcaca, string> = {
  EMPRESA: "Da empresa",
  CLIENTE: "Do cliente",
};

/** Unidades de consumo da bancada/ficha (igual ao CHECK do banco). */
export const UNIDADES_MEDIDA: UnidadeMedida[] = ["un", "g", "kg", "ml", "l"];

export const UNIDADE_MEDIDA_LABEL: Record<UnidadeMedida, string> = {
  un: "unidade(s)",
  g: "grama(s)",
  kg: "quilo(s)",
  ml: "mililitro(s)",
  l: "litro(s)",
};

export const VIA_PDF_LABEL: Record<ViaPdfOsr, string> = {
  OPERACIONAL: "Via Operacional",
  GERENCIAL: "Via Gerencial",
  COMPROVANTE_ENTREGA: "Comprovante de entrega",
};

export const CATEGORIAS_ANEXO: CategoriaAnexo[] = ["INTERNO", "ANTES_DEPOIS", "LAUDO_DESCARTE"];

/** Nº do documento no Comercial (mesmo formato da tela Comercial). */
export function formatarNumeroPedido(numero: number | null | undefined): string {
  return `PED-${String(numero ?? 0).padStart(4, "0")}`;
}

export const CATEGORIA_ANEXO_LABEL: Record<CategoriaAnexo, string> = {
  LAUDO_DESCARTE: "Laudo de descarte",
  ANTES_DEPOIS: "Antes/depois",
  INTERNO: "Interno",
};

/** Mínimo de caracteres do motivo de condenação na triagem (igual à RPC). */
export const MIN_MOTIVO_CONDENACAO = 5;

/** Prioridades aceitas em log_requisicoes (tela legada de Requisições). */
export const PRIORIDADES_REQUISICAO = ["Normal", "Urgente", "Emergência"] as const;
export type PrioridadeRequisicao = (typeof PRIORIDADES_REQUISICAO)[number];

/** Quantidade com até 3 casas, sem zeros à direita (pt-BR). */
export function formatarQuantidade(valor: number | string | null | undefined, unidade?: string | null): string {
  const n = Number(valor ?? 0);
  const texto = (Number.isFinite(n) ? n : 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });
  return unidade ? `${texto} ${unidade}` : texto;
}

/** Mínimo de caracteres do motivo de cancelamento (igual ao CHECK do banco). */
export const MIN_MOTIVO_CANCELAMENTO = 5;

export const OSR_PRIORIDADES: OsrPrioridade[] = ["Baixa", "Normal", "Urgente", "Emergência"];

export const TIPOS_ITEM: TipoItem[] = ["Suprimento", "Peça"];

export const OPCOES_PRIMEIRO_RECOND: PrimeiroRecondicionamento[] = ["SIM", "NÃO", "INDEFINIDO"];

/** Rótulos de exibição: item/ativo descartado = descartado para reciclagem. */
export const OSR_ITEM_STATUS_LABEL: Record<OsrItemStatus, string> = {
  Pendente: "Pendente",
  "Em Andamento": "Em Andamento",
  Concluído: "Concluído",
  Descartado: "Descartado para reciclagem",
};

export const OSR_ATIVO_STATUS_LABEL: Record<OsrAtivoStatus, string> = {
  "Em Recondicionamento": "Em Recondicionamento",
  Disponível: "Disponível",
  Descartado: "Descartado para reciclagem",
};

export const ORIGEM_CARCACA_LABEL: Record<OrigemCarcaca, string> = {
  OR: "Original",
  CO: "Compatível",
};

export const OSR_STATUS_CLASSES: Record<OsrStatus, string> = {
  Pendente: "bg-slate-100 text-slate-700 border-slate-300",
  "Em Andamento": "bg-blue-100 text-blue-700 border-blue-300",
  Concluída: "bg-emerald-100 text-emerald-700 border-emerald-300",
  Cancelada: "bg-red-100 text-red-700 border-red-300",
};

export const OSR_ITEM_STATUS_CLASSES: Record<OsrItemStatus, string> = {
  Pendente: "bg-slate-100 text-slate-700 border-slate-300",
  "Em Andamento": "bg-blue-100 text-blue-700 border-blue-300",
  Concluído: "bg-emerald-100 text-emerald-700 border-emerald-300",
  Descartado: "bg-red-100 text-red-700 border-red-300",
};

export const OSR_ATIVO_STATUS_CLASSES: Record<OsrAtivoStatus, string> = {
  "Em Recondicionamento": "bg-blue-100 text-blue-700 border-blue-300",
  Disponível: "bg-emerald-100 text-emerald-700 border-emerald-300",
  Descartado: "bg-red-100 text-red-700 border-red-300",
};

/** OSR-000123 */
export function formatarNumeroOsr(numero: number | null | undefined): string {
  return `OSR-${String(numero ?? 0).padStart(6, "0")}`;
}

/** Item finalizado (não bloqueia a conclusão da ordem). */
export function itemFinalizado(status: OsrItemStatus): boolean {
  return status === "Concluído" || status === "Descartado";
}

/** Reincidência: 2 ou mais OSR do mesmo ativo nos últimos 90 dias. */
export const LIMITE_REINCIDENCIA_90D = 2;

/** Envios de e-mail ao cliente: rótulo e cor do selo. */
export const STATUS_ENVIO_LABEL: Record<StatusEnvioNotificacao, string> = {
  PENDENTE: "Enviando",
  ENVIADO: "Enviado",
  FALHA: "Falhou",
};
export const STATUS_ENVIO_CLASSE: Record<StatusEnvioNotificacao, string> = {
  PENDENTE: "bg-amber-50 text-amber-800 border-amber-200",
  ENVIADO: "bg-emerald-50 text-emerald-700 border-emerald-200",
  FALHA: "bg-red-50 text-red-700 border-red-200",
};
/** Reenvio depois de um e-mail já enviado: motivo obrigatório (mesmo mínimo do banco). */
export const MIN_MOTIVO_REENVIO = 5;
