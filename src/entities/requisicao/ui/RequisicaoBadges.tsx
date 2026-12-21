import { AlertTriangle } from "lucide-react";
import { PRIORIDADE_REQ_CLASSE, STATUS_REQ_CLASSE } from "../model/constants";

export function RequisicaoStatusBadge({ status }: { status: string | null }) {
  return (
    <span
      className={`inline-block text-[10px] font-bold uppercase px-2.5 py-1 rounded-full whitespace-nowrap ${
        (status && STATUS_REQ_CLASSE[status]) || "bg-slate-100 text-slate-600"
      }`}
    >
      {status ?? "—"}
    </span>
  );
}

export function PrioridadeReqBadge({ prioridade }: { prioridade: string | null }) {
  return (
    <span
      className={`inline-flex items-center gap-1 text-[10px] font-bold uppercase px-2 py-1 rounded-full whitespace-nowrap ${
        (prioridade && PRIORIDADE_REQ_CLASSE[prioridade]) || "text-slate-600 bg-slate-100"
      }`}
    >
      {prioridade === "Emergência" && <AlertTriangle className="w-3 h-3" />}
      {prioridade ?? "Normal"}
    </span>
  );
}
