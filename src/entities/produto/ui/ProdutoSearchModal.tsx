import { Package } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { buscarProdutosPaginado, type ProdutoResumo } from "../api/produtoApi";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (produto: ProdutoResumo) => void;
}

export function ProdutoSearchModal({ isOpen, onClose, onSelect }: Props) {
  const busca = usePaginatedSearch<ProdutoResumo>({
    queryKey: ["produtos", "busca"],
    fetcher: buscarProdutosPaginado,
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
      title="Selecionar produto do catálogo"
      placeholder="Nome, SKU, modelo ou fabricante..."
      icon={<Package className="w-5 h-5" />}
      busca={busca}
      getKey={(p) => p.id}
      renderItem={(p) => (
        <SearchModalItem
          title={p.nome}
          subtitle={
            <>
              <span className="font-mono">{p.sku || "S/ SKU"}</span>
              {p.fabricante && <span>{p.fabricante}</span>}
              {p.categoria && <span className="uppercase">{p.categoria}</span>}
            </>
          }
          icon={<Package className="w-4 h-4" />}
          colorClass="emerald"
          onClick={() => {
            onSelect(p);
            fechar();
          }}
        />
      )}
    />
  );
}
