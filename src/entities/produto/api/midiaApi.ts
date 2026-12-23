import { db } from "@/shared/lib/supabase/db";
import type { ImagemWebp } from "@/shared/lib/imagem";

/** Bucket privado das mídias do catálogo (pasta raiz = tenant_id). */
export const BUCKET_CATALOGO = "log-catalogo";

/** Validade das URLs assinadas (segundos). */
const VALIDADE_URL = 60 * 60;

/** URLs assinadas de vários caminhos numa chamada (uma por página de 15). */
export async function urlsAssinadasCatalogo(caminhos: (string | null | undefined)[]): Promise<Map<string, string>> {
  const unicos = Array.from(new Set(caminhos.filter((c): c is string => !!c)));
  if (unicos.length === 0) return new Map();
  const { data, error } = await db.storage.from(BUCKET_CATALOGO).createSignedUrls(unicos, VALIDADE_URL);
  if (error) return new Map(); // sem miniatura não impede a lista
  return new Map(
    (data ?? []).filter((u) => u.path && u.signedUrl).map((u) => [u.path as string, u.signedUrl as string]),
  );
}

/** URL assinada de um caminho (ex.: imagem principal na ficha). */
export async function urlAssinadaCatalogo(caminho: string | null | undefined): Promise<string | null> {
  if (!caminho) return null;
  return (await urlsAssinadasCatalogo([caminho])).get(caminho) ?? null;
}

async function enviar(caminho: string, arquivo: File): Promise<void> {
  const { error } = await db.storage
    .from(BUCKET_CATALOGO)
    .upload(caminho, arquivo, { contentType: "image/webp", upsert: false, cacheControl: "3600" });
  if (error) throw error;
}

/**
 * Apaga do bucket os arquivos da lixeira (log_arquivos_remover) e dá baixa no
 * banco, que só confirma o que já não existe. Sem caminhos: até 100 pendentes
 * do tenant. Falhas ficam na lixeira para a próxima tentativa.
 */
export async function limparLixeiraCatalogo(caminhos?: string[]): Promise<number> {
  let alvo = caminhos ?? [];
  if (!caminhos) {
    const { data, error } = await db
      .from("log_arquivos_remover")
      .select("storage_path")
      .is("removido_em", null)
      .order("criado_em")
      .limit(100);
    if (error) return 0;
    alvo = (data ?? []).map((r: { storage_path: string }) => r.storage_path);
  }
  if (alvo.length === 0) return 0;
  await db.storage.from(BUCKET_CATALOGO).remove(alvo);
  const { data } = await db.rpc("fn_log_arquivos_confirmar_remocao", { p_paths: alvo });
  return Number(data ?? 0);
}

export interface ProdutoMidiaRef {
  id: string;
  tenant_id: string;
  imagem_path: string | null;
  imagem_thumb_path: string | null;
}

/**
 * Envia a imagem WebP (principal + miniatura) do produto e grava os caminhos.
 * Se o banco recusar, apaga o que subiu; os arquivos antigos vão para a
 * lixeira por gatilho e são apagados em seguida.
 */
export async function salvarImagemProduto(
  produto: ProdutoMidiaRef,
  imagem: ImagemWebp,
): Promise<{ imagem_path: string; imagem_thumb_path: string }> {
  const base = `${produto.tenant_id}/produtos/${produto.id}/${crypto.randomUUID()}`;
  const caminhos = { imagem_path: `${base}.webp`, imagem_thumb_path: `${base}_thumb.webp` };

  await enviar(caminhos.imagem_path, imagem.principal);
  try {
    await enviar(caminhos.imagem_thumb_path, imagem.miniatura);
    const { error } = await db.from("log_produtos").update(caminhos).eq("id", produto.id);
    if (error) throw error;
  } catch (e) {
    await db.storage.from(BUCKET_CATALOGO).remove([caminhos.imagem_path, caminhos.imagem_thumb_path]);
    throw e;
  }

  const antigos = [produto.imagem_path, produto.imagem_thumb_path].filter((c): c is string => !!c);
  if (antigos.length > 0) await limparLixeiraCatalogo(antigos).catch(() => 0);
  return caminhos;
}

/** Remove a imagem do produto (caminhos nulos; arquivos pela lixeira). */
export async function removerImagemProduto(produto: ProdutoMidiaRef): Promise<void> {
  const { error } = await db.from("log_produtos").update({ imagem_path: null, imagem_thumb_path: null }).eq("id", produto.id);
  if (error) throw error;
  const antigos = [produto.imagem_path, produto.imagem_thumb_path].filter((c): c is string => !!c);
  if (antigos.length > 0) await limparLixeiraCatalogo(antigos).catch(() => 0);
}

/**
 * Envia a foto WebP de uma nota de identificação técnica e devolve o
 * caminho a gravar em log_produtos_identificacao.foto_path.
 */
export async function enviarFotoIdentificacao(
  produto: Pick<ProdutoMidiaRef, "id" | "tenant_id">,
  imagem: ImagemWebp,
): Promise<string> {
  const caminho = `${produto.tenant_id}/identificacao/${produto.id}/${crypto.randomUUID()}.webp`;
  await enviar(caminho, imagem.principal);
  return caminho;
}

/** Apaga arquivos que subiram mas não chegaram a ser gravados no banco. */
export async function descartarUploadsCatalogo(caminhos: string[]): Promise<void> {
  if (caminhos.length > 0) await db.storage.from(BUCKET_CATALOGO).remove(caminhos);
}
