import { db } from "@/shared/lib/supabase/db";
import { comprimirImagem } from "@/shared/lib/imagem";
import { BUCKET_OSR_ANEXOS, type OsrAnexo } from "@/entities/osr";

/** Limite do bucket osr-anexos (10 MB) e tipos aceitos. */
export const TAMANHO_MAXIMO_ANEXO = 10 * 1024 * 1024;
export const TIPOS_ANEXO = ["image/jpeg", "image/png", "image/webp", "application/pdf"];

const EXTENSAO: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "application/pdf": "pdf",
};

export interface EnviarAnexoInput {
  ordemId: string;
  tenantId: string;
  /** null = anexo da OSR inteira. */
  itemId: string | null;
  arquivo: File;
  legenda?: string;
}

/** Envia ao bucket em {tenant_id}/{ordem_id}/{uuid}.{ext} e registra em osr_anexos. */
export async function enviarAnexo({ ordemId, tenantId, itemId, arquivo, legenda }: EnviarAnexoInput): Promise<OsrAnexo> {
  const final = await comprimirImagem(arquivo);
  if (!TIPOS_ANEXO.includes(final.type)) throw new Error("Tipo de arquivo não aceito. Envie JPEG, PNG, WebP ou PDF.");
  if (final.size > TAMANHO_MAXIMO_ANEXO) throw new Error("Arquivo acima de 10 MB.");

  const caminho = `${tenantId}/${ordemId}/${crypto.randomUUID()}.${EXTENSAO[final.type]}`;
  const { error: erroUpload } = await db.storage
    .from(BUCKET_OSR_ANEXOS)
    .upload(caminho, final, { contentType: final.type, upsert: false });
  if (erroUpload) throw erroUpload;

  const { data, error } = await db
    .from("osr_anexos")
    .insert({
      ordem_id: ordemId,
      item_id: itemId,
      storage_path: caminho,
      nome_arquivo: final.name,
      mime_type: final.type,
      tamanho_bytes: final.size,
      legenda: legenda?.trim() || null,
    })
    .select("*")
    .single();
  if (error) {
    // Não deixa arquivo órfão no bucket
    await db.storage.from(BUCKET_OSR_ANEXOS).remove([caminho]);
    throw error;
  }
  return data as OsrAnexo;
}

/** Remove o registro e o arquivo do bucket. */
export async function excluirAnexo(anexo: Pick<OsrAnexo, "id" | "storage_path">): Promise<void> {
  const { error } = await db.from("osr_anexos").delete().eq("id", anexo.id);
  if (error) throw error;
  const { error: erroArquivo } = await db.storage.from(BUCKET_OSR_ANEXOS).remove([anexo.storage_path]);
  if (erroArquivo) throw erroArquivo;
}
