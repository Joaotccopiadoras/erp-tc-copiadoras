import { useMemo } from "react";
import { FlaskConical } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarMoeda } from "@/shared/lib/format";
import { buscarLotesBancada } from "../api/bancadaApi";
import { formatarQuantidade } from "../model/status";
import type { OsrBancadaLote } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (lote: OsrBancadaLote) => void;
  /** Filtra os lotes de um insumo (sugestão da ficha técnica). */
  produtoId?: string | null;
  /** Nome do insumo filtrado, para o título. */
  produtoNome?: string | null;
}

/** Lotes ABERTOS da bancada (15 por página), para lançar consumo no item. */
export function LoteSearchModal({ isOpen, onClose, onSelect, produtoId, produtoNome }: Props) {
  const fetcher = useMemo(() => buscarLotesBancada(true, produtoId), [produtoId]);
  const busca = usePaginatedSearch<OsrBancadaLote>({
    queryKey: ["osr", "bancada", "lotes", "busca", produtoId ?? "todos"],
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
      title={produtoId ? `Lotes de ${produtoNome ?? "insumo"} na bancada` : "Selecionar lote da bancada"}
      placeholder="Insumo, SKU ou referência (OSR-...)"
      icon={<FlaskConical className="w-5 h-5" />}
      busca={busca}
      getKey={(l) => l.id}
      renderItem={(l) => (
        <SearchModalItem
          title={l.produto_nome}
          subtitle={
            <>
              <span className="font-semibold text-emerald-700">
                Saldo {formatarQuantidade(l.saldo, l.unidade_medida)} de {formatarQuantidade(l.quantidade_inicial)}
              </span>
              <span>
                {formatarMoeda(l.custo_unitario)}/{l.unidade_medida}
              </span>
              {l.documento_ref && <span className="font-mono">{l.documento_ref}</span>}
            </>
          }
          icon={<FlaskConical className="w-4 h-4" />}
          colorClass="emerald"
          onClick={() => {
            onSelect(l);
            fechar();
          }}
        />
      )}
    />
  );
}
