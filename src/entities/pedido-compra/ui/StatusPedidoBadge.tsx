import { infoStatusPedido } from "../model/types";

export function StatusPedidoBadge({ status, className = "" }: { status: string | null | undefined; className?: string }) {
  const s = infoStatusPedido(status);
  return (
    <span className={`inline-flex items-center whitespace-nowrap text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border ${s.classe} ${className}`}>
      {s.rotulo}
    </span>
  );
}
