import { paraCampoDecimal, parseDecimalBR } from "@/shared/lib/format";
import { freteComCte, modalidadeDoXml, type PayloadEntradaNf } from "@/entities/documento-entrada";
import type { PedidoCompraDetalhe } from "@/entities/pedido-compra";
import type { ProdutoEntrada, VinculoCodigo } from "../api/produtosEntrada";
import type { DocumentoLido } from "./documentoLido";

/** Item da ordem de compra ligado à linha da nota. */
export interface VinculoPedidoItem {
  id: string;
  /** Quanto ainda falta receber deste item (pedida - recebida). */
  restante: number;
}

export interface ItemEntradaForm {
  uid: string;
  produto: ProdutoEntrada | null;
  /** Código e descrição do item na nota do fornecedor. */
  codigo_fornecedor: string;
  descricao_fornecedor: string;
  qtdEmbalagem: string;
  fator: string;
  custoEmbalagem: string;
  gravar_codigo: boolean;
  /** Como o produto foi achado (auto-vínculo) ou "MANUAL". */
  vinculo: VinculoCodigo["via"] | "MANUAL" | "PEDIDO" | null;
  pedidoItem: VinculoPedidoItem | null;
  series: string[];
}

export interface ParcelaForm {
  numero: string;
  vencimento: string;
  valor: string;
}

export interface PedidoVinculado {
  id: string;
  numero_pedido: number;
  fornecedor_id: string | null;
  fornecedor_nome: string | null;
  itens: { id: string; produto_id: string; restante: number }[];
}

export interface FormularioEntrada {
  fornecedor: { id: string | null; nome: string; documento: string | null };
  documento: string;
  chave_acesso: string;
  data_emissao: string;
  cfop: string;
  observacoes: string;
  local_id: string;
  pedido: PedidoVinculado | null;
  modalidade_frete: string;
  transportadora: { id: string | null; nome: string } | null;
  cte_numero: string;
  cte_chave: string;
  valores: { frete: string; icms: string; icms_st: string; ipi: string; pis: string; cofins: string; outros: string };
  gerar_financeiro: boolean;
  forma_pagamento: string;
  centro_custo: string;
  categoria_id: string;
  parcelas: ParcelaForm[];
  itens: ItemEntradaForm[];
}

export const CENTRO_CUSTO_PADRAO = "ShowRoom / Geral";

export function formularioVazio(): FormularioEntrada {
  return {
    fornecedor: { id: null, nome: "", documento: null },
    documento: "",
    chave_acesso: "",
    data_emissao: "",
    cfop: "",
    observacoes: "",
    local_id: "",
    pedido: null,
    modalidade_frete: "0 - CIF",
    transportadora: null,
    cte_numero: "",
    cte_chave: "",
    valores: { frete: "", icms: "", icms_st: "", ipi: "", pis: "", cofins: "", outros: "" },
    gerar_financeiro: true,
    forma_pagamento: "Boleto",
    centro_custo: CENTRO_CUSTO_PADRAO,
    categoria_id: "",
    parcelas: [],
    itens: [],
  };
}

export const paraCampo = paraCampoDecimal;
const novoUid = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : `${Date.now()}-${Math.random()}`);

export const fatorItem = (i: ItemEntradaForm) => {
  const f = parseDecimalBR(i.fator);
  return f > 0 ? f : 1;
};
/** Quantidade em unidades de estoque (embalagens x fator). */
export const quantidadeItem = (i: ItemEntradaForm) => Math.round(parseDecimalBR(i.qtdEmbalagem) * fatorItem(i) * 1000) / 1000;
/** Custo por unidade de estoque. */
export const custoUnitarioItem = (i: ItemEntradaForm) => parseDecimalBR(i.custoEmbalagem) / fatorItem(i);
export const totalItem = (i: ItemEntradaForm) => Math.round(parseDecimalBR(i.qtdEmbalagem) * parseDecimalBR(i.custoEmbalagem) * 100) / 100;

export function totaisEntrada(f: FormularioEntrada) {
  const produtos = f.itens.reduce((s, i) => s + totalItem(i), 0);
  const frete = parseDecimalBR(f.valores.frete);
  const ipi = parseDecimalBR(f.valores.ipi);
  const st = parseDecimalBR(f.valores.icms_st);
  const nota = Math.round((produtos + frete + ipi + st) * 100) / 100;
  const parcelas = Math.round(f.parcelas.reduce((s, p) => s + parseDecimalBR(p.valor), 0) * 100) / 100;
  return { produtos, frete, ipiSt: ipi + st, nota, parcelas };
}

export function novoItem(produto: ProdutoEntrada | null, extra: Partial<ItemEntradaForm> = {}): ItemEntradaForm {
  return {
    uid: novoUid(),
    produto,
    codigo_fornecedor: "",
    descricao_fornecedor: "",
    qtdEmbalagem: "1",
    fator: paraCampo(produto?.fator_conversao ?? 1) || "1",
    custoEmbalagem: paraCampo((produto?.custo_base ?? 0) * (produto?.fator_conversao ?? 1)),
    gravar_codigo: false,
    vinculo: produto ? "MANUAL" : null,
    pedidoItem: null,
    series: [],
    ...extra,
  };
}

