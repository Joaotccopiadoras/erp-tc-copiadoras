export {
  MOTIVO_RECOND_SUPRIMENTO,
  MOTIVO_INSUMO_RECOND,
  STATUS_REQ_ENCAMINHADO_OSR,
  STATUS_REQ_PENDENTE,
  STATUS_REQ_ATENDIDO,
} from "./model/constants";
export type { RequisicaoDemanda, RequisicaoInsumoOsr } from "./model/types";
export { dataRequisicao } from "./model/types";
export {
  buscarDemandasRecondPaginado,
  listarRequisicoesInsumoDaOsr,
  buscarRequisicoesInsumoAReceber,
} from "./api/requisicaoApi";
