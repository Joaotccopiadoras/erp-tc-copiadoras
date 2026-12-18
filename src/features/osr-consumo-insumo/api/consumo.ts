import { db } from "@/shared/lib/supabase/db";
import type { OsrItemInsumo } from "@/entities/osr";

export type ValorConsumo = { quantidadeUsada: number } | { saldoRestante: number };

/**
 * Lança o consumo de um lote da bancada no item (osr_itens_insumos). Informe a quantidade
 * usada OU o saldo que restou no lote; o custo unitário é o do lote.
 */
export async function registrarConsumo(itemId: string, loteId: string, valor: ValorConsumo): Promise<OsrItemInsumo> {
  const { data, error } = await db.rpc("fn_osr_registrar_consumo", {
    p_item_id: itemId,
    p_lote_id: loteId,
    p_quantidade_usada: "quantidadeUsada" in valor ? valor.quantidadeUsada : null,
    p_saldo_restante: "saldoRestante" in valor ? valor.saldoRestante : null,
  });
  if (error) throw error;
  return data as OsrItemInsumo;
}

/** Estorna o consumo: o saldo volta ao lote (item ainda Em Andamento). */
export async function estornarConsumo(consumoId: string): Promise<void> {
  const { error } = await db.rpc("fn_osr_estornar_consumo", { p_consumo_id: consumoId });
  if (error) throw error;
}
