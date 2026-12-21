import { itemFinalizado, type OsrItem, type OsrOrdem } from "@/entities/osr";

export type OrdemComItens = OsrOrdem & { itens: Pick<OsrItem, "status">[] };

export interface SituacaoComprovante {
  /** Motivo de o comprovante ainda não poder ser gerado. */
  bloqueio?: string;
  /** OSR não concluída ou com itens ainda em recondicionamento. */
  parcial: boolean;
  prontos: number;
  total: number;
}

/**
 * Mesma regra de fn_osr_payload_comprovante / fn_osr_registrar_pdf
 * (migration 20261220_osr_fase4_e3_comprovante_parcial): OSR não cancelada
 * e pelo menos 1 item Concluído ou Descartado; os demais ficam de fora.
 */
export function situacaoComprovante(ordem: OrdemComItens): SituacaoComprovante {
  const total = ordem.itens.length;
  const prontos = ordem.itens.filter((i) => itemFinalizado(i.status)).length;
  const parcial = ordem.status !== "Concluída" || prontos < total;
  if (ordem.status === "Cancelada") return { bloqueio: "Indisponível em OSR cancelada.", parcial, prontos, total };
  if (prontos === 0) {
    return { bloqueio: "Disponível quando houver pelo menos 1 item concluído ou descartado.", parcial, prontos, total };
  }
  return { parcial, prontos, total };
}
