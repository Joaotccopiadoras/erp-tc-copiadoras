import { db } from "@/shared/lib/supabase/db";
import type { OsrResultadoFinalizacao } from "@/entities/osr";

export type ResultadoFinalizacao = "SUCESSO" | "FALHA";

export interface FinalizarItemParams {
  itemId: string;
  /** SUCESSO = deu certo · FALHA = não deu certo (descartado para reciclagem). */
  resultado: ResultadoFinalizacao;
  /**
   * Tempo digitado (min). Com apontamentos de cronômetro o servidor ignora este valor
   * e usa o tempo real apontado.
   */
  tempoMin: number;
  /** O item tem apontamentos: o tempo vem do cronômetro. */
  tempoPeloCronometro: boolean;
  servicoExecutado: string;
  laudo: string;
  /** Deu certo, mas a estrutura não suporta novos recondicionamentos. */
  semCondicoes: boolean;
  /** Motivo do descarte (FALHA) ou da falta de condições (SUCESSO + semCondicoes). */
  motivo: string;
}

/**
 * Finalização atômica no servidor (public.fn_osr_finalizar_item): fecha o cronômetro,
 * calcula custos (mão de obra por apontamento, insumos), atualiza item e ativo e,
 * em SUCESSO com carcaça EMPRESA + ficha técnica ativa, transforma o estoque.
 */
export async function finalizarItem(p: FinalizarItemParams): Promise<OsrResultadoFinalizacao> {
  const { data, error } = await db.rpc("fn_osr_finalizar_item", {
    p_item_id: p.itemId,
    p_resultado: p.resultado,
    p_tempo_min: Math.max(1, Math.round(p.tempoMin)),
    p_servico_executado: p.servicoExecutado,
    p_laudo: p.laudo,
    p_sem_condicoes: p.resultado === "SUCESSO" && p.semCondicoes,
    p_motivo: p.motivo,
  });
  if (error) throw error;
  return data as OsrResultadoFinalizacao;
}
