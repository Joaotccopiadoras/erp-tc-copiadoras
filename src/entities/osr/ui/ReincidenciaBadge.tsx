import { AlertTriangle } from "lucide-react";
import { LIMITE_REINCIDENCIA_90D } from "../model/status";
import type { OsrReincidencia } from "../model/types";

/** Alerta quando o ativo voltou à bancada 2+ vezes em 90 dias. */
export function ReincidenciaBadge({ dados }: { dados: OsrReincidencia | undefined }) {
  if (!dados || dados.total_osr <= 1) return null;
  const critico = dados.osr_ultimos_90d >= LIMITE_REINCIDENCIA_90D;
  return (
    <span
      title={`${dados.total_osr} OSR no total · ${dados.osr_ultimos_90d} nos últimos 90 dias`}
      className={`inline-flex items-center gap-1 text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border ${
        critico ? "bg-red-50 text-red-700 border-red-300" : "bg-amber-50 text-amber-700 border-amber-300"
      }`}
    >
      <AlertTriangle className="w-3 h-3" />
      {critico ? "Reincidente" : "Retorno"} · {dados.total_osr}x
    </span>
  );
}
