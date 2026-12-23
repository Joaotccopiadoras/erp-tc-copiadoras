import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { urlsAssinadasCatalogo } from "@/entities/produto";
import type { FiltrosReposicao, ItemReposicao } from "../model/types";

const num = (v: unknown) => Number(v ?? 0);

type Linha = Omit<ItemReposicao, "thumbUrl"> & { imagem_thumb_path: string | null; total_registros: number };

/** fn_log_reposicao_buscar: 15 por página, saldo projetado = saldo + em compra. */
export function buscarReposicao(filtros: FiltrosReposicao = {}): BuscaPaginada<ItemReposicao> {
  return async ({ termo, from, to }) => {
    const tamanho = to - from + 1;
    const { data, error } = await db.rpc("fn_log_reposicao_buscar", {
      p_termo: termo || null,
      p_pagina: Math.floor(from / tamanho) + 1,
      p_tamanho: tamanho,
      p_filtros: filtros,
    });
    if (error) throw error;
    const linhas = (data ?? []) as Linha[];
    const urls = await urlsAssinadasCatalogo(linhas.map((l) => l.imagem_thumb_path));
    return {
      rows: linhas.map(
        (l): ItemReposicao => ({
          produto_id: l.produto_id,
          sku: l.sku,
          nome: l.nome,
          part_number: l.part_number,
          tipo_item: l.tipo_item,
          unidade_medida: l.unidade_medida,
          marca_fabricante_nome: l.marca_fabricante_nome,
          thumbUrl: l.imagem_thumb_path ? (urls.get(l.imagem_thumb_path) ?? null) : null,
          saldo_disponivel_total: num(l.saldo_disponivel_total),
          qtd_em_compra: num(l.qtd_em_compra),
          qtd_em_recondicionamento: num(l.qtd_em_recondicionamento),
          estoque_minimo: num(l.estoque_minimo),
          ponto_pedido: num(l.ponto_pedido),
          saldo_projetado: num(l.saldo_projetado),
          motivo: l.motivo,
          qtd_sugerida: num(l.qtd_sugerida),
          custo_sugerido: num(l.custo_sugerido),
        }),
      ),
      total: num(linhas[0]?.total_registros),
    };
  };
}
