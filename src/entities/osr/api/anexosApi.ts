import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrAnexo } from "../model/types";
import { BUCKET_OSR_ANEXOS } from "./pdfApi";

/** Validade das URLs assinadas das miniaturas (segundos). */
const VALIDADE_URL = 60 * 60;

/**
 * Anexos da OSR, 15 por página no servidor, com URL assinada de cada arquivo.
 * itemId: "todos" (padrão), null (só os da OSR inteira) ou o id de um item.
 */
export function buscarAnexosOrdem(ordemId: string, itemId: string | null | "todos" = "todos"): BuscaPaginada<OsrAnexo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_anexos")
      .select("*", { count: "exact" })
      .eq("ordem_id", ordemId)
      .order("criado_em", { ascending: false })
      .range(from, to);
    if (itemId === null) q = q.is("item_id", null);
    else if (itemId !== "todos") q = q.eq("item_id", itemId);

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
