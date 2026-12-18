export interface CustosItem {
  custo_mao_obra: number;
  custo_insumos: number;
  /** Insumos + mão de obra. */
  custo_real: number;
  /** Sempre separado: nunca entra no custo real nem no custo de estoque. */
  custo_oportunidade: number;
}

const arred = (n: number) => Math.round(n * 100) / 100;

/** Custos do item a partir do tempo gasto (minutos) e do custo dos insumos consumidos. */
export function calcularCustosItem(
  tempoMin: number,
  valorHoraCusto: number | null | undefined,
  valorHoraOportunidade: number | null | undefined,
  custoInsumos: number | null | undefined = 0,
): CustosItem {
  const horas = Math.max(0, tempoMin) / 60;
  const maoObra = arred(horas * Number(valorHoraCusto ?? 0));
  const insumos = arred(Number(custoInsumos ?? 0));
  return {
    custo_mao_obra: maoObra,
    custo_insumos: insumos,
    custo_real: arred(maoObra + insumos),
    custo_oportunidade: arred(horas * Number(valorHoraOportunidade ?? 0)),
  };
}

/** Minutos decorridos desde o início (mínimo 1), para sugerir o tempo gasto sem cronômetro. */
export function minutosDesde(inicio: string | null | undefined): number {
  if (!inicio) return 0;
  const diff = Math.round((Date.now() - new Date(inicio).getTime()) / 60000);
  return Math.max(1, diff);
}

/** Minutos cobrados pelo cronômetro (arredonda para cima, mínimo 1), igual ao servidor. */
export function minutosDoCronometro(segundos: number): number {
  return Math.max(1, Math.ceil(Math.max(0, segundos) / 60));
}
