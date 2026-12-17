import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { PERFIL_TECNICO, type Tecnico } from "../model/types";

const COLUNAS = "id, nome, cargo, sigla_tecnico, valor_hora, valor_hora_oportunidade";

export const buscarTecnicosPaginado: BuscaPaginada<Tecnico> = async ({ termo, from, to }) => {
  let q = db
    .from("rh_colaboradores")
    .select(COLUNAS, { count: "exact" })
    .eq("perfil_operacional", PERFIL_TECNICO)
    .eq("status", "Ativo")
    .order("nome")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`nome.ilike.%${t}%,sigla_tecnico.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as Tecnico[], total: count ?? 0 };
};
