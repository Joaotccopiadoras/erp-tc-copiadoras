import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { DOMINIOS, type DominioCatalogo, type TipoDominio } from "../model/types";

/**
 * Marcas (papel fabricante do item), categorias, famílias ou perfis da empresa
 * (RLS por tenant), 15 por página, busca no servidor pelo nome. Só ativos.
 */
export function buscarDominio(tipo: TipoDominio): BuscaPaginada<DominioCatalogo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from(DOMINIOS[tipo].tabela)
      .select("id, nome, ativo", { count: "exact" })
      .eq("ativo", true)
      .order("nome")
      .order("id")
      .range(from, to);
    if (tipo === "MARCA_FABRICANTE") q = q.eq("fabricante_item", true);
    const t = sanitizarTermoBusca(termo);
    if (t) q = q.ilike("nome", `%${t}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as DominioCatalogo[], total: count ?? 0 };
  };
}