/** Liga as linhas sem item de OC ao item pendente do mesmo produto (uma linha por item). */
export function casarComPedido(itens: ItemEntradaForm[], pedido: PedidoVinculado | null): ItemEntradaForm[] {
  if (!pedido) return itens.map((i) => (i.pedidoItem ? { ...i, pedidoItem: null } : i));
  const usados = new Set(itens.map((i) => i.pedidoItem?.id).filter(Boolean));
  return itens.map((i) => {
    if (i.pedidoItem || !i.produto) return i;
    const alvo = pedido.itens.find((p) => p.produto_id === i.produto?.id && !usados.has(p.id));
    if (!alvo) return i;
    usados.add(alvo.id);
    return { ...i, pedidoItem: { id: alvo.id, restante: alvo.restante } };
  });
}

export function pedidoParaVinculo(p: PedidoCompraDetalhe): PedidoVinculado {
  return {
    id: p.id,
    numero_pedido: p.numero_pedido,
    fornecedor_id: p.fornecedor_id,
    fornecedor_nome: p.fornecedor_nome,
    itens: p.itens.map((i) => ({
      id: i.id,
      produto_id: i.produto_id,
      restante: Math.max(Math.round((i.quantidade_pedida - i.quantidade_recebida) * 1000) / 1000, 0),
    })),
  };
}

/** Linhas da nota com o saldo pendente de cada item da OC (recebimento total; edite para parcial). */
export function itensPendentesDoPedido(p: PedidoCompraDetalhe, produtos: Map<string, ProdutoEntrada>): ItemEntradaForm[] {
  return p.itens
    .filter((i) => i.quantidade_pedida - i.quantidade_recebida > 0)
    .map((i) => {
      const restante = Math.round((i.quantidade_pedida - i.quantidade_recebida) * 1000) / 1000;
      const produto = produtos.get(i.produto_id) ?? null;
      return novoItem(produto, {
        qtdEmbalagem: paraCampo(restante),
        fator: "1",
        custoEmbalagem: paraCampo(i.custo_unitario_previsto),
        vinculo: "PEDIDO",
        pedidoItem: { id: i.id, restante },
      });
    });
}

/** Aplica a nota lida (XML/IA) ao formulário; itens vinculados pelos códigos achados. */
export function aplicarDocumentoLido(
  f: FormularioEntrada,
  doc: DocumentoLido,
  vinculos: Map<string, VinculoCodigo>,
  fornecedor: { id: string; nome: string } | null,
): FormularioEntrada {
  const itens = doc.itens.map((x) => {
    const achado = [x.codigo, x.ean].map((c) => (c ? vinculos.get(c.toLowerCase()) : undefined)).find(Boolean);
    const produto = achado?.produto ?? null;
    const fator = produto?.fator_conversao ?? 1;
    return novoItem(produto, {
      codigo_fornecedor: x.codigo ?? "",
      descricao_fornecedor: x.descricao,
      qtdEmbalagem: paraCampo(x.quantidade),
      fator: paraCampo(fator) || "1",
      custoEmbalagem: paraCampo(x.valor_unitario),
      vinculo: achado?.via ?? null,
      // Grava o código só quando ainda não é conhecido (achado pelo SKU/PN/alternativo = já é)
      gravar_codigo: false,
    });
  });
  const v = doc.valores;
  return {
    ...f,
    fornecedor: fornecedor
      ? { id: fornecedor.id, nome: fornecedor.nome, documento: doc.emitente.documento }
      : { id: null, nome: doc.emitente.fantasia || doc.emitente.nome || f.fornecedor.nome, documento: doc.emitente.documento },
    documento: doc.numero || f.documento,
    chave_acesso: doc.chave ?? f.chave_acesso,
    data_emissao: doc.data_emissao ?? f.data_emissao,
    cfop: doc.cfop ?? f.cfop,
    modalidade_frete: doc.modFrete !== null ? modalidadeDoXml(doc.modFrete) : f.modalidade_frete,
    transportadora: doc.transportadora?.nome ? { id: null, nome: doc.transportadora.nome } : f.transportadora,
    valores: {
      frete: paraCampo(v.frete),
      icms: paraCampo(v.icms),
      icms_st: paraCampo(v.icms_st),
      ipi: paraCampo(v.ipi),
      pis: paraCampo(v.pis),
      cofins: paraCampo(v.cofins),
      outros: paraCampo(v.outros),
    },
    gerar_financeiro: doc.parcelas.length > 0 || f.gerar_financeiro,
    parcelas: doc.parcelas.length
      ? doc.parcelas.map((p) => ({ numero: p.numero, vencimento: p.vencimento, valor: paraCampo(p.valor) }))
      : f.parcelas,
    // Linhas pré-carregadas da OC dão lugar às da nota (que são casadas de novo com a OC)
    itens: casarComPedido([...f.itens.filter((i) => i.vinculo !== "PEDIDO"), ...itens], f.pedido),
  };
}

