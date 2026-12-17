import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrDefeito } from "../model/types";

export const buscarDefeitosPaginado: BuscaPaginada<OsrDefeito> = async ({ termo, from, to }) => {
  let q = db
    .from("osr_defeitos")
    .select("id, codigo, descricao, categoria, ativo", { count: "exact" })
    .eq("ativo", true)
    .order("descricao")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`descricao.ilike.%${t}%,codigo.ilike.%${t}%,categoria.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as OsrDefeito[], total: count ?? 0 };
};

export async function criarDefeito(descricao: string): Promise<OsrDefeito> {
  const { data, error } = await db
    .from("osr_defeitos")
    .insert({ descricao: descricao.trim() })
    .select("id, codigo, descricao, categoria, ativo")
    .single();
  if (error) throw error;
  return data as OsrDefeito;
}
