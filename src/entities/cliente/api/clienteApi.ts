import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { ClienteResumo } from "../model/types";

const COLUNAS = "id, razao_social, nome_fantasia, cnpj_cpf, codigo_sequencial";

export const buscarClientesPaginado: BuscaPaginada<ClienteResumo> = async ({ termo, from, to }) => {
  let q = db.from("log_clientes").select(COLUNAS, { count: "exact" }).order("nome_fantasia").range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) {
    const filtros = [`nome_fantasia.ilike.%${t}%`, `razao_social.ilike.%${t}%`, `cnpj_cpf.ilike.%${t}%`];
    if (/^\d{1,4}$/.test(t)) filtros.push(`codigo_sequencial.eq.${parseInt(t, 10)}`);
    q = q.or(filtros.join(","));
  }

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as ClienteResumo[], total: count ?? 0 };
};
