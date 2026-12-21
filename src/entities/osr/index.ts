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
  OsrProdutoRef,
  UnidadeMedida,
  StatusLote,
  ModoLancamentoInsumo,
  ViaPdfOsr,
  OsrApontamento,
  OsrFichaTecnica,
  OsrFichaInsumo,
  OsrFichaDetalhe,
  OsrFichaBusca,
  OsrBancadaLote,
  OsrItemInsumo,
  OsrCustosItem,
  OsrCustosOrdem,
  OsrEstoqueTransformacao,
  OsrResultadoFinalizacao,
  OsrPayloadPdf,
  OsrAnexo,
  OsrPdfVersao,
  OrigemOsr,
  DestinoProdutoFinal,
  CategoriaAnexo,
  ClassificacaoPassagem,
  OsrOstRef,
  OsrOrcamentoRef,
  OsrEquipamentoRef,
  OsrPassagemAtivo,
  OsrVinculoOst,
  StatusEnvioNotificacao,
  OsrNotificacao,
  OsrPreparoNotificacao,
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
  UNIDADES_MEDIDA,
  UNIDADE_MEDIDA_LABEL,
  VIA_PDF_LABEL,
  PRIORIDADES_REQUISICAO,
  formatarQuantidade,
  CATEGORIA_ANEXO_LABEL,
  CATEGORIAS_ANEXO,
  formatarNumeroPedido,
  MIN_MOTIVO_CONDENACAO,
  STATUS_ENVIO_LABEL,
  STATUS_ENVIO_CLASSE,
  MIN_MOTIVO_REENVIO,
} from "./model/status";
export type { PrioridadeRequisicao } from "./model/status";
export {
  REGEX_NUMERO_SERIE,
  numeroSerieValido,
  segmentarNumeroSerie,
  caminhoFichaAtivo,
  urlFichaAtivo,
} from "./model/numeroSerie";

export {
  buscarOrdensPorStatus,
  buscarOrdemDetalhe,
  atualizarOrdem,
  contarOrdensPorStatus,
  buscarOrdensFinalizadas,
} from "./api/ordensApi";
export type { FiltrosOrdensFinalizadas } from "./api/ordensApi";
export { atualizarItem, buscarHistoricoAtivo } from "./api/itensApi";
export { buscarAtivos, buscarAtivo, buscarAtivoPorNumeroSerie, atualizarAtivo, buscarReincidencia, descricaoAtivo } from "./api/ativosApi";
export { buscarDefeitosPaginado, criarDefeito } from "./api/defeitosApi";
export { buscarFichas, buscarFichaDetalhe, listarFichasAtivasPorOrigem } from "./api/fichasApi";
export { buscarLotesBancada } from "./api/bancadaApi";
export { listarInsumosDaOrdem } from "./api/insumosApi";
export { listarCustosItens, buscarCustosOrdem } from "./api/custosApi";
export { listarApontamentosDaOrdem, segundosApontados, formatarDuracao } from "./api/apontamentosApi";
export { useSegundosApontados } from "./model/useSegundosApontados";
export { BUCKET_OSR_ANEXOS, podeVerCustosOsr, linkArquivoOsr, buscarVersoesPdf } from "./api/pdfApi";
export { usePodeVerCustosOsr } from "./model/usePodeVerCustosOsr";
export {
  buscarAnexosOrdem,
  enviarAnexo,
  excluirAnexo,
  classificarAnexo,
  limparArquivosOsr,
  TAMANHO_MAXIMO_ANEXO,
  TIPOS_ANEXO,
} from "./api/anexosApi";
export type { EnviarAnexoInput } from "./api/anexosApi";
export { buscarOrdensDaOst } from "./api/passagensApi";
export { prepararNotificacaoOsr, ultimaNotificacaoOsr, buscarNotificacoesOsr } from "./api/notificacoesApi";

export {
  OsrStatusBadge,
  OsrItemStatusBadge,
  OsrAtivoStatusBadge,
  TipoItemBadge,
  SemCondicoesBadge,
  PropriedadeCarcacaBadge,
} from "./ui/OsrStatusBadge";
export { NumeroSerieTag } from "./ui/NumeroSerieTag";
export { ReincidenciaBadge } from "./ui/ReincidenciaBadge";
export { OsrCard } from "./ui/OsrCard";
export { DefeitoSearchModal } from "./ui/DefeitoSearchModal";
export { AtivoSearchModal } from "./ui/AtivoSearchModal";
export { LoteSearchModal } from "./ui/LoteSearchModal";
export {
  buscarResumoIndicadores,
  buscarMakeOrBuy,
  buscarDefeitosIndicador,
  buscarReincidenciasIndicador,
  buscarTecnicosIndicador,
} from "./api/indicadoresApi";
export type {
  PeriodoIndicadores,
  OsrIndResumo,
  OsrIndMakeOrBuy,
  OsrIndDefeito,
  OsrIndReincidencia,
  OsrIndTecnico,
} from "./api/indicadoresApi";
