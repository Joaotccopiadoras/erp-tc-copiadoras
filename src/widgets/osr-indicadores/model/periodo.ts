import type { PeriodoIndicadores } from "@/entities/osr";

export type OpcaoPeriodo = "mes" | "30d" | "90d" | "personalizado";

export const OPCOES_PERIODO: { id: OpcaoPeriodo; rotulo: string }[] = [
  { id: "mes", rotulo: "Mês atual" },
  { id: "30d", rotulo: "Últimos 30 dias" },
  { id: "90d", rotulo: "Últimos 90 dias" },
  { id: "personalizado", rotulo: "Personalizado" },
];

/** Limite do servidor (fn_osr_ind_periodo). */
export const MAX_DIAS_PERIODO = 731;

/** Data de hoje (AAAA-MM-DD) no fuso de Belém. */
export function hojeBelem(): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Belem" }).format(new Date());
}

/** Soma dias a uma data AAAA-MM-DD (aritmética em UTC, sem efeito de fuso). */
export function somarDias(iso: string, dias: number): string {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

export function diasEntre(inicio: string, fim: string): number {
  return Math.round((Date.parse(`${fim}T00:00:00Z`) - Date.parse(`${inicio}T00:00:00Z`)) / 86_400_000);
}

/** Período da opção escolhida; "personalizado" usa as datas informadas. */
export function periodoDaOpcao(opcao: OpcaoPeriodo, personalizado: PeriodoIndicadores): PeriodoIndicadores {
  const hoje = hojeBelem();
  switch (opcao) {
    case "mes":
      return { inicio: `${hoje.slice(0, 8)}01`, fim: hoje };
    case "30d":
      return { inicio: somarDias(hoje, -29), fim: hoje };
    case "90d":
      return { inicio: somarDias(hoje, -89), fim: hoje };
    case "personalizado":
      return personalizado;
  }
}

/** Motivo de o período personalizado não ser aceito (null = válido). */
export function validarPeriodo(p: PeriodoIndicadores): string | null {
  if (!p.inicio || !p.fim) return "Informe as datas inicial e final.";
  if (p.inicio > p.fim) return "A data inicial é posterior à final.";
  if (diasEntre(p.inicio, p.fim) > MAX_DIAS_PERIODO) return "Período máximo de 2 anos.";
  return null;
}

/** DD/MM/AAAA a partir de AAAA-MM-DD. */
export function formatarDiaIso(iso: string): string {
  const [a, m, d] = iso.split("-");
  return `${d}/${m}/${a}`;
}
