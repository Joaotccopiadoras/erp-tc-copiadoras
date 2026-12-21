import { invocarFuncao } from "@/shared/lib/supabase/funcoes";
import type { ViaPdfOsr } from "@/entities/osr";

/** Evento do gatilho em Configurações > Gatilhos e Webhooks. */
export const EVENTO_WEBHOOK_PDF_OSR = "osr_gerar_pdf";
/** Código devolvido pela Edge Function quando não há gatilho ativo. */
export const CODIGO_WEBHOOK_NAO_CONFIGURADO = "WEBHOOK_NAO_CONFIGURADO";

export interface PdfOsrGerado {
  via: ViaPdfOsr;
  versao: number;
  arquivo: string;
  /** URL assinada temporária do PDF. */
  url: string;
  /** Versões antigas apagadas do bucket pela retenção. */
  removidos: number;
}

/**
 * Gera o PDF pela Edge Function osr-n8n: o servidor monta o payload, chama o
 * n8n com assinatura HMAC, registra a versão e aplica a retenção.
 */
export function gerarPdfOsr(ordemId: string, via: ViaPdfOsr): Promise<PdfOsrGerado> {
  return invocarFuncao<PdfOsrGerado>("osr-n8n", { acao: "gerar_pdf", ordem_id: ordemId, via });
}
