import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { LocalEstoque } from "../model/types";

export const COLUNAS_LOCAL_ESTOQUE =
  "id, nome, codigo, descricao, permite_venda, padrao_entrada, padrao_osr, ativo, ordem, criado_em, atualizado_em";

/**
 * Locais de estoque da empresa (RLS por tenant), 15 por página, na ordem definida em Configurações.
 * Busca no servidor por nome, código e descrição.
 */
export const buscarLocaisEstoque: BuscaPaginada<LocalEstoque> = async ({ termo, from, to }) => {
  let q = db
    .from("log_locais_estoque")
    .select(COLUNAS_LOCAL_ESTOQUE, { count: "exact" })
    .order("ordem")
    .order("nome")
    .order("id")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`nome.ilike.%${t}%,codigo.ilike.%${t}%,descricao.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as LocalEstoque[], total: count ?? 0 };
};

/**
 * Locais ativos da empresa na ordem de Configurações, para escolher origem/destino
 * de movimentações e filtrar o catálogo. Lista curta por natureza (poucos locais
 * físicos); limite de segurança de 100.
 */
export async function listarLocaisAtivos(): Promise<LocalEstoque[]> {
  const { data, error } = await db
    .from("log_locais_estoque")
    .select(COLUNAS_LOCAL_ESTOQUE)
    .eq("ativo", true)
    .order("ordem")
    .order("nome")
    .limit(100);
  if (error) throw error;
  return (data ?? []) as LocalEstoque[];
}
