import { db } from "@/shared/lib/supabase/db";
import type { OsrBancadaLote, UnidadeMedida } from "@/entities/osr";

/**
 * Recebe na bancada uma requisição de insumo já atendida pelo estoque, criando o lote
 * em unidade de consumo (ex.: 1 frasco = 1000 g). Não movimenta log_* de novo:
 * a baixa do estoque comercial já ocorreu no atendimento.
 */
export async function receberLote(
  requisicaoId: string,
  quantidadeConsumo: number,
  unidade: UnidadeMedida,
): Promise<OsrBancadaLote> {
  const { data, error } = await db.rpc("fn_osr_bancada_receber", {
    p_requisicao_id: requisicaoId,
    p_quantidade_consumo: quantidadeConsumo,
    p_unidade: unidade,
  });
  if (error) throw error;
  return data as OsrBancadaLote;
}
