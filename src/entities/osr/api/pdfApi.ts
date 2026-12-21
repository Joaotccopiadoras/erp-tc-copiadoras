import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrPdfVersao } from "../model/types";

/** Bucket privado dos anexos e PDFs da OSR (pasta raiz = tenant_id). */
export const BUCKET_OSR_ANEXOS = "osr-anexos";

/** Administrador ou acesso financeiro (fn_osr_pode_ver_custos): vê custos e a Via Gerencial. */
export async function podeVerCustosOsr(): Promise<boolean> {
  const { data, error } = await db.rpc("fn_osr_pode_ver_custos");
  if (error) throw error;
  return data === true;
}

/**
 * Link de abertura de um arquivo da OSR: URL absoluta é devolvida como está;
 * storage_path do bucket privado vira URL assinada temporária.
 */
export async function linkArquivoOsr(arquivo: string, validadeSegundos = 600): Promise<string> {
  if (/^https?:\/\//i.test(arquivo)) return arquivo;
  const { data, error } = await db.storage.from(BUCKET_OSR_ANEXOS).createSignedUrl(arquivo, validadeSegundos);
  if (error) throw error;
  return data.signedUrl;
}

/** Histórico de PDFs da OSR, 15 por página no servidor (a Via Gerencial só aparece com permissão, pela RLS). */
export function buscarVersoesPdf(ordemId: string): BuscaPaginada<OsrPdfVersao> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_pdf_versoes")
      .select("*", { count: "exact" })
      .eq("ordem_id", ordemId)
      .order("versao", { ascending: false })
      .range(from, to);
    const t = termo.trim().toUpperCase();
    if (t === "OPERACIONAL" || t === "GERENCIAL" || t === "COMPROVANTE_ENTREGA") q = q.eq("via", t);
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrPdfVersao[], total: count ?? 0 };
  };
}
