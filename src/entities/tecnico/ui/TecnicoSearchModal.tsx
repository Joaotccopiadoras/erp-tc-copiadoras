import { HardHat } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarMoeda } from "@/shared/lib/format";
import { buscarTecnicosPaginado } from "../api/tecnicoApi";
import type { Tecnico } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (tecnico: Tecnico) => void;
}

export function TecnicoSearchModal({ isOpen, onClose, onSelect }: Props) {
  const busca = usePaginatedSearch<Tecnico>({
    queryKey: ["tecnicos", "busca"],
    fetcher: buscarTecnicosPaginado,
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
      title="Selecionar técnico"
      placeholder="Nome ou sigla do técnico..."
      icon={<HardHat className="w-5 h-5" />}
      busca={busca}
      vazio="Nenhum técnico ativo encontrado. Cadastre em Configurações > Quadro Operacional (RH) com perfil Técnico."
      getKey={(t) => t.id}
      renderItem={(t) => (
        <SearchModalItem
          title={t.nome}
          subtitle={
            <>
              <span className={`font-mono font-bold ${t.sigla_tecnico ? "" : "text-amber-600"}`}>
                {t.sigla_tecnico ? `Sigla ${t.sigla_tecnico}` : "Sem sigla"}
              </span>
              <span>Custo/h {formatarMoeda(t.valor_hora)}</span>
            </>
          }
          icon={<span className="text-xs">{t.sigla_tecnico || "??"}</span>}
          colorClass="indigo"
          onClick={() => {
            onSelect(t);
            fechar();
          }}
        />
      )}
    />
  );
}
