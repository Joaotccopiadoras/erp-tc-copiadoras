import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OstResumo } from "../model/types";

const COLUNAS =
  "id, numero_os, cliente_id, cliente_nome, equipamento, numero_serie, equipamento_id, status, data_abertura, cliente:log_clientes!cliente_id(id, razao_social, nome_fantasia, cnpj_cpf, codigo_sequencial)";

/** OSTs, 15 por página no servidor. Busca por nº da OST, cliente, equipamento ou nº de série. */
export const buscarOstsPaginado: BuscaPaginada<OstResumo> = async ({ termo, from, to }) => {
  let q = db
    .from("srv_ordens_servico")
    .select(COLUNAS, { count: "exact" })
    .order("data_abertura", { ascending: false, nullsFirst: false })
    .order("numero_os", { ascending: false })
    .range(from, to);

  const t = sanitizarTermoBusca(termo).replace(/^OST?\s*-?/i, "");
  if (t) {
    const filtros = [`cliente_nome.ilike.%${t}%`, `equipamento.ilike.%${t}%`, `numero_serie.ilike.%${t}%`];
    if (/^\d{1,9}$/.test(t)) filtros.push(`numero_os.eq.${parseInt(t, 10)}`);
    q = q.or(filtros.join(","));
  }

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as unknown as OstResumo[], total: count ?? 0 };
};

export async function buscarOst(id: string): Promise<OstResumo> {
  const { data, error } = await db.from("srv_ordens_servico").select(COLUNAS).eq("id", id).single();
  if (error) throw error;
  return data as unknown as OstResumo;
}
