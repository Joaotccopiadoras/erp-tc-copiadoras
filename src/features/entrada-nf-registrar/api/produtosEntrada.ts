import { db } from "@/shared/lib/supabase/db";

/** O que a entrada precisa do produto: série, fator da embalagem, unidade e saldo atual. */
export interface ProdutoEntrada {
  id: string;
  nome: string;
  sku: string | null;
  part_number: string | null;
  unidade_medida: string | null;
  rastreia_serie: boolean;
  fator_conversao: number;
  custo_base: number;
  /** Saldo total (soma dos locais); negativo = será regularizado pela NF. */
  estoque_atual: number;
}

const COLUNAS = "id, nome, sku, part_number, unidade_medida, rastreia_serie, fator_conversao, custo_base, estoque_atual";

function normalizar(p: Record<string, unknown>): ProdutoEntrada {
  return {
    id: p.id as string,
    nome: p.nome as string,
    sku: (p.sku as string | null) ?? null,
    part_number: (p.part_number as string | null) ?? null,
    unidade_medida: (p.unidade_medida as string | null) ?? null,
    rastreia_serie: !!p.rastreia_serie,
    fator_conversao: Number(p.fator_conversao) > 0 ? Number(p.fator_conversao) : 1,
    custo_base: Number(p.custo_base ?? 0),
    estoque_atual: Number(p.estoque_atual ?? 0),
  };
}

export async function carregarProdutosEntrada(ids: string[]): Promise<Map<string, ProdutoEntrada>> {
  const unicos = [...new Set(ids.filter(Boolean))];
  const mapa = new Map<string, ProdutoEntrada>();
  if (!unicos.length) return mapa;
  const { data, error } = await db.from("log_produtos").select(COLUNAS).in("id", unicos);
  if (error) throw error;
  (data ?? []).forEach((p: Record<string, unknown>) => mapa.set(p.id as string, normalizar(p)));
  return mapa;
}

export interface VinculoCodigo {
  produto: ProdutoEntrada;
  /** Como foi achado: SKU/part number do cadastro ou código alternativo. */
  via: "SKU" | "PART_NUMBER" | "CODIGO_ALT";
}

/**
 * Vínculo automático dos itens da nota pelo código do fornecedor (cProd) e EAN:
 * SKU, part number ou log_produtos_codigos_alt (consultas no servidor, só pelos
 * códigos da nota). Chave do mapa: código em minúsculas.
 */
export async function vincularPorCodigos(codigos: string[]): Promise<Map<string, VinculoCodigo>> {
  const lista = [...new Set(codigos.map((c) => c.trim()).filter(Boolean))].slice(0, 600);
  const achados = new Map<string, VinculoCodigo>();
  if (!lista.length) return achados;

  const [porSku, porPn, porAlt] = await Promise.all([
    db.from("log_produtos").select(COLUNAS).in("sku", lista),
    db.from("log_produtos").select(COLUNAS).in("part_number", lista),
    db.from("log_produtos_codigos_alt").select("produto_id, codigo").in("codigo", lista),
  ]);
  if (porSku.error) throw porSku.error;
  if (porPn.error) throw porPn.error;
  if (porAlt.error) throw porAlt.error;

  (porSku.data ?? []).forEach((p: Record<string, unknown>) =>
    achados.set(String(p.sku).toLowerCase(), { produto: normalizar(p), via: "SKU" }),
  );
  (porPn.data ?? []).forEach((p: Record<string, unknown>) => {
    const k = String(p.part_number).toLowerCase();
    if (!achados.has(k)) achados.set(k, { produto: normalizar(p), via: "PART_NUMBER" });
  });
  const alts = (porAlt.data ?? []) as { produto_id: string; codigo: string }[];
  const produtosAlt = await carregarProdutosEntrada(alts.map((a) => a.produto_id));
  alts.forEach((a) => {
    const k = a.codigo.toLowerCase();
    const produto = produtosAlt.get(a.produto_id);
    if (produto && !achados.has(k)) achados.set(k, { produto, via: "CODIGO_ALT" });
  });
  return achados;
}

export interface CategoriaFinanceira {
  id: string;
  nome: string;
}

/** Categorias de despesa do financeiro (lista curta de cadastro). */
export async function listarCategoriasDespesa(): Promise<CategoriaFinanceira[]> {
  const { data, error } = await db.from("fin_categorias").select("id, nome").eq("tipo", "Despesa").order("nome").limit(200);
  if (error) throw error;
  return (data ?? []) as CategoriaFinanceira[];
}
