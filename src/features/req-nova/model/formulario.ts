import { parseDecimalBR } from "@/shared/lib/format";
import type { ProdutoResumo } from "@/entities/produto";

export interface FormNovaRequisicao {
  setor: string;
  colaborador: string;
  /** Produto escolhido no catálogo (modal pesquisável). */
  produto: ProdutoResumo | null;
  /** Item não cadastrado: nome digitado. */
  itemAvulso: string;
  avulso: boolean;
  quantidade: string;
  motivo: string;
  prioridade: string;
}

export const FORM_INICIAL: FormNovaRequisicao = {
  setor: "",
  colaborador: "",
  produto: null,
  itemAvulso: "",
  avulso: false,
  quantidade: "1",
  motivo: "",
  prioridade: "Normal",
};

/** Quantidade digitada em pt-BR ("1,5" ou "2"); 0 se inválida. */
export function quantidadeNumerica(valor: string): number {
  return parseDecimalBR(valor);
}

/** Motivo de o formulário não poder ser enviado (null = válido). */
export function validarNovaRequisicao(f: FormNovaRequisicao): string | null {
  if (!f.setor) return "Selecione o setor solicitante.";
  if (!f.colaborador.trim()) return "Informe o nome do colaborador.";
  if (f.avulso ? f.itemAvulso.trim().length < 3 : !f.produto) {
    return f.avulso ? "Descreva o item não cadastrado (mínimo de 3 caracteres)." : "Escolha o produto no catálogo.";
  }
  const q = quantidadeNumerica(f.quantidade);
  if (!(q > 0)) return "Informe uma quantidade maior que zero.";
  if (!f.motivo) return "Selecione a aplicação / destinação.";
  return null;
}
