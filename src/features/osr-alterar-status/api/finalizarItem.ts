import { db } from "@/shared/lib/supabase/db";

export type ResultadoFinalizacao = "SUCESSO" | "FALHA";

export interface FinalizarItemParams {
  itemId: string;
  /** SUCESSO = deu certo · FALHA = não deu certo (descartado para reciclagem). */
  resultado: ResultadoFinalizacao;
  tempoMin: number;
  servicoExecutado: string;
  laudo: string;
  /** Deu certo, mas a estrutura não suporta novos recondicionamentos. */
  semCondicoes: boolean;
  /** Motivo do descarte (FALHA) ou da falta de condições (SUCESSO + semCondicoes). */
  motivo: string;
}

/** Finalização atômica no servidor (public.fn_osr_finalizar_item): item, custos e ativo. */
export async function finalizarItem(p: FinalizarItemParams): Promise<void> {
  const { error } = await db.rpc("fn_osr_finalizar_item", {
    p_item_id: p.itemId,
    p_resultado: p.resultado,
    p_tempo_min: Math.round(p.tempoMin),
    p_servico_executado: p.servicoExecutado,
    p_laudo: p.laudo,
    p_sem_condicoes: p.resultado === "SUCESSO" && p.semCondicoes,
    p_motivo: p.motivo,
  });
  if (error) throw error;
}
