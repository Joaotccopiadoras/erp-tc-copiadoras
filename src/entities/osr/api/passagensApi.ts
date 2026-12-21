import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrVinculoOst } from "../model/types";

/** OSRs ligadas a uma OST (abertura, recolhimento ou reinstalação), 15 por página. Busca pelo nº da OSR. */
export function buscarOrdensDaOst(ostId: string): BuscaPaginada<OsrVinculoOst> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("vw_osr_vinculos_ost")
      .select("ost_id, ordem_id, numero_osr, status, data_abertura, data_conclusao, aberta_pela_ost, itens_recolhidos, itens_reinstalados", {
        count: "exact",
      })
      .eq("ost_id", ostId)
      .order("data_abertura", { ascending: false })
      .range(from, to);

    const numero = termo.trim().replace(/^OSR-?/i, "");
    if (/^\d+$/.test(numero)) q = q.eq("numero_osr", parseInt(numero, 10));

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as OsrVinculoOst[], total: count ?? 0 };
  };
}
