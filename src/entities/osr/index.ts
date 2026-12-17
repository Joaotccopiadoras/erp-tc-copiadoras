export type {
  OsrStatus,
  OsrItemStatus,
  OsrAtivoStatus,
  OrigemCarcaca,
  OsrPrioridade,
  OsrDefeito,
  OsrAtivo,
  OsrItem,
  OsrOrdem,
  OsrOrdemResumo,
  OsrOrdemDetalhe,
  OsrReincidencia,
  OsrHistoricoItem,
  OsrTecnicoRef,
  OsrClienteRef,
  TipoItem,
  PrimeiroRecondicionamento,
  PropriedadeCarcaca,
  OsrOrdemBusca,
} from "./model/types";
export {
  OSR_STATUS_PAINEL,
  OSR_STATUS_ABERTOS,
  ordemAberta,
  PROPRIEDADES_CARCACA,
  PROPRIEDADE_CARCACA_LABEL,
  MIN_MOTIVO_CANCELAMENTO,
  OSR_PRIORIDADES,
  ORIGEM_CARCACA_LABEL,
  TIPOS_ITEM,
  OPCOES_PRIMEIRO_RECOND,
  OSR_ITEM_STATUS_LABEL,
  OSR_ATIVO_STATUS_LABEL,
  LIMITE_REINCIDENCIA_90D,
  formatarNumeroOsr,
  itemFinalizado,
} from "./model/status";
export { REGEX_NUMERO_SERIE, numeroSerieValido, segmentarNumeroSerie } from "./model/numeroSerie";

export {
  buscarOrdensPorStatus,
  buscarOrdemDetalhe,
  atualizarOrdem,
  contarOrdensPorStatus,
  buscarOrdensFinalizadas,
} from "./api/ordensApi";
export type { FiltrosOrdensFinalizadas } from "./api/ordensApi";
export { atualizarItem, listarHistoricoAtivo } from "./api/itensApi";
export { buscarAtivos, buscarAtivo, atualizarAtivo, buscarReincidencia, descricaoAtivo } from "./api/ativosApi";
export { buscarDefeitosPaginado, criarDefeito } from "./api/defeitosApi";

export {
  OsrStatusBadge,
  OsrItemStatusBadge,
  OsrAtivoStatusBadge,
  OsrPrioridadeBadge,
  TipoItemBadge,
  SemCondicoesBadge,
  PropriedadeCarcacaBadge,
} from "./ui/OsrStatusBadge";
export { NumeroSerieTag } from "./ui/NumeroSerieTag";
export { ReincidenciaBadge } from "./ui/ReincidenciaBadge";
export { OsrCard } from "./ui/OsrCard";
export { DefeitoSearchModal } from "./ui/DefeitoSearchModal";
export { AtivoSearchModal } from "./ui/AtivoSearchModal";
