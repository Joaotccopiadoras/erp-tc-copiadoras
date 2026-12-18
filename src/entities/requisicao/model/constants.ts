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
