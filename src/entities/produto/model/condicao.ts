/** Condição do produto (log_produtos.condicao, CHECK da Logística F1/E1). */
export type CondicaoProduto =
  | "ORIGINAL_NOVO"
  | "ORIGINAL_RECONDICIONADO"
  | "COMPATIVEL_NOVO"
  | "COMPATIVEL_RECONDICIONADO"
  | "ORIGINAL_USADO"
  | "COMPATIVEL_USADO";

export const CONDICOES_PRODUTO: { valor: CondicaoProduto; rotulo: string }[] = [
  { valor: "ORIGINAL_NOVO", rotulo: "Original Novo" },
  { valor: "ORIGINAL_RECONDICIONADO", rotulo: "Original Recondicionado" },
  { valor: "COMPATIVEL_NOVO", rotulo: "Compatível Novo" },
  { valor: "COMPATIVEL_RECONDICIONADO", rotulo: "Compatível Recondicionado" },
  { valor: "ORIGINAL_USADO", rotulo: "Original Usado" },
  { valor: "COMPATIVEL_USADO", rotulo: "Compatível Usado" },
];

/** Rótulo pt-BR da condição; valores fora da lista aparecem como vieram. */
export function rotuloCondicao(valor: string | null | undefined): string {
  if (!valor) return "";
  return CONDICOES_PRODUTO.find((c) => c.valor === valor)?.rotulo ?? valor;
}
