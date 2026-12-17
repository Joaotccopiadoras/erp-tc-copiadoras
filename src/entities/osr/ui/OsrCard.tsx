import { Calendar, HardHat, Layers } from "lucide-react";
import { formatarData } from "@/shared/lib/format";
import { formatarNumeroOsr } from "../model/status";
import type { OsrOrdemResumo } from "../model/types";
import { OsrPrioridadeBadge } from "./OsrStatusBadge";

interface Props {
  ordem: OsrOrdemResumo;
  onClick: () => void;
}

export function OsrCard({ ordem, onClick }: Props) {
  const qtdItens = ordem.itens?.[0]?.count ?? 0;
  const cliente = ordem.cliente?.nome_fantasia || ordem.cliente?.razao_social || "Estoque próprio";
  return (
    <button
      type="button"
      onClick={onClick}
      className="w-full text-left bg-white p-3 rounded-xl border border-slate-200 shadow-sm hover:border-indigo-300 hover:ring-1 hover:ring-indigo-100 transition-all space-y-2"
    >
      <div className="flex items-center justify-between gap-2">
        <span className="text-[11px] font-black font-mono text-slate-500">{formatarNumeroOsr(ordem.numero_osr)}</span>
        <OsrPrioridadeBadge prioridade={ordem.prioridade} />
      </div>
      <p className="font-bold text-sm text-slate-800 line-clamp-1" title={cliente}>
        {cliente}
      </p>
      <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-slate-500">
        <span className="flex items-center gap-1">
          <HardHat className="w-3 h-3" />
          {ordem.tecnico ? `${ordem.tecnico.sigla_tecnico ?? "--"} · ${ordem.tecnico.nome}` : "Sem técnico"}
        </span>
        <span className="flex items-center gap-1">
          <Layers className="w-3 h-3" />
          {qtdItens} item(ns)
        </span>
        <span className="flex items-center gap-1">
          <Calendar className="w-3 h-3" />
          {formatarData(ordem.status === "Concluída" ? ordem.data_conclusao : ordem.data_abertura)}
        </span>
        {ordem.origem === "Requisição" && (
          <span className="text-[10px] font-bold uppercase text-indigo-600">via requisição</span>
        )}
      </div>
    </button>
  );
}
