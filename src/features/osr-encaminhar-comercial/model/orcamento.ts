import { parseDecimalBR } from "@/shared/lib/format";
import { descricaoAtivo, type OsrItem, type OsrOrdemDetalhe } from "@/entities/osr";
import type { ItemOrcamentoInput } from "../api/gerarOrcamento";

export const VALIDADE_PADRAO_DIAS = 15;
export const VALIDADE_MAXIMA_DIAS = 180;

/** Só carcaça do cliente vira orçamento (a da empresa vai para estoque, locação ou revenda). */
export function itensOrcaveis(ordem: Pick<OsrOrdemDetalhe, "itens">): OsrItem[] {
  return ordem.itens.filter((i) => i.ativo?.propriedade_carcaca === "CLIENTE");
}

/** A OSR pode ser encaminhada: não cancelada, com cliente, sem orçamento e com item do cliente. */
export function podeEncaminhar(ordem: OsrOrdemDetalhe): boolean {
  return ordem.status !== "Cancelada" && !!ordem.cliente_id && !ordem.orcamento_id && itensOrcaveis(ordem).length > 0;
}

export function descricaoPadrao(item: OsrItem): string {
  const serie = item.ativo?.numero_serie?.trim();
  return `Recondicionamento — ${descricaoAtivo(item.ativo)}${serie ? ` (S/N ${serie})` : ""}`;
}

export interface LinhaOrcamento {
  incluir: boolean;
  descricao: string;
  /** Texto digitado (ex.: "350,50"). */
  valor: string;
}

/** Valida as linhas e monta o envio; devolve a mensagem do primeiro problema. */
export function montarItensOrcamento(
  linhas: Record<string, LinhaOrcamento>,
): { itens: ItemOrcamentoInput[]; total: number; erro: string | null } {
  const escolhidas = Object.entries(linhas).filter(([, l]) => l.incluir);
  const itens = escolhidas.map(([itemId, l]) => ({
    itemId,
    valor: Math.round(parseDecimalBR(l.valor) * 100) / 100,
    descricao: l.descricao,
  }));
  const total = itens.reduce((s, i) => s + i.valor, 0);
  let erro: string | null = null;
  if (itens.length === 0) erro = "Selecione ao menos um item.";
  else if (itens.some((i) => i.valor <= 0)) erro = "Informe um valor maior que zero para cada item selecionado.";
  else if (escolhidas.some(([, l]) => !l.descricao.trim())) erro = "Preencha a descrição de cada item selecionado.";
  return { itens, total, erro };
}
