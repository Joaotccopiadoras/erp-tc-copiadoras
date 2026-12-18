/**
 * Reduz uma foto no navegador (lado maior <= maxLado, JPEG) antes do upload.
 * Imagens já pequenas e arquivos que não são imagem voltam inalterados.
 */
export async function comprimirImagem(arquivo: File, maxLado = 1920, qualidade = 0.82): Promise<File> {
  if (!arquivo.type.startsWith("image/")) return arquivo;

  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(arquivo);
  } catch {
    throw new Error("Formato de imagem não suportado pelo navegador. Use JPEG, PNG ou WebP.");
  }

  const escala = Math.min(1, maxLado / Math.max(bitmap.width, bitmap.height));
  const formatoAceito = ["image/jpeg", "image/png", "image/webp"].includes(arquivo.type);
  if (escala === 1 && formatoAceito && arquivo.size <= 1_500_000) {
    bitmap.close();
    return arquivo;
  }

  const canvas = document.createElement("canvas");
  canvas.width = Math.round(bitmap.width * escala);
  canvas.height = Math.round(bitmap.height * escala);
  const ctx = canvas.getContext("2d");
  if (!ctx) {
    bitmap.close();
    return arquivo;
  }
  ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close();

  const blob = await new Promise<Blob | null>((ok) => canvas.toBlob(ok, "image/jpeg", qualidade));
  if (!blob) return arquivo;
  const nome = arquivo.name.replace(/\.[^.]+$/, "") || "foto";
  return new File([blob], `${nome}.jpg`, { type: "image/jpeg", lastModified: Date.now() });
}
