import { db } from "@/shared/lib/supabase/db";
import { postarWebhookN8n, resolverWebhookN8n } from "@/shared/lib/n8n";
import type { OsrPayloadPdf, ViaPdfOsr } from "@/entities/osr";

/** Evento do gatilho em Configurações > Gatilhos (alternativa à variável de ambiente). */
export const EVENTO_WEBHOOK_PDF_OSR = "osr_gerar_pdf";
export const VARIAVEL_WEBHOOK_PDF_OSR = "VITE_N8N_OSR_PDF_WEBHOOK_URL";

const URL_AMBIENTE = (import.meta.env.VITE_N8N_OSR_PDF_WEBHOOK_URL as string | undefined) ?? null;

export function obterWebhookPdfOsr(): Promise<string | null> {
  return resolverWebhookN8n(EVENTO_WEBHOOK_PDF_OSR, URL_AMBIENTE);
}

/** Resposta esperada do n8n: caminho no bucket (destino.storage_path) ou URL pública. */
interface RespostaPdfN8n {
  storage_path?: string | null;
  file_url?: string | null;
}

export interface PdfOsrGerado {
  via: ViaPdfOsr;
  versao: number;
  arquivo: string;
}

/**
 * 1) fn_osr_payload_pdf monta o payload no servidor (Operacional sem custos);
 * 2) o n8n gera o PDF no Gotenberg e salva em destino.storage_path;
 * 3) fn_osr_registrar_pdf grava o arquivo, a data e incrementa pdf_versao.
 */
export async function gerarPdfOsr(ordemId: string, via: ViaPdfOsr, webhookUrl: string): Promise<PdfOsrGerado> {
  const { data: payload, error } = await db.rpc("fn_osr_payload_pdf", { p_ordem_id: ordemId, p_via: via });
  if (error) throw error;

  const resposta = await postarWebhookN8n<RespostaPdfN8n | null>(webhookUrl, payload as OsrPayloadPdf);
  const arquivo = (resposta?.storage_path ?? resposta?.file_url ?? "").trim();
  if (!arquivo) throw new Error("O n8n não devolveu storage_path nem file_url do PDF gerado.");

  const { data, error: erroRegistro } = await db.rpc("fn_osr_registrar_pdf", {
    p_ordem_id: ordemId,
    p_via: via,
    p_arquivo: arquivo,
  });
  if (erroRegistro) throw erroRegistro;
  return data as PdfOsrGerado;
}
