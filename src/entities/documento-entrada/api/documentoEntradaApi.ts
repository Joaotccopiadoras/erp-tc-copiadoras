import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type {
  DocumentoEntradaResumo,
  ItemDocumentoEntrada,
  ItensDocumento,
  PayloadEntradaNf,
  ResultadoEntradaNf,
} from "../model/types";

const num = (v: unknown) => Number(v ?? 0);

const COLUNAS = `id, sequencial, tipo_documento, documento, chave_acesso, data_emissao, data_lancamento, fornecedor_id,
  fornecedor_texto, pedido_compra_id, cfop, modalidade_frete, transportadora, valor_total, valor_frete, valor_icms,
  valor_icms_st, valor_ipi, valor_pis, valor_cofins, valor_impostos, observacoes,
  fornecedor:log_fornecedores!fornecedor_id(razao_social, nome_fantasia),
  pedido:log_pedidos_compra!pedido_compra_id(numero_pedido),
  local:log_locais_estoque!local_id(nome)`;

type Linha = Record<string, unknown> & {
  fornecedor: { razao_social: string | null; nome_fantasia: string | null } | null;
  pedido: { numero_pedido: number } | null;
  local: { nome: string } | null;
};

function normalizar(l: Linha): DocumentoEntradaResumo {
  const txt = (k: string) => (l[k] as string | null) ?? null;
  return {
    id: l.id as string,
    sequencial: (l.sequencial as number | null) ?? null,
    tipo_documento: txt("tipo_documento"),
    documento: txt("documento"),
    chave_acesso: txt("chave_acesso"),
    data_emissao: txt("data_emissao"),
    data_lancamento: txt("data_lancamento"),
    fornecedor_id: txt("fornecedor_id"),
    fornecedor_nome: l.fornecedor?.nome_fantasia || l.fornecedor?.razao_social || txt("fornecedor_texto") || "—",
    pedido_compra_id: txt("pedido_compra_id"),
    numero_pedido: l.pedido?.numero_pedido ?? null,
    local_nome: l.local?.nome ?? null,
    cfop: txt("cfop"),
    modalidade_frete: txt("modalidade_frete"),
    transportadora: txt("transportadora"),
    valor_total: num(l.valor_total),
    valor_frete: num(l.valor_frete),
    valor_icms: num(l.valor_icms),
    valor_icms_st: num(l.valor_icms_st),
    valor_ipi: num(l.valor_ipi),
    valor_pis: num(l.valor_pis),
    valor_cofins: num(l.valor_cofins),
    valor_impostos: num(l.valor_impostos),
    observacoes: txt("observacoes"),
  };
}

/**
 * NFs lançadas, 15 por página no servidor: busca por número, chave de acesso,
 * fornecedor ou ordem de compra vinculada (OC-123).
 */
export const buscarDocumentosEntrada: BuscaPaginada<DocumentoEntradaResumo> = async ({ termo, from, to }) => {
  let q = db
    .from("log_documentos_entrada")
    .select(COLUNAS, { count: "exact" })
    .order("data_lancamento", { ascending: false, nullsFirst: false })
    .order("sequencial", { ascending: false })
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) {
    const filtros = [`documento.ilike.%${t}%`, `fornecedor_texto.ilike.%${t}%`];
    const digitos = t.replace(/\s/g, "");
    if (/^\d{6,44}$/.test(digitos)) filtros.push(`chave_acesso.ilike.%${digitos}%`);
    const oc = /^oc-?0*(\d{1,9})$/i.exec(t);
    if (oc) {
      const { data, error } = await db.from("log_pedidos_compra").select("id").eq("numero_pedido", parseInt(oc[1], 10));
      if (error) throw error;
      const ids = (data ?? []).map((p: { id: string }) => p.id);
      if (ids.length) filtros.push(`pedido_compra_id.in.(${ids.join(",")})`);
    }
    q = q.or(filtros.join(","));
  }

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: ((data ?? []) as unknown as Linha[]).map(normalizar), total: count ?? 0 };
};