/** Problemas que impedem gravar (lista vazia = ok). */
export function validarEntrada(f: FormularioEntrada): string[] {
  const erros: string[] = [];
  if (!f.documento.trim()) erros.push("Informe o número da NF/documento.");
  if (!f.fornecedor.id && !f.fornecedor.nome.trim()) erros.push("Informe o fornecedor.");
  if (!f.local_id) erros.push("Escolha o local de entrada.");
  const chave = f.chave_acesso.replace(/\s/g, "");
  if (chave && !/^\d{44}$/.test(chave)) erros.push("A chave de acesso deve ter 44 dígitos.");
  if (f.itens.length === 0) erros.push("Adicione ao menos um item.");
  f.itens.forEach((i, n) => {
    const nome = i.produto?.nome ?? i.descricao_fornecedor ?? `item ${n + 1}`;
    if (!i.produto) {
      erros.push(`Vincule ao catálogo: "${i.descricao_fornecedor || i.codigo_fornecedor || `item ${n + 1}`}".`);
      return;
    }
    const q = quantidadeItem(i);
    if (!(q > 0)) erros.push(`Quantidade inválida em "${nome}".`);
    else if ((i.produto.unidade_medida ?? "un") === "un" && !Number.isInteger(q))
      erros.push(`"${nome}" é controlado em unidades inteiras (quantidade × fator = ${q}).`);
    if (parseDecimalBR(i.custoEmbalagem) < 0) erros.push(`Custo negativo em "${nome}".`);
    if (i.produto.rastreia_serie && i.series.length !== q) erros.push(`"${nome}" exige ${q} número(s) de série (informados: ${i.series.length}).`);
  });
  if (f.gerar_financeiro) {
    if (f.parcelas.length === 0) erros.push("Adicione as parcelas do financeiro ou desligue a integração.");
    f.parcelas.forEach((p, n) => {
      if (!p.vencimento || !(parseDecimalBR(p.valor) > 0)) erros.push(`Parcela ${p.numero || n + 1}: informe vencimento e valor.`);
    });
  }
  return erros;
}

export function paraPayload(f: FormularioEntrada, permitirExcedente = false): PayloadEntradaNf {
  const n = (v: string) => parseDecimalBR(v);
  const comCte = freteComCte(f.modalidade_frete) && !!f.cte_numero.trim();
  return {
    documento: f.documento.trim(),
    chave_acesso: f.chave_acesso.replace(/\s/g, "") || null,
    cfop: f.cfop.trim() || null,
    data_emissao: f.data_emissao || null,
    tipo_documento: f.chave_acesso.trim() ? "NF-e" : "NF-e / Recibo",
    fornecedor_id: f.fornecedor.id,
    fornecedor_texto: f.fornecedor.nome.trim() || null,
    transportadora_id: f.transportadora?.id ?? null,
    transportadora: f.transportadora?.nome ?? null,
    modalidade_frete: f.modalidade_frete,
    valor_frete: n(f.valores.frete),
    valor_icms: n(f.valores.icms),
    valor_icms_st: n(f.valores.icms_st),
    valor_ipi: n(f.valores.ipi),
    valor_pis: n(f.valores.pis),
    valor_cofins: n(f.valores.cofins),
    valor_impostos: n(f.valores.outros),
    observacoes: f.observacoes.trim() || null,
    pedido_compra_id: f.pedido?.id ?? null,
    local_id: f.local_id || null,
    centro_custo: f.centro_custo.trim() || null,
    permitir_excedente: permitirExcedente,
    gravar_codigos_fornecedor: f.itens.some((i) => i.gravar_codigo),
    itens: f.itens
      .filter((i) => i.produto)
      .map((i) => ({
        produto_id: (i.produto as ProdutoEntrada).id,
        quantidade: quantidadeItem(i),
        custo_unitario: custoUnitarioItem(i),
        pedido_compra_item_id: i.pedidoItem?.id ?? null,
        quantidade_embalagem: parseDecimalBR(i.qtdEmbalagem),
        fator_conversao: fatorItem(i),
        codigo_fornecedor: i.codigo_fornecedor.trim() || null,
        descricao_fornecedor: i.descricao_fornecedor.trim() || null,
        gravar_codigo: i.gravar_codigo && !!i.codigo_fornecedor.trim(),
        series: i.series,
      })),
    financeiro: f.gerar_financeiro
      ? {
          categoria_id: f.categoria_id || null,
          centro_custo: f.centro_custo.trim() || null,
          forma_pagamento: f.forma_pagamento || null,
          parcelas: f.parcelas.map((p, idx) => ({ numero: p.numero || String(idx + 1), vencimento: p.vencimento, valor: n(p.valor) })),
        }
      : null,
    cte: comCte ? { numero: f.cte_numero.trim(), chave_acesso: f.cte_chave.replace(/\s/g, "") || null, valor_frete: n(f.valores.frete) } : null,
  };
}
