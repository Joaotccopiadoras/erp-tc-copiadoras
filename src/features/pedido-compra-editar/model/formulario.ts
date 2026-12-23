import { parseDecimalBR } from "@/shared/lib/format";
import type { PayloadPedidoCompra, PedidoCompraDetalhe } from "@/entities/pedido-compra";

export interface ItemFormulario {
  produto_id: string;
  nome: string;
  sku: string | null;
  unidade_medida: string | null;
  quantidade: string;
  custo: string;
  previsao_entrega: string;
  observacao: string;
}

export interface FormularioPedido {
  fornecedor: { id: string; nome: string } | null;
  previsao_entrega: string;
  condicao_pagamento: string;
  observacoes: string;
  valor_frete: string;
  itens: ItemFormulario[];
}

/** Número para o campo de texto (vírgula decimal, até 4 casas; 0 = vazio). */
export const paraCampo = (v: number) => (v ? String(Math.round(v * 10000) / 10000).replace(".", ",") : "");

export function formularioInicial(pedido: PedidoCompraDetalhe | null): FormularioPedido {
  if (!pedido) {
    return { fornecedor: null, previsao_entrega: "", condicao_pagamento: "", observacoes: "", valor_frete: "", itens: [] };
  }
  return {
    fornecedor: pedido.fornecedor_id ? { id: pedido.fornecedor_id, nome: pedido.fornecedor_nome ?? "Fornecedor" } : null,
    previsao_entrega: pedido.previsao_entrega ?? "",
    condicao_pagamento: pedido.condicao_pagamento ?? "",
    observacoes: pedido.observacoes ?? "",
    valor_frete: paraCampo(pedido.valor_frete),
    itens: pedido.itens.map((i) => ({
      produto_id: i.produto_id,
      nome: i.produto_nome ?? "Produto",
      sku: i.sku,
      unidade_medida: i.unidade_medida,
      quantidade: paraCampo(i.quantidade_pedida),
      custo: paraCampo(i.custo_unitario_previsto),
      previsao_entrega: i.previsao_entrega ?? "",
      observacao: i.observacao ?? "",
    })),
  };
}

export const quantidadeItem = (i: ItemFormulario) => parseDecimalBR(i.quantidade);
export const custoItem = (i: ItemFormulario) => parseDecimalBR(i.custo);
export const totalItem = (i: ItemFormulario) => Math.round(quantidadeItem(i) * custoItem(i) * 100) / 100;

export function totalPedido(f: FormularioPedido) {
  return f.itens.reduce((s, i) => s + totalItem(i), 0) + parseDecimalBR(f.valor_frete);
}

/** Problemas que impedem salvar (lista vazia = ok). */
export function validarFormulario(f: FormularioPedido): string[] {
  const erros: string[] = [];
  if (parseDecimalBR(f.valor_frete) < 0) erros.push("O frete não pode ser negativo.");
  f.itens.forEach((i) => {
    const q = quantidadeItem(i);
    if (!(q > 0)) erros.push(`Informe a quantidade de "${i.nome}".`);
    else if ((i.unidade_medida ?? "un") === "un" && !Number.isInteger(q)) erros.push(`"${i.nome}" é controlado em unidades inteiras.`);
    if (custoItem(i) < 0) erros.push(`Custo negativo em "${i.nome}".`);
  });
  return erros;
}

export function paraPayload(f: FormularioPedido, id: string | null): PayloadPedidoCompra {
  return {
    id,
    fornecedor_id: f.fornecedor?.id ?? null,
    previsao_entrega: f.previsao_entrega || null,
    condicao_pagamento: f.condicao_pagamento.trim() || null,
    observacoes: f.observacoes.trim() || null,
    valor_frete: parseDecimalBR(f.valor_frete),
    itens: f.itens.map((i) => ({
      produto_id: i.produto_id,
      quantidade_pedida: quantidadeItem(i),
      custo_unitario_previsto: custoItem(i),
      previsao_entrega: i.previsao_entrega || null,
      observacao: i.observacao.trim() || null,
    })),
  };
}
