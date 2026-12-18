import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { CheckCircle2, ClipboardList, Plus } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarDataHora } from "@/shared/lib/format";
import { formatarQuantidade } from "@/entities/osr";
import { STATUS_REQ_ATENDIDO, listarRequisicoesInsumoDaOsr } from "@/entities/requisicao";
import { RequisitarInsumoForm } from "@/features/osr-requisitar-insumo";
import { ReceberLoteDialog } from "@/features/osr-bancada-receber";

interface Props {
  ordem: { id: string; numero_osr: number };
  editavel: boolean;
}

const COR_STATUS: Record<string, string> = {
  Pendente: "bg-slate-800 text-white",
  Atendido: "bg-emerald-100 text-emerald-700",
};

/**
 * Requisições de insumo abertas a partir desta OSR (sublista de uma única OSR, como os itens).
 * Atendidas e ainda não recebidas podem ser recebidas na bancada daqui.
 */
export function RequisicoesInsumoSecao({ ordem, editavel }: Props) {
  const [requisitando, setRequisitando] = useState(false);
  const { data: requisicoes = [] } = useQuery({
    queryKey: ["osr", "requisicoes-insumo", ordem.id],
    queryFn: () => listarRequisicoesInsumoDaOsr(ordem.id),
  });

  if (!editavel && requisicoes.length === 0) return null;

  return (
    <div className="bg-white rounded-xl border p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h4 className="text-xs font-black uppercase text-slate-500 flex items-center gap-1">
          <ClipboardList className="w-3 h-3" /> Requisições de insumo ({requisicoes.length})
        </h4>
        {editavel && !requisitando && (
          <Button
            size="sm"
            variant="outline"
            onClick={() => setRequisitando(true)}
            className="h-7 text-[11px] gap-1 text-violet-700 border-violet-200 hover:bg-violet-50"
          >
            <Plus className="w-3 h-3" /> Requisitar insumo
          </Button>
        )}
      </div>

      {requisitando && <RequisitarInsumoForm ordem={ordem} onFechar={() => setRequisitando(false)} />}

      {requisicoes.length > 0 && (
        <ul className="divide-y divide-slate-100 text-xs">
          {requisicoes.map((r) => (
            <li key={r.id} className="py-2 flex flex-wrap items-center justify-between gap-2">
              <div className="min-w-0">
                <p className="font-semibold text-slate-800 truncate">
                  {r.produto_texto} <span className="text-slate-500">× {formatarQuantidade(r.quantidade)}</span>
                </p>
                <p className="text-[11px] text-slate-500">
                  {r.prioridade ?? "Normal"} · {formatarDataHora(r.criado_em)}
                  {r.data_atendimento && ` · atendida ${formatarDataHora(r.data_atendimento)}`}
                </p>
              </div>
              <div className="flex items-center gap-2">
                <span
                  className={`text-[10px] font-bold uppercase px-2 py-0.5 rounded-full ${
                    COR_STATUS[r.status ?? ""] ?? "bg-red-100 text-red-700"
                  }`}
                >
                  {r.status}
                </span>
                {r.recebido ? (
                  <span className="text-[11px] text-emerald-700 flex items-center gap-1">
                    <CheckCircle2 className="w-3 h-3" /> Na bancada
                  </span>
                ) : (
                  r.status === STATUS_REQ_ATENDIDO && <ReceberLoteDialog requisicao={r} />
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
