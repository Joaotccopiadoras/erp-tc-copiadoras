import { Ban } from "lucide-react";
import {
  OSR_ATIVO_STATUS_CLASSES,
  OSR_ATIVO_STATUS_LABEL,
  OSR_ITEM_STATUS_LABEL,
  OSR_ITEM_STATUS_CLASSES,
  OSR_PRIORIDADE_CLASSES,
  OSR_STATUS_CLASSES,
  PROPRIEDADE_CARCACA_LABEL,
} from "../model/status";
import type {
  OsrAtivo,
  OsrAtivoStatus,
  OsrItemStatus,
  OsrPrioridade,
  OsrStatus,
  PropriedadeCarcaca,
  TipoItem,
} from "../model/types";

const base = "inline-flex items-center text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border whitespace-nowrap";

export function OsrStatusBadge({ status }: { status: OsrStatus }) {
  return <span className={`${base} ${OSR_STATUS_CLASSES[status]}`}>{status}</span>;
}

export function OsrItemStatusBadge({ status }: { status: OsrItemStatus }) {
  return <span className={`${base} ${OSR_ITEM_STATUS_CLASSES[status]}`}>{OSR_ITEM_STATUS_LABEL[status]}</span>;
}

export function OsrAtivoStatusBadge({ status }: { status: OsrAtivoStatus }) {
  return <span className={`${base} ${OSR_ATIVO_STATUS_CLASSES[status]}`}>{OSR_ATIVO_STATUS_LABEL[status]}</span>;
}

export function OsrPrioridadeBadge({ prioridade }: { prioridade: OsrPrioridade }) {
  return (
    <span className={`${base} border-transparent ${OSR_PRIORIDADE_CLASSES[prioridade]}`}>{prioridade}</span>
  );
}

export function TipoItemBadge({ tipo }: { tipo: TipoItem }) {
  const cor = tipo === "Peça" ? "bg-purple-50 text-purple-700 border-purple-200" : "bg-sky-50 text-sky-700 border-sky-200";
  return <span className={`${base} ${cor}`}>{tipo}</span>;
}

export function PropriedadeCarcacaBadge({ propriedade }: { propriedade: PropriedadeCarcaca }) {
  const cor =
    propriedade === "CLIENTE" ? "bg-amber-50 text-amber-700 border-amber-200" : "bg-slate-50 text-slate-600 border-slate-200";
  return (
    <span className={`${base} ${cor}`} title="Propriedade da carcaça">
      Carcaça {PROPRIEDADE_CARCACA_LABEL[propriedade].toLowerCase()}
    </span>
  );
}

/** Carcaça marcada sem condições para novos recondicionamentos (não exibe se já descartada). */
export function SemCondicoesBadge({ ativo }: { ativo: Pick<OsrAtivo, "sem_condicoes_novo_recond" | "motivo_sem_condicoes" | "status"> }) {
  if (!ativo.sem_condicoes_novo_recond || ativo.status === "Descartado") return null;
  return (
    <span
      title={ativo.motivo_sem_condicoes ?? undefined}
      className={`${base} gap-1 bg-orange-50 text-orange-700 border-orange-300`}
    >
      <Ban className="w-3 h-3" /> Sem condições p/ novo recond.
    </span>
  );
}
