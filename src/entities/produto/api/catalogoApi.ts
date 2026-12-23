import { db } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { FiltrosCatalogo, ProdutoCatalogo, SaldoLocalCatalogo } from "../model/catalogo";
import { urlsAssinadasCatalogo } from "./midiaApi";

interface LinhaCatalogo extends Omit<ProdutoCatalogo, "id" | "thumbUrl" | "fabricante" | "modelo" | "categoria"> {
  produto_id: string;
  modelo_legado: string | null;
  total_registros: number;
}

const num = (v: unknown) => Number(v ?? 0);

function normalizar(l: LinhaCatalogo, thumbUrl: string | null): ProdutoCatalogo {
  const saldos = (Array.isArray(l.saldos_por_local) ? l.saldos_por_local : []).map(
    (s: SaldoLocalCatalogo): SaldoLocalCatalogo => ({
      ...s,
      quantidade_disponivel: num(s.quantidade_disponivel),
      quantidade_reservada: num(s.quantidade_reservada),
    }),
  );
  return {
    id: l.produto_id,
    sku: l.sku,
    nome: l.nome,
    part_number: l.part_number,
    tipo_item: l.tipo_item,
    condicao: l.condicao,
    unidade_medida: l.unidade_medida,
    ativo: l.ativo,
    preco_venda: num(l.preco_venda),
    custo_medio: num(l.custo_medio),
    ultimo_custo: num(l.ultimo_custo),
    estoque_minimo: num(l.estoque_minimo),
    saldo_disponivel_total: num(l.saldo_disponivel_total),
    saldo_disponivel_venda: num(l.saldo_disponivel_venda),
    saldos_por_local: saldos,
    qtd_em_recondicionamento: num(l.qtd_em_recondicionamento),
    qtd_em_compra: num(l.qtd_em_compra),
    nota_media: l.nota_media === null ? null : num(l.nota_media),
    qtd_avaliacoes: num(l.qtd_avaliacoes),
    marca_fabricante_id: l.marca_fabricante_id,
    marca_fabricante_nome: l.marca_fabricante_nome,
    categoria_id: l.categoria_id,
    categoria_nome: l.categoria_nome,
    familia_id: l.familia_id,
    familia_nome: l.familia_nome,
    perfil_id: l.perfil_id,
    perfil_nome: l.perfil_nome,
    imagem_thumb_path: l.imagem_thumb_path,
    thumbUrl,
    fabricante: l.marca_fabricante_nome,
    modelo: l.modelo_legado,
    categoria: l.categoria_nome,
  };
}

/**
 * Catálogo paginado no servidor (fn_log_catalogo_buscar, 15 por página) com
 * busca pg_trgm (nome, SKU, part number, marca, códigos alternativos, modelos
 * compatíveis e notas de identificação) e filtros combinados. Miniaturas com
 * URL assinada numa só chamada por página.
 */
export function buscarCatalogo(filtros: FiltrosCatalogo = {}): BuscaPaginada<ProdutoCatalogo> {
  return async ({ termo, from, to }) => {
    const tamanho = to - from + 1;
    const { data, error } = await db.rpc("fn_log_catalogo_buscar", {
      p_termo: termo || null,
      p_pagina: Math.floor(from / tamanho) + 1,
      p_tamanho: tamanho,
      p_filtros: filtros,
    });
    if (error) throw error;
    const linhas = (data ?? []) as LinhaCatalogo[];
    const urls = await urlsAssinadasCatalogo(linhas.map((l) => l.imagem_thumb_path));
    return {
      rows: linhas.map((l) => normalizar(l, l.imagem_thumb_path ? (urls.get(l.imagem_thumb_path) ?? null) : null)),
      total: num(linhas[0]?.total_registros),
    };
  };
}
