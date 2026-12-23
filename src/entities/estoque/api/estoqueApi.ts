import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { MovimentacaoEstoque, SaldoLocal } from "../model/types";

type LinhaSaldo = {
  local_id: string;
  quantidade_disponivel: number;
  quantidade_reservada: number;
  local: {
    nome: string;
    codigo: string | null;
    ativo: boolean;
    ordem: number;
    padrao_entrada: boolean;
    padrao_osr: boolean;
    permite_venda: boolean;
  } | null;
};

/**
 * Saldos do produto por local (log_saldos_estoque, RLS por tenant), na ordem dos locais.
 * Um produto tem no máximo um saldo por local cadastrado: lista curta, sem paginação.
 */
export async function listarSaldosProduto(produtoId: string): Promise<SaldoLocal[]> {
  const { data, error } = await db
    .from("log_saldos_estoque")
    .select(
      "local_id, quantidade_disponivel, quantidade_reservada, local:log_locais_estoque!local_id(nome, codigo, ativo, ordem, padrao_entrada, padrao_osr, permite_venda)",
    )
    .eq("produto_id", produtoId);
  if (error) throw error;
  return ((data ?? []) as unknown as LinhaSaldo[])
    .map((s) => ({
      local_id: s.local_id,
      local_nome: s.local?.nome ?? "Local",
      codigo: s.local?.codigo ?? null,
      ativo: s.local?.ativo ?? false,
      ordem: s.local?.ordem ?? 0,
      padrao_entrada: s.local?.padrao_entrada ?? false,
      padrao_osr: s.local?.padrao_osr ?? false,
      permite_venda: s.local?.permite_venda ?? false,
      quantidade_disponivel: Number(s.quantidade_disponivel),
      quantidade_reservada: Number(s.quantidade_reservada),
    }))
    .sort((a, b) => a.ordem - b.ordem || a.local_nome.localeCompare(b.local_nome, "pt-BR"));
}

/** Extrato (ledger) de um produto, 15 por página, mais recentes primeiro; busca por documento. */
export function buscarMovimentacoesProduto(produtoId: string): BuscaPaginada<MovimentacaoEstoque> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("log_movimentacoes")
      .select(
        "id, tipo, sentido, quantidade, origem_modulo, documento, documento_ref, fornecedor_cliente, centro_custo, observacao, usuario_nome, data_movimentacao, saldo_local_posterior, local:log_locais_estoque!local_id(nome)",
        { count: "exact" },
      )
      .eq("produto_id", produtoId)
      .order("data_movimentacao", { ascending: false })
      .order("sequencial", { ascending: false })
      .range(from, to);
    const t = sanitizarTermoBusca(termo);
    if (t) q = q.or(`documento.ilike.%${t}%,documento_ref.ilike.%${t}%,fornecedor_cliente.ilike.%${t}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as unknown as MovimentacaoEstoque[], total: count ?? 0 };
  };
}