type Produto = { nome: string | null; sku: string | null; unidade_medida: string | null } | null;

/** Itens da nota, somente leitura (lista do próprio documento, sem paginação). */
export async function carregarItensDocumento(documentoId: string): Promise<ItensDocumento> {
  const { data, error } = await db
    .from("log_documentos_entrada_itens")
    .select(
      `id, produto_id, codigo_fornecedor, descricao_fornecedor, quantidade_embalagem, fator_conversao, quantidade,
       custo_unitario, saldo_total_anterior, pedido_compra_item_id, criado_em,
       produto:log_produtos!produto_id(nome, sku, unidade_medida), local:log_locais_estoque!local_id(nome)`,
    )
    .eq("documento_id", documentoId)
    .order("criado_em");
  if (error) throw error;
  const linhas = (data ?? []) as unknown as (Record<string, unknown> & { produto: Produto; local: { nome: string } | null })[];
  if (linhas.length > 0) {
    return {
      doLedger: false,
      itens: linhas.map(
        (l): ItemDocumentoEntrada => ({
          id: l.id as string,
          produto_id: l.produto_id as string,
          produto_nome: l.produto?.nome ?? "Produto",
          sku: l.produto?.sku ?? null,
          unidade_medida: l.produto?.unidade_medida ?? null,
          codigo_fornecedor: (l.codigo_fornecedor as string | null) ?? null,
          descricao_fornecedor: (l.descricao_fornecedor as string | null) ?? null,
          quantidade_embalagem: l.quantidade_embalagem === null ? null : num(l.quantidade_embalagem),
          fator_conversao: num(l.fator_conversao) || 1,
          quantidade: num(l.quantidade),
          custo_unitario: num(l.custo_unitario),
          local_nome: l.local?.nome ?? null,
          saldo_total_anterior: l.saldo_total_anterior === null ? null : num(l.saldo_total_anterior),
          vinculado_pedido: !!l.pedido_compra_item_id,
        }),
      ),
    };
  }

  // Nota anterior à E4: itens a partir do extrato (entradas ligadas ao documento)
  const { data: movs, error: e2 } = await db
    .from("log_movimentacoes")
    .select("id, produto_id, quantidade, custo_unitario, produto:log_produtos!produto_id(nome, sku, unidade_medida), local:log_locais_estoque!local_id(nome)")
    .eq("documento_id", documentoId)
    .eq("sentido", 1)
    .order("data_movimentacao");
  if (e2) throw e2;
  return {
    doLedger: true,
    itens: ((movs ?? []) as unknown as (Record<string, unknown> & { produto: Produto; local: { nome: string } | null })[]).map(
      (m): ItemDocumentoEntrada => ({
        id: m.id as string,
        produto_id: m.produto_id as string,
        produto_nome: m.produto?.nome ?? "Produto",
        sku: m.produto?.sku ?? null,
        unidade_medida: m.produto?.unidade_medida ?? null,
        codigo_fornecedor: null,
        descricao_fornecedor: null,
        quantidade_embalagem: null,
        fator_conversao: 1,
        quantidade: num(m.quantidade),
        custo_unitario: num(m.custo_unitario),
        local_nome: m.local?.nome ?? null,
        saldo_total_anterior: null,
        vinculado_pedido: false,
      }),
    ),
  };
}

/** Erro da RPC com o aviso controlado de recebimento acima do pedido. */
export const ehErroExcedente = (e: unknown) => (e as { hint?: string } | null)?.hint === "permitir_excedente";

/** Grava a NF numa transação: estoque, pedido, financeiro, CT-e, séries e códigos. */
export async function registrarEntradaNf(payload: PayloadEntradaNf): Promise<ResultadoEntradaNf> {
  const { data, error } = await db.rpc("fn_log_entrada_nf_registrar", { p_entrada: payload });
  if (error) throw error;
  return data as ResultadoEntradaNf;
}
