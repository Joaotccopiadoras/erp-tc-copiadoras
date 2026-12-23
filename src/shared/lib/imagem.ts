/** Formatos que o navegador decodifica no <canvas> (HEIC/HEIF não). */
export const TIPOS_IMAGEM_ACEITOS = ["image/jpeg", "image/png", "image/webp", "image/gif", "image/bmp", "image/avif"];

/** Limite do arquivo original escolhido pelo usuário, antes da conversão. */
export const TAMANHO_MAXIMO_IMAGEM_ORIGINAL = 15 * 1024 * 1024;

async function abrirBitmap(arquivo: File): Promise<ImageBitmap> {
  try {
    return await createImageBitmap(arquivo);
  } catch {
    throw new Error("Formato de imagem não suportado pelo navegador. Use JPEG, PNG ou WebP.");
  }
}

/** Desenha o bitmap com o lado maior <= maxLado e exporta no formato pedido. */
async function exportarReduzido(
  bitmap: ImageBitmap,
  maxLado: number,
  tipo: "image/jpeg" | "image/webp",
  qualidade: number,
): Promise<Blob | null> {
  const escala = Math.min(1, maxLado / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(bitmap.width * escala));
  canvas.height = Math.max(1, Math.round(bitmap.height * escala));
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;
  ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  return new Promise<Blob | null>((ok) => canvas.toBlob(ok, tipo, qualidade));
}

function nomeBase(arquivo: File): string {
  return arquivo.name.replace(/\.[^.]+$/, "") || "foto";
}

/**
 * Reduz uma foto no navegador (lado maior <= maxLado, JPEG) antes do upload.
 * Imagens já pequenas e arquivos que não são imagem voltam inalterados.
 */
export async function comprimirImagem(arquivo: File, maxLado = 1920, qualidade = 0.82): Promise<File> {
  if (!arquivo.type.startsWith("image/")) return arquivo;

  const bitmap = await abrirBitmap(arquivo);
  const escala = Math.min(1, maxLado / Math.max(bitmap.width, bitmap.height));
  const formatoAceito = ["image/jpeg", "image/png", "image/webp"].includes(arquivo.type);
  if (escala === 1 && formatoAceito && arquivo.size <= 1_500_000) {
    bitmap.close();
    return arquivo;
  }

  const blob = await exportarReduzido(bitmap, maxLado, "image/jpeg", qualidade);
  bitmap.close();
  if (!blob) return arquivo;
  return new File([blob], `${nomeBase(arquivo)}.jpg`, { type: "image/jpeg", lastModified: Date.now() });
}

export interface OpcoesWebp {
  /** Lado maior da imagem principal (padrão 1200 px). */
  maxLadoPrincipal?: number;
  qualidadePrincipal?: number;
  /** Lado maior da miniatura (padrão 320 px). */
  maxLadoMiniatura?: number;
  qualidadeMiniatura?: number;
  /** Tamanho máximo do WebP principal (padrão 2 MB, limite do bucket do catálogo). */
  limiteBytes?: number;
}

export interface ImagemWebp {
  principal: File;
  miniatura: File;
  /** URL local (blob:) da principal para o preview; libere com URL.revokeObjectURL. */
  previewUrl: string;
}

/** Valida tipo e tamanho do arquivo escolhido; lança Error com mensagem pt-BR. */
export function validarImagemOriginal(arquivo: File): void {
  if (/heic|heif/i.test(arquivo.type) || /\.(heic|heif)$/i.test(arquivo.name)) {
    throw new Error("Fotos HEIC/HEIF (iPhone) não são lidas pelo navegador. Exporte como JPEG e tente de novo.");
  }
  if (!TIPOS_IMAGEM_ACEITOS.includes(arquivo.type)) {
    throw new Error("Formato não aceito. Envie JPEG, PNG, WebP, GIF, BMP ou AVIF.");
  }
  if (arquivo.size > TAMANHO_MAXIMO_IMAGEM_ORIGINAL) {
    throw new Error("Imagem acima de 15 MB. Escolha um arquivo menor.");
  }
}

/**
 * Converte a imagem no navegador para WebP: principal (1200 px, ~0,82) e
 * miniatura (320 px, ~0,78). Se a principal passar do limite, reduz a
 * qualidade em passos até caber.
 */
export async function prepararImagemWebp(arquivo: File, opcoes: OpcoesWebp = {}): Promise<ImagemWebp> {
  const {
    maxLadoPrincipal = 1200,
    qualidadePrincipal = 0.82,
    maxLadoMiniatura = 320,
    qualidadeMiniatura = 0.78,
    limiteBytes = 2 * 1024 * 1024,
  } = opcoes;

  validarImagemOriginal(arquivo);
  const bitmap = await abrirBitmap(arquivo);
  try {
    let principal: Blob | null = null;
    for (const q of [qualidadePrincipal, 0.7, 0.6, 0.5]) {
      principal = await exportarReduzido(bitmap, maxLadoPrincipal, "image/webp", q);
      if (!principal || principal.size <= limiteBytes) break;
    }
    const miniatura = await exportarReduzido(bitmap, maxLadoMiniatura, "image/webp", qualidadeMiniatura);

    if (!principal || !miniatura || principal.type !== "image/webp" || miniatura.type !== "image/webp") {
      throw new Error("Este navegador não gera WebP. Atualize o navegador (Chrome, Edge, Firefox ou Safari recentes).");
    }
    if (principal.size > limiteBytes) {
      throw new Error("Não foi possível reduzir a imagem para até 2 MB. Use uma foto com menos detalhes.");
    }

    const base = nomeBase(arquivo);
    const agora = Date.now();
    const filePrincipal = new File([principal], `${base}.webp`, { type: "image/webp", lastModified: agora });
    const fileMiniatura = new File([miniatura], `${base}_thumb.webp`, { type: "image/webp", lastModified: agora });
    return { principal: filePrincipal, miniatura: fileMiniatura, previewUrl: URL.createObjectURL(filePrincipal) };
  } finally {
    bitmap.close();
  }
}
