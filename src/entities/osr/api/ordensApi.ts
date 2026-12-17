import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { OsrOrdem, OsrOrdemDetalhe, OsrOrdemResumo, OsrStatus } from "../model/types";

const CLIENTE = "id, nome_fantasia, razao_social, codigo_sequencial";

/** Ordens de um status, paginadas no servidor. Busca por nº da OSR ou nome do cliente. */
export function buscarOrdensPorStatus(status: OsrStatus): BuscaPaginada<OsrOrdemResumo> {
  return async ({ termo, from, to }) => {
    const t = sanitizarTermoBusca(termo).replace(/^OSR-?/i, "");
    const buscaPorCliente = !!t && !/^\d+$/.test(t);

    let q = db
      .from("osr_ordens")
      .select(
        `*, cliente:log_clientes!cliente_id${buscaPorCliente ? "!inner" : ""}(${CLIENTE}), tecnico:rh_colaboradores!tecnico_id(id, nome, sigla_tecnico), itens:osr_itens(count)`,
        { count: "exact" },
      )
      .eq("status", status)
      .order(status === "Concluída" ? "data_conclusao" : "data_abertura", { ascending: status !== "Concluída" })
      .range(from, to);

    if (t && !buscaPorCliente) q = q.eq("numero_osr", parseInt(t, 10));
    if (buscaPorCliente) q = q.or(`nome_fantasia.ilike.%${t}%,razao_social.ilike.%${t}%`, { referencedTable: "cliente" });

    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as OsrOrdemResumo[], total: count ?? 0 };
  };
}

export async function buscarOrdemDetalhe(id: string): Promise<OsrOrdemDetalhe> {
  const { data, error } = await db
    .from("osr_ordens")
    .select(
      `*,
       cliente:log_clientes!cliente_id(${CLIENTE}),
       tecnico:rh_colaboradores!tecnico_id(id, nome, sigla_tecnico, valor_hora, valor_hora_oportunidade),
       requisicao:log_requisicoes!requisicao_id(id, produto_texto, quantidade, colaborador_nome, setor_solicitante),
       itens:osr_itens(*,
         ativo:osr_ativos!ativo_id(*, produto:log_produtos!produto_id(id, nome, sku)),
         defeito:osr_defeitos!defeito_id(id, codigo, descricao))`,
    )
    .eq("id", id)
    .order("criado_em", { referencedTable: "itens", ascending: true })
    .single();
  if (error) throw error;
  return data as unknown as OsrOrdemDetalhe;
}

export async function atualizarOrdem(id: string, patch: Partial<OsrOrdem>): Promise<void> {
  const { error } = await db.from("osr_ordens").update(patch).eq("id", id);
  if (error) throw error;
}
