export {
  MOTIVO_RECOND_SUPRIMENTO,
  MOTIVO_INSUMO_RECOND,
  STATUS_REQ_ENCAMINHADO_OSR,
  STATUS_REQ_PENDENTE,
} from "./model/constants";
export type { RequisicaoDemanda } from "./model/types";
export { dataRequisicao } from "./model/types";
export { buscarDemandasRecondPaginado } from "./api/requisicaoApi";
