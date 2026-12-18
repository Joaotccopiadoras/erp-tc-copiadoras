/**
 * Nº de série de recondicionamento — 16 caracteres contínuos:
 * [EMPRESA 2][ORIGEM OR|CO][SIGLA 2][CLIENTE 4][MMAA 4][SEQ 2]
 * Ex.: TCOREM0000122601
 * Mesma regra da constraint osr_ativos_numero_serie_formato_chk.
 */
export const REGEX_NUMERO_SERIE = /^[A-Z]{2}(OR|CO)[A-Z]{2}[0-9]{4}(0[1-9]|1[0-2])[0-9]{2}(0[1-9]|[1-9][0-9])$/;

export interface NumeroSerieSegmentos {
  empresa: string;
  origem: string;
  sigla: string;
  cliente: string;
  mmaa: string;
  sequencia: string;
}

export function numeroSerieValido(valor: string | null | undefined): boolean {
  return !!valor && REGEX_NUMERO_SERIE.test(valor.trim());
}

export function segmentarNumeroSerie(valor: string | null | undefined): NumeroSerieSegmentos | null {
  const v = valor?.trim() ?? "";
  if (!numeroSerieValido(v)) return null;
  return {
    empresa: v.slice(0, 2),
    origem: v.slice(2, 4),
    sigla: v.slice(4, 6),
    cliente: v.slice(6, 10),
    mmaa: v.slice(10, 14),
    sequencia: v.slice(14, 16),
  };
}

/** Caminho da ficha do ativo (rota aberta pelo QR Code da etiqueta). */
export function caminhoFichaAtivo(numeroSerie: string): string {
  return `/recondicionamento/ativo/${encodeURIComponent(numeroSerie.trim())}`;
}

/** URL completa da ficha do ativo, gravada no QR Code da etiqueta. */
export function urlFichaAtivo(numeroSerie: string): string {
  return `${window.location.origin}${caminhoFichaAtivo(numeroSerie)}`;
}
