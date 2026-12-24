import { useMemo } from "react";
import { ShoppingCart } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData, formatarMoeda } from "@/shared/lib/format";
import { buscarPedidosCompra } from "../api/pedidoCompraApi";
import { formatarNumeroPedido, type FiltrosPedidoCompra, type PedidoCompraResumo } from "../model/types";
import { ProgressoRecebimento } from "./ProgressoRecebimento";
import { StatusPedidoBadge } from "./StatusPedidoBadge";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (pedido: PedidoCompraResumo) => void;
  /** Restringe ao fornecedor da nota. */
  fornecedorId?: string | null;
}

/** Ordens em aberto para receber NF (ENVIADO / RECEBIDO_PARCIAL), 15 por página. */
export function PedidoCompraSearchModal({ isOpen, onClose, onSelect, fornecedorId }: Props) {
  const filtros = useMemo<FiltrosPedidoCompra>(
    () => ({ statusEm: ["ENVIADO", "RECEBIDO_PARCIAL"], fornecedorId: fornecedorId ?? null }),
    [fornecedorId],
  );
  const fetcher = useMemo(() => buscarPedidosCompra(filtros), [filtros]);
  const busca = usePaginatedSearch<PedidoCompraResumo>({
    queryKey: ["pedidos-compra", "abertos", filtros],
    fetcher,
    enabled: isOpen,
  });

  const fechar = () => {
    busca.limpar();
    onClose();
  };

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title={fornecedorId ? "Ordens em aberto deste fornecedor" : "Ordens de compra em aberto"}
      placeholder="Número (OC-123), fornecedor ou observação..."
      icon={<ShoppingCart className="w-5 h-5" />}
      busca={busca}
      getKey={(p) => p.id}
      vazio="Nenhuma ordem enviada ou recebida em parte."
      renderItem={(p) => (
        <button
          type="button"
          onClick={() => {
            onSelect(p);
            fechar();
          }}
          className="w-full text-left p-3 rounded-xl border border-slate-200 bg-white hover:border-indigo-300 hover:bg-indigo-50/40 flex flex-col sm:flex-row sm:items-center justify-between gap-2"
        >
          <div className="min-w-0">
            <p className="font-mono font-bold text-indigo-700 flex items-center gap-2">
              {formatarNumeroPedido(p.numero_pedido)} <StatusPedidoBadge status={p.status} />
            </p>
            <p className="text-sm text-slate-800 truncate">{p.fornecedor_nome || "Sem fornecedor"}</p>
            <p className="text-[11px] text-slate-500">
              {formatarData(p.data_pedido)} · {p.qtd_itens} item(ns) · {formatarMoeda(p.valor_total)}
            </p>
          </div>
          <ProgressoRecebimento recebido={p.qtd_recebida} pedido={p.qtd_pedida} />
        </button>
      )}
    />
  );
}
