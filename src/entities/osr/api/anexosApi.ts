import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import { invocarFuncao } from "@/shared/lib/supabase/funcoes";
import { comprimirImagem } from "@/shared/lib/imagem";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { CategoriaAnexo, OsrAnexo } from "../model/types";
import { BUCKET_OSR_ANEXOS } from "./pdfApi";

/** Validade das URLs assinadas das miniaturas (segundos). */
const VALIDADE_URL = 60 * 60;

/** Limite do bucket osr-anexos (10 MB) e tipos aceitos. */
export const TAMANHO_MAXIMO_ANEXO = 10 * 1024 * 1024;
export const TIPOS_ANEXO = ["image/jpeg", "image/png", "image/webp", "application/pdf"];

const EXTENSAO: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "application/pdf": "pdf",
};

/**
 * Anexos da OSR, 15 por página no servidor, com URL assinada de cada arquivo.
 * itemId: "todos" (padrão), null (só os da OSR inteira) ou o id de um item.
 * categoria: filtra pela categoria (ex.: LAUDO_DESCARTE).
 */
export function buscarAnexosOrdem(
  ordemId: string,
  itemId: string | null | "todos" = "todos",
  categoria?: CategoriaAnexo,
): BuscaPaginada<OsrAnexo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_anexos")
      .select("*", { count: "exact" })
      .eq("ordem_id", ordemId)
      .order("criado_em", { ascending: false })
      .range(from, to);
    if (itemId === null) q = q.is("item_id", null);
    else if (itemId !== "todos") q = q.eq("item_id", itemId);
    if (categoria) q = q.eq("categoria", categoria);

    const t = sanitizarTermoBusca(termo);
    if (t) q = q.or(`nome_arquivo.ilike.%${t}%,legenda.ilike.%${t}%`);

    const { data, count, error } = await q;
    if (error) throw error;
    const rows = (data ?? []) as OsrAnexo[];

    if (rows.length > 0) {
      const { data: urls } = await db.storage
        .from(BUCKET_OSR_ANEXOS)
        .createSignedUrls(
          rows.map((r) => r.storage_path),
          VALIDADE_URL,
        );
      const porCaminho = new Map((urls ?? []).map((u) => [u.path, u.signedUrl]));
      for (const r of rows) r.url = porCaminho.get(r.storage_path) ?? null;
    }
    return { rows, total: count ?? 0 };
  };
}

export interface EnviarAnexoInput {
  ordemId: string;
  tenantId: string;
  /** null = anexo da OSR inteira. */
  itemId: string | null;
  arquivo: File;
  legenda?: string;
  /** Padrão: INTERNO. LAUDO_DESCARTE exige itemId. */
  categoria?: CategoriaAnexo;
  /** Só para categoria diferente de INTERNO. */
  exibirParaCliente?: boolean;
}

/** Envia ao bucket em {tenant_id}/{ordem_id}/{uuid}.{ext} e registra em osr_anexos. */
export async function enviarAnexo({
  ordemId,
  tenantId,
  itemId,
  arquivo,
  legenda,
  categoria = "INTERNO",
  exibirParaCliente = false,
}: EnviarAnexoInput): Promise<OsrAnexo> {
  if (categoria === "LAUDO_DESCARTE" && !itemId) throw new Error("O laudo de descarte precisa estar vinculado a um item.");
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
      categoria,
      exibir_para_cliente: categoria !== "INTERNO" && exibirParaCliente,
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

/**
 * Esvazia a lixeira de arquivos da empresa (osr_arquivos_remover) e varre os
 * órfãos da pasta da OSR, pela Edge Function osr-n8n.
 */
export function limparArquivosOsr(ordemId?: string): Promise<{ removidos: number; falhas: number; orfaos: number }> {
  return invocarFuncao("osr-n8n", { acao: "limpar_arquivos", ...(ordemId ? { ordem_id: ordemId } : {}) });
}

/**
 * Remove o registro (o banco recusa laudo de item condenado na triagem). O
 * trigger põe o arquivo na lixeira, que a Edge Function esvazia; se ela não
 * responder, o arquivo é apagado direto e a lixeira só confirma depois.
 */
export async function excluirAnexo(anexo: Pick<OsrAnexo, "id" | "ordem_id" | "storage_path">): Promise<void> {
  const { error } = await db.from("osr_anexos").delete().eq("id", anexo.id);
  if (error) throw error;
  try {
    await limparArquivosOsr(anexo.ordem_id);
  } catch {
    await db.storage.from(BUCKET_OSR_ANEXOS).remove([anexo.storage_path]);
  }
}

/** Categoria e visibilidade no comprovante (anexo INTERNO nunca aparece para o cliente). */
export async function classificarAnexo(
  id: string,
  categoria: CategoriaAnexo,
  exibirParaCliente: boolean,
): Promise<void> {
  const { error } = await db
    .from("osr_anexos")
    .update({ categoria, exibir_para_cliente: categoria !== "INTERNO" && exibirParaCliente })
    .eq("id", id);
  if (error) throw error;
}
