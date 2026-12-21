import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrHistoricoItem, OsrItem } from "../model/types";

export async function atualizarItem(id: string, patch: Partial<OsrItem>): Promise<void> {
  const { error } = await db.from("osr_itens").update(patch).eq("id", id);
  if (error) throw error;
}

/**
 * Histórico de recondicionamentos de um ativo (mais recente primeiro), paginado no servidor,
 * com as peças/insumos efetivamente lançados em cada OSR.
 */
export function buscarHistoricoAtivo(ativoId: string): BuscaPaginada<OsrHistoricoItem> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("osr_itens")
      .select(
        `*,
         ordem:osr_ordens!ordem_id(id, numero_osr, status, data_abertura, data_conclusao,
           tecnico:rh_colaboradores!tecnico_id(nome, sigla_tecnico)),
         defeito:osr_defeitos!defeito_id(id, codigo, descricao),
         insumos:osr_itens_insumos(id, quantidade, unidade_medida, produto_nome, produto:log_produtos!produto_id(id, nome, sku))`,
        { count: "exact" },
      )
      .eq("ativo_id", ativoId)
      .order("criado_em", { ascending: false })
      .range(from, to);

    const t = sanitizarTermoBusca(termo);
    if (t) q = q.or(`servico_executado.ilike.%${t}%,defeito_relatado.ilike.%${t}%,laudo.ilike.%${t}%`);

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as OsrHistoricoItem[], total: count ?? 0 };
  };
}
