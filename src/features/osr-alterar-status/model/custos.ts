export interface CustosItem {
  custo_mao_obra: number;
  custo_oportunidade: number;
}

const arred = (n: number) => Math.round(n * 100) / 100;

/** Custo de mão de obra e de oportunidade do item a partir do tempo gasto (minutos). */
export function calcularCustosItem(
  tempoMin: number,
  valorHoraCusto: number | null | undefined,
  valorHoraOportunidade: number | null | undefined,
): CustosItem {
  const horas = Math.max(0, tempoMin) / 60;
  return {
    custo_mao_obra: arred(horas * Number(valorHoraCusto ?? 0)),
    custo_oportunidade: arred(horas * Number(valorHoraOportunidade ?? 0)),
  };
}

/** Minutos decorridos desde o início (mínimo 1), para sugerir o tempo gasto. */
export function minutosDesde(inicio: string | null | undefined): number {
  if (!inicio) return 0;
  const diff = Math.round((Date.now() - new Date(inicio).getTime()) / 60000);
  return Math.max(1, diff);
}
