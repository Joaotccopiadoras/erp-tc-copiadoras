import { formatarQuantidade as fmt } from "@/shared/lib/format";

interface Props {
  recebido: number;
  pedido: number;
  /** Rótulo curto ("3 / 10") sem a barra. */
  compacto?: boolean;
}

/** Recebido / pedido com barra de progresso. */
export function ProgressoRecebimento({ recebido, pedido, compacto = false }: Props) {
  const pct = pedido > 0 ? Math.min(100, Math.round((recebido / pedido) * 100)) : 0;
  const cor = pct >= 100 ? "bg-emerald-500" : pct > 0 ? "bg-amber-500" : "bg-slate-300";
  return (
    <div className="min-w-[90px] space-y-1" title={`Recebido ${fmt(recebido)} de ${fmt(pedido)}`}>
      <p className="text-xs text-slate-700 whitespace-nowrap">
        <span className="font-semibold">{fmt(recebido)}</span>
        <span className="text-slate-400"> / {fmt(pedido)}</span>
        {!compacto && <span className="text-[10px] text-slate-400 ml-1">({pct}%)</span>}
      </p>
      {!compacto && (
        <div className="h-1.5 rounded-full bg-slate-100 overflow-hidden">
          <div className={`h-full ${cor}`} style={{ width: `${pct}%` }} />
        </div>
      )}
    </div>
  );
}
