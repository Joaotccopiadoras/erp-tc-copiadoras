import { useMemo, type ReactNode } from "react";
import { Tags } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { buscarDominio } from "../api/dominioApi";
import { DOMINIOS, type DominioCatalogo, type TipoDominio } from "../model/types";

interface Props {
  tipo: TipoDominio;
  isOpen: boolean;
  onClose: () => void;
  onSelect: (item: DominioCatalogo) => void;
  /** Conteúdo acima da lista (ex.: cadastro rápido). */
  acaoExtra?: ReactNode;
}

/** Escolha de marca/categoria/família/perfil, 15 por página com busca no servidor. */
export function DominioSearchModal({ tipo, isOpen, onClose, onSelect, acaoExtra }: Props) {
  const fetcher = useMemo(() => buscarDominio(tipo), [tipo]);
  const busca = usePaginatedSearch<DominioCatalogo>({
    queryKey: ["catalogo-dominio", tipo],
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
      title={DOMINIOS[tipo].plural}
      placeholder={`Buscar ${DOMINIOS[tipo].singular.toLowerCase()}...`}
      icon={<Tags className="w-5 h-5" />}
      busca={busca}
      getKey={(d) => d.id}
      acaoExtra={acaoExtra}
      renderItem={(d) => (
        <SearchModalItem
          title={d.nome}
          icon={<Tags className="w-4 h-4" />}
          colorClass="indigo"
          onClick={() => {
            onSelect(d);
            fechar();
          }}
        />
      )}
    />
  );
}
