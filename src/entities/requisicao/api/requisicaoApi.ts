import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { MOTIVO_RECOND_SUPRIMENTO, STATUS_REQ_PENDENTE } from "../model/constants";
import type { RequisicaoDemanda } from "../model/types";

/** Requisições pendentes com motivo de recondicionamento (somente leitura). */
export const buscarDemandasRecondPaginado: BuscaPaginada<RequisicaoDemanda> = async ({ termo, from, to }) => {
  let q = db
    .from("log_requisicoes")
    .select(
      // "*": a tela legada usa data_solicitacao e o schema.json lista criado_em — aceita os dois
      "*, produto:log_produtos(id, nome, sku)",
      { count: "exact" },
    )
    .eq("motivo_aplicacao", MOTIVO_RECOND_SUPRIMENTO)
    .eq("status", STATUS_REQ_PENDENTE)
    .order("id")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`produto_texto.ilike.%${t}%,colaborador_nome.ilike.%${t}%,setor_solicitante.ilike.%${t}%`);

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as unknown as RequisicaoDemanda[], total: count ?? 0 };
};
