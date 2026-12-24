import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type {
  AcaoPedidoCompra,
  FiltrosPedidoCompra,
  PayloadPedidoCompra,
  PedidoCompraDetalhe,
  PedidoCompraItem,
  PedidoCompraResumo,
  ResultadoAcaoPedido,
} from "../model/types";

const num = (v: unknown) => Number(v ?? 0);

interface LinhaLista {
  id: string;
  numero_pedido: number;
  fornecedor_id: string | null;
  fornecedor_nome: string | null;
  data_pedido: string | null;
  previsao_entrega: string | null;
  status: PedidoCompraResumo["status"];
  valor_total: number | string | null;
  itens: { quantidade_pedida: number | string; quantidade_recebida: number | string }[] | null;
}

/**
 * Ordens de compra, 15 por página no servidor: busca por número (OC-123 ou 123),
 * fornecedor ou observação; filtros de status, fornecedor e período (data do pedido).
 */
export function buscarPedidosCompra(filtros: FiltrosPedidoCompra = {}): BuscaPaginada<PedidoCompraResumo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("log_pedidos_compra")
      .select(
        "id, numero_pedido, fornecedor_id, fornecedor_nome, data_pedido, previsao_entrega, status, valor_total, itens:log_pedidos_compra_itens(quantidade_pedida, quantidade_recebida)",
        { count: "exact" },
      )
      .order("data_pedido", { ascending: false })
      .order("numero_pedido", { ascending: false })
      .range(from, to);

    if (filtros.status) q = q.eq("status", filtros.status);
    if (filtros.statusEm?.length) q = q.in("status", filtros.statusEm);
    if (filtros.fornecedorId) q = q.eq("fornecedor_id", filtros.fornecedorId);
    if (filtros.de) q = q.gte("data_pedido", filtros.de);
    if (filtros.ate) q = q.lte("data_pedido", filtros.ate);

    const t = sanitizarTermoBusca(termo);
    if (t) {
      const filtrosTexto = [`fornecedor_nome.ilike.%${t}%`, `observacoes.ilike.%${t}%`];
      const numero = /^(?:oc-?)?0*(\d{1,9})$/i.exec(t);
      if (numero) filtrosTexto.push(`numero_pedido.eq.${parseInt(numero[1], 10)}`);
      q = q.or(filtrosTexto.join(","));
    }

    const { data, count, error } = await q;
    if (error) throw error;
    const rows = ((data ?? []) as LinhaLista[]).map((l): PedidoCompraResumo => {
      const itens = l.itens ?? [];
      return {
        id: l.id,
        numero_pedido: l.numero_pedido,
        fornecedor_id: l.fornecedor_id,
        fornecedor_nome: l.fornecedor_nome,
        data_pedido: l.data_pedido,
        previsao_entrega: l.previsao_entrega,
        status: l.status,
        valor_total: num(l.valor_total),
        qtd_itens: itens.length,
        qtd_pedida: itens.reduce((s, i) => s + num(i.quantidade_pedida), 0),
        qtd_recebida: itens.reduce((s, i) => s + Math.min(num(i.quantidade_recebida), num(i.quantidade_pedida)), 0),
      };
    });
    return { rows, total: count ?? 0 };
  };
}

interface LinhaItem {
  id: string;
  produto_id: string;
  produto_nome: string | null;
  quantidade_pedida: number | string;
  quantidade_recebida: number | string;
  custo_unitario_previsto: number | string;
  total_item: number | string;
  previsao_entrega: string | null;
  observacao: string | null;
  produto: { nome: string | null; sku: string | null; part_number: string | null; unidade_medida: string | null } | null;
}

/** Cabeçalho e itens de uma ordem (lista do próprio pedido, sem paginação). */
export async function carregarPedidoCompra(id: string): Promise<PedidoCompraDetalhe> {
  const { data, error } = await db
    .from("log_pedidos_compra")
    .select(
      `id, numero_pedido, fornecedor_id, fornecedor_nome, data_pedido, previsao_entrega, status, valor_total, valor_frete,
       condicao_pagamento, observacoes, enviado_em, concluido_em, cancelado_em, motivo_cancelamento, criado_em,
       itens:log_pedidos_compra_itens(id, produto_id, produto_nome, quantidade_pedida, quantidade_recebida,
         custo_unitario_previsto, total_item, previsao_entrega, observacao, criado_em,
         produto:log_produtos!produto_id(nome, sku, part_number, unidade_medida))`,
    )
    .eq("id", id)
    .order("criado_em", { referencedTable: "log_pedidos_compra_itens", ascending: true })
    .single();
  if (error) throw error;
  const p = data as unknown as Omit<PedidoCompraDetalhe, "itens" | "valor_total" | "valor_frete"> & {
    valor_total: number | string;
    valor_frete: number | string;
    itens: LinhaItem[] | null;
  };
  return {
    ...p,
    valor_total: num(p.valor_total),
    valor_frete: num(p.valor_frete),
    itens: (p.itens ?? []).map(
      (i): PedidoCompraItem => ({
        id: i.id,
        produto_id: i.produto_id,
        produto_nome: i.produto?.nome ?? i.produto_nome,
        sku: i.produto?.sku ?? null,
        part_number: i.produto?.part_number ?? null,
        unidade_medida: i.produto?.unidade_medida ?? null,
        quantidade_pedida: num(i.quantidade_pedida),
        quantidade_recebida: num(i.quantidade_recebida),
        custo_unitario_previsto: num(i.custo_unitario_previsto),
        total_item: num(i.total_item),
        previsao_entrega: i.previsao_entrega,
        observacao: i.observacao,
      }),
    ),
  };
}

/** Cria ou atualiza o rascunho (cabeçalho + itens numa transação). */
export async function salvarPedidoCompra(payload: PayloadPedidoCompra): Promise<{ id: string; numero_pedido: number; criado: boolean }> {
  const { data, error } = await db.rpc("fn_log_pedido_compra_salvar", { p_pedido: payload });
  if (error) throw error;
  return data as { id: string; numero_pedido: number; criado: boolean };
}

export async function executarAcaoPedidoCompra(
  pedidoId: string,
  acao: AcaoPedidoCompra,
  motivo?: string | null,
): Promise<ResultadoAcaoPedido> {
  const { data, error } = await db.rpc("fn_log_pedido_compra_acao", {
    p_pedido_id: pedidoId,
    p_acao: acao,
    p_motivo: motivo?.trim() || null,
  });
  if (error) throw error;
  return data as ResultadoAcaoPedido;
}
