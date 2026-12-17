import { Building2 } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { buscarClientesPaginado } from "../api/clienteApi";
import { formatarCodigoCliente, nomeCliente, type ClienteResumo } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (cliente: ClienteResumo) => void;
}

export function ClienteSearchModal({ isOpen, onClose, onSelect }: Props) {
  const busca = usePaginatedSearch<ClienteResumo>({
    queryKey: ["clientes", "busca"],
    fetcher: buscarClientesPaginado,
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
      title="Selecionar cliente"
      placeholder="Nome, razão social, CNPJ/CPF ou código..."
      icon={<Building2 className="w-5 h-5" />}
      busca={busca}
      getKey={(c) => c.id}
      renderItem={(c) => (
        <SearchModalItem
          title={nomeCliente(c)}
          subtitle={
            <>
              <span className="font-mono font-bold">Cód. {formatarCodigoCliente(c.codigo_sequencial)}</span>
              {c.cnpj_cpf && <span className="font-mono">{c.cnpj_cpf}</span>}
            </>
          }
          icon={<Building2 className="w-4 h-4" />}
          colorClass="blue"
          onClick={() => {
            onSelect(c);
            fechar();
          }}
        />
      )}
    />
  );
}
