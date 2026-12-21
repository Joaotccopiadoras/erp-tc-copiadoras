import { Wrench } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import { buscarOstsPaginado } from "../api/ostApi";
import { formatarNumeroOst, type OstResumo } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (ost: OstResumo) => void;
  titulo?: string;
}

/** Busca de OST (Ordens de Serviço Técnico), paginada no servidor (15). */
export function OstSearchModal({ isOpen, onClose, onSelect, titulo = "Selecionar OST" }: Props) {
  const busca = usePaginatedSearch<OstResumo>({
    queryKey: ["ost", "busca"],
    fetcher: buscarOstsPaginado,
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
      title={titulo}
      placeholder="Nº da OST, cliente, equipamento ou nº de série..."
      icon={<Wrench className="w-5 h-5" />}
      busca={busca}
      getKey={(o) => o.id}
      renderItem={(o) => (
        <SearchModalItem
          title={`${formatarNumeroOst(o.numero_os)} · ${o.cliente?.nome_fantasia || o.cliente_nome || o.cliente?.razao_social || "Sem cliente"}`}
          subtitle={
            <>
              <span>{o.equipamento}</span>
              {o.numero_serie && <span className="font-mono">S/N {o.numero_serie}</span>}
              {o.status && <span className="font-bold">{o.status}</span>}
              {o.data_abertura && <span>{formatarData(o.data_abertura)}</span>}
            </>
          }
          icon={<Wrench className="w-4 h-4" />}
          colorClass="blue"
          onClick={() => {
            onSelect(o);
            fechar();
          }}
        />
      )}
    />
  );
}
